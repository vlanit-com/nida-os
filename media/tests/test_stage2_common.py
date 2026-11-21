"""Unit tests for vlanit.common (port of lib/common.sh)."""

import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py')))

from vlanit import common


class TestValidators(unittest.TestCase):
    def test_valid_serial_ok(self):
        for s in ('ABC123', 'a.b-c_d', 'A' * 4, 'Z' * 64, 'SN-12345_x.y'):
            self.assertTrue(common.valid_serial(s), s)

    def test_valid_serial_bad(self):
        for s in ('', 'ab', 'A' * 65, 'has space', 'has/slash', 'None', 'NONE',
                  'Default', 'DEFAULT', 'OEM', 'Unknown', 'UNKNOWN',
                  '00000000', '000000000', '0000000000', 'XXXXXXXX', 'xxxxxxxx',
                  '0123456789', '123456789', '1234567890'):
            self.assertFalse(common.valid_serial(s), s)

    def test_valid_uuid_ok(self):
        self.assertTrue(common.valid_uuid('123e4567-e89b-12d3-a456-426614174000'))
        self.assertTrue(common.valid_uuid('a' * 8 + '-' + 'b' * 4 + '-' + 'c' * 4 + '-' + 'd' * 4 + '-' + 'e' * 12))

    def test_valid_uuid_bad(self):
        for u in ('', '123E4567-E89B-12D3-A456-426614174000',  # uppercase rejected (bash regex is a-f)
                  '00000000-0000-0000-0000-000000000000',
                  'ffffffff-ffff-ffff-ffff-ffffffffffff',
                  '03000200-0400-0500-0006-000700080009',
                  'not-a-uuid', '123e4567-e89b-12d3-a456-42661417400',
                  '123e4567e89b12d3a456426614174000'):
            self.assertFalse(common.valid_uuid(u), u)


class TestMachineKey(unittest.TestCase):
    def test_from_raw(self):
        self.assertEqual(common.machine_key_from('ABC123', ''), 'ABC123')
        self.assertEqual(common.machine_key_from('  ABC123  \n', ''), 'ABC123')
        self.assertEqual(common.machine_key_from('AB\x00C123', ''), 'ABC123')
        self.assertEqual(common.machine_key_from('None', '123E4567-E89B-12D3-A456-426614174000'),
                         'uuid-123e4567-e89b-12d3-a456-426614174000')
        self.assertEqual(common.machine_key_from('To be filled by O.E.M.', 'bad-uuid'),
                         'nokey')
        self.assertEqual(common.machine_key_from('', ''), 'nokey')

    def test_from_sysfs_dir(self):
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, 'product_serial'), 'wb') as f:
                f.write(b'  BOX-777  \x00')
            with open(os.path.join(d, 'product_uuid'), 'w') as f:
                f.write('123e4567-e89b-12d3-a456-426614174000')
            self.assertEqual(common.machine_key(d), 'BOX-777')
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, 'product_uuid'), 'w') as f:
                f.write('AAAAAAAA-1111-2222-3333-444444444444')
            self.assertEqual(common.machine_key(d), 'uuid-aaaaaaaa-1111-2222-3333-444444444444')
        with tempfile.TemporaryDirectory() as d:
            self.assertEqual(common.machine_key(d), 'nokey')


LSBLK_FULL = """/dev/nvme0n1 disk nvme 0 512110190592 0
/dev/nvme1n1 disk nvme 0 512110190592 0
/dev/sda disk usb 0 31000000000 0
/dev/sr0 rom - 1 734003200 0
/dev/loop0 loop - 0 0 0
/dev/sdb disk sata 0 0 0
/dev/sdc disk sata 0 1000204886016 1
/dev/dm-0 disk - 0 999 0
"""


class TestInternalDisks(unittest.TestCase):
    def test_parse_basic(self):
        self.assertEqual(common.parse_internal_disks(LSBLK_FULL, '/dev/sda'),
                         ['/dev/nvme0n1', '/dev/nvme1n1'])

    def test_stick_not_excluded_when_not_in_list(self):
        # the stick is excluded only by name, whatever its transport
        self.assertEqual(common.parse_internal_disks('/dev/nvme0n1 disk nvme 0 512110190592 0\n', '/dev/nvme0n1'), [])

    def test_empty_tran_becomes_dash(self):
        text = '/dev/nvme2n1 disk 0 999999999 0\n'  # 5 fields: empty TRAN
        self.assertEqual(common.parse_internal_disks(text, ''), ['/dev/nvme2n1'])
        self.assertEqual(common.parse_internal_disks(text, '', only='nvme'), [])

    def test_only_nvme(self):
        self.assertEqual(common.parse_internal_disks(LSBLK_FULL, '/dev/sda', only='nvme'),
                         ['/dev/nvme0n1', '/dev/nvme1n1'])
        self.assertEqual(common.parse_internal_disks(LSBLK_FULL, '/dev/sda', only='sata'), [])

    def test_filters(self):
        text = """/dev/nvme0n1 disk nvme 0 512110190592 0
/dev/nvme1n1 disk usb 0 512110190592 0
/dev/nvme2n1 disk nvme 0 512110190592 1
/dev/nvme3n1 disk nvme 0 0 0
/dev/md0 disk - 0 512110190592 0
"""
        self.assertEqual(common.parse_internal_disks(text, ''), ['/dev/nvme0n1'])

    def test_internal_disk_single(self):
        self.assertEqual(common.internal_disk('', lambda cmd, **kw: common.Result(0, '/dev/nvme0n1 disk nvme 0 9 0\n')),
                         '/dev/nvme0n1')
        with self.assertRaises(LookupError):
            common.internal_disk('', lambda cmd, **kw: common.Result(0, ''))


class TestDiskChecks(unittest.TestCase):
    def test_parse_disk_has_windows(self):
        self.assertTrue(common.parse_disk_has_windows('ntfs                         \n'))
        self.assertTrue(common.parse_disk_has_windows('       e3c9e316-0b5c-4db8-817d-f92df00215ae\n'))
        self.assertTrue(common.parse_disk_has_windows('NTFS\n'))
        self.assertFalse(common.parse_disk_has_windows('ext4 0fc63daf-1481-4321-8e54-3d5a5c5c5c5c\n'))
        self.assertFalse(common.parse_disk_has_windows('\n'))

    def test_parse_disk_is_blank(self):
        self.assertTrue(common.parse_disk_is_blank('disk\n', ''))
        self.assertTrue(common.parse_disk_is_blank('disk\n', 'one line only\n'))  # sed 1d drops it
        self.assertFalse(common.parse_disk_is_blank('disk\npart\npart\n', ''))
        self.assertFalse(common.parse_disk_is_blank('disk\n', 'sig1\nsig2\n'))

    def test_parse_disk_is_ours(self):
        self.assertTrue(common.parse_disk_is_ours('part esp-a\npart md0-a\n'))
        self.assertTrue(common.parse_disk_is_ours('part esp-a\npart esp-b\npart md0-a\npart md0-b\n'))
        self.assertFalse(common.parse_disk_is_ours('part esp-a\npart windows\n'))
        self.assertFalse(common.parse_disk_is_ours('disk\n'))  # no partitions at all
        # an empty partition label vanishes in bash word-splitting and is ignored
        self.assertTrue(common.parse_disk_is_ours('part\npart esp-a\n'))

    def test_disk_serial_udev(self):
        out = 'ID_SERIAL_SHORT=SER123\nID_SERIAL=SER123-long\n'
        fake = lambda cmd, **kw: common.Result(0, out)
        self.assertEqual(common.disk_serial('/dev/nvme0n1', run_fn=fake), 'SER123')
        self.assertEqual(common.disk_wwid_serial('/dev/nvme0n1', run_fn=fake), 'SER123-long')

    def test_disk_serial_sysfs_fallback(self):
        with tempfile.TemporaryDirectory() as sysdir:
            d = os.path.join(sysdir, 'nvme0n1', 'device')
            os.makedirs(d)
            with open(os.path.join(d, 'serial'), 'w') as f:
                f.write('  SYS-42  \n')
            fake = lambda cmd, **kw: common.Result(0, '')
            self.assertEqual(common.disk_serial('/dev/nvme0n1', run_fn=fake, sysdir=sysdir), 'SYS-42')


class TestById(unittest.TestCase):
    DEV = '/dev/nvme0n1p1'

    def test_picks_model_serial(self):
        text = 'disk/by-id/nvme-eui.0025000000000001 disk/by-id/ata-Samsung_SSSD_123\n'
        self.assertEqual(common.parse_byid(text, self.DEV), '/dev/disk/by-id/ata-Samsung_SSSD_123')

    def test_prefers_first_allowed(self):
        text = 'disk/by-id/wwn-0x5000 disk/by-id/nvme-nvme.1 disk/by-id/ata-XX_1-part1 disk/by-id/ata-XX\n'
        self.assertEqual(common.parse_byid(text, self.DEV), '/dev/disk/by-id/ata-XX')

    def test_fallback_to_kernel_path(self):
        self.assertEqual(common.parse_byid('disk/by-id/nvme-eui.001\n', self.DEV), self.DEV)
        self.assertEqual(common.parse_byid('', self.DEV), self.DEV)


class TestEnvFile(unittest.TestCase):
    def test_parse(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'gate.env')
            with open(p, 'w') as f:
                f.write('KEY=BOX1\nMODE=image\nEMPTY=\n')
            self.assertEqual(common.parse_env_file(p), {'KEY': 'BOX1', 'MODE': 'image', 'EMPTY': ''})
            self.assertEqual(common.parse_env_file(os.path.join(d, 'missing')), {})


if __name__ == '__main__':
    unittest.main()
