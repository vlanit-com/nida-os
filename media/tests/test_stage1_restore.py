"""Unit tests for vlanit.restore (port of stage1/restore.sh) — pure helpers plus
the interactive flow driven with a mocked run_fn and a scripted input_fn."""

import contextlib
import fcntl
import io
import logging
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py')))

from vlanit import common
from vlanit import restore


def R(rc=0, out='', err=''):
    return common.Result(rc, out, err)


class Bail(Exception):
    """Raised by a fake run_fn at 'reboot -f' so the flow halts in tests."""


class FakeRun(object):
    """cmd -> Result: exact-match table, longest-prefix fallback, udevadm serials."""

    def __init__(self, table=None, serials=None):
        self.table = table or {}
        self.serials = serials or {}
        self.calls = []

    def __call__(self, cmd, check=True, merge_err=False, cwd=None, input_text=None, env=None):
        cmd = [str(c) for c in cmd]
        self.calls.append(cmd)
        if cmd[:2] == ['reboot', '-f']:
            raise Bail()
        key = tuple(cmd)
        if key in self.table:
            v = self.table[key]
        else:
            hit = None
            for k, v in self.table.items():
                if len(k) < len(cmd) and cmd[:len(k)] == list(k):
                    if hit is None or len(k) > len(hit[0]):
                        hit = (k, v)
            v = hit[1] if hit else None
        if v is None:
            if cmd[0] == 'udevadm' and '--query=property' in cmd:
                dev = cmd[-1].split('=')[-1].replace('/dev/', '', 1)
                r = R(0, 'ID_SERIAL_SHORT=%s\n' % self.serials.get(dev, ''), '')
            else:
                r = R(0, '', '')
        else:
            r = v(cmd) if callable(v) else v
        if check and r.rc != 0:
            raise common.CommandError(cmd, r.rc, r.out, r.err)
        return r

    def called(self, *args):
        return [list(c) for c in self.calls if tuple(c[:len(args)]) == args]


class ScriptInput(object):
    def __init__(self, answers):
        self.answers = list(answers)
        self.prompts = []

    def __call__(self, prompt=''):
        self.prompts.append(prompt)
        if not self.answers:
            raise AssertionError('input() called too often: %r' % prompt)
        return self.answers.pop(0)


KEY = 'BOX-42'
US9_PART = '/dev/sdb2'
NV0, NV1 = '/dev/nvme0n1', '/dev/nvme1n1'


def table(us9_mnt, devs):
    t = {
        ('blkid', '-L', 'VLBOOT'): R(0, '/dev/sdb1\n'),
        ('lsblk', '-dno', 'PKNAME', '/dev/sdb1'): R(0, 'sdb\n'),
        ('blkid', '-L', 'US9'): R(0, US9_PART + '\n'),
        ('lsblk', '-dno', 'PKNAME', US9_PART): R(0, 'sdb\n'),
        ('mountpoint', '-q', us9_mnt): R(1),
        ('mount', '-t', 'exfat', '-o', 'ro', US9_PART, us9_mnt): R(0),
    }
    rows = ['/dev/sdb disk usb 1 32000000000 0',
            '/dev/sdb1 part usb 1 1048576 0',
            '/dev/sdb2 part usb 1 31998976 0']
    for d in devs:
        rows.append('%s disk nvme 0 512110190592 0' % d)
    t[('lsblk', '-dbnpo', 'NAME,TYPE,TRAN,RM,SIZE,RO')] = R(0, '\n'.join(rows) + '\n')
    return t


class RestoreCase(unittest.TestCase):
    def setUp(self):
        self.us9 = tempfile.mkdtemp(prefix='vl-us9-')
        self.addCleanup(shutil.rmtree, self.us9, True)
        p = mock.patch.object(restore, 'US9_MNT', self.us9)
        p.start()
        self.addCleanup(p.stop)
        p = mock.patch.object(common, 'machine_key', mock.Mock(return_value=KEY))
        p.start()
        self.addCleanup(p.stop)
        p = mock.patch('time.sleep', mock.Mock())
        p.start()
        self.addCleanup(p.stop)
        self.root = os.path.join(self.us9, 'VLANIT', 'images', KEY)
        os.makedirs(self.root)

    def write_backup_ok(self, disk_serial='SERA', image_name='win-old'):
        with open(os.path.join(self.root, 'backup.ok'), 'w') as f:
            f.write('status=ok\ndisk_serial=%s\nimage_name=%s\n' % (disk_serial, image_name))

    def run_main(self, run, answers):
        buf = io.StringIO()
        inp = ScriptInput(answers)
        bailed = []
        # setup_logging caches handlers per name; drop them so the banner logger
        # rebinds to the redirected stdout below instead of an earlier stream
        logging.getLogger('vlanit.vlanit-restore').handlers.clear()
        try:
            with contextlib.redirect_stdout(buf):
                rc = restore.main([], euid=0, run_fn=run, input_fn=inp)
        except Bail:
            rc = None
            bailed.append(True)
        return rc, buf.getvalue(), inp, bool(bailed)


class TestPickDisk(unittest.TestCase):
    SERS = {NV0: 'SERA', NV1: 'SERB'}

    def serial_of(self, d):
        return self.SERS[d]

    def test_match(self):
        self.assertEqual(restore.pick_disk([NV0, NV1], self.serial_of, 'SERB'), NV1)

    def test_no_match(self):
        self.assertEqual(restore.pick_disk([NV0], self.serial_of, 'NOPE'), '')

    def test_empty_want_picks_nothing(self):
        self.assertEqual(restore.pick_disk([NV0], self.serial_of, ''), '')

    def test_last_match_wins_like_the_bash_loop(self):
        sers = {NV0: 'SAME', NV1: 'SAME'}
        self.assertEqual(restore.pick_disk([NV0, NV1], lambda d: sers[d], 'SAME'), NV1)


class TestListImages(unittest.TestCase):
    def test_filters_ok_and_sorts(self):
        names = ['win-b', 'backup.ok', 'win-a', 'x.installed.ok']
        self.assertEqual(restore.list_images(names), ['win-a', 'win-b'])

    def test_only_markers_means_none(self):
        self.assertEqual(restore.list_images(['backup.ok']), [])


class TestFlow(RestoreCase):
    def test_happy_path_matches_disk_by_serial(self):
        self.write_backup_ok(disk_serial='SERA', image_name='win-old')
        os.makedirs(os.path.join(self.root, 'win-old'))
        os.makedirs(os.path.join(self.root, 'win-older'))
        run = FakeRun(table(self.us9, [NV0, NV1]), {NV0[5:]: 'SERA', NV1[5:]: 'SERB'})
        rc, out, inp, bailed = self.run_main(run, ['win-old', 'RESTORE', ''])
        self.assertTrue(bailed)
        self.assertIn('Images for this machine:\nwin-old\nwin-older\n', out)
        self.assertIn('Latest checked backup: win-old', out)
        self.assertEqual(inp.prompts, [
            'Type the image name to restore (empty = cancel): ',
            'Type RESTORE to erase %s and restore win-old: ' % NV0,
            'Press Enter to reboot ',
        ])
        ocs = run.called('ocs-sr')
        self.assertEqual(ocs, [['ocs-sr', '-b', '-nogui', '-g', 'auto', '-e1', 'auto', '-e2', '-r',
                                '-j2', '-k0', '-p', 'true', '-or', self.root, 'restoredisk',
                                'win-old', 'nvme0n1']])
        cmds = run.calls
        i_rw = cmds.index(['mount', '-t', 'exfat', '-o', 'rw', US9_PART, self.us9])
        self.assertEqual(cmds[i_rw - 1], ['umount', self.us9])
        self.assertEqual(cmds[i_rw + 1][:1], ['ocs-sr'])
        self.assertEqual(cmds[i_rw + 2][:2], ['umount', self.us9])

    def test_serial_match_picks_second_disk(self):
        self.write_backup_ok(disk_serial='SERB', image_name='win-old')
        os.makedirs(os.path.join(self.root, 'win-old'))
        run = FakeRun(table(self.us9, [NV0, NV1]), {NV0[5:]: 'SERA', NV1[5:]: 'SERB'})
        rc, out, inp, bailed = self.run_main(run, ['win-old', 'RESTORE', ''])
        self.assertTrue(bailed)
        self.assertIn('erase %s and restore win-old' % NV1, inp.prompts[1])
        self.assertEqual(run.called('ocs-sr')[0][-3:],
                         ['restoredisk', 'win-old', 'nvme1n1'])

    def test_no_backup_ok_falls_back_to_single_internal(self):
        os.makedirs(os.path.join(self.root, 'win-x'))
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        rc, out, inp, bailed = self.run_main(run, ['win-x', 'RESTORE', ''])
        self.assertTrue(bailed)
        self.assertEqual(run.called('ocs-sr')[0][-1], 'nvme0n1')

    def test_two_disks_without_serial_match_dies(self):
        self.write_backup_ok(disk_serial='NOPE')
        os.makedirs(os.path.join(self.root, 'win-old'))
        run = FakeRun(table(self.us9, [NV0, NV1]), {NV0[5:]: 'SERA', NV1[5:]: 'SERB'})
        rc, out, inp, bailed = self.run_main(run, ['win-old', 'RESTORE'])
        self.assertEqual(rc, 1)
        self.assertFalse(bailed)
        self.assertIn("internal disk not identified (backup.ok serial 'NOPE')", out)
        self.assertFalse(run.called('ocs-sr'))

    def test_no_images_dies(self):
        self.write_backup_ok()
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        rc, out, inp, bailed = self.run_main(run, ['', 'RESTORE'])
        self.assertEqual(rc, 1)
        self.assertIn('Images for this machine:\nnone\n', out)

    def test_cancel_empty_name(self):
        self.write_backup_ok()
        os.makedirs(os.path.join(self.root, 'win-old'))
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        rc, out, inp, bailed = self.run_main(run, [''])
        self.assertTrue(bailed)
        self.assertIn('cancelled\n', out)
        self.assertEqual(len(inp.prompts), 1)
        self.assertFalse(run.called('ocs-sr'))

    def test_cancel_unknown_image_name(self):
        self.write_backup_ok()
        os.makedirs(os.path.join(self.root, 'win-old'))
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        rc, out, inp, bailed = self.run_main(run, ['ghost'])
        self.assertTrue(bailed)
        self.assertIn('cancelled\n', out)
        self.assertFalse(run.called('ocs-sr'))

    def test_cancel_wrong_word(self):
        self.write_backup_ok()
        os.makedirs(os.path.join(self.root, 'win-old'))
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        rc, out, inp, bailed = self.run_main(run, ['win-old', 'restore'])
        self.assertTrue(bailed)
        self.assertIn('cancelled\n', out)
        self.assertFalse(run.called('ocs-sr'))

    def test_restore_failure_still_reboots(self):
        self.write_backup_ok()
        os.makedirs(os.path.join(self.root, 'win-old'))
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        run.table[('ocs-sr',)] = R(9, '', 'boom')
        rc, out, inp, bailed = self.run_main(run, ['win-old', 'RESTORE', ''])
        self.assertTrue(bailed)
        self.assertIn('Restore FAILED rc=9', out)
        self.assertEqual(inp.prompts[-1], 'Press Enter to reboot ')

    def test_us9_mount_failure_exits_one(self):
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        run.table[('mount', '-t', 'exfat', '-o', 'ro', US9_PART, self.us9)] = R(32, '', 'no')
        rc, out, inp, bailed = self.run_main(run, [])
        self.assertEqual(rc, 1)
        self.assertFalse(bailed)
        self.assertEqual(out, '')

    def test_vlboot_not_found_sleeps_and_exits(self):
        run = FakeRun(table(self.us9, [NV0]), {NV0[5:]: 'SERA'})
        run.table[('blkid', '-L', 'VLBOOT')] = R(1, '', '')
        rc, out, inp, bailed = self.run_main(run, [])
        self.assertEqual(rc, 1)
        self.assertIn('VLBOOT not found', out)


class TestMain(unittest.TestCase):
    def test_refuses_non_root_before_anything(self):
        run = mock.Mock()
        with mock.patch('sys.stderr', mock.Mock()):
            self.assertEqual(restore.main([], euid=1000, run_fn=run), 1)
        run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
