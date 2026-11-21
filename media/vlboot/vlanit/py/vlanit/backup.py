"""VLANit stage 1 — Python port of stage1/backup.sh.

Started by Clonezilla Live through ocs_live_run (runs as root on tty1).
Since issue 404 (11.11.2026) it first looks at what sits in the slots: one or
two internal disks, each Windows or blank. Windows is imaged; blank disks are
only recorded (mode blank-pair or blank-single, no image); a disk with other
data stops the run. Stage 2 picks the layout from the mode.
Flow: find stick + internal disks -> firmware facts -> NTFS clean / BitLocker
checks -> Clonezilla savedisk (partclone + zstd) -> Clonezilla image check ->
sha256 -> backup.ok on US9 + GRUB hint on VLBOOT -> BootNext = this stick ->
reboot. Any failure: banner 41, reason saved to US9 and VLBOOT (hold marker),
reboot after HOLD_SECONDS. Nothing is forced.

Pure parsing/validation helpers are kept separate from the thin side-effect
layer (run_fn injectable) so unit tests need no root or hardware. Any stop
raises Stopped; stop() performs the side effects (banner, files, sleep,
reboot) and never returns, mirroring gate.GateRefused -> gate.refuse().
"""

import datetime
import fcntl
import os
import re
import shutil
import sys
import time

try:
    from . import common
except ImportError:  # zipapp: top-level modules
    import common

VLBOOT_MNT = '/run/live/medium'   # live-boot mounts VLBOOT here (read-only)
US9_MNT = '/mnt/us9'
LOCK_PATH = '/run/vlanit-stage1.lock'
DMI_DIR = '/sys/class/dmi/id'
MSDM_TABLE = '/sys/firmware/acpi/tables/MSDM'
EFI_SECUREBOOT_VAR = '/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c'
NTFS_MNT = '/tmp/vlntfs'
CLONEZILLA_VERSION = os.path.join('live', 'Clonezilla-Live-Version')

# ocs-sr -b -nogui -q2 -j2 -z9p -i 0 -sfsck -senc -gs -p true -or <root> savedisk <name> <disk>
OCS_SR_SAVE = ['-b', '-nogui', '-q2', '-j2', '-z9p', '-i', '0',
               '-sfsck', '-senc', '-gs', '-p', 'true', '-or']

PRODUCT_KEY_RE = re.compile(r'^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$')

BITLOCKER_STOP = "BitLocker is ON for %s: in Windows run 'manage-bde -off C:' and wait for 'Fully Decrypted'."
NTFS_DIRTY_STOP = "NTFS on %s is marked dirty: run 'chkdsk C: /f' in Windows, then shut down cleanly."
HIBERFIL_STOP = "Windows on %s is hibernated (Fast Startup): run 'powercfg /h off' in Windows and shut down."
RO_MOUNT_STOP = "NTFS on %s cannot be opened read-only (unclean or hibernated): run 'powercfg /h off' in Windows and shut down."


class Stopped(Exception):
    def __init__(self, reason, details=()):
        self.reason = reason
        self.details = list(details)
        super().__init__(reason)


class Ctx(object):
    def __init__(self, ts, hold_seconds, log, log_path):
        self.ts = ts
        self.hold_seconds = hold_seconds
        self.log = log
        self.log_path = log_path
        self.key = ''
        self.facts = ''
        self.mode = ''
        self.disk = ''
        self.disk_b = ''
        self.dser = ''
        self.dser_b = ''
        self.dsize = ''
        self.dmodel = ''
        self.root = ''


# --- pure helpers (unit-tested without root/hardware) ------------------------

def classify(nc, nw, nb, win=(), blank=(), cands=()):
    """The issue-404 case "$NC:$NW:$NB" of backup.sh: which mode this box is in.
    Windows alone or Windows + one blank -> image; two blanks -> blank-pair;
    one blank -> blank-single; anything else is a stop."""
    counts = (nc, nw, nb)
    if counts in ((1, 1, 0), (2, 1, 1)):
        return 'image'
    if counts == (1, 0, 1):
        return 'blank-single'
    if counts == (2, 0, 2):
        return 'blank-pair'
    if counts == (2, 2, 0):
        raise Stopped('both internal disks hold Windows',
                      ['Windows on: ' + ' '.join(win),
                       'Keep the Windows disk and fit one new blank disk, or fit two blank disks.'])
    raise Stopped('internal disks not identified',
                  ['internal disk candidates (%d): %s' % (nc, ' '.join(cands)),
                   'Expected one or two internal disks, each Windows or blank.'])


def parse_partitions(lsblk_text):
    """`lsblk -lnpo NAME,TYPE` rows with TYPE == part (the awk guard of backup.sh)."""
    return [f[0] for f in (line.split() for line in lsblk_text.splitlines())
            if len(f) >= 2 and f[1] == 'part']


def is_bitlocker(sig_bytes):
    """dd bs=1 skip=3 count=8 | tr -d '\\000' equals '-FVE-FS-'."""
    return sig_bytes.replace(b'\x00', b'') == b'-FVE-FS-'


def ntfs_flags(ntfsinfo_text):
    """sed -n 's/.*Volume Flags:[[:space:]]*//p' | head -1 (greedy .*: last occurrence)."""
    for line in ntfsinfo_text.splitlines():
        i = line.rfind('Volume Flags:')
        if i >= 0:
            return line[i + len('Volume Flags:'):].lstrip()
    return ''


def hiberfil_magic(head_bytes):
    """dd bs=4 count=1 | tr -d '\\000' | tr 'A-Z' 'a-z' of hiberfil.sys."""
    return head_bytes.replace(b'\x00', b'').decode('ascii', 'replace').lower()


def check_partition(part, fs, bitlocked, flags_s, ro_ok, magic_s):
    """One partition-checks.txt line plus its stop lines. magic_s is the
    hiberfil 4-byte magic (lowercased) or None when hiberfil.sys is absent;
    ro_ok/flags_s matter only for fs == ntfs. Mirrors the backup.sh loop body."""
    stops = []
    line = '%s fs=%s bitlocker=%s' % (part, fs or 'none', 'yes' if bitlocked else 'no')
    if bitlocked:
        stops.append(BITLOCKER_STOP % part)
    if fs == 'ntfs':
        line += " ntfs_flags='%s'" % flags_s
        if re.search('dirty', flags_s, re.IGNORECASE):
            stops.append(NTFS_DIRTY_STOP % part)
        if ro_ok:
            if magic_s is None:
                line += ' hiberfil=absent'
            else:
                line += " hiberfil=present magic='%s'" % magic_s
                if magic_s == 'hibr':
                    stops.append(HIBERFIL_STOP % part)
        else:
            line += ' ro_mount=failed'
            stops.append(RO_MOUNT_STOP % part)
    return line, stops


def msdm_key(raw):
    """Product key = 29 bytes at offset 56 of the MSDM table, tr -cd 'A-Z0-9-'."""
    chunk = raw[56:56 + 29]
    return bytes(b for b in chunk
                 if 48 <= b <= 57 or 65 <= b <= 90 or b == 45).decode('ascii', 'replace')


def msdm_status(key):
    """grep -Eq '^[A-Z0-9]{5}(-[A-Z0-9]{5}){4}$': present vs present_unparsed."""
    return 'present' if PRODUCT_KEY_RE.match(key) else 'present_unparsed'


def space_need(used):
    """NEED = USED / 2 (partclone stores used blocks only, zstd compresses)."""
    return used // 2


def parse_bootcurrent(efibootmgr_text):
    """awk '/^BootCurrent:/{print $2}' — the first BootCurrent entry number."""
    for line in efibootmgr_text.splitlines():
        f = line.split()
        if len(f) >= 2 and f[0] == 'BootCurrent:':
            return f[1]
    return ''


def image_name(now=None):
    """win-$(date -u +%Y%m%d-%H%M)."""
    now = now or datetime.datetime.now(datetime.timezone.utc)
    return 'win-' + now.strftime('%Y%m%d-%H%M')


def blank_ok_text(mode, key, serial_raw, disk, dser, dmodel, dsize, dser_b, finished):
    """The exact backup.ok backup.sh writes for blank-single / blank-pair."""
    lines = ['status=ok',
             'check=blank',
             'mode=' + mode,
             'machine_key=' + key,
             'system_serial=' + serial_raw,
             'disk_dev=' + disk,
             'disk_serial=' + dser,
             'disk_model=' + dmodel,
             'disk_bytes=' + dsize,
             'second_disk_serial=' + dser_b,
             'finished=' + finished]
    return '\n'.join(lines) + '\n'


def image_ok_text(key, serial_raw, disk, dser, dmodel, dsize, dser_b, name,
                  img_bytes, started, finished, clonezilla, sha_text):
    """The exact backup.ok backup.sh writes into the image folder."""
    lines = ['status=ok',
             'check=passed',
             'mode=image',
             'machine_key=' + key,
             'system_serial=' + serial_raw,
             'disk_dev=' + disk,
             'disk_serial=' + dser,
             'disk_model=' + dmodel,
             'disk_bytes=' + dsize,
             'second_disk_serial=' + dser_b,
             'image_name=' + name,
             'image_dir=VLANIT/images/%s/%s' % (key, name),
             'image_bytes=' + str(img_bytes),
             'started=' + started,
             'finished=' + finished,
             'clonezilla=' + clonezilla,
             'sha256_begin']
    lines += sha_text.splitlines()
    lines.append('sha256_end')
    return '\n'.join(lines) + '\n'


def sha256sums_text(pairs):
    """( cd image && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum )
    as text: one '<hash>  <relpath>' line per file, paths sorted (sort -z)."""
    lines = ['%s  %s' % (h, rel) for rel, h in sorted(pairs, key=lambda p: p[0])]
    return '\n'.join(lines) + ('\n' if lines else '')


def hint_text(name, dser, finished):
    """The <key>.backup-ok GRUB hint on VLBOOT."""
    return 'image=%s\ndisk_serial=%s\nfinished=%s\n' % (name, dser, finished)


def stopped_text(ts, reason, details):
    """STAGE1_STOPPED_$TS.txt on US9. bash 'printf %s\\n \"$@\"' prints one
    empty line when there are no detail lines."""
    lines = ['stage=1', 'time=' + ts, 'reason=' + reason] + [str(d) for d in details]
    if not details:
        lines.append('')
    return '\n'.join(lines) + '\n'


def hold_text(ts, reason, details):
    """The <key>.hold marker on VLBOOT."""
    lines = ['stage 1 stopped %s: %s' % (ts, reason)] + [str(d) for d in details]
    if not details:
        lines.append('')
    return '\n'.join(lines) + '\n'


# --- thin side-effect helpers -------------------------------------------------

def read_bytes_at(path, offset, count):
    """dd if=path bs=1 skip=offset count=count; empty bytes on any error."""
    try:
        with open(path, 'rb') as f:
            f.seek(offset)
            return f.read(count)
    except OSError:
        return b''


def read_dmi(name, dmi_dir=DMI_DIR):
    """$(cat /sys/class/dmi/id/<name>): content without trailing newlines."""
    try:
        with open(os.path.join(dmi_dir, name), 'rb') as f:
            return f.read().decode('utf-8', 'replace').rstrip('\n')
    except OSError:
        return ''


def system_serial_raw(dmi_dir=DMI_DIR):
    """vl_system_serial_raw: content with NULs dropped, nothing else stripped."""
    try:
        with open(os.path.join(dmi_dir, 'product_serial'), 'rb') as f:
            return f.read().decode('utf-8', 'replace').replace('\x00', '')
    except OSError:
        return ''


def secure_boot_state(run_fn):
    """$(mokutil --sb-state || od -An -t u1 -j4 -N1 <SecureBoot efivar>)."""
    r = run_fn(['mokutil', '--sb-state'], check=False)
    if r.ok:
        return r.out.rstrip('\n')
    return run_fn(['od', '-An', '-t', 'u1', '-j4', '-N1', EFI_SECUREBOOT_VAR],
                  check=False).out.rstrip('\n')


def nic_macs(sysnet='/sys/class/net'):
    """The for loop over /sys/class/net: 'name address readlink -f device'."""
    lines = []
    try:
        names = sorted(os.listdir(sysnet))
    except OSError:
        return ''
    for n in names:
        addr = read_dmi('address', sysnet + '/' + n)
        try:
            dev = os.path.realpath(os.path.join(sysnet, n, 'device'))
        except OSError:
            dev = ''
        lines.append('%s %s %s' % (n, addr, dev))
    return '\n'.join(lines) + ('\n' if lines else '')


def _write(path, text):
    with open(path, 'w') as f:
        f.write(text)


def _fact_cmd(run_fn, args, path):
    r = run_fn(args, check=False, merge_err=True)
    _write(path, r.out)
    return r


def _clonezilla_version():
    try:
        with open(os.path.join(VLBOOT_MNT, CLONEZILLA_VERSION)) as f:
            return f.readline().rstrip('\n')
    except OSError:
        return ''


def _image_sha256sums(img_dir):
    """find . -type f ! -name SHA256SUMS, sorted, hashed — returns the pairs list."""
    import hashlib
    rels = []
    for base, _dirs, files in os.walk(img_dir):
        for fn in files:
            if fn == 'SHA256SUMS':
                continue
            full = os.path.join(base, fn)
            rels.append('./' + os.path.relpath(full, img_dir))
    pairs = []
    for rel in sorted(rels):
        try:
            with open(os.path.join(img_dir, rel[2:]), 'rb') as f:
                digest = hashlib.sha256(f.read()).hexdigest()
        except OSError:
            continue
        pairs.append((rel, digest))
    return pairs


def _dir_bytes_except(img_dir, skip_name):
    """du -sb as an apparent-size sum (the target file does not exist yet)."""
    total = 0
    for base, _dirs, files in os.walk(img_dir):
        for fn in files:
            if fn == skip_name:
                continue
            try:
                total += os.path.getsize(os.path.join(base, fn))
            except OSError:
                pass
    return total


def _save_logs(ctx, run_fn):
    if ctx.facts and os.path.isdir(ctx.facts):
        try:
            shutil.copy(ctx.log_path, ctx.facts)
        except OSError:
            pass
        try:
            shutil.copy('/var/log/clonezilla.log', ctx.facts)
        except OSError:
            pass
    common.quiet(run_fn, ['sync'])


# --- stop / finish (never return) ---------------------------------------------

def stop(ctx, run_fn, reason, details=()):
    """backup.sh stop(): banner 41, reason on US9 and VLBOOT, save logs,
    sleep HOLD_SECONDS, reboot -f."""
    lines = ['VLANit STAGE 1 STOPPED: ' + reason]
    lines += [str(d) for d in details]
    lines += ['', 'Nothing was written to the internal disk.',
              'The box restarts in %d s into its normal boot (Windows).' % ctx.hold_seconds]
    common.banner(ctx.log, 41, *lines)
    if common.quiet(run_fn, ['mountpoint', '-q', US9_MNT]).ok:
        d = os.path.join(US9_MNT, 'VLANIT', 'machines', ctx.key or 'unknown')
        os.makedirs(d, exist_ok=True)
        _write(os.path.join(d, 'STAGE1_STOPPED_%s.txt' % ctx.ts),
               stopped_text(ctx.ts, reason, details))
    if ctx.key and common.quiet(run_fn, ['mount', '-o', 'remount,rw', VLBOOT_MNT]).ok:
        state = os.path.join(VLBOOT_MNT, 'vlanit', 'state')
        os.makedirs(state, exist_ok=True)
        _write(os.path.join(state, ctx.key + '.hold'), hold_text(ctx.ts, reason, details))
        common.quiet(run_fn, ['sync'])
        common.quiet(run_fn, ['mount', '-o', 'remount,ro', VLBOOT_MNT])
    _save_logs(ctx, run_fn)
    common.quiet(run_fn, ['umount', US9_MNT])
    time.sleep(ctx.hold_seconds)
    run_fn(['reboot', '-f'], check=False)
    while True:
        time.sleep(3600)


def finish(ctx, run_fn, name, done_line, finished):
    """backup.sh finish(): GRUB hint on VLBOOT, BootNext = this stick, logs,
    banner 42, reboot in 15 s."""
    if common.quiet(run_fn, ['mount', '-o', 'remount,rw', VLBOOT_MNT]).ok:
        state = os.path.join(VLBOOT_MNT, 'vlanit', 'state')
        os.makedirs(state, exist_ok=True)
        _write(os.path.join(state, ctx.key + '.backup-ok'), hint_text(name, ctx.dser, finished))
        for suffix in ('.hold', '.installed'):
            try:
                os.unlink(os.path.join(state, ctx.key + suffix))
            except OSError:
                pass
        common.quiet(run_fn, ['sync'])
        common.quiet(run_fn, ['mount', '-o', 'remount,ro', VLBOOT_MNT])
    else:
        common.say(ctx.log, 'warning: VLBOOT not writable, GRUB will default to stage 1 again')
    cur = parse_bootcurrent(run_fn(['efibootmgr'], check=False).out)
    if cur:
        r = run_fn(['efibootmgr', '-n', cur], check=False, merge_err=True)
        if ctx.facts:
            _write(os.path.join(ctx.facts, 'bootnext.txt'), r.out)
        if r.ok:
            common.say(ctx.log, 'BootNext set to %s (this stick)' % cur)
    _save_logs(ctx, run_fn)
    if ctx.mode == 'image':
        try:
            shutil.copy(ctx.log_path, os.path.join(ctx.root, name, 'vlanit-stage1.log'))
        except OSError:
            pass
    run_fn(['umount', US9_MNT], check=False)
    common.banner(ctx.log, 42, 'VLANit STAGE 1 DONE: ' + done_line,
                  'Restarting in 15 s. Next: stage 2 (install) starts from the stick menu.')
    time.sleep(15)
    run_fn(['reboot', '-f'], check=False)
    while True:
        time.sleep(3600)


# --- the backup itself --------------------------------------------------------

def _partitions_of(run_fn, dev):
    return parse_partitions(run_fn(['lsblk', '-lnpo', 'NAME,TYPE', dev], check=False).out)


def _disk_short(dev):
    return dev[len('/dev/'):] if dev.startswith('/dev/') else dev


def _nvme_controller(dev):
    return re.sub(r'n[0-9]+$', '', dev)


def _msdm_summary_line(ctx):
    try:
        with open(MSDM_TABLE, 'rb') as f:
            raw = f.read()
    except OSError:
        return 'msdm=absent'
    try:
        shutil.copyfile(MSDM_TABLE, os.path.join(ctx.facts, 'MSDM.bin'))
    except OSError:
        pass
    key = msdm_key(raw)
    _write(os.path.join(ctx.facts, 'MSDM_key.txt'), key + '\n')
    return 'msdm=' + msdm_status(key)


def _facts(ctx, run_fn, serial_raw):
    """Section 4 of backup.sh: firmware and hardware facts (read-only)."""
    lines = ['machine_key=' + ctx.key,
             'system_serial=' + serial_raw,
             'system_uuid=' + read_dmi('product_uuid'),
             'vendor=' + read_dmi('sys_vendor'),
             'product=' + read_dmi('product_name'),
             'board=' + read_dmi('board_name'),
             'bios=' + read_dmi('bios_version') + ' ' + read_dmi('bios_date'),
             'internal_disk=' + ctx.disk,
             'internal_disk_serial=' + ctx.dser,
             'internal_disk_model=' + ctx.dmodel,
             'internal_disk_bytes=' + ctx.dsize]
    if ctx.disk_b:
        lines += ['second_disk=' + ctx.disk_b,
                  'second_disk_serial=' + ctx.dser_b,
                  'second_disk_model=' + run_fn(['lsblk', '-dno', 'MODEL', ctx.disk_b],
                                                check=False).out.rstrip(),
                  'second_disk_bytes=' + run_fn(['lsblk', '-dbno', 'SIZE', ctx.disk_b],
                                                check=False).out.strip()]
    lines.append('secure_boot=' + secure_boot_state(run_fn))
    lines.append(_msdm_summary_line(ctx))
    _write(os.path.join(ctx.facts, 'summary.txt'), '\n'.join(lines) + '\n')
    _fact_cmd(run_fn, ['dmidecode'], os.path.join(ctx.facts, 'dmidecode.txt'))
    _fact_cmd(run_fn, ['lsblk', '-O'], os.path.join(ctx.facts, 'lsblk.txt'))
    _fact_cmd(run_fn, ['lsblk', '-O', '-J'], os.path.join(ctx.facts, 'lsblk.json'))
    _fact_cmd(run_fn, ['blkid'], os.path.join(ctx.facts, 'blkid.txt'))
    _fact_cmd(run_fn, ['sfdisk', '-d', ctx.disk], os.path.join(ctx.facts, 'partition-table.sfdisk'))
    if ctx.disk.startswith('/dev/nvme'):
        _fact_cmd(run_fn, ['nvme', 'id-ctrl', _nvme_controller(ctx.disk)],
                  os.path.join(ctx.facts, 'nvme-id-ctrl.txt'))
        _fact_cmd(run_fn, ['nvme', 'id-ns', ctx.disk], os.path.join(ctx.facts, 'nvme-id-ns.txt'))
        _fact_cmd(run_fn, ['nvme', 'list'], os.path.join(ctx.facts, 'nvme-list.txt'))
    _fact_cmd(run_fn, ['smartctl', '-a', ctx.disk], os.path.join(ctx.facts, 'smartctl.txt'))
    _write(os.path.join(ctx.facts, 'nic-macs.txt'), nic_macs())
    _fact_cmd(run_fn, ['ip', '-br', 'link'], os.path.join(ctx.facts, 'ip-link.txt'))
    _fact_cmd(run_fn, ['lspci', '-nnk'], os.path.join(ctx.facts, 'lspci.txt'))
    _fact_cmd(run_fn, ['efibootmgr', '-v'], os.path.join(ctx.facts, 'efibootmgr.txt'))
    try:
        shutil.copyfile('/proc/cmdline', os.path.join(ctx.facts, 'cmdline.txt'))
    except OSError:
        pass


def _partition_checks(ctx, run_fn):
    """Section 5: BitLocker signature, NTFS dirty flag, hibernation file."""
    stops = []
    parts = _partitions_of(run_fn, ctx.disk)
    with open(os.path.join(ctx.facts, 'partition-checks.txt'), 'w') as pcf:
        for p in parts:
            fs = run_fn(['blkid', '-o', 'value', '-s', 'TYPE', p], check=False).out.strip()
            bitlocked = is_bitlocker(read_bytes_at(p, 3, 8))
            flags_s, ro_ok, magic_s = '', True, None
            if fs == 'ntfs':
                flags_s = ntfs_flags(run_fn(['ntfsinfo', '-m', p], check=False).out)
                os.makedirs(NTFS_MNT, exist_ok=True)
                ro_ok = common.quiet(run_fn, ['ntfs-3g', '-o', 'ro,norecover', p, NTFS_MNT]).ok
                if ro_ok:
                    if os.path.isfile(os.path.join(NTFS_MNT, 'hiberfil.sys')):
                        magic_s = hiberfil_magic(read_bytes_at(os.path.join(NTFS_MNT, 'hiberfil.sys'), 0, 4))
                    run_fn(['umount', NTFS_MNT], check=False)
            line, st = check_partition(p, fs, bitlocked, flags_s, ro_ok, magic_s)
            stops += st
            pcf.write(line + '\n')
            ctx.log.info('%s', line)
    if stops:
        raise Stopped('Windows is not ready for imaging', stops)


def _space_check(ctx, run_fn):
    """Section 6: used blocks are the upper bound for partclone."""
    used = 0
    for p in _partitions_of(run_fn, ctx.disk):
        f = run_fn(['lsblk', '-bno', 'SIZE', p], check=False).out.split()
        if f:
            try:
                used += int(f[0])
            except ValueError:
                pass
    df = run_fn(['df', '-B1', '--output=avail', US9_MNT], check=False).out.splitlines()
    try:
        free = int(df[-1].split()[0]) if df and df[-1].split() else 0
    except ValueError:
        free = 0
    common.say(ctx.log, 'partitions total %d bytes, US9 free %d bytes' % (used, free))
    need = space_need(used)
    if not free > need:
        raise Stopped('not enough space on US9', ['free=%d need about %d' % (free, need)])


def _savedisk_and_check(ctx, run_fn, serial_raw):
    """Sections 7-9: savedisk, ocs-chkimg, SHA256SUMS, backup.ok."""
    name = image_name()
    os.makedirs(ctx.root, exist_ok=True)
    start = common.iso_utc()
    common.say(ctx.log, 'saving image %s from %s' % (os.path.join(ctx.root, name), ctx.disk))
    r = run_fn(['ocs-sr'] + OCS_SR_SAVE + [ctx.root, 'savedisk', name, _disk_short(ctx.disk)],
               check=False)
    if r.rc != 0:
        raise Stopped('Clonezilla savedisk failed (rc=%d)' % r.rc,
                      ['See %s/clonezilla.log' % ctx.facts])
    img_dir = os.path.join(ctx.root, name)
    if not os.path.isdir(img_dir):
        raise Stopped('image folder missing after savedisk')
    try:
        with open(os.path.join(img_dir, 'disk')) as f:
            disk_meta = f.read()
    except OSError:
        disk_meta = ''
    if _disk_short(ctx.disk) not in disk_meta:
        raise Stopped('image metadata does not name %s' % ctx.disk)

    common.say(ctx.log, 'checking image with ocs-chkimg')
    r = run_fn(['ocs-chkimg', '-b', '-or', ctx.root, name], check=False, merge_err=True)
    _write(os.path.join(ctx.facts, 'ocs-chkimg.txt'), r.out)
    if r.out:
        ctx.log.info('%s', r.out.rstrip())
    if r.rc != 0:
        raise Stopped('Clonezilla image check FAILED (rc=%d)' % r.rc,
                      ['See %s/ocs-chkimg.txt' % ctx.facts])
    if re.search(r'broken|fail', r.out, re.IGNORECASE):
        raise Stopped('image check reported a broken or failed image',
                      ['See %s/ocs-chkimg.txt' % ctx.facts])
    finished = common.iso_utc()

    sha_text = sha256sums_text(_image_sha256sums(img_dir))
    _write(os.path.join(img_dir, 'SHA256SUMS'), sha_text)
    img_bytes = _dir_bytes_except(img_dir, 'backup.ok')
    ok_text = image_ok_text(ctx.key, serial_raw, ctx.disk, ctx.dser, ctx.dmodel, ctx.dsize,
                            ctx.dser_b, name, img_bytes, start, finished,
                            _clonezilla_version(), sha_text)
    img_ok = os.path.join(img_dir, 'backup.ok')
    _write(img_ok, ok_text)
    try:
        shutil.copyfile(img_ok, os.path.join(ctx.root, 'backup.ok'))
    except OSError:
        pass
    common.quiet(run_fn, ['sync'])
    common.say(ctx.log, 'backup.ok written: %s' % os.path.join(ctx.root, 'backup.ok'))
    finish(ctx, run_fn, name, 'image %s checked and saved.' % name, finished)


def _backup(ctx, run_fn):
    common.banner(ctx.log, 44, 'VLANit STAGE 1: automatic Windows backup',
                  'Started %s (UTC). Do not switch off. Expected 10 to 30 minutes.' % ctx.ts)

    # 1. The stick: VLBOOT and US9 must sit on the same USB disk.
    try:
        stick = common.disk_of_label('VLBOOT', run_fn=run_fn)
    except (LookupError, common.CommandError):
        raise Stopped('VLBOOT partition not found')
    r = run_fn(['blkid', '-L', 'US9'], check=False)
    us9_dev = r.out.strip()
    if not r.ok or not us9_dev:
        raise Stopped('US9 data partition not found', ['Is the Netac stick plugged in?'])
    if '/dev/' + run_fn(['lsblk', '-dno', 'PKNAME', us9_dev], check=False).out.strip() != stick:
        raise Stopped('US9 is not on the boot stick', ['US9=%s stick=%s' % (us9_dev, stick)])
    if run_fn(['lsblk', '-dno', 'TRAN', stick], check=False).out.strip() != 'usb':
        common.say(ctx.log, 'warning: boot stick %s does not report USB transport' % stick)
    os.makedirs(US9_MNT, exist_ok=True)
    if not common.quiet(run_fn, ['mountpoint', '-q', US9_MNT]).ok:
        if not common.quiet(run_fn, ['mount', '-t', 'exfat', '-o', 'rw,noatime', us9_dev, US9_MNT]).ok:
            raise Stopped('cannot mount US9 (%s)' % us9_dev)

    # 2. Machine identity.
    ctx.key = common.machine_key()
    serial_raw = system_serial_raw()
    ctx.facts = os.path.join(US9_MNT, 'VLANIT', 'machines', ctx.key, 'facts-' + ctx.ts)
    try:
        os.makedirs(ctx.facts)
    except OSError:
        raise Stopped('cannot write to US9')
    common.say(ctx.log, "machine key: %s (system serial '%s')" % (ctx.key, serial_raw))

    # 3. What sits in the slots (issue 404): each internal disk is Windows, blank, or a stop.
    cands = common.internal_disks(stick, run_fn=run_fn)
    _write(os.path.join(ctx.facts, 'disk-candidates.txt'), '\n'.join(cands) + '\n')
    win, blank, other = [], [], []
    for d in cands:
        if common.disk_has_windows(d, run_fn=run_fn):
            win.append(d)
        elif common.disk_is_blank(d, run_fn=run_fn):
            blank.append(d)
        else:
            other.append(d)
    with open(os.path.join(ctx.facts, 'disk-candidates.txt'), 'a') as f:
        f.write('windows=%s\nblank=%s\nother=%s\n' % (' '.join(win), ' '.join(blank), ' '.join(other)))
    if other:
        raise Stopped('a disk holds data that is not Windows: ' + ' '.join(other),
                      ['Windows on: %s; blank: %s' % (' '.join(win) or 'none', ' '.join(blank) or 'none'),
                       'The stick never erases such a disk. Take it out, or clear it by hand, then start again.'])
    nc, nw, nb = len(cands), len(win), len(blank)
    ctx.mode = classify(nc, nw, nb, win, blank, cands)
    if ctx.mode == 'image':
        ctx.disk = win[0]
        ctx.disk_b = blank[0] if blank else ''
    else:
        ctx.disk = blank[0]
        ctx.disk_b = blank[1] if len(blank) > 1 else ''
    if ctx.disk_b:
        ctx.dser_b = common.disk_serial(ctx.disk_b, run_fn=run_fn)
    common.say(ctx.log, 'disks: mode %s, disk A %s%s' %
               (ctx.mode, ctx.disk,
                (', disk B %s (serial %s)' % (ctx.disk_b, ctx.dser_b)) if ctx.disk_b else ''))
    ctx.dser = common.disk_serial(ctx.disk, run_fn=run_fn)
    ctx.dsize = run_fn(['lsblk', '-dbno', 'SIZE', ctx.disk], check=False).out.strip()
    ctx.dmodel = run_fn(['lsblk', '-dno', 'MODEL', ctx.disk], check=False).out.rstrip()
    if not ctx.dser:
        raise Stopped('internal disk %s has no serial number' % ctx.disk)
    common.say(ctx.log, "internal disk: %s model '%s' serial '%s' size %s" %
               (ctx.disk, ctx.dmodel, ctx.dser, ctx.dsize))

    # 4. Firmware and hardware facts (read-only).
    _facts(ctx, run_fn, serial_raw)

    ctx.root = os.path.join(US9_MNT, 'VLANIT', 'images', ctx.key)
    if ctx.disk_b and not ctx.dser_b:
        raise Stopped('second disk %s has no serial number' % ctx.disk_b)

    # Blank disks: nothing to image; backup.ok records the mode and both serials.
    if ctx.mode != 'image':
        os.makedirs(ctx.root, exist_ok=True)
        finished = common.iso_utc()
        _write(os.path.join(ctx.root, 'backup.ok'),
               blank_ok_text(ctx.mode, ctx.key, serial_raw, ctx.disk, ctx.dser, ctx.dmodel,
                             ctx.dsize, ctx.dser_b, finished))
        common.quiet(run_fn, ['sync'])
        common.say(ctx.log, 'backup.ok written for %s (no Windows, nothing imaged): %s' %
                   (ctx.mode, os.path.join(ctx.root, 'backup.ok')))
        finish(ctx, run_fn, ctx.mode,
               'no Windows found, %s recorded (disk A %s%s).' %
               (ctx.mode, ctx.dser, (', disk B %s' % ctx.dser_b) if ctx.dser_b else ''),
               finished)
        return 0  # finish() never returns; defensive only

    _partition_checks(ctx, run_fn)
    _space_check(ctx, run_fn)
    _savedisk_and_check(ctx, run_fn, serial_raw)


def _hold_seconds():
    try:
        return int(os.environ.get('VL_HOLD_SECONDS', '180'))
    except ValueError:
        return 180


def main(argv=None, euid=None, run_fn=common.run):
    del argv  # the backup takes no arguments
    if (os.geteuid() if euid is None else euid) != 0:
        print('REFUSED: run as root', file=sys.stderr)
        return 1
    # One instance only (Clonezilla may start the run on more than one console).
    try:
        lock = open(LOCK_PATH, 'w')
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return 0
    ts = common.ts_utc()
    log = common.setup_logging('vlanit-stage1', ts, logdir='/tmp')
    ctx = Ctx(ts, _hold_seconds(), log, common.log_path('vlanit-stage1', ts, logdir='/tmp'))
    try:
        return _backup(ctx, run_fn)
    except Stopped as s:
        stop(ctx, run_fn, s.reason, s.details)
    return 1
