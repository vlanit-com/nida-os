"""add-mirror-disk — turn a newly inserted BLANK disk into the second member of
the VLANit box mirror. Python port of stage2/add-mirror-disk.sh: same checks,
same refusal messages, dry-run by default (--yes applies).

Layout made by the installer (single disk):  disk A: p1 ESP (FAT32, /boot/efi)
p2 -> /dev/md0 (RAID1, 1 member); /dev/md0 -> LVM vg0 -> root (ext4) + free
space. After this runs: disk B has the same partition table (new GUIDs), p1 is
the second ESP, p2 joins md0; md0 is RAID1 with 2 members; grub is installed on
both ESPs; UEFI entries exist for both disks; initramfs updated.

Refuses if the new disk is not blank (any partition table, filesystem/RAID/LVM
signature, or non-zero data in its first and last MiB), is USB, is mounted, is
a member of md0, or is too small.
"""

import os
import re
import shlex
import sys

try:
    from . import common
    from . import late
except ImportError:  # zipapp: top-level modules
    import common
    import late

MD = '/dev/md0'
ESP_B_MNT = '/run/vlanit-espb'
MiB = 1048576

USAGE = """add-mirror-disk: turn a newly inserted BLANK disk into the second member of the VLANit box mirror.

Usage:  add-mirror-disk [--dry-run] [--wait] [--yes] /dev/nvmeXn1
  --dry-run  print every command, change nothing (default when --yes is not given)
  --yes      really do it
  --wait     wait until the resync finishes
Refuses if the new disk is not blank (any partition table, filesystem/RAID/LVM signature, or
non-zero data in its first and last MiB), is USB, is mounted, is a member of md0, or is too small.
"""


class Refused(Exception):
    pass


class UsageError(Exception):
    pass


class Options(object):
    def __init__(self, dry, wait, new):
        self.dry = dry
        self.wait = wait
        self.new = new


def parse_args(argv):
    """--dry-run/--yes/--wait plus exactly one /dev/... disk; last flag wins."""
    dry, wait, new = True, False, ''
    for a in argv:
        if a == '--dry-run':
            dry = True
        elif a == '--yes':
            dry = False
        elif a == '--wait':
            wait = True
        elif a.startswith('/dev/'):
            new = a
        else:
            raise UsageError('unknown argument: %s' % a)
    if not new:
        raise UsageError('missing disk argument')
    return Options(dry, wait, new)


def parse_mdadm_detail(text):
    """mdadm --detail: raid level, raid device count, active-sync members."""
    level = None
    raid_devices = None
    active = []
    for line in text.splitlines():
        if ' : ' in line:
            k, _, v = line.partition(' : ')
            k = k.strip()
            v = v.strip()
            if k == 'Raid Level':
                level = v
            elif k == 'Raid Devices':
                raid_devices = v.replace(' ', '')
        if 'active sync' in line:
            active.append(line.split()[-1])
    return {'level': level, 'raid_devices': raid_devices, 'active': active}


def parse_last_sector(text):
    """sgdisk -i 2 output: the Last sector number (awk '/Last sector/{print $3}')."""
    for line in text.splitlines():
        f = line.split()
        if f and f[0] == 'Last' and len(f) >= 3:
            return int(f[2])
    raise ValueError('no Last sector line')


def needed_bytes(last_sector, sect):
    return (last_sector + 1) * sect + MiB


_realpath = os.path.realpath


def _mib_has_data(dev, mib_index):
    """True when the MiB at mib_index offset holds any non-NUL byte
    (head -c 1MiB | tr -d '\\000' | head -c 1 | wc -c)."""
    try:
        with open(dev, 'rb') as f:
            f.seek(mib_index * MiB)
            data = f.read(MiB)
    except OSError:
        return False
    return any(b != 0 for b in data)


class Exec(object):
    """run(): echo and, unless dry, execute; read()/try_read(): always execute."""

    def __init__(self, dry, run_fn):
        self.dry = dry
        self._run = run_fn

    def read(self, cmd):
        return self._run(cmd)

    def try_read(self, cmd):
        return self._run(cmd, check=False)

    def run(self, cmd):
        if self.dry:
            print('[dry-run] ' + shlex.join([str(c) for c in cmd]))
            return common.Result(0, '', '')
        print('+ ' + shlex.join([str(c) for c in cmd]))
        return self._run(cmd)


def _add(ex, opts, run_fn):
    def die(msg):
        raise Refused(msg)

    if not common.is_block(MD):
        die('%s not found' % MD)
    info = parse_mdadm_detail(ex.read(['mdadm', '--detail', MD]).out)
    if info['level'] != 'raid1':
        die('%s is %s, expected raid1' % (MD, info['level']))
    active = info['active']
    if len(active) != 1:
        die('%s already has %d active members: %s' % (MD, len(active), ' '.join(active)))
    pa = active[0]
    da = '/dev/' + ex.try_read(['lsblk', '-dno', 'PKNAME', pa]).out.strip()
    r = ex.try_read(['findmnt', '-no', 'SOURCE', '/boot/efi'])
    if not r.ok:
        die('/boot/efi is not mounted')
    espa = r.out.strip()
    if '/dev/' + ex.try_read(['lsblk', '-dno', 'PKNAME', espa]).out.strip() != da:
        die('/boot/efi (%s) is not on %s' % (espa, da))
    print('current: %s raid1 raid-devices=%s member=%s disk A=%s ESP A=%s' % (MD, info['raid_devices'], pa, da, espa))

    new = _realpath(opts.new)
    if not common.is_block(new):
        die('%s is not a block device' % new)
    if ex.try_read(['lsblk', '-dno', 'TYPE', new]).out.strip() != 'disk':
        die('%s is not a whole disk' % new)
    if new == da:
        die('%s is disk A' % new)
    if ex.try_read(['lsblk', '-dno', 'TRAN', new]).out.strip() == 'usb':
        die('%s is a USB disk' % new)
    names = ex.try_read(['lsblk', '-no', 'NAME', new]).out.splitlines()
    if len(names) != 1:
        die('%s has partitions: %s' % (new, ' '.join(names[1:])))
    if ex.try_read(['lsblk', '-no', 'MOUNTPOINTS', new]).out.replace(' ', '').replace('\n', ''):
        die('%s is mounted' % new)
    wip = ex.try_read(['wipefs', '-n', new]).out.splitlines()[1:]
    if wip:
        die('%s carries signatures: %s' % (new, ' '.join(l.split()[-1] for l in wip)))
    szb = int(ex.try_read(['blockdev', '--getsize64', new]).out.strip())
    sza = int(ex.try_read(['blockdev', '--getsize64', da]).out.strip())
    head_nz = _mib_has_data(new, 0)
    tail_nz = _mib_has_data(new, szb // MiB - 1)
    if head_nz or tail_nz:
        die('%s is not blank (data in the first or last MiB). Wipe it yourself if you are sure.' % new)
    last_a = parse_last_sector(ex.try_read(['sgdisk', '-i', '2', da]).out)
    sect = int(ex.try_read(['blockdev', '--getss', da]).out.strip())
    need = needed_bytes(last_a, sect)
    if szb < need:
        die('%s is too small: %d bytes, need at least %d (disk A is %d)' % (new, szb, need, sza))
    if int(ex.try_read(['blockdev', '--getss', new]).out.strip()) != sect:
        die('sector size differs from disk A')
    print('new disk: %s size %d (disk A %d), blank: yes' % (new, szb, sza))

    # partitions: clone A's table, new GUIDs, names
    ex.run(['sgdisk', '-R', new, da])
    ex.run(['sgdisk', '-G', new])
    ex.run(['sgdisk', '-c', '1:esp-b', '-c', '2:md0-b', new])
    ex.run(['partprobe', new])
    ex.run(['udevadm', 'settle'])
    if opts.dry:
        if any(x in new for x in ('nvme', 'mmcblk', 'loop')):
            pb1, pb2 = new + 'p1', new + 'p2'
        else:
            pb1, pb2 = new + '1', new + '2'
    else:
        r = ex.try_read(['lsblk', '-lnpo', 'NAME,TYPE', new])
        parts = [f[0] for f in (line.split() for line in r.out.splitlines()) if len(f) >= 2 and f[1] == 'part']
        pb1 = parts[0] if len(parts) > 0 else ''
        pb2 = parts[1] if len(parts) > 1 else ''
        if not (common.is_block(pb1) and common.is_block(pb2)):
            die('new partitions not visible')

    # second ESP: same content as ESP A
    ex.run(['mkfs.vfat', '-F', '32', '-n', 'ESP-B', pb1])
    ex.run(['mkdir', '-p', ESP_B_MNT])
    ex.run(['mount', pb1, ESP_B_MNT])
    ex.run(['cp', '-a', '/boot/efi/.', ESP_B_MNT + '/'])
    ex.run(['umount', ESP_B_MNT])

    # RAID: add the member and grow to two devices
    ex.run(['mdadm', '--grow', MD, '--raid-devices=2', '--add', pb2])
    if not opts.dry:
        # no spares= field: it is captured during the rebuild and would be wrong afterwards
        scan = re.sub(r' spares=[0-9]*', '', ex.read(['mdadm', '--detail', '--scan']).out)
        try:
            with open('/etc/mdadm/mdadm.conf') as f:
                conf = f.read()
        except OSError:
            conf = ''
        conf = ''.join(l for l in conf.splitlines(keepends=True) if not l.startswith('ARRAY '))
        with open('/etc/mdadm/mdadm.conf', 'w') as f:
            f.write(conf + scan)
    else:
        print('[dry-run] rewrite ARRAY lines in /etc/mdadm/mdadm.conf from mdadm --detail --scan')

    # grub on both ESPs, now and on every future grub update
    def by_id(dev):
        for l in ex.try_read(['udevadm', 'info', '-q', 'symlink', '-n', dev]).out.split():
            if l.startswith('disk/by-id/'):
                return l
        return ''

    ida = by_id(espa)
    idb_hint = '(by-id of %s)' % pb1
    if not opts.dry:
        idb = by_id(pb1)
        if not ida or not idb:
            die('no /dev/disk/by-id link for an ESP')
        run_fn(['sh', '-c', "echo 'grub-efi-amd64 grub-efi/install_devices multiselect /dev/%s, /dev/%s' | debconf-set-selections" % (ida, idb)])
        run_fn(['sh', '-c', "echo 'grub-efi-amd64 grub2/force_efi_extra_removable boolean true' | debconf-set-selections"])
        r = run_fn(['/usr/lib/grub/grub-multi-install', '--target=x86_64-efi'],
                   env={'DEBIAN_FRONTEND': 'noninteractive'})
        if not r.ok:
            print('warning: grub-multi-install returned an error, ESP B still has the copied loader')
    else:
        print('[dry-run] debconf grub-efi/install_devices = /dev/%s, %s; grub-multi-install --target=x86_64-efi' % (ida, idb_hint))

    # UEFI boot entries: one per disk
    if not opts.dry:
        pub = ex.try_read(['blkid', '-s', 'PARTUUID', '-o', 'value', pb1]).out.strip()
        if pub.lower() not in ex.try_read(['efibootmgr', '-v']).out.lower():
            run_fn(['efibootmgr', '-c', '-d', new, '-p', '1', '-L', 'ubuntu (disk B)',
                    '-l', r'\EFI\ubuntu\shimx64.efi'])
        for l in ex.try_read(['efibootmgr', '-v']).out.splitlines():
            if 'ubuntu' in l.lower():
                print(l)
    else:
        print("[dry-run] efibootmgr -c -d %s -p 1 -L 'ubuntu (disk B)' -l '\\EFI\\ubuntu\\shimx64.efi' (if not already present)" % new)

    # degraded boot: initramfs waits only for root; /boot/efi must not block boot
    if not opts.dry:
        mdu = common.parse_udev_property(ex.try_read(['mdadm', '--detail', '--export', MD]).out, 'MD_UUID')
        os.makedirs('/etc/dracut.conf.d', exist_ok=True)
        with open('/etc/dracut.conf.d/90-vlanit-degraded-boot.conf', 'w') as f:
            f.write(late.dracut_conf(mdu))
        try:
            with open('/etc/fstab') as f:
                fstab = f.read()
        except OSError:
            fstab = ''
        new_fstab, _changed = late.fstab_add_nofail(fstab, 30)
        if new_fstab != fstab:
            with open('/etc/fstab', 'w') as f:
                f.write(new_fstab)
        with open('/etc/dracut.conf.d/90-vlanit-degraded-boot.conf') as f:
            print(f.read(), end='')
        for l in new_fstab.splitlines():
            if 'boot/efi' in l:
                print(l)
    else:
        print('[dry-run] /etc/dracut.conf.d/90-vlanit-degraded-boot.conf (hostonly_cmdline=no, rd.md.uuid, rd.lvm.lv=vg0/root); /boot/efi nofail')

    ex.run(['update-initramfs', '-u', '-k', 'all'])
    if opts.wait and not opts.dry:
        print('waiting for resync...')
        ex.try_read(['mdadm', '--wait', MD])
    if not opts.dry:
        print(ex.try_read(['cat', '/proc/mdstat']).out, end='')
        for l in ex.try_read(['mdadm', '--detail', MD]).out.splitlines():
            if re.search(r'State :|Raid Devices|active sync', l):
                print(l)
    print('done. Test: power off, remove either disk, the box must boot from the other.')


def main(argv=None, euid=None, run_fn=common.run):
    argv = sys.argv[1:] if argv is None else argv
    try:
        opts = parse_args(argv)
    except UsageError as e:
        sys.stderr.write(str(e) + '\n')
        sys.stderr.write(USAGE)
        return 2
    if (os.geteuid() if euid is None else euid) != 0:
        print('REFUSED: run as root', file=sys.stderr)
        return 1
    if opts.dry:
        print('DRY RUN: nothing will be changed (add --yes to apply)')
    try:
        _add(Exec(opts.dry, run_fn), opts, run_fn)
    except Refused as r:
        print('REFUSED: %s' % r, file=sys.stderr)
        return 1
    return 0
