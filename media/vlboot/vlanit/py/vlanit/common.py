"""VLANit stage 2 (Python port) — shared helpers.

Port of vlanit/lib/common.sh. Pure parsing/validation helpers are kept separate
from the thin subprocess wrappers so unit tests need no root or hardware.
"""

import datetime
import logging
import os
import re
import shlex
import subprocess
import sys
from dataclasses import dataclass

RUN = '/run/vlanit'

SERIAL_RE = re.compile(r'^[A-Za-z0-9._-]{4,64}$')
FORBIDDEN_SERIALS = frozenset((
    '0123456789', '123456789', '1234567890', 'None', 'NONE', 'Default',
    'DEFAULT', 'OEM', 'Unknown', 'UNKNOWN', '00000000', '000000000',
    '0000000000', 'XXXXXXXX', 'xxxxxxxx',
))

UUID_RE = re.compile(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$')
FORBIDDEN_UUIDS = frozenset((
    '00000000-0000-0000-0000-000000000000',
    'ffffffff-ffff-ffff-ffff-ffffffffffff',
    '03000200-0400-0500-0006-000700080009',
))

# partition names this stick's gate writes (vl_disk_is_ours)
OUR_PARTS = frozenset(('esp-a', 'esp-b', 'md0-a', 'md0-b'))

_SKIP_DEV = ('/dev/loop', '/dev/sr', '/dev/zram', '/dev/ram', '/dev/fd', '/dev/md', '/dev/dm-')


def valid_serial(s):
    """vl_valid_serial: ^[A-Za-z0-9._-]{4,64}$ and not a placeholder serial."""
    return bool(s) and SERIAL_RE.match(s) is not None and s not in FORBIDDEN_SERIALS


def valid_uuid(u):
    """vl_valid_uuid: lowercase-hex UUID regex (as the bash grep -Eq) minus placeholders."""
    return bool(u) and UUID_RE.match(u) is not None and u not in FORBIDDEN_UUIDS


def machine_key_from(serial_raw, uuid_raw):
    """vl_machine_key from raw file contents: serial, else uuid-<uuid>, else nokey."""
    s = (serial_raw or '').replace('\x00', '').strip()
    if valid_serial(s):
        return s
    u = (uuid_raw or '').replace('\x00', '').lower()
    if valid_uuid(u):
        return 'uuid-' + u
    return 'nokey'


def machine_key(dmi_dir='/sys/class/dmi/id'):
    def _read(name):
        try:
            with open(os.path.join(dmi_dir, name), 'rb') as f:
                return f.read().decode('utf-8', 'replace')
        except OSError:
            return ''
    return machine_key_from(_read('product_serial'), _read('product_uuid'))


# --- subprocess plumbing ---------------------------------------------------

@dataclass
class Result:
    rc: int
    out: str
    err: str = ''

    @property
    def ok(self):
        return self.rc == 0


class CommandError(Exception):
    def __init__(self, cmd, rc, out='', err=''):
        self.cmd = [str(c) for c in cmd]
        self.rc = rc
        self.out = out
        self.err = err
        msg = 'command failed (rc=%d): %s' % (rc, shlex.join(self.cmd))
        if err:
            msg += '\n' + err.rstrip()
        super().__init__(msg)


def run(cmd, check=True, merge_err=False, cwd=None, input_text=None, env=None):
    """Run cmd (list of args), return Result with captured stdout/stderr text.

    check=True raises CommandError on rc != 0 (the default mirrors `set -e`
    usage sites); merge_err folds stderr into out (for `> file 2>&1` sites).
    """
    argv = [str(c) for c in cmd]
    stderr = subprocess.STDOUT if merge_err else subprocess.PIPE
    full_env = None
    if env:
        full_env = dict(os.environ)
        full_env.update(env)
    try:
        p = subprocess.run(argv, stdout=subprocess.PIPE, stderr=stderr, text=True,
                           cwd=cwd, input=input_text, env=full_env)
    except OSError as e:
        if check:
            raise CommandError(argv, 127, '', str(e))
        return Result(127, '', str(e))
    out = p.stdout or ''
    err = '' if merge_err else (p.stderr or '')
    r = Result(p.returncode, out, err)
    if check and not r.ok:
        raise CommandError(argv, r.rc, r.out, r.err)
    return r


def quiet(run_fn, cmd):
    """Run and never raise: mirrors `cmd 2>/dev/null || true`."""
    try:
        return run_fn(cmd, check=False)
    except Exception:
        return Result(1, '', '')


def is_block(path):
    import stat
    try:
        return stat.S_ISBLK(os.stat(path).st_mode)
    except OSError:
        return False


# --- disk queries (pure parsers + thin wrappers) ----------------------------

def parse_lsblk_rows(text):
    """Rows of `lsblk -o NAME,TYPE,TRAN,RM,SIZE,RO`; a 5-field row (empty TRAN)
    gets '-' inserted at TRAN, mirroring the awk guard in vl_internal_disks."""
    rows = []
    for line in text.splitlines():
        f = line.split()
        if not f:
            continue
        if len(f) == 5:
            f.insert(2, '-')
        if len(f) >= 6:
            rows.append(f[:6])
    return rows


def parse_internal_disks(text, stick, only=''):
    """vl_internal_disks on lsblk output: whole disks only, not the stick, not
    usb, not ro, not loop/sr/zram/ram/fd/md/dm, size > 0; only='nvme' restricts
    the transport."""
    out = []
    for name, typ, tran, _rm, size, ro in parse_lsblk_rows(text):
        if typ != 'disk':
            continue
        if name.startswith(_SKIP_DEV):
            continue
        if name == stick:
            continue
        if tran == 'usb':
            continue
        if ro == '1':
            continue
        try:
            if int(size) <= 0:
                continue
        except ValueError:
            continue
        if only and tran != only:
            continue
        out.append(name)
    return out


def internal_disks(stick, only='', run_fn=run):
    return parse_internal_disks(run_fn(['lsblk', '-dbnpo', 'NAME,TYPE,TRAN,RM,SIZE,RO']).out, stick, only)


def internal_disk(stick, run_fn=run):
    """vl_internal_disk: exactly one internal disk, else LookupError."""
    cands = internal_disks(stick, run_fn=run_fn)
    if len(cands) != 1:
        raise LookupError('internal disk candidates (%d): %s' % (len(cands), ' '.join(cands)))
    return cands[0]


def disk_of_label(label, run_fn=run):
    """vl_disk_of_label: parent disk of the partition carrying a fs label."""
    r = run_fn(['blkid', '-L', label], check=False)
    p = r.out.strip()
    if not r.ok or not p:
        raise LookupError('partition with label %r not found' % label)
    pk = run_fn(['lsblk', '-dno', 'PKNAME', p], check=False).out.strip()
    return '/dev/' + pk


def parse_disk_has_windows(text):
    """vl_disk_has_windows on `lsblk -lnpo FSTYPE,PARTTYPE`: an ntfs line start
    or the Microsoft reserved partition GUID anywhere."""
    msr = 'e3c9e316-0b5c-4db8-817d-f92df00215ae'
    for line in text.splitlines():
        low = line.lower()
        if low.startswith('ntfs') or msr in low:
            return True
    return False


def disk_has_windows(dev, run_fn=run):
    return parse_disk_has_windows(run_fn(['lsblk', '-lnpo', 'FSTYPE,PARTTYPE', dev], check=False).out)


def parse_disk_is_blank(types_text, wipefs_text):
    """vl_disk_is_blank: no 'part' lines in lsblk TYPE output and nothing left
    after dropping the first wipefs -n line (sed 1d)."""
    if any('part' in line for line in types_text.splitlines()):
        return False
    return len(wipefs_text.splitlines()) <= 1


def disk_is_blank(dev, run_fn=run):
    types = run_fn(['lsblk', '-lnpo', 'TYPE', dev], check=False).out
    wip = run_fn(['wipefs', '-n', dev], check=False).out
    return parse_disk_is_blank(types, wip)


def parse_disk_is_ours(text):
    """vl_disk_is_ours on `lsblk -lnpo TYPE,PARTLABEL`: at least one partition
    and every partition name is one this gate writes. Empty labels are dropped
    by bash word-splitting and are ignored here too."""
    matched = []
    for line in text.splitlines():
        f = line.split()
        if f and f[0] == 'part':
            matched.append(f[1] if len(f) > 1 else '')
    if not matched:
        return False
    return all(n in OUR_PARTS for n in matched if n)


def disk_is_ours(dev, run_fn=run):
    return parse_disk_is_ours(run_fn(['lsblk', '-lnpo', 'TYPE,PARTLABEL', dev], check=False).out)


def parse_byid(symlink_text, dev):
    """vl_byid_part: first disk/by-id symlink that is not nvme-eui/nvme-nvme/wwn
    and not *_1-part*; dev itself when none fits."""
    best = ''
    for l in symlink_text.split():
        if not l.startswith('disk/by-id/'):
            continue
        if l.startswith('disk/by-id/nvme-eui.'):
            continue
        if l.startswith('disk/by-id/nvme-nvme.'):
            continue
        if l.startswith('disk/by-id/wwn-'):
            continue
        if '_1-part' in l:
            continue
        best = '/dev/' + l
        break
    return best or dev


def byid_part(dev, run_fn=run):
    r = run_fn(['udevadm', 'info', '--query=symlink', '--name=' + dev], check=False)
    return parse_byid(r.out, dev)


def parse_udev_property(text, key):
    """First value of a KEY= line in udevadm property output."""
    prefix = key + '='
    for line in text.splitlines():
        if line.startswith(prefix):
            return line[len(prefix):]
    return ''


def disk_serial(dev, run_fn=run, sysdir='/sys/block'):
    """vl_disk_serial: udev ID_SERIAL_SHORT, else /sys/block/<d>/device/serial."""
    d = dev[len('/dev/'):] if dev.startswith('/dev/') else dev
    s = parse_udev_property(run_fn(['udevadm', 'info', '--query=property', '--name=/dev/' + d], check=False).out, 'ID_SERIAL_SHORT')
    if not s:
        try:
            with open(os.path.join(sysdir, d, 'device', 'serial'), 'r', errors='replace') as f:
                s = f.read().strip()
        except OSError:
            s = ''
    return s


def disk_wwid_serial(dev, run_fn=run):
    """vl_disk_wwid_serial: udev ID_SERIAL (what curtin matches on)."""
    d = dev[len('/dev/'):] if dev.startswith('/dev/') else dev
    return parse_udev_property(run_fn(['udevadm', 'info', '--query=property', '--name=/dev/' + d], check=False).out, 'ID_SERIAL')


def parse_env_file(path):
    """Simple KEY=value file like /run/vlanit/gate.env."""
    d = {}
    try:
        with open(path) as f:
            for line in f:
                line = line.rstrip('\n')
                if '=' in line:
                    k, _, v = line.partition('=')
                    d[k] = v
    except OSError:
        pass
    return d


# --- logging and console output ---------------------------------------------

def ts_utc():
    return datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ')


def iso_utc():
    return datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def setup_logging(name, ts=None, logdir=RUN, to_file=True):
    """stdout + file logging, mirroring `exec > >(tee -a $LOG) 2>&1`."""
    ts = ts or ts_utc()
    logger = logging.getLogger('vlanit.' + name)
    if logger.handlers:
        return logger
    logger.setLevel(logging.INFO)
    logger.propagate = False
    fmt = logging.Formatter('%(message)s')
    sh = logging.StreamHandler(sys.stdout)
    sh.setFormatter(fmt)
    logger.addHandler(sh)
    if to_file:
        try:
            os.makedirs(logdir, exist_ok=True)
            fh = logging.FileHandler(os.path.join(logdir, '%s-%s.log' % (name, ts)))
            fh.setFormatter(fmt)
            logger.addHandler(fh)
        except OSError:
            pass
    return logger


def log_path(name, ts, logdir=RUN):
    return os.path.join(logdir, '%s-%s.log' % (name, ts))


def say(logger, *args):
    """vl_say: stdout (teed to the log) and the first serial port."""
    msg = ' '.join(str(a) for a in args)
    logger.info('%s', msg)
    _serial(msg)


def _serial(msg):
    try:
        if os.access('/dev/ttyS0', os.W_OK):
            with open('/dev/ttyS0', 'w', errors='ignore') as t:
                t.write('[vlanit] %s\n' % msg)
    except OSError:
        pass


def banner(logger, color, *lines):
    """vl_banner: colored block to stdout/log, plain lines to the serial port."""
    bar = '=' * 67
    block = ['\033[1;%sm' % color, bar]
    block += ['  ' + str(l) for l in lines]
    block += [bar, '\033[0m']
    logger.info('%s', '\n'.join(block))
    for l in lines:
        _serial(str(l))
