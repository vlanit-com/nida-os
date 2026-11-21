"""Unit tests for vlanit.gate (port of stage2/gate.sh) — pure helpers only."""

import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py')))

from vlanit import gate

MiB = 1048576
GiB = 1024 * MiB


BACKUP_OK = """status=ok
machine_key=BOX-42
mode=image
check=passed
image_dir=VLANIT/images/BOX-42/win
image_name=windows-11
disk_serial=SER-A
second_disk_serial=SER-B
sha256_begin
aaaa  file1.ntfs
bbbb  file2.ntfs
sha256_end
mode=blank-pair
"""


class TestParseBackupOk(unittest.TestCase):
    def test_fields(self):
        rec = gate.parse_backup_ok(BACKUP_OK)
        self.assertEqual(rec['status'], 'ok')
        self.assertEqual(rec['machine_key'], 'BOX-42')
        self.assertEqual(rec['mode'], 'image')  # first occurrence wins
        self.assertEqual(rec['check'], 'passed')
        self.assertEqual(rec['image_dir'], 'VLANIT/images/BOX-42/win')
        self.assertEqual(rec['image_name'], 'windows-11')
        self.assertEqual(rec['disk_serial'], 'SER-A')
        self.assertEqual(rec['second_disk_serial'], 'SER-B')

    def test_no_mode_means_legacy(self):
        rec = gate.parse_backup_ok('status=ok\ncheck=passed\n')
        self.assertEqual(rec.get('mode', ''), '')

    def test_sha256_lines(self):
        self.assertEqual(gate.sha256_lines(BACKUP_OK), ['aaaa  file1.ntfs', 'bbbb  file2.ntfs'])
        self.assertEqual(gate.sha256_lines('sha256_begin\nsha256_end\n'), [])
        self.assertEqual(gate.sha256_lines('x\ny\n'), [])


class TestClassifyDisks(unittest.TestCase):
    SERS = {'/dev/nvme0n1': 'SER-A', '/dev/nvme1n1': 'SER-B'}

    def serial_of(self, d):
        return self.SERS[d]

    def test_two_disks(self):
        disk, disk_b, others = gate.classify_disks(['/dev/nvme0n1', '/dev/nvme1n1'], self.serial_of, 'SER-A')
        self.assertEqual(disk, '/dev/nvme0n1')
        self.assertEqual(disk_b, '/dev/nvme1n1')
        self.assertEqual(others, ['/dev/nvme1n1'])

    def test_one_disk(self):
        disk, disk_b, others = gate.classify_disks(['/dev/nvme0n1'], self.serial_of, 'SER-A')
        self.assertEqual(disk, '/dev/nvme0n1')
        self.assertEqual(disk_b, '')
        self.assertEqual(others, [])

    def test_recorded_serial_second(self):
        disk, disk_b, _ = gate.classify_disks(['/dev/nvme0n1', '/dev/nvme1n1'], self.serial_of, 'SER-B')
        self.assertEqual(disk, '/dev/nvme1n1')
        self.assertEqual(disk_b, '/dev/nvme0n1')

    def test_no_match(self):
        disk, disk_b, others = gate.classify_disks(['/dev/nvme0n1'], self.serial_of, 'NOPE')
        self.assertEqual(disk, '')
        self.assertEqual(others, ['/dev/nvme0n1'])


class TestValidateRecord(unittest.TestCase):
    SERS = {'/dev/nvme0n1': 'SER-A', '/dev/nvme1n1': 'SER-B'}

    def serial_of(self, d):
        return self.SERS[d]

    def test_legacy_needs_disk_b(self):
        with self.assertRaises(gate.GateRefused):
            gate.validate_record('image', True, '', '', self.serial_of)
        gate.validate_record('image', True, '', '/dev/nvme1n1', self.serial_of)  # ok

    def test_second_serial_must_match(self):
        gate.validate_record('image', False, 'SER-B', '/dev/nvme1n1', self.serial_of)
        with self.assertRaises(gate.GateRefused) as cm:
            gate.validate_record('image', False, 'SER-B', '/dev/nvme0n1', self.serial_of)
        self.assertIn("stage 1 recorded second disk 'SER-B'", cm.exception.reason)
        with self.assertRaises(gate.GateRefused) as cm:
            gate.validate_record('image', False, 'SER-B', '', self.serial_of)
        self.assertIn("this box has ''", cm.exception.reason)

    def test_recorded_single_rejects_two(self):
        gate.validate_record('blank-single', False, '', '', self.serial_of)
        with self.assertRaises(gate.GateRefused) as cm:
            gate.validate_record('image', False, '', '/dev/nvme1n1', self.serial_of)
        self.assertIn('recorded one disk', cm.exception.reason)

    def test_blank_pair_single_counts(self):
        with self.assertRaises(gate.GateRefused) as cm:
            gate.validate_record('blank-pair', False, '', '', self.serial_of)
        self.assertIn('blank-pair', cm.exception.reason)
        gate.validate_record('blank-pair', False, 'SER-B', '/dev/nvme1n1', self.serial_of)
        # no second_disk_serial + two disks refuses earlier ('recorded one disk'),
        # exactly like gate.sh (the sb check runs before the mode cross-check)
        with self.assertRaises(gate.GateRefused) as cm:
            gate.validate_record('blank-single', False, '', '/dev/nvme1n1', self.serial_of)
        self.assertIn('recorded one disk', cm.exception.reason)
        # ...so blank-single with a recorded second serial reaches the mode check
        with self.assertRaises(gate.GateRefused) as cm:
            gate.validate_record('blank-single', False, 'SER-B', '/dev/nvme1n1', self.serial_of)
        self.assertIn('blank-single', cm.exception.reason)


class TestErasable(unittest.TestCase):
    def test_blank_always(self):
        self.assertTrue(gate.erasable(True, False, True))
        self.assertTrue(gate.erasable(True, False, False))

    def test_ours_only_before_install(self):
        self.assertTrue(gate.erasable(False, True, False))
        self.assertFalse(gate.erasable(False, True, True))

    def test_other_layout_never(self):
        self.assertFalse(gate.erasable(False, False, False))
        self.assertFalse(gate.erasable(False, False, True))


class TestLayoutMath(unittest.TestCase):
    def test_two_disk_sized_by_smaller(self):
        big = 512110190592
        small = 400000000000
        esp_start, esp_end, md_start, md_end, md_bytes, esp_bytes = gate.layout_math(big, small, 512)
        self.assertEqual(esp_start, MiB)
        self.assertEqual(esp_end, MiB + 1024 * MiB)
        self.assertEqual(md_start, esp_end)
        self.assertEqual(md_end, (small - 2048 * MiB) // MiB * MiB)
        self.assertEqual(md_bytes, md_end - md_start)
        self.assertEqual(esp_bytes, 1024 * MiB)

    def test_one_disk(self):
        b = 512110190592
        _, _, _, _, md_bytes, _ = gate.layout_math(b, 0, 512)
        md_end = (b - 2048 * MiB) // MiB * MiB
        self.assertEqual(md_bytes, md_end - (MiB + 1024 * MiB))

    def test_sector_sizes_checked_by_caller(self):
        # layout itself does not compare sectors; gate does that before calling
        gate.layout_math(512110190592, 512110190592, 4096)

    def test_too_small(self):
        with self.assertRaises(gate.GateRefused) as cm:
            gate.layout_math(10 * GiB, 0, 512)
        self.assertIn('too small', cm.exception.reason)

    def test_root_normal_and_small(self):
        _, _, _, _, md_bytes, _ = gate.layout_math(512110190592, 0, 512)
        self.assertEqual(gate.root_bytes(md_bytes), 64 * GiB)
        # small test disk: 80% of the VG floored to 4 MiB
        small_md = 20 * GiB
        vg = small_md - 16 * MiB
        expected = (vg * 80 // 100) // (4 * MiB) * (4 * MiB)
        self.assertEqual(gate.root_bytes(small_md), expected)
        self.assertEqual(expected % (4 * MiB), 0)
        self.assertLess(expected, 64 * GiB)


class TestStorageConfig(unittest.TestCase):
    ESP = 1024 * MiB
    MD = 88 * GiB - (MiB + 1024 * MiB)
    ROOT = 64 * GiB
    O1 = MiB
    O2 = MiB + 1024 * MiB

    def test_two_disks_matches_gate_sh(self):
        cfg = gate.storage_config('/dev/nvme0n1', 'LONG-A', self.ESP, self.MD, self.ROOT,
                                  '/dev/nvme0n1p1', '/dev/nvme0n1p2', self.O1, self.O2,
                                  '/dev/nvme1n1', 'LONG-B', '/dev/nvme1n1p1', '/dev/nvme1n1p2')
        expected = {'swap': {'size': 0}, 'config': [
            {'type': 'disk', 'id': 'disk-a', 'path': '/dev/nvme0n1', 'serial': 'LONG-A', 'ptable': 'gpt', 'preserve': True, 'name': 'disk-a'},
            {'type': 'partition', 'id': 'esp-a', 'device': 'disk-a', 'number': 1, 'path': '/dev/nvme0n1p1', 'offset': self.O1, 'size': self.ESP, 'flag': 'boot', 'preserve': True, 'grub_device': True},
            {'type': 'partition', 'id': 'md0-a', 'device': 'disk-a', 'number': 2, 'path': '/dev/nvme0n1p2', 'offset': self.O2, 'size': self.MD, 'flag': 'raid', 'preserve': True},
            {'type': 'disk', 'id': 'disk-b', 'path': '/dev/nvme1n1', 'serial': 'LONG-B', 'ptable': 'gpt', 'preserve': True, 'name': 'disk-b'},
            {'type': 'partition', 'id': 'esp-b', 'device': 'disk-b', 'number': 1, 'path': '/dev/nvme1n1p1', 'offset': self.O1, 'size': self.ESP, 'flag': 'boot', 'preserve': True},
            {'type': 'partition', 'id': 'md0-b', 'device': 'disk-b', 'number': 2, 'path': '/dev/nvme1n1p2', 'offset': self.O2, 'size': self.MD, 'flag': 'raid', 'preserve': True},
            {'type': 'raid', 'id': 'md0', 'name': 'md0', 'path': '/dev/md0', 'raidlevel': 'raid1', 'devices': ['md0-a', 'md0-b'], 'metadata': '1.2', 'preserve': True},
            {'type': 'lvm_volgroup', 'id': 'vg0', 'name': 'vg0', 'devices': ['md0'], 'preserve': False},
            {'type': 'lvm_partition', 'id': 'lv-root', 'volgroup': 'vg0', 'name': 'root', 'size': self.ROOT, 'preserve': False},
            {'type': 'format', 'id': 'fs-esp-a', 'volume': 'esp-a', 'fstype': 'fat32', 'label': 'ESP-A', 'preserve': False},
            {'type': 'format', 'id': 'fs-esp-b', 'volume': 'esp-b', 'fstype': 'fat32', 'label': 'ESP-B', 'preserve': False},
            {'type': 'format', 'id': 'fs-root', 'volume': 'lv-root', 'fstype': 'ext4', 'label': 'root', 'preserve': False},
            {'type': 'mount', 'id': 'mnt-root', 'device': 'fs-root', 'path': '/'},
            {'type': 'mount', 'id': 'mnt-esp', 'device': 'fs-esp-a', 'path': '/boot/efi', 'options': 'defaults,nofail,x-systemd.device-timeout=10s'},
        ]}
        self.assertEqual(cfg, expected)

    def test_one_disk(self):
        cfg = gate.storage_config('/dev/nvme0n1', 'LONG-A', self.ESP, self.MD, self.ROOT,
                                  '/dev/nvme0n1p1', '/dev/nvme0n1p2', self.O1, self.O2)
        ids = [e['id'] for e in cfg['config']]
        self.assertNotIn('disk-b', ids)
        self.assertNotIn('esp-b', ids)
        self.assertNotIn('md0-b', ids)
        self.assertNotIn('fs-esp-b', ids)
        raid = [e for e in cfg['config'] if e['type'] == 'raid'][0]
        self.assertEqual(raid['devices'], ['md0-a'])
        self.assertEqual(cfg['swap'], {'size': 0})


class TestWriteAutoinstall(unittest.TestCase):
    STORAGE = {'swap': {'size': 0}, 'config': [{'type': 'disk', 'id': 'disk-a'}]}

    def test_replaces_storage_under_autoinstall(self):
        yaml = __import__('yaml')
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'autoinstall.yaml')
            with open(p, 'w') as f:
                f.write('autoinstall:\n  version: 1\n  storage:\n    layout:\n      name: direct\n')
            gate.write_autoinstall(p, self.STORAGE)
            with open(p) as f:
                cfg = yaml.safe_load(f)
            self.assertEqual(cfg['autoinstall']['storage'], self.STORAGE)
            self.assertEqual(cfg['autoinstall']['version'], 1)

    def test_root_level_fallback(self):
        yaml = __import__('yaml')
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, 'autoinstall.yaml')
            with open(p, 'w') as f:
                f.write('version: 1\n')
            gate.write_autoinstall(p, self.STORAGE)
            with open(p) as f:
                cfg = yaml.safe_load(f)
            self.assertEqual(cfg['storage'], self.STORAGE)

    def test_import_error_is_refusal(self):
        saved = sys.modules.get('yaml')
        sys.modules['yaml'] = None  # forces ImportError on `import yaml`
        try:
            with tempfile.TemporaryDirectory() as d:
                p = os.path.join(d, 'autoinstall.yaml')
                with open(p, 'w') as f:
                    f.write('autoinstall:\n  version: 1\n')
                with self.assertRaises(gate.GateRefused) as cm:
                    gate.write_autoinstall(p, self.STORAGE)
            self.assertIn('could not write storage config', cm.exception.reason)
        finally:
            if saved is not None:
                sys.modules['yaml'] = saved
            else:
                sys.modules.pop('yaml', None)


class TestGateEnv(unittest.TestCase):
    def test_exact_content(self):
        txt = gate.gate_env_text('BOX-42', 'image', '/dev/nvme0n1', 'SER-A',
                                 '/dev/nvme1n1', 'SER-B', '/dev/nvme0n1p1', '/dev/nvme1n1p1', '20261115T120000Z')
        self.assertEqual(txt,
                         'KEY=BOX-42\nMODE=image\nDISK=/dev/nvme0n1\nDSER=SER-A\n'
                         'DISK_B=/dev/nvme1n1\nDSER_B=SER-B\nP1=/dev/nvme0n1p1\n'
                         'P1B=/dev/nvme1n1p1\nTS=20261115T120000Z\n')


if __name__ == '__main__':
    unittest.main()
