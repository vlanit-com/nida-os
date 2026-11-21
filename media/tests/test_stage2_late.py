"""Unit tests for vlanit.late pure helpers (fstab sed, dracut, mdadm.conf, box-release)."""

import os
import sys
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py')))

from vlanit import late


FSTAB = """# /etc/fstab
UUID=AAAA /boot/efi vfat umask=0077 0 1
UUID=BBBB / ext4 defaults 0 1
UUID=CCCC /var/lib/libvirt/images ext4 defaults 0 2
"""


class TestFstabNofail(unittest.TestCase):
    def test_appends_to_efi_line(self):
        new, changed = late.fstab_add_nofail(FSTAB, 10)
        self.assertTrue(changed)
        self.assertIn('/boot/efi vfat umask=0077,nofail,x-systemd.device-timeout=10s 0 1', new)
        # other lines untouched
        self.assertIn('UUID=BBBB / ext4 defaults 0 1', new)
        self.assertIn('UUID=CCCC /var/lib/libvirt/images ext4 defaults 0 2', new)
        self.assertTrue(new.endswith('\n'))

    def test_timeout_variant(self):
        new, changed = late.fstab_add_nofail(FSTAB, 30)
        self.assertTrue(changed)
        self.assertIn(',nofail,x-systemd.device-timeout=30s', new)

    def test_idempotent_when_nofail_present(self):
        with_nofail = FSTAB.replace('umask=0077 0 1', 'umask=0077,nofail 0 1')
        new, changed = late.fstab_add_nofail(with_nofail, 10)
        self.assertFalse(changed)
        self.assertEqual(new, with_nofail)

    def test_no_efi_line(self):
        no_efi = 'UUID=BBBB / ext4 defaults 0 1\n'
        new, changed = late.fstab_add_nofail(no_efi, 10)
        self.assertFalse(changed)
        self.assertEqual(new, no_efi)


class TestDracutConf(unittest.TestCase):
    def test_exact_content(self):
        self.assertEqual(late.dracut_conf('aa33bb:cc'),
                         '# VLANit: wait only for root; md and LVM named explicitly so a missing mirror disk never blocks boot\n'
                         'hostonly_cmdline="no"\n'
                         'kernel_cmdline="rd.md.uuid=aa33bb:cc rd.lvm.lv=vg0/root"\n')


class TestEnsureMdadmConf(unittest.TestCase):
    SCAN = 'ARRAY /dev/md0 metadata=1.2 name=vlanit-box:0 UUID=xyz\n'

    def test_appends_when_no_array(self):
        self.assertEqual(late.ensure_mdadm_conf('# comment\n', self.SCAN), '# comment\n' + self.SCAN)

    def test_keeps_when_array_present(self):
        current = 'ARRAY /dev/md0 UUID=old\nDEVICE partitions\n'
        self.assertEqual(late.ensure_mdadm_conf(current, self.SCAN), current)


class TestBoxRelease(unittest.TestCase):
    def test_two_disk(self):
        txt = late.box_release('box=D70\nasset=123\nother=x\n', '2026.10.1\n',
                               'BOX-42', 'SER-A', 'SER-B', 'image', '2026-11-15T12:00:00Z')
        lines = txt.splitlines()
        self.assertEqual(lines[0], 'box=D70')
        self.assertEqual(lines[1], 'asset=123')
        self.assertIn('installed_utc=2026-11-15T12:00:00Z', lines)
        self.assertIn('machine_key=BOX-42', lines)
        self.assertIn('disk_serial=SER-A', lines)
        self.assertIn('disk_serial_b=SER-B', lines)
        self.assertIn('media_version=2026.10.1', lines)
        self.assertIn('stage1_mode=image', lines)
        self.assertIn('layout=gpt[esp-a|esp-b 1GiB, md0-a|md0-b raid members]', lines[8])

    def test_one_disk_and_missing_box_file(self):
        txt = late.box_release('', '', 'K', 'S1', '', '', '2026-11-15T12:00:00Z')
        self.assertTrue(txt.startswith('box=unknown\n'))
        self.assertIn('disk_serial_b=\n', txt)
        self.assertIn('stage1_mode=image\n', txt)
        self.assertIn('add-mirror-disk.sh adds the second', txt)


class TestSelectionsAndWrapper(unittest.TestCase):
    def test_install_devices_selection(self):
        self.assertEqual(late.install_devices_selection('/dev/disk/by-id/ata-A', '/dev/disk/by-id/ata-B'),
                         'grub-efi-amd64 grub-efi/install_devices multiselect /dev/disk/by-id/ata-A, /dev/disk/by-id/ata-B')

    def test_wrapper_is_three_lines_and_execs_pyz(self):
        lines = late.ADD_MIRROR_WRAPPER.splitlines()
        self.assertEqual(len(lines), 3)
        self.assertEqual(lines[0], '#!/bin/sh')
        self.assertEqual(lines[2], 'exec python3 /usr/local/lib/vlanit/vlanit.pyz add-mirror-disk "$@"')


if __name__ == '__main__':
    unittest.main()
