"""VLANit stage 2 gate — Python port of stage2/gate.sh.

Runs as the FIRST autoinstall early-command, before the installer probes disks.
1. Refuses to continue unless US9:/VLANIT/images/<machine key>/backup.ok exists
   for THIS machine and its disks (modes image/blank-pair/blank-single; a
   backup.ok without mode= is the pre-issue-404 legacy image format).
2. Only then prepares the internal NVMe disks: GPT with ESP + Linux RAID member
   on each, RAID1 /dev/md0 with an internal bitmap, and writes the exact sizes
   and disk serials into /autoinstall.yaml (lazy PyYAML, as in gate.sh).

On refusal: banner on every console, reason saved to US9 and VLBOOT, reboot
after HOLD_SECONDS. Refusal paths raise GateRefused; refuse() performs the
side effects (banner, files, sleep, reboot) through a thin layer.
"""

import glob
import os
import re
import shutil
import sys
import time

try:
    from . import common
except ImportError:  # zipapp: top-level modules
    import common

CDROM = '/cdrom'
US9_MNT = '/run/vlanit/us9'
AUTINSTALL = '/autoinstall.yaml'
CONSOLES = ('/dev/console', '/dev/tty1', '/dev/tty2', '/dev/ttyS0')

MiB = 1048576
ESP_MiB = 1024
RESERVE_MiB = 2048


class GateRefused(Exception):
    def __init__(self, reason, details=()):
        self.reason = reason
        self.details = list(details)
        super().__init__(reason)


# --- pure helpers (unit-tested without root/hardware) ------------------------

def parse_backup_ok(text):
    """backup.ok key=value lines; first occurrence wins (sed|head -1)."""
    d = {}
    for line in text.splitlines():
        if '=' not in line:
            continue
        k, _, v = line.partition('=')
        if k not in d:
            d[k] = v
    return d


def sha256_lines(text):
    """Checksum lines between the sha256_begin/sha256_end markers."""
    out, inside = [], False
    for line in text.splitlines():
        if line == 'sha256_begin':
            inside = True
            continue
        if line == 'sha256_end':
            break
        if inside:
            out.append(line)
    return out


def classify_disks(nvme_disks, serial_of, recorded_serial):
    """Disk A = the disk stage 1 recorded (disk_serial); disk B = the other one,
    if any. Returns (disk_a, disk_b_or_'', others_list)."""
    disk, others = '', []
    for d in nvme_disks:
        if serial_of(d) == recorded_serial:
            disk = d
        else:
            others.append(d)
    return disk, (others[0] if others else ''), others


def validate_record(mode, legacy, second_serial, disk_b, serial_of):
    """Cross-check the found disks against the backup.ok record (issue 404 rules)."""
    if legacy:
        if not disk_b:
            raise GateRefused('a backup.ok from before issue 404 needs the two-disk box it was made on (D70)',
                              ['Run entry 1 again.'])
    elif second_serial:
        if not (disk_b and serial_of(disk_b) == second_serial):
            raise GateRefused("stage 1 recorded second disk '%s', this box has '%s'"
                              % (second_serial, serial_of(disk_b) if disk_b else ''),
                              ['Run entry 1 again.'])
    else:
        if disk_b:
            raise GateRefused('stage 1 recorded one disk, this box now has two',
                              ['Run entry 1 again.'])
    if mode == 'blank-pair' and not disk_b:
        raise GateRefused('backup.ok says blank-pair, but only one disk is here')
    if mode == 'blank-single' and disk_b:
        raise GateRefused('backup.ok says blank-single, but two disks are here')


def erasable(is_blank, is_ours, installed):
    """gate.sh erasable(): blank, or this gate's own half-made layout before the
    first finished install (no <key>.installed marker)."""
    if is_blank:
        return True
    if not installed and is_ours:
        return True
    return False


def layout_math(bytes_a, bytes_b, sect):
    """ESP 1MiB..1GiB(+1MiB), md0 to (smallest_size - reserve) floored to MiB.
    Returns (esp_start, esp_end, md_start, md_end, md_bytes, esp_bytes)."""
    esp_start = 1 * MiB
    esp_end = esp_start + ESP_MiB * MiB
    md_start = esp_end
    nbytes = bytes_a
    if bytes_b and bytes_b < nbytes:
        nbytes = bytes_b
    md_end = (nbytes - RESERVE_MiB * MiB) // MiB * MiB
    md_bytes = md_end - md_start
    esp_bytes = ESP_MiB * MiB
    if md_bytes <= 8 * 1024 * MiB:
        raise GateRefused('internal disk too small (%d bytes)' % nbytes)
    return esp_start, esp_end, md_start, md_end, md_bytes, esp_bytes


def root_bytes(md_bytes):
    """Root LV: 64 GiB, or 80% of the VG floored to 4 MiB on small test disks."""
    vg = md_bytes - 16 * MiB
    root = 64 * 1024 * MiB
    if vg * 80 // 100 < root:
        root = vg * 80 // 100 // (4 * MiB) * (4 * MiB)
    return root


def storage_config(disk, ser, esp, md, root, p1, p2, o1, o2,
                   disk_b='', ser_b='', p1b='', p2b=''):
    """The exact storage config dict gate.sh writes into /autoinstall.yaml."""
    two = bool(disk_b)
    cfgl = [
        {'type': 'disk', 'id': 'disk-a', 'path': disk, 'serial': ser, 'ptable': 'gpt', 'preserve': True, 'name': 'disk-a'},
        {'type': 'partition', 'id': 'esp-a', 'device': 'disk-a', 'number': 1, 'path': p1, 'offset': o1, 'size': esp, 'flag': 'boot', 'preserve': True, 'grub_device': True},
        {'type': 'partition', 'id': 'md0-a', 'device': 'disk-a', 'number': 2, 'path': p2, 'offset': o2, 'size': md, 'flag': 'raid', 'preserve': True},
    ]
    if two:
        cfgl += [
            {'type': 'disk', 'id': 'disk-b', 'path': disk_b, 'serial': ser_b, 'ptable': 'gpt', 'preserve': True, 'name': 'disk-b'},
            {'type': 'partition', 'id': 'esp-b', 'device': 'disk-b', 'number': 1, 'path': p1b, 'offset': o1, 'size': esp, 'flag': 'boot', 'preserve': True},
            {'type': 'partition', 'id': 'md0-b', 'device': 'disk-b', 'number': 2, 'path': p2b, 'offset': o2, 'size': md, 'flag': 'raid', 'preserve': True},
        ]
    cfgl += [
        {'type': 'raid', 'id': 'md0', 'name': 'md0', 'path': '/dev/md0', 'raidlevel': 'raid1', 'devices': ['md0-a', 'md0-b'] if two else ['md0-a'], 'metadata': '1.2', 'preserve': True},
        {'type': 'lvm_volgroup', 'id': 'vg0', 'name': 'vg0', 'devices': ['md0'], 'preserve': False},
        {'type': 'lvm_partition', 'id': 'lv-root', 'volgroup': 'vg0', 'name': 'root', 'size': root, 'preserve': False},
        {'type': 'format', 'id': 'fs-esp-a', 'volume': 'esp-a', 'fstype': 'fat32', 'label': 'ESP-A', 'preserve': False},
    ]
    if two:
        cfgl.append({'type': 'format', 'id': 'fs-esp-b', 'volume': 'esp-b', 'fstype': 'fat32', 'label': 'ESP-B', 'preserve': False})
    cfgl += [
        {'type': 'format', 'id': 'fs-root', 'volume': 'lv-root', 'fstype': 'ext4', 'label': 'root', 'preserve': False},
        {'type': 'mount', 'id': 'mnt-root', 'device': 'fs-root', 'path': '/'},
        {'type': 'mount', 'id': 'mnt-esp', 'device': 'fs-esp-a', 'path': '/boot/efi', 'options': 'defaults,nofail,x-systemd.device-timeout=10s'},
    ]
    return {'swap': {'size': 0}, 'config': cfgl}


def write_autoinstall(path, storage):
    """Replace ai['storage'] in /autoinstall.yaml. PyYAML is imported lazily
    (present in the live installer's python3, as gate.sh assumes)."""
    try:
        import yaml
    except ImportError:
        raise GateRefused('could not write storage config: PyYAML is not available in this python3')
    try:
        with open(path) as f:
            cfg = yaml.safe_load(f)
        ai = cfg.get('autoinstall', cfg)
        ai['storage'] = storage
        with open(path, 'w') as f:
            yaml.safe_dump(cfg, f, default_flow_style=False, sort_keys=False)
    except GateRefused:
        raise
    except Exception as e:
        raise GateRefused('could not write storage config: %s' % e)


def gate_env_text(key, mode, disk, dser, disk_b, dser_b, p1, p1b, ts):
    lines = ['KEY=' + key, 'MODE=' + mode, 'DISK=' + disk, 'DSER=' + dser,
             'DISK_B=' + disk_b, 'DSER_B=' + dser_b, 'P1=' + p1, 'P1B=' + p1b, 'TS=' + ts]
    return '\n'.join(lines) + '\n'


# --- refusal plumbing --------------------------------------------------------

class Ctx(object):
    def __init__(self, ts, hold_seconds, log, log_path):
        self.ts = ts
        self.hold_seconds = hold_seconds
        self.log = log
        self.log_path = log_path
        self.key = ''


def _hold_seconds():
    try:
        return int(os.environ.get('VL_HOLD_SECONDS', '180'))
    except ValueError:
        return 180


def all_consoles(line):
    for t in CONSOLES:
        try:
            if os.access(t, os.W_OK):
                with open(t, 'w', errors='ignore') as f:
                    f.write(str(line) + '\n')
        except OSError:
            pass


def refuse(ctx, run_fn, reason, details):
    """gate.sh refuse(): banner on every console, reason to US9 and VLBOOT,
    sleep, clear BootNext, reboot. Never returns."""
    lines = ['VLANit STAGE 2 REFUSED: ' + reason]
    lines += [str(d) for d in details]
    lines += ['', 'The internal disk was NOT touched.',
              'Restarting in %s s into the normal boot.' % ctx.hold_seconds]
    common.banner(ctx.log, 41, *lines)
    common.quiet(run_fn, ['chvt', '2'])
    for l in lines:
        all_consoles(l)
    if common.quiet(run_fn, ['mountpoint', '-q', US9_MNT]).ok:
        common.quiet(run_fn, ['mount', '-o', 'remount,rw', US9_MNT])
        d = os.path.join(US9_MNT, 'VLANIT', 'install-logs', ctx.key or 'unknown')
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, 'GATE_REFUSED_%s.txt' % ctx.ts), 'w') as f:
            f.write('stage=2-gate\ntime=%s\nreason=%s\n' % (ctx.ts, reason))
            for l in details:
                f.write(str(l) + '\n')
        try:
            shutil.copy(ctx.log_path, d)
        except OSError:
            pass
        common.quiet(run_fn, ['sync'])
        common.quiet(run_fn, ['umount', US9_MNT])
    if ctx.key and common.quiet(run_fn, ['mount', '-o', 'remount,rw', CDROM]).ok:
        os.makedirs(os.path.join(CDROM, 'vlanit', 'state'), exist_ok=True)
        with open(os.path.join(CDROM, 'vlanit', 'state', ctx.key + '.hold'), 'w') as f:
            f.write('stage 2 gate refused %s: %s\n' % (ctx.ts, reason))
            for l in details:
                f.write(str(l) + '\n')
        common.quiet(run_fn, ['sync'])
        common.quiet(run_fn, ['mount', '-o', 'remount,ro', CDROM])
    time.sleep(ctx.hold_seconds)
    common.quiet(run_fn, ['efibootmgr', '-N'])
    common.quiet(run_fn, ['reboot', '-f'])
    while True:
        time.sleep(3600)


# --- the gate itself ---------------------------------------------------------

def _partitions_of(run_fn, dev):
    r = run_fn(['lsblk', '-lnpo', 'NAME,TYPE', dev], check=False)
    return [f[0] for f in (line.split() for line in r.out.splitlines()) if len(f) >= 2 and f[1] == 'part']


def _gate(ctx, run_fn):
    common.banner(ctx.log, 44, 'VLANit STAGE 2 gate: checking the disks and the stage 1 record before touching any disk')

    ak = os.path.join(CDROM, 'vlanit', 'stage2', 'authorized_keys')
    if os.path.isfile(ak) and os.path.getsize(ak) > 0:
        common.quiet(run_fn, ['install', '-d', '-m', '700', '/root/.ssh'])
        common.quiet(run_fn, ['install', '-m', '600', ak, '/root/.ssh/authorized_keys'])

    # 1. Stick and data partition.
    try:
        stick = common.disk_of_label('VLBOOT', run_fn=run_fn)
    except (LookupError, common.CommandError):
        raise GateRefused('VLBOOT partition not found')
    r = run_fn(['blkid', '-L', 'US9'], check=False)
    us9_dev = r.out.strip()
    if not r.ok or not us9_dev:
        raise GateRefused('US9 data partition not found')
    if '/dev/' + run_fn(['lsblk', '-dno', 'PKNAME', us9_dev], check=False).out.strip() != stick:
        raise GateRefused('US9 is not on the boot stick')
    os.makedirs(US9_MNT, exist_ok=True)
    if not common.quiet(run_fn, ['mount', '-t', 'exfat', '-o', 'ro', us9_dev, US9_MNT]).ok:
        raise GateRefused('cannot mount US9')

    # 2. This machine and its internal NVMe disks.
    ctx.key = common.machine_key()
    all_disks = common.internal_disks(stick, run_fn=run_fn)
    nvme = common.internal_disks(stick, 'nvme', run_fn=run_fn)
    nall, nnv = len(all_disks), len(nvme)
    if not (1 <= nall <= 2 and nnv == nall):
        det = ''.join('%s[%s %s] ' % (d, run_fn(['lsblk', '-dno', 'TRAN', d], check=False).out.strip(),
                                      common.disk_serial(d, run_fn=run_fn)) for d in all_disks)
        raise GateRefused('this box needs one or two internal NVMe disks and no other internal disk '
                          '(found %d internal, %d NVMe)' % (nall, nnv),
                          ['internal disks: ' + det])
    ok_path = os.path.join(US9_MNT, 'VLANIT', 'images', ctx.key, 'backup.ok')
    if not os.path.isfile(ok_path):
        raise GateRefused("no backup.ok for machine '%s'" % ctx.key,
                          ['Run entry 1 first (it backs up Windows or records blank disks).'])
    with open(ok_path) as f:
        rec_text = f.read()
    rec = parse_backup_ok(rec_text)
    mode = rec.get('mode', '')
    legacy = False
    if not mode:
        mode, legacy = 'image', True
    if mode not in ('image', 'blank-pair', 'blank-single'):
        raise GateRefused("backup.ok has an unknown mode '%s'" % mode)
    if rec.get('status') != 'ok':
        raise GateRefused('backup.ok status is not ok')
    if rec.get('machine_key') != ctx.key:
        raise GateRefused("backup.ok belongs to machine '%s', this is '%s'" % (rec.get('machine_key'), ctx.key))

    serial_of = lambda d: common.disk_serial(d, run_fn=run_fn)  # noqa: E731
    disk, disk_b, others = classify_disks(nvme, serial_of, rec.get('disk_serial', ''))
    if not disk or len(others) > 1:
        det = ''.join('%s %s; ' % (d, serial_of(d)) for d in nvme)
        raise GateRefused("backup.ok is for disk serial '%s', which is not in this box" % rec.get('disk_serial', ''),
                          ['NVMe disks: ' + det])
    validate_record(mode, legacy, rec.get('second_disk_serial', ''), disk_b, serial_of)

    dser = serial_of(disk)
    dser_long = common.disk_wwid_serial(disk, run_fn=run_fn)
    if not dser or not dser_long:
        raise GateRefused('internal disk %s has no serial' % disk)
    dser_b = dser_b_long = ''
    if disk_b:
        dser_b = serial_of(disk_b)
        dser_b_long = common.disk_wwid_serial(disk_b, run_fn=run_fn)
        if not dser_b or not dser_b_long:
            raise GateRefused('second disk %s has no serial' % disk_b)
    common.say(ctx.log, 'machine key %s, mode %s, disk A %s serial %s%s' %
               (ctx.key, mode, disk, dser, (', disk B %s serial %s' % (disk_b, dser_b)) if disk_b else ''))

    # 3. What may be erased.
    installed = os.path.isfile(os.path.join(CDROM, 'vlanit', 'state', ctx.key + '.installed'))

    def _erasable(dev):
        return erasable(common.disk_is_blank(dev, run_fn=run_fn), common.disk_is_ours(dev, run_fn=run_fn), installed)

    def _not_erasable(which, dev):
        parts = run_fn(['lsblk', '-lnpo', 'NAME,FSTYPE,PARTLABEL', dev], check=False).out.splitlines()[1:]
        listing = ' '.join(parts) + (' ' if parts else '')
        raise GateRefused('%s (%s) is not blank' % (which, dev),
                          ['partitions: ' + listing],
                          ['The gate erases only an imaged Windows disk, a blank disk, or its own half-made layout before the first finished install.'])

    if mode == 'image':
        if rec.get('check') != 'passed':
            raise GateRefused('backup.ok: image check did not pass')
        img = os.path.join(US9_MNT, rec.get('image_dir', ''))
        if not os.path.isdir(img):
            raise GateRefused('image folder %s missing' % rec.get('image_dir', ''))
        common.say(ctx.log, 're-hashing image files in %s' % rec.get('image_dir', ''))
        exp = sha256_lines(rec_text)
        if not exp:
            raise GateRefused('backup.ok has no checksums')
        exp_path = os.path.join(common.RUN, 'expected.sha256')
        with open(exp_path, 'w') as f:
            f.write('\n'.join(exp) + '\n')
        r = run_fn(['sha256sum', '-c', '--quiet', exp_path], check=False, merge_err=True, cwd=img)
        if not r.ok:
            raise GateRefused('image checksum mismatch', ['\n'.join(r.out.splitlines()[:5])])
        if disk_b and not legacy and not _erasable(disk_b):
            _not_erasable('second disk', disk_b)
        common.say(ctx.log, 'gate PASSED: backup %s verified for %s / %s' % (rec.get('image_name', ''), ctx.key, dser))
    else:
        if rec.get('check') != 'blank':
            raise GateRefused('backup.ok: mode %s without check=blank' % mode)
        if not _erasable(disk):
            _not_erasable('disk A', disk)
        if disk_b and not _erasable(disk_b):
            _not_erasable('disk B', disk_b)
        common.say(ctx.log, 'gate PASSED: %s, no Windows on this box, disks still blank, for %s / %s%s' %
                   (mode, ctx.key, dser, (' / %s' % dser_b) if disk_b else ''))
    common.quiet(run_fn, ['umount', US9_MNT])

    # 4. Prepare the internal disks (destructive from here on).
    ndisk = 2 if disk_b else 1
    disks = [disk] + ([disk_b] if disk_b else [])
    if disk_b:
        common.banner(ctx.log, 43, 'Gate passed. Erasing %s (%s) and %s (%s) and installing a two-disk mirror.' % (disk, dser, disk_b, dser_b))
    else:
        common.banner(ctx.log, 43, 'Gate passed. Erasing %s (%s) and installing a one-disk md0 (mirror disk added later).' % (disk, dser))
    common.quiet(run_fn, ['swapoff', '-a'])
    for vg in sorted(set(run_fn(['pvs', '--noheadings', '-o', 'vg_name'], check=False).out.split())):
        for line in run_fn(['pvs', '--noheadings', '-o', 'pv_name,vg_name'], check=False).out.splitlines():
            f = line.split()
            if len(f) >= 2 and f[1] == vg:
                pvreal = os.path.realpath(f[0])
                hit = pvreal.startswith(tuple(disks)) or pvreal.startswith('/dev/md')
                if hit:
                    common.quiet(run_fn, ['vgchange', '-an', vg])
    pat = re.compile(re.escape(disk) + (('|' + re.escape(disk_b)) if disk_b else ''))
    for md in sorted(glob.glob('/dev/md[0-9]*') + glob.glob('/dev/md/*')):
        if not common.is_block(md):
            continue
        if pat.search(run_fn(['mdadm', '--detail', md], check=False).out):
            common.quiet(run_fn, ['mdadm', '--stop', md])
    for d in disks:
        for p in _partitions_of(run_fn, d):
            common.quiet(run_fn, ['mdadm', '--zero-superblock', p])
            common.quiet(run_fn, ['wipefs', '-a', p])
        common.quiet(run_fn, ['sgdisk', '--zap-all', d])
        common.quiet(run_fn, ['wipefs', '-a', d])
        common.quiet(run_fn, ['partprobe', d])
    common.quiet(run_fn, ['udevadm', 'settle'])

    bytes_a = int(run_fn(['blockdev', '--getsize64', disk]).out.strip())
    sect = int(run_fn(['blockdev', '--getss', disk]).out.strip())
    bytes_b = 0
    if disk_b:
        bytes_b = int(run_fn(['blockdev', '--getsize64', disk_b]).out.strip())
        sect_b = int(run_fn(['blockdev', '--getss', disk_b]).out.strip())
        if sect_b != sect:
            raise GateRefused('the two disks have different sector sizes (%d and %d)' % (sect, sect_b))
    esp_start, esp_end, md_start, md_end, md_bytes, esp_bytes = layout_math(bytes_a, bytes_b, sect)

    for label, d in [('a', disk)] + ([('b', disk_b)] if disk_b else []):
        r = run_fn(['sgdisk',
                    '-n', '1:%d:%d' % (esp_start // sect, esp_end // sect - 1), '-t', '1:EF00', '-c', '1:esp-' + label,
                    '-n', '2:%d:%d' % (md_start // sect, md_end // sect - 1), '-t', '2:FD00', '-c', '2:md0-' + label,
                    d], check=False)
        if not r.ok:
            raise GateRefused('sgdisk failed on %s' % d)
        common.quiet(run_fn, ['partprobe', d])
    common.quiet(run_fn, ['udevadm', 'settle'])

    pa = _partitions_of(run_fn, disk)
    p1 = pa[0] if len(pa) > 0 else ''
    p2 = pa[1] if len(pa) > 1 else ''
    p1b = p2b = ''
    if disk_b:
        pb = _partitions_of(run_fn, disk_b)
        p1b = pb[0] if len(pb) > 0 else ''
        p2b = pb[1] if len(pb) > 1 else ''
        if not common.is_block(p2b):
            raise GateRefused('partition 2 not visible on disk B')
    if not common.is_block(p2):
        raise GateRefused('partition 2 not visible on disk A')
    cmd = ['mdadm', '--create', '/dev/md0', '--run', '--force', '--level=1',
           '--raid-devices=%d' % ndisk, '--metadata=1.2', '--bitmap=internal',
           '--name=vlanit-box:0', '--homehost=any', p2] + ([p2b] if disk_b else [])
    if not common.quiet(run_fn, cmd).ok:
        raise GateRefused('mdadm create failed')
    common.quiet(run_fn, ['udevadm', 'settle'])

    root = root_bytes(md_bytes)
    storage = storage_config(disk, dser_long, esp_bytes, md_bytes, root, p1, p2, esp_start, md_start,
                             disk_b, dser_b_long, p1b, p2b)
    write_autoinstall(AUTINSTALL, storage)
    common.say(ctx.log, 'storage config written for %s %s %s esp %d md %d root %d' %
               (disk, dser, ('and %s %s' % (disk_b, dser_b)) if disk_b else '(one disk)', esp_bytes, md_bytes, root))

    with open(os.path.join(common.RUN, 'gate.env'), 'w') as f:
        f.write(gate_env_text(ctx.key, mode, disk, dser, disk_b or '', dser_b, p1, p1b, ctx.ts))
    mdstat = run_fn(['cat', '/proc/mdstat'], check=False).out
    if mdstat:
        ctx.log.info('%s', mdstat.rstrip())
    esps = ' '.join([p1] + ([p1b] if p1b else [])) + ' '
    mds = ' '.join([p2] + ([p2b] if p2b else [])) + ' '
    common.say(ctx.log, 'disks prepared: %s(ESPs) %s(md0 members); handing over to the installer' % (esps, mds))
    return 0


def main(argv=None, run_fn=common.run):
    del argv  # the gate takes no arguments
    ts = common.ts_utc()
    os.makedirs(common.RUN, exist_ok=True)
    log = common.setup_logging('gate', ts)
    ctx = Ctx(ts, _hold_seconds(), log, common.log_path('gate', ts))
    try:
        return _gate(ctx, run_fn)
    except GateRefused as r:
        refuse(ctx, run_fn, r.reason, r.details)
    return 0
