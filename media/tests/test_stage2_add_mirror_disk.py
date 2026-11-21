"""Unit tests for vlanit.add_mirror_disk (port of stage2/add-mirror-disk.sh)."""

import contextlib
import io
import os
import sys
import unittest
from unittest import mock

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py')))

from vlanit import add_mirror_disk as amd
from vlanit import common


DETAIL_1M = """/dev/md0:
           Version : 1.2
     Creation Time : Sun Nov  9 00:00:00 2026
        Raid Level : raid1
     Raid Devices : 2
    Total Devices : 1
            State : clean
       Number   Major   Minor   RaidDevice State
          0     259        2        0      active sync   /dev/nvme0n1p2
"""

DETAIL_2M = DETAIL_1M + '          1     259        4        1      active sync   /dev/nvme9n1p2\n'

SGDISK_I2 = """Partition number 2
Partition GUID code: A19D880F-05FC-4D3B-A006-743F0F84911E (Linux RAID)
First sector: 2099200 (at 1024.0 MiB)
Last sector:  209715199 (at 100.0 GiB)
Partition size: 207616000 sectors (99.0 GiB)
"""

NEED = (209715199 + 1) * 512 + 1048576  # 107375230976

BASE = {
    ('mdadm', '--detail', '/dev/md0'): DETAIL_1M,
    ('lsblk', '-dno', 'PKNAME', '/dev/nvme0n1p2'): 'nvme0n1\n',
    ('lsblk', '-dno', 'PKNAME', '/dev/nvme0n1p1'): 'nvme0n1\n',
    ('findmnt', '-no', 'SOURCE', '/boot/efi'): '/dev/nvme0n1p1\n',
    ('lsblk', '-dno', 'TYPE', '/dev/nvme1n1'): 'disk\n',
    ('lsblk', '-dno', 'TRAN', '/dev/nvme1n1'): 'nvme\n',
    ('lsblk', '-no', 'NAME', '/dev/nvme1n1'): '/dev/nvme1n1\n',
    ('lsblk', '-no', 'MOUNTPOINTS', '/dev/nvme1n1'): '\n',
    ('wipefs', '-n', '/dev/nvme1n1'): '',
    ('blockdev', '--getsize64', '/dev/nvme1n1'): str(120 * 2**30) + '\n',
    ('blockdev', '--getsize64', '/dev/nvme0n1'): str(100 * 2**30) + '\n',
    ('blockdev', '--getss', '/dev/nvme0n1'): '512\n',
    ('blockdev', '--getss', '/dev/nvme1n1'): '512\n',
    ('sgdisk', '-i', '2', '/dev/nvme0n1'): SGDISK_I2,
}

DENY = [
    ('sgdisk', '-R'), ('sgdisk', '-G'), ('sgdisk', '-c'),
    ('partprobe',), ('mkfs.vfat',), ('mount',), ('umount',), ('cp', '-a'),
    ('mdadm', '--grow'), ('update-initramfs',),
    ('sh', '-c'), ('/usr/lib/grub/grub-multi-install',), ('efibootmgr', '-c'),
]


class FakeRun(object):
    """Maps exact commands (or ('prefix',) tuples) to canned output."""

    def __init__(self, mapping=None, deny=()):
        self.mapping = mapping or {}
        self.deny = [tuple(d) for d in deny]
        self.calls = []

    def __call__(self, cmd, check=True, merge_err=False, cwd=None, input_text=None, env=None):
        cmd = tuple(str(c) for c in cmd)
        self.calls.append(cmd)
        for d in self.deny:
            if cmd[:len(d)] == d:
                raise AssertionError('side-effect command executed: %s' % (cmd,))
        if cmd in self.mapping:
            v = self.mapping[cmd]
            if isinstance(v, Exception):
                raise v
            if isinstance(v, str):
                return common.Result(0, v, '')
            return v
        for k, v in self.mapping.items():
            if len(k) < len(cmd) and cmd[:len(k)] == k:
                if isinstance(v, Exception):
                    raise v
                if isinstance(v, str):
                    return common.Result(0, v, '')
                return v
        if check:
            raise common.CommandError(cmd, 1, '', 'not canned: %s' % (cmd,))
        return common.Result(1, '', '')


def run_amd(argv, fake, is_block=True, realpath=None, mib=False, euid=0):
    out, err = io.StringIO(), io.StringIO()
    ib = dict(side_effect=is_block) if callable(is_block) else dict(return_value=is_block)
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        with mock.patch('vlanit.add_mirror_disk.common.is_block', **ib), \
             mock.patch('vlanit.add_mirror_disk._realpath',
                        side_effect=realpath if realpath is not None else (lambda p: p)), \
             mock.patch('vlanit.add_mirror_disk._mib_has_data', return_value=mib):
            rc = amd.main(argv, euid=euid, run_fn=fake)
    return rc, out.getvalue(), err.getvalue()


class TestParseArgs(unittest.TestCase):
    def test_defaults_dry(self):
        o = amd.parse_args(['/dev/nvme1n1'])
        self.assertTrue(o.dry)
        self.assertFalse(o.wait)
        self.assertEqual(o.new, '/dev/nvme1n1')

    def test_flags(self):
        o = amd.parse_args(['--yes', '--wait', '/dev/nvme1n1'])
        self.assertFalse(o.dry)
        self.assertTrue(o.wait)
        o = amd.parse_args(['--dry-run', '--yes', '/dev/x'])  # last wins
        self.assertFalse(o.dry)
        o = amd.parse_args(['--yes', '--dry-run', '/dev/x'])
        self.assertTrue(o.dry)

    def test_usage_errors(self):
        with self.assertRaises(amd.UsageError):
            amd.parse_args([])
        with self.assertRaises(amd.UsageError):
            amd.parse_args(['--bogus', '/dev/x'])
        with self.assertRaises(amd.UsageError):
            amd.parse_args(['/notdev/x'])


class TestParseMdadmDetail(unittest.TestCase):
    def test_one_member(self):
        info = amd.parse_mdadm_detail(DETAIL_1M)
        self.assertEqual(info['level'], 'raid1')
        self.assertEqual(info['raid_devices'], '2')
        self.assertEqual(info['active'], ['/dev/nvme0n1p2'])

    def test_two_members(self):
        info = amd.parse_mdadm_detail(DETAIL_2M)
        self.assertEqual(len(info['active']), 2)

    def test_last_sector_and_need(self):
        self.assertEqual(amd.parse_last_sector(SGDISK_I2), 209715199)
        self.assertEqual(amd.needed_bytes(209715199, 512), NEED)


class TestMainGuards(unittest.TestCase):
    def test_usage_exit_2(self):
        rc, out, err = run_amd([], FakeRun())
        self.assertEqual(rc, 2)
        self.assertIn('missing disk argument', err)
        rc, out, err = run_amd(['--bogus', '/dev/x'], FakeRun())
        self.assertEqual(rc, 2)
        self.assertIn('unknown argument: --bogus', err)

    def test_root_required(self):
        rc, out, err = run_amd(['/dev/nvme1n1'], FakeRun(), euid=1000)
        self.assertEqual(rc, 1)
        self.assertIn('run as root', err)


class TestRefusals(unittest.TestCase):
    def check(self, mapping_overrides=None, is_block=True, realpath=None, mib=False, expect_sub=''):
        fake = FakeRun({**BASE, **(mapping_overrides or {})})
        rc, out, err = run_amd(['--dry-run', '/dev/nvme1n1'], fake,
                               is_block=is_block, realpath=realpath, mib=mib)
        self.assertEqual(rc, 1, err)
        self.assertIn('REFUSED: %s' % expect_sub, err)
        return out, err

    def test_md_not_found(self):
        self.check(is_block=False, expect_sub='/dev/md0 not found')

    def test_not_raid1(self):
        detail = DETAIL_1M.replace('Raid Level : raid1', 'Raid Level : raid5')
        self.check({('mdadm', '--detail', '/dev/md0'): detail},
                   expect_sub='/dev/md0 is raid5, expected raid1')

    def test_already_two_members(self):
        self.check({('mdadm', '--detail', '/dev/md0'): DETAIL_2M},
                   expect_sub='/dev/md0 already has 2 active members')

    def test_esp_not_mounted(self):
        self.check({('findmnt', '-no', 'SOURCE', '/boot/efi'): common.Result(1, '', '')},
                   expect_sub='/boot/efi is not mounted')

    def test_esp_not_on_disk_a(self):
        self.check({('lsblk', '-dno', 'PKNAME', '/dev/nvme0n1p1'): 'sda\n'},
                   expect_sub='/boot/efi (/dev/nvme0n1p1) is not on /dev/nvme0n1')

    def test_new_not_block(self):
        self.check(is_block=mock.Mock(side_effect=lambda p: p != '/dev/nvme1n1'),
                   expect_sub='/dev/nvme1n1 is not a block device')

    def test_not_whole_disk(self):
        self.check({('lsblk', '-dno', 'TYPE', '/dev/nvme1n1'): 'part\n'},
                   expect_sub='/dev/nvme1n1 is not a whole disk')

    def test_is_disk_a(self):
        self.check({('lsblk', '-dno', 'TYPE', '/dev/nvme0n1'): 'disk\n'},
                   realpath=lambda p: '/dev/nvme0n1',
                   expect_sub='/dev/nvme0n1 is disk A')

    def test_usb_disk(self):
        self.check({('lsblk', '-dno', 'TRAN', '/dev/nvme1n1'): 'usb\n'},
                   expect_sub='/dev/nvme1n1 is a USB disk')

    def test_has_partitions(self):
        self.check({('lsblk', '-no', 'NAME', '/dev/nvme1n1'): '/dev/nvme1n1\n/dev/nvme1n1p1\n'},
                   expect_sub='/dev/nvme1n1 has partitions: /dev/nvme1n1p1')

    def test_mounted(self):
        self.check({('lsblk', '-no', 'MOUNTPOINTS', '/dev/nvme1n1'): '/mnt/x\n'},
                   expect_sub='/dev/nvme1n1 is mounted')

    def test_signatures(self):
        self.check({('wipefs', '-n', '/dev/nvme1n1'): 'x\n/dev/nvme1n1: 0x1fe dos\n'},
                   expect_sub='/dev/nvme1n1 carries signatures: dos')

    def test_data_in_first_or_last_mib(self):
        self.check(mib=True,
                   expect_sub='/dev/nvme1n1 is not blank (data in the first or last MiB)')

    def test_too_small(self):
        self.check({('blockdev', '--getsize64', '/dev/nvme1n1'): str(NEED - 1) + '\n'},
                   expect_sub='/dev/nvme1n1 is too small: %d bytes, need at least %d (disk A is %d)'
                              % (NEED - 1, NEED, 100 * 2**30))

    def test_sector_size_differs(self):
        self.check({('blockdev', '--getss', '/dev/nvme1n1'): '4096\n'},
                   expect_sub='sector size differs from disk A')


class TestDryRunHappyPath(unittest.TestCase):
    def test_dry_run_has_no_side_effects(self):
        fake = FakeRun(dict(BASE), deny=DENY)
        rc, out, err = run_amd(['--dry-run', '/dev/nvme1n1'], fake)
        self.assertEqual(rc, 0, err)
        self.assertIn('DRY RUN: nothing will be changed (add --yes to apply)', out)
        self.assertIn('current: /dev/md0 raid1 raid-devices=2 member=/dev/nvme0n1p2 '
                      'disk A=/dev/nvme0n1 ESP A=/dev/nvme0n1p1', out)
        self.assertIn('[dry-run] sgdisk -R /dev/nvme1n1 /dev/nvme0n1', out)
        self.assertIn('[dry-run] sgdisk -G /dev/nvme1n1', out)
        self.assertIn('[dry-run] mdadm --grow /dev/md0 --raid-devices=2 --add /dev/nvme1n1p2', out)
        self.assertIn('rewrite ARRAY lines in /etc/mdadm/mdadm.conf', out)
        self.assertIn('grub-multi-install --target=x86_64-efi', out)
        self.assertIn("efibootmgr -c -d /dev/nvme1n1", out)
        self.assertIn('done. Test: power off, remove either disk', out)


if __name__ == '__main__':
    unittest.main()
