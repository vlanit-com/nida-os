"""VLANit stage 2 late-commands — Python port of stage2/late.sh (live installer,
target mounted at /target).

Behavioural change vs late.sh: instead of copying stage2/add-mirror-disk.sh into
the target, this port installs the zipapp itself at
/usr/local/lib/vlanit/vlanit.pyz plus a 3-line /usr/local/sbin/add-mirror-disk
wrapper (`exec python3 /usr/local/lib/vlanit/vlanit.pyz add-mirror-disk "$@"`).
Everything else mirrors late.sh command-for-command:
- removable-path copy of shim+grub on the internal ESP (debconf knob, check)
- box metadata (/etc/vlanit/box-release), ufw baseline
- dracut 90-vlanit-degraded-boot.conf (hostonly_cmdline=no, rd.md.uuid,
  rd.lvm.lv=vg0/root) and fstab /boot/efi nofail (10s device timeout)
- ESP B copy + byte-for-byte diff + debconf install_devices + dpkg-reconfigure
- mdadm.conf ARRAY entry, initramfs update, efibootmgr snapshot
- VLBOOT marker <key>.installed (removes <key>.hold), logs to US9
"""

import glob
import os
import re
import shutil
import sys

try:
    from . import common
except ImportError:  # zipapp: top-level modules
    import common

CDROM = '/cdrom'
T = '/target'
DRACUT_CONF = '90-vlanit-degraded-boot.conf'

ADD_MIRROR_WRAPPER = ('#!/bin/sh\n'
                      '# VLANit add-mirror-disk — Python port (zipapp), installed by stage 2 late-commands.\n'
                      'exec python3 /usr/local/lib/vlanit/vlanit.pyz add-mirror-disk "$@"\n')


def box_release(box_text, version_text, key, dser, dser_b, mode, installed_utc):
    """The exact /etc/vlanit/box-release content late.sh writes."""
    lines = [l for l in box_text.splitlines() if re.match(r'^(box|asset)=', l)] or ['box=unknown']
    lines.append('installed_utc=' + installed_utc)
    lines.append('machine_key=' + key)
    lines.append('disk_serial=' + dser)
    lines.append('disk_serial_b=' + (dser_b or ''))
    lines.append('media_version=' + ((version_text or '').rstrip('\n')))
    lines.append('stage1_mode=' + (mode or 'image'))
    if dser_b:
        lines.append('layout=gpt[esp-a|esp-b 1GiB, md0-a|md0-b raid members] md0(raid1, 2 members, bitmap) -> lvm vg0 -> root ext4')
    else:
        lines.append('layout=gpt[esp-a 1GiB, md0-a raid member] md0(raid1, 1 member, bitmap; add-mirror-disk.sh adds the second) -> lvm vg0 -> root ext4')
    return '\n'.join(lines) + '\n'


def dracut_conf(mdu):
    """/etc/dracut.conf.d/90-vlanit-degraded-boot.conf content."""
    return ('# VLANit: wait only for root; md and LVM named explicitly so a missing mirror disk never blocks boot\n'
            'hostonly_cmdline="no"\n'
            'kernel_cmdline="rd.md.uuid=%s rd.lvm.lv=vg0/root"\n' % mdu)


def fstab_add_nofail(fstab, timeout_s):
    """late.sh/add-mirror-disk.sh sed: append ',nofail,x-systemd.device-timeout=<t>s'
    to the mount options of every /boot/efi line, unless some /boot/efi entry is
    already nofail. Returns (new_text, changed)."""
    lines = fstab.splitlines()
    pat = re.compile(r'\s/boot/efi\s')
    if any(pat.search(l) and 'nofail' in l for l in lines):
        return fstab, False
    out = []
    sub = re.compile(r'(vfat\s+)(\S+)')
    changed = False
    for l in lines:
        if pat.search(l):
            nl = sub.sub(lambda m: m.group(1) + m.group(2) + ',nofail,x-systemd.device-timeout=%ds' % timeout_s, l, count=1)
            if nl != l:
                changed = True
            l = nl
        out.append(l)
    tail = '\n' if fstab.endswith('\n') or fstab == '' else ''
    return '\n'.join(out) + tail, changed


def ensure_mdadm_conf(current, scan):
    """late.sh: mdadm --detail --scan is appended when no ARRAY line is present."""
    if any(l.startswith('ARRAY') for l in current.splitlines()):
        return current
    return current + scan


def install_devices_selection(ea, eb):
    """debconf-set-selections line naming both ESPs for grub updates."""
    return 'grub-efi-amd64 grub-efi/install_devices multiselect %s, %s' % (ea, eb)


def self_pyz():
    """Path to this zipapp on the stick (sys.argv[0] when run as one)."""
    a0 = sys.argv[0]
    if a0.endswith('.pyz') and os.path.isfile(a0):
        return a0
    env = os.environ.get('VL_PYZ')
    if env and os.path.isfile(env):
        return env
    return os.path.join(CDROM, 'vlanit', 'py', 'vlanit.pyz')


def _copy_logs_to_us9(run_fn, key, ts, log):
    r = run_fn(['blkid', '-L', 'US9'], check=False)
    us9 = r.out.strip()
    if not r.ok or not us9:
        return
    mnt = os.path.join(common.RUN, 'us9')
    os.makedirs(mnt, exist_ok=True)
    if not common.quiet(run_fn, ['mount', '-t', 'exfat', '-o', 'rw', us9, mnt]).ok:
        return
    d = os.path.join(mnt, 'VLANIT', 'install-logs', key, ts)
    os.makedirs(d, exist_ok=True)
    for pat in ('*.log', '*.txt'):
        for f in glob.glob(os.path.join(common.RUN, pat)):
            try:
                shutil.copy(f, d)
            except OSError:
                pass
    if os.path.exists('/var/log/installer'):
        try:
            shutil.copytree('/var/log/installer', os.path.join(d, 'installer'), dirs_exist_ok=True)
        except OSError:
            pass
    try:
        shutil.copy(os.path.join(T, 'etc', 'vlanit', 'box-release'), d)
    except OSError:
        pass
    try:
        with open(os.path.join(d, 'mdstat.txt'), 'w') as f:
            f.write(run_fn(['cat', '/proc/mdstat'], check=False).out)
    except OSError:
        pass
    gb = os.path.join(common.RUN, 'grub-both.txt')
    if os.path.exists(gb):
        try:
            shutil.copy(gb, d)
        except OSError:
            pass
    try:
        with open(os.path.join(d, 'lsblk.txt'), 'w') as f:
            f.write(run_fn(['lsblk', '-o', 'NAME,SIZE,TYPE,FSTYPE,LABEL,SERIAL,MOUNTPOINTS'], check=False).out)
    except OSError:
        pass
    try:
        with open(os.path.join(d, 'INSTALL_DONE.txt'), 'w') as f:
            f.write('status=installed\n')
    except OSError:
        pass
    common.quiet(run_fn, ['sync'])
    common.quiet(run_fn, ['umount', mnt])


def main(argv=None, run_fn=common.run):
    del argv
    env = common.parse_env_file(os.path.join(common.RUN, 'gate.env'))
    if 'KEY' not in env or 'TS' not in env:
        sys.stderr.write('late: /run/vlanit/gate.env missing or incomplete\n')
        return 1
    key, ts = env['KEY'], env['TS']
    dser = env.get('DSER', '')
    dser_b = env.get('DSER_B', '')
    mode = env.get('MODE', 'image')
    log = common.setup_logging('late', ts)

    def tgt(args, check=False):
        return run_fn(['curtin', 'in-target', '--target=' + T] + args, check=check)

    common.say(log, 'late-commands: finishing the installed system')

    # Extra removable copy of the bootloader + keep it on future grub updates.
    tgt(['sh', '-c', 'echo "grub-efi-amd64 grub2/force_efi_extra_removable boolean true" | debconf-set-selections'])
    bootx = os.path.join(T, 'boot/efi/EFI/BOOT/BOOTX64.EFI')
    if os.path.isfile(bootx):
        common.say(log, 'removable path present on the internal ESP')
    else:
        common.say(log, 'warning: no EFI/BOOT/BOOTX64.EFI on the internal ESP')
    listing = run_fn(['ls', '-lR', os.path.join(T, 'boot/efi/EFI')], check=False).out
    if listing:
        log.info('%s', '\n'.join(listing.splitlines()[:40]))

    # Box metadata.
    try:
        with open(os.path.join(CDROM, 'vlanit', 'BOX')) as f:
            box_text = f.read()
    except OSError:
        box_text = ''
    try:
        with open(os.path.join(CDROM, 'vlanit', 'VERSION')) as f:
            version_text = f.read()
    except OSError:
        version_text = ''
    now = common.iso_utc()
    release = box_release(box_text, version_text, key, dser, dser_b, mode, now)
    os.makedirs(os.path.join(T, 'etc', 'vlanit'), exist_ok=True)
    with open(os.path.join(T, 'etc', 'vlanit', 'box-release'), 'w') as f:
        f.write(release)

    # add-mirror-disk: install the zipapp + wrapper (replaces copying the .sh).
    pyz_dir = os.path.join(T, 'usr', 'local', 'lib', 'vlanit')
    os.makedirs(pyz_dir, exist_ok=True)
    shutil.copyfile(self_pyz(), os.path.join(pyz_dir, 'vlanit.pyz'))
    sbin = os.path.join(T, 'usr', 'local', 'sbin')
    os.makedirs(sbin, exist_ok=True)
    wrapper = os.path.join(sbin, 'add-mirror-disk')
    with open(wrapper, 'w') as f:
        f.write(ADD_MIRROR_WRAPPER)
    os.chmod(wrapper, 0o755)

    # Firewall baseline.
    for args in (['ufw', 'default', 'deny', 'incoming'],
                 ['ufw', 'default', 'allow', 'outgoing'],
                 ['ufw', 'allow', 'OpenSSH'],
                 ['ufw', 'allow', '5353/udp', 'comment', 'mDNS']):
        tgt(args)
    ufw_conf = os.path.join(T, 'etc', 'ufw', 'ufw.conf')
    try:
        with open(ufw_conf) as f:
            ufw_txt = f.read()
        with open(ufw_conf, 'w') as f:
            f.write(re.sub(r'^ENABLED=no', 'ENABLED=yes', ufw_txt, flags=re.M))
    except OSError:
        pass

    # Degraded boot (mirror later).
    mdu = common.parse_udev_property(run_fn(['mdadm', '--detail', '--export', '/dev/md0'], check=False).out, 'MD_UUID')
    os.makedirs(os.path.join(T, 'etc', 'dracut.conf.d'), exist_ok=True)
    with open(os.path.join(T, 'etc', 'dracut.conf.d', DRACUT_CONF), 'w') as f:
        f.write(dracut_conf(mdu))
    fstab_path = os.path.join(T, 'etc', 'fstab')
    try:
        with open(fstab_path) as f:
            fstab = f.read()
    except OSError:
        fstab = ''
    new_fstab, changed = fstab_add_nofail(fstab, 10)
    if new_fstab != fstab:
        with open(fstab_path, 'w') as f:
            f.write(new_fstab)
    if re.search(r'boot/efi.*nofail', new_fstab):
        common.say(log, 'fstab: /boot/efi nofail; dracut: rd.md.uuid=%s' % mdu)
    else:
        common.say(log, 'warning: /boot/efi nofail not set')

    # Disk B's ESP: same files as ESP A, checked byte for byte, and debconf names
    # both ESPs so every GRUB update writes both and registers a UEFI entry each.
    p1b = env.get('P1B', '')
    if p1b and common.is_block(p1b):
        espb = os.path.join(common.RUN, 'espb')
        os.makedirs(espb, exist_ok=True)
        if common.quiet(run_fn, ['mount', '-t', 'vfat', p1b, espb]).ok:
            r = common.quiet(run_fn, ['cp', '-r', os.path.join(T, 'boot/efi') + '/.', espb + '/'])
            d = common.quiet(run_fn, ['diff', '-r', os.path.join(T, 'boot/efi'), espb])
            if r.ok and d.ok:
                common.say(log, 'ESP B (%s) filled from ESP A and identical' % p1b)
            else:
                common.say(log, 'warning: ESP B copy differs from ESP A')
            common.quiet(run_fn, ['umount', espb])
        else:
            common.say(log, 'warning: could not mount ESP B (%s)' % p1b)
        ea = common.byid_part(env.get('P1', ''), run_fn=run_fn)
        eb = common.byid_part(p1b, run_fn=run_fn)
        tgt(['sh', '-c', "echo '%s' | debconf-set-selections" % install_devices_selection(ea, eb)])
        r = run_fn(['curtin', 'in-target', '--target=' + T, 'env', 'DEBIAN_FRONTEND=noninteractive',
                    'dpkg-reconfigure', '-f', 'noninteractive', 'grub-efi-amd64'], check=False)
        with open(os.path.join(common.RUN, 'grub-both.txt'), 'w') as f:
            f.write((r.out or '') + (r.err or ''))
        if r.ok:
            common.say(log, 'GRUB installed to both ESPs: %s, %s' % (ea, eb))
        else:
            common.say(log, 'warning: GRUB reconfigure for both ESPs failed (see grub-both.txt); ESP B has the copied files')
        r = tgt(['debconf-show', 'grub-efi-amd64'])
        for l in r.out.splitlines():
            if 'install_devices:' in l:
                log.info('%s', l)
    else:
        common.say(log, 'warning: no disk B ESP in gate.env; single-disk layout')

    # mdadm: the array must be in the target's mdadm.conf and initramfs.
    mc_path = os.path.join(T, 'etc', 'mdadm', 'mdadm.conf')
    try:
        with open(mc_path) as f:
            mc = f.read()
    except OSError:
        mc = ''
    scan = run_fn(['mdadm', '--detail', '--scan'], check=False).out
    new_mc = ensure_mdadm_conf(mc, scan)
    if new_mc != mc:
        try:
            with open(mc_path, 'w') as f:
                f.write(new_mc)
        except OSError:
            pass
    if not tgt(['update-initramfs', '-u', '-k', 'all']).ok:
        common.say(log, 'warning: update-initramfs failed')

    # UEFI boot order snapshot (the live installer may lack efibootmgr).
    if shutil.which('efibootmgr'):
        r = run_fn(['efibootmgr', '-v'], check=False)
        with open(os.path.join(common.RUN, 'efibootmgr-after.txt'), 'w') as f:
            f.write((r.out or '') + (r.err or ''))
    else:
        common.say(log, 'boot order left to curtin (no efibootmgr in the live installer)')

    # VLBOOT marker: GRUB on the stick now defaults to "Boot internal disk".
    if common.quiet(run_fn, ['mount', '-o', 'remount,rw', CDROM]).ok:
        state = os.path.join(CDROM, 'vlanit', 'state')
        os.makedirs(state, exist_ok=True)
        with open(os.path.join(state, key + '.installed'), 'w') as f:
            f.write('installed=%s\ndisk_serial=%s\n' % (now, dser))
        try:
            os.unlink(os.path.join(state, key + '.hold'))
        except OSError:
            pass
        common.quiet(run_fn, ['sync'])
        common.quiet(run_fn, ['mount', '-o', 'remount,ro', CDROM])
    else:
        common.say(log, 'warning: VLBOOT not writable, installed marker not set')

    _copy_logs_to_us9(run_fn, key, ts, log)
    common.say(log, 'late-commands done')
    return 0
