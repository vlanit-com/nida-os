"""VLANit manual restore — Python port of stage1/restore.sh (stick menu entry 5).

Never automatic: asks to type the image name and RESTORE. ERASES the internal
disk. The disk is matched by serial from backup.ok (so this also works on a
box with two internal disks), otherwise exactly one internal disk must be
present. Cancellation at any prompt: 'cancelled', sleep 5, reboot -f.

Behavioural addition vs restore.sh: a root check before anything else (the
bash script relied on GRUB/menu context; the zipapp subcommand can be typed by
hand, and the port refuses early without touching disks, like add-mirror-disk).

_restore() raises _Bail(rc) at every exit point; main() catches it and returns
the rc. reboot goes through run_fn(..., check=False) and never returns on real
hardware.
"""

import os
import sys
import time

try:
    from . import common
    from . import gate
except ImportError:  # zipapp: top-level modules
    import common
    import gate

US9_MNT = '/mnt/us9'

# ocs-sr -b -nogui -g auto -e1 auto -e2 -r -j2 -k0 -p true -or <root> restoredisk <name> <disk>
OCS_SR_RESTORE = ['-b', '-nogui', '-g', 'auto', '-e1', 'auto', '-e2', '-r', '-j2',
                  '-k0', '-p', 'true', '-or']


class _Bail(Exception):
    def __init__(self, rc=1):
        self.rc = rc
        super().__init__(rc)


# --- pure helpers (unit-tested without root/hardware) ------------------------

def pick_disk(cands, serial_of, want):
    """restore.sh: the internal disk whose serial matches backup.ok's
    disk_serial; '' when no candidate matches (the caller then requires exactly
    one internal disk). Like the bash loop, the last match wins."""
    disk = ''
    for d in cands:
        if want and serial_of(d) == want:
            disk = d
    return disk


def list_images(names):
    r"""ls -1 <root> | grep -v '\.ok$': the image folders, without marker files."""
    return sorted(n for n in names if not n.endswith('.ok'))


# --- thin side-effect helpers -------------------------------------------------

def _reboot(run_fn):
    run_fn(['reboot', '-f'], check=False)
    while True:
        time.sleep(3600)


def _die(msg, sleep_s):
    print(msg)
    time.sleep(sleep_s)
    raise _Bail(1)


def _cancel(run_fn):
    print('cancelled')
    time.sleep(5)
    _reboot(run_fn)


def _read_field(path, key):
    try:
        with open(path) as f:
            return gate.parse_backup_ok(f.read()).get(key, '')
    except OSError:
        return ''


def _restore(run_fn, input_fn, log):
    try:
        stick = common.disk_of_label('VLBOOT', run_fn=run_fn)
    except (LookupError, common.CommandError):
        _die('VLBOOT not found', 60)
    r = run_fn(['blkid', '-L', 'US9'], check=False)
    us9_dev = r.out.strip()
    if not r.ok or not us9_dev:
        _die('US9 not found', 60)
    os.makedirs(US9_MNT, exist_ok=True)
    if not common.quiet(run_fn, ['mountpoint', '-q', US9_MNT]).ok:
        if not common.quiet(run_fn, ['mount', '-t', 'exfat', '-o', 'ro', us9_dev, US9_MNT]).ok:
            raise _Bail(1)
    key = common.machine_key()
    root = os.path.join(US9_MNT, 'VLANIT', 'images', key)
    # The disk the backup was taken from (matched by serial in backup.ok).
    want = _read_field(os.path.join(root, 'backup.ok'), 'disk_serial')
    cands = common.internal_disks(stick, run_fn=run_fn)
    serial_of = lambda d: common.disk_serial(d, run_fn=run_fn)  # noqa: E731
    disk = pick_disk(cands, serial_of, want)
    if not disk:
        try:
            disk = common.internal_disk(stick, run_fn=run_fn)
        except LookupError:
            _die("internal disk not identified (backup.ok serial '%s')" % (want or 'none'), 60)
    common.banner(log, 41,
                  'VLANit RESTORE: this ERASES %s (%s) and writes a saved image.' % (disk, serial_of(disk)),
                  'Machine key: %s' % key)
    print('Images for this machine:')
    try:
        names = os.listdir(root)
    except OSError:
        names = []
    imgs = list_images(names)
    if not imgs:
        print('none')
        time.sleep(60)
        raise _Bail(1)
    for n in imgs:
        print(n)
    if os.path.isfile(os.path.join(root, 'backup.ok')):
        print('Latest checked backup: %s' % _read_field(os.path.join(root, 'backup.ok'), 'image_name'))
    name = input_fn('Type the image name to restore (empty = cancel): ')
    if not name or not os.path.isdir(os.path.join(root, name)):
        _cancel(run_fn)
    ans = input_fn('Type RESTORE to erase %s and restore %s: ' % (disk, name))
    if ans != 'RESTORE':
        _cancel(run_fn)
    run_fn(['umount', US9_MNT], check=False)
    run_fn(['mount', '-t', 'exfat', '-o', 'rw', us9_dev, US9_MNT], check=False)
    rc = run_fn(['ocs-sr'] + OCS_SR_RESTORE + [root, 'restoredisk', name, disk[len('/dev/'):]],
                check=False).rc
    run_fn(['umount', US9_MNT], check=False)
    if rc == 0:
        common.banner(log, 42, 'Restore finished (rc 0). Remove the stick; Windows boots next.')
    else:
        common.banner(log, 41, 'Restore FAILED rc=%d' % rc)
    input_fn('Press Enter to reboot ')
    _reboot(run_fn)


def main(argv=None, euid=None, run_fn=common.run, input_fn=input):
    del argv  # the restore takes no arguments
    if (os.geteuid() if euid is None else euid) != 0:
        print('REFUSED: run as root', file=sys.stderr)
        return 1
    log = common.setup_logging('vlanit-restore', common.ts_utc(), to_file=False)
    try:
        _restore(run_fn, input_fn, log)
    except _Bail as b:
        return b.rc
    return 0
