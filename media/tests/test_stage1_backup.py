"""Unit tests for vlanit.backup (port of stage1/backup.sh) — pure helpers plus
classification and flow driven through _backup/_space_check/_savedisk_and_check
with a mocked run_fn (no root, no hardware)."""

import datetime
import hashlib
import os
import shutil
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), '..', 'vlboot', 'vlanit', 'py')))

from vlanit import backup
from vlanit import common


def R(rc=0, out='', err=''):
    return common.Result(rc, out, err)


class Bail(Exception):
    """Raised by a fake run_fn at 'reboot -f' so stop()/finish() halt in tests."""


STICK = '/dev/sdb'
US9_PART = '/dev/sdb2'
TS = '20261115T120000Z'
ISO = '2026-11-15T12:00:00Z'
KEY = 'BOX-42'
SERIAL_RAW = 'SN-12345'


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


def stick_table(us9_mnt):
    return {
        ('blkid', '-L', 'VLBOOT'): R(0, STICK + '1\n'),
        ('lsblk', '-dno', 'PKNAME', STICK + '1'): R(0, 'sdb\n'),
        ('blkid', '-L', 'US9'): R(0, US9_PART + '\n'),
        ('lsblk', '-dno', 'PKNAME', US9_PART): R(0, 'sdb\n'),
        ('lsblk', '-dno', 'TRAN', STICK): R(0, 'usb\n'),
        ('mountpoint', '-q', us9_mnt): R(0),
    }


def internal_rows(devs):
    rows = ['%s disk usb 1 32000000000 0' % STICK,
            '%s1 part usb 1 1048576 0' % STICK,
            '%s2 part usb 1 31998976 0' % STICK]
    for d in devs:
        rows.append('%s disk nvme 0 512110190592 0' % d)
    return R(0, '\n'.join(rows) + '\n')


def classify_disk(run, dev, kind):
    """Canned disk kind probes: windows / blank / other."""
    if kind == 'windows':
        run.table[('lsblk', '-lnpo', 'FSTYPE,PARTTYPE', dev)] = R(0, 'ntfs\n')
    elif kind == 'blank':
        run.table[('lsblk', '-lnpo', 'FSTYPE,PARTTYPE', dev)] = R(0, '')
        run.table[('lsblk', '-lnpo', 'TYPE', dev)] = R(0, 'disk\n')
        run.table[('wipefs', '-n', dev)] = R(0, 'OFFSET              UUID\n')
    else:
        run.table[('lsblk', '-lnpo', 'FSTYPE,PARTTYPE', dev)] = R(0, 'ext4\n')
        run.table[('lsblk', '-lnpo', 'TYPE', dev)] = R(0, 'disk\npart\n')
    run.table[('lsblk', '-dbno', 'SIZE', dev)] = R(0, '512110190592\n')
    run.table[('lsblk', '-dno', 'MODEL', dev)] = R(0, 'NVME MODEL  \n')


def windows_partitions(run, dev, *parts):
    run.table[('lsblk', '-lnpo', 'NAME,TYPE', dev)] = R(0, ''.join(p + ' part\n' for p in parts))
    for p in parts:
        run.table[('blkid', '-o', 'value', '-s', 'TYPE', p)] = R(0, 'ntfs\n')
        run.table[('ntfsinfo', '-m', p)] = R(0, 'Volume Flags: 0x0000\n')
        run.table[('lsblk', '-bno', 'SIZE', p)] = R(0, '107374182400\n')


def df_free(run, us9_mnt, free):
    run.table[('df', '-B1', '--output=avail', us9_mnt)] = R(0, 'Avail\n%d\n' % free)


class BackupCase(unittest.TestCase):
    """Shared patching: tmp US9/VLBOOT mounts, canned DMI, fixed clock, Mock log."""

    DMI = {'product_uuid': '11111111-2222-3333-4444-555555555555',
           'sys_vendor': 'TestVendor',
           'product_name': 'TestBox',
           'board_name': 'TestBoard',
           'bios_version': '1.0',
           'bios_date': '10/09/2026'}

    def setUp(self):
        self.us9 = tempfile.mkdtemp(prefix='vl-us9-')
        self.vlboot = tempfile.mkdtemp(prefix='vl-boot-')
        self.ntfs = os.path.join(self.us9, 'vlntfs-mnt')
        self.addCleanup(shutil.rmtree, self.us9, True)
        self.addCleanup(shutil.rmtree, self.vlboot, True)
        for target, attr, val in ((backup, 'US9_MNT', self.us9),
                                  (backup, 'VLBOOT_MNT', self.vlboot),
                                  (backup, 'MSDM_TABLE', os.path.join(self.us9, 'no-msdm')),
                                  (backup, 'NTFS_MNT', self.ntfs),
                                  (backup, 'read_bytes_at', mock.Mock(return_value=b'')),
                                  (backup, 'read_dmi', mock.Mock(side_effect=lambda n, d=None: self.DMI.get(n, ''))),
                                  (backup, 'system_serial_raw', mock.Mock(return_value=SERIAL_RAW)),
                                  (common, 'machine_key', mock.Mock(return_value=KEY)),
                                  (common, 'iso_utc', mock.Mock(return_value=ISO)),
                                  (backup.time, 'sleep', mock.Mock())):
            p = mock.patch.object(target, attr, new=val)
            p.start()
            self.addCleanup(p.stop)
        self.log = mock.Mock()
        self.ctx = backup.Ctx(TS, 180, self.log, '/nonexistent/vlanit-stage1.log')

    def make_run(self, devs, kinds, serials):
        run = FakeRun(stick_table(self.us9), serials)
        run.table[('lsblk', '-dbnpo', 'NAME,TYPE,TRAN,RM,SIZE,RO')] = internal_rows(devs)
        for d, k in zip(devs, kinds):
            classify_disk(run, d, k)
        return run


class TestClassify(BackupCase):
    def test_image_branches(self):
        self.assertEqual(backup.classify(1, 1, 0), 'image')
        self.assertEqual(backup.classify(2, 1, 1), 'image')

    def test_blank_branches(self):
        self.assertEqual(backup.classify(1, 0, 1), 'blank-single')
        self.assertEqual(backup.classify(2, 0, 2), 'blank-pair')

    def test_both_windows_stop(self):
        with self.assertRaises(backup.Stopped) as cm:
            backup.classify(2, 2, 0, win=('/dev/nvme0n1', '/dev/nvme1n1'))
        self.assertEqual(cm.exception.reason, 'both internal disks hold Windows')
        self.assertIn('Windows on: /dev/nvme0n1 /dev/nvme1n1', cm.exception.details[0])

    def test_unidentified_stop(self):
        for counts in ((0, 0, 0), (1, 0, 0), (3, 2, 1), (2, 0, 1)):
            with self.assertRaises(backup.Stopped) as cm:
                backup.classify(*counts, cands=('/dev/sda',))
            self.assertEqual(cm.exception.reason, 'internal disks not identified')

    def test_unidentified_details(self):
        try:
            backup.classify(2, 0, 1, cands=('/dev/nvme0n1', '/dev/nvme1n1'))
        except backup.Stopped as s:
            self.assertEqual(s.details, ['internal disk candidates (2): /dev/nvme0n1 /dev/nvme1n1',
                                         'Expected one or two internal disks, each Windows or blank.'])


class TestMsdm(BackupCase):
    KEY29 = b'AAAAA-BBBBB-CCCCC-DDDDD-EEEEE'

    def raw(self, key=KEY29, pad=b'\x00'):
        return pad * 56 + key

    def test_extracts_29_chars_at_56(self):
        self.assertEqual(backup.msdm_key(self.raw()), 'AAAAA-BBBBB-CCCCC-DDDDD-EEEEE')

    def test_filters_non_alnum_dash(self):
        # tr -cd 'A-Z0-9-' DROPS invalid bytes, so the key is shorter than 29
        raw = b'X' * 56 + b'aaaAA-BB!BB-CCCCC-DDDDD-EEEEEzz'[:29]
        key = backup.msdm_key(raw)
        self.assertEqual(key, 'AA-BBBB-CCCCC-DDDDD-EEEEE')
        self.assertTrue(all(c in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-' for c in key))
        self.assertTrue(key.startswith('AA'))

    def test_short_table_yields_short_key(self):
        self.assertEqual(backup.msdm_key(b'\x00' * 60), '')

    def test_status(self):
        self.assertEqual(backup.msdm_status('AAAAA-BBBBB-CCCCC-DDDDD-EEEEE'), 'present')
        self.assertEqual(backup.msdm_status('AAAAA-BBBBB-CCCCC-DDDDD-EEEE'), 'present_unparsed')
        self.assertEqual(backup.msdm_status(''), 'present_unparsed')


class TestPartitionParsers(BackupCase):
    def test_parse_partitions(self):
        text = '/dev/nvme0n1 disk\n/dev/nvme0n1p1 part\n/dev/nvme0n1p2 part\n'
        self.assertEqual(backup.parse_partitions(text), ['/dev/nvme0n1p1', '/dev/nvme0n1p2'])
        self.assertEqual(backup.parse_partitions('/dev/sda disk\n'), [])

    def test_bitlocker_sig(self):
        self.assertTrue(backup.is_bitlocker(b'-FVE-FS-'))
        self.assertTrue(backup.is_bitlocker(b'-\x00FVE-FS-'))
        self.assertFalse(backup.is_bitlocker(b'NTFS    '))
        self.assertFalse(backup.is_bitlocker(b''))

    def test_ntfs_flags(self):
        self.assertEqual(backup.ntfs_flags('Volume Flags: 0x0000\n'), '0x0000')
        self.assertEqual(backup.ntfs_flags('x y Volume Flags:   dirty\n'), 'dirty')
        self.assertEqual(backup.ntfs_flags('no flags here\n'), '')

    def test_hiberfil_magic(self):
        self.assertEqual(backup.hiberfil_magic(b'hibr'), 'hibr')
        self.assertEqual(backup.hiberfil_magic(b'HIBR\x00'), 'hibr')
        self.assertEqual(backup.hiberfil_magic(b'rawd'), 'rawd')


class TestCheckPartition(BackupCase):
    P = '/dev/nvme0n1p1'

    def test_ntfs_clean(self):
        line, stops = backup.check_partition(self.P, 'ntfs', False, '0x0000', True, None)
        self.assertEqual(line, "/dev/nvme0n1p1 fs=ntfs bitlocker=no ntfs_flags='0x0000' hiberfil=absent")
        self.assertEqual(stops, [])

    def test_bitlocker(self):
        line, stops = backup.check_partition(self.P, 'ntfs', True, '0x0000', True, None)
        self.assertIn('bitlocker=yes', line)
        self.assertEqual(stops, [backup.BITLOCKER_STOP % self.P])

    def test_ntfs_dirty(self):
        line, stops = backup.check_partition(self.P, 'ntfs', False, 'dirty', True, None)
        self.assertIn("ntfs_flags='dirty'", line)
        self.assertEqual(stops, [backup.NTFS_DIRTY_STOP % self.P])

    def test_hibernated(self):
        line, stops = backup.check_partition(self.P, 'ntfs', False, '0x0000', True, 'hibr')
        self.assertIn("hiberfil=present magic='hibr'", line)
        self.assertEqual(stops, [backup.HIBERFIL_STOP % self.P])

    def test_ro_mount_failed(self):
        line, stops = backup.check_partition(self.P, 'ntfs', False, '0x0000', False, None)
        self.assertIn('ro_mount=failed', line)
        self.assertEqual(stops, [backup.RO_MOUNT_STOP % self.P])

    def test_fs_none_line(self):
        line, stops = backup.check_partition(self.P, '', False, '', True, None)
        self.assertEqual(line, '/dev/nvme0n1p1 fs=none bitlocker=no')
        self.assertEqual(stops, [])


class TestTextGenerators(BackupCase):
    def test_blank_ok_text_matches_bash(self):
        self.assertEqual(backup.blank_ok_text('blank-pair', KEY, SERIAL_RAW, '/dev/nvme0n1',
                                              'SERA', 'NVME MODEL', '512110190592', 'SERB', ISO),
                         'status=ok\n'
                         'check=blank\n'
                         'mode=blank-pair\n'
                         'machine_key=BOX-42\n'
                         'system_serial=SN-12345\n'
                         'disk_dev=/dev/nvme0n1\n'
                         'disk_serial=SERA\n'
                         'disk_model=NVME MODEL\n'
                         'disk_bytes=512110190592\n'
                         'second_disk_serial=SERB\n'
                         'finished=2026-11-15T12:00:00Z\n')

    def test_image_ok_text_matches_bash(self):
        sha = 'aa  ./disk\nbb  ./sda1.ntfs.gz\n'
        txt = backup.image_ok_text(KEY, SERIAL_RAW, '/dev/nvme0n1', 'SERA', 'NVME MODEL',
                                   '512110190592', '', 'win-x', 12345, ISO, ISO, '1.2.3', sha)
        self.assertEqual(txt,
                         'status=ok\n'
                         'check=passed\n'
                         'mode=image\n'
                         'machine_key=BOX-42\n'
                         'system_serial=SN-12345\n'
                         'disk_dev=/dev/nvme0n1\n'
                         'disk_serial=SERA\n'
                         'disk_model=NVME MODEL\n'
                         'disk_bytes=512110190592\n'
                         'second_disk_serial=\n'
                         'image_name=win-x\n'
                         'image_dir=VLANIT/images/BOX-42/win-x\n'
                         'image_bytes=12345\n'
                         'started=2026-11-15T12:00:00Z\n'
                         'finished=2026-11-15T12:00:00Z\n'
                         'clonezilla=1.2.3\n'
                         'sha256_begin\n'
                         'aa  ./disk\n'
                         'bb  ./sda1.ntfs.gz\n'
                         'sha256_end\n')

    def test_image_ok_text_empty_sha(self):
        txt = backup.image_ok_text(KEY, SERIAL_RAW, '/dev/nvme0n1', 'SERA', 'M', '1', '', 'n',
                                   0, ISO, ISO, '', '')
        self.assertIn('sha256_begin\nsha256_end\n', txt)

    def test_sha256sums_text_sorted(self):
        pairs = [('./b', 'hb'), ('./a', 'ha')]
        self.assertEqual(backup.sha256sums_text(pairs), 'ha  ./a\nhb  ./b\n')
        self.assertEqual(backup.sha256sums_text([]), '')

    def test_hint_text(self):
        self.assertEqual(backup.hint_text('win-x', 'SERA', ISO),
                         'image=win-x\ndisk_serial=SERA\nfinished=2026-11-15T12:00:00Z\n')

    def test_stopped_text_with_and_without_details(self):
        self.assertEqual(backup.stopped_text(TS, 'why', ['one', 'two']),
                         'stage=1\ntime=%s\nreason=why\none\ntwo\n' % TS)
        # bash 'printf %s\n "$@"' prints one empty line when there are no details
        self.assertEqual(backup.stopped_text(TS, 'why', []),
                         'stage=1\ntime=%s\nreason=why\n\n' % TS)

    def test_hold_text(self):
        self.assertEqual(backup.hold_text(TS, 'why', ['d1']),
                         'stage 1 stopped %s: why\nd1\n' % TS)

    def test_image_name(self):
        dt = datetime.datetime(2026, 11, 15, 12, 0, tzinfo=datetime.timezone.utc)
        self.assertEqual(backup.image_name(dt), 'win-20261115-1200')

    def test_parse_bootcurrent(self):
        self.assertEqual(backup.parse_bootcurrent('BootCurrent: 0001\nBootOrder: 0001,0002\n'), '0001')
        self.assertEqual(backup.parse_bootcurrent('BootOrder: 0001\n'), '')

    def test_space_need(self):
        self.assertEqual(backup.space_need(107374182400), 53687091200)
        self.assertEqual(backup.space_need(1), 0)


class TestStoppedAndFinishMarkers(BackupCase):
    def test_stop_writes_us9_and_vlboot(self):
        facts = os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS)
        os.makedirs(facts)
        self.ctx.key = KEY
        self.ctx.facts = facts
        state = os.path.join(self.vlboot, 'vlanit', 'state')
        os.makedirs(state)
        with open(os.path.join(state, KEY + '.hold'), 'w') as f:
            f.write('old hold\n')
        run = FakeRun()
        with self.assertRaises(Bail):
            backup.stop(self.ctx, run, 'VLBOOT partition not found', [])
        stopped = open(os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'STAGE1_STOPPED_%s.txt' % TS)).read()
        self.assertEqual(stopped, 'stage=1\ntime=%s\nreason=VLBOOT partition not found\n\n' % TS)
        hold = open(os.path.join(state, KEY + '.hold')).read()
        self.assertEqual(hold, 'stage 1 stopped %s: VLBOOT partition not found\n\n' % TS)
        self.assertTrue(run.called('umount', self.us9))
        self.assertTrue(run.called('reboot', '-f'))

    def test_stop_unknown_key_uses_unknown_dir(self):
        self.ctx.key = ''
        self.ctx.facts = ''
        run = FakeRun()
        with self.assertRaises(Bail):
            backup.stop(self.ctx, run, 'reason x', ['d'])
        self.assertTrue(os.path.isfile(os.path.join(self.us9, 'VLANIT', 'machines', 'unknown',
                                                    'STAGE1_STOPPED_%s.txt' % TS)))
        # no key -> no VLBOOT hold
        self.assertFalse(os.path.exists(os.path.join(self.vlboot, 'vlanit')))

    def test_finish_writes_hint_and_clears_markers(self):
        facts = os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS)
        os.makedirs(facts)
        state = os.path.join(self.vlboot, 'vlanit', 'state')
        os.makedirs(state)
        for suffix in ('.hold', '.installed'):
            with open(os.path.join(state, KEY + suffix), 'w') as f:
                f.write('x')
        self.ctx.key = KEY
        self.ctx.facts = facts
        self.ctx.mode = 'image'
        self.ctx.dser = 'SERA'
        self.ctx.root = os.path.join(self.us9, 'images', KEY)
        # ('efibootmgr',) is the no-arg probe; the -n call writes its (empty here)
        # output to bootnext.txt, mirroring `efibootmgr -n N > bootnext.txt 2>&1`
        run = FakeRun({('efibootmgr',): R(0, 'BootCurrent: 0007\nBootOrder: 0007\n'),
                       ('efibootmgr', '-n', '0007'): R(0, '')})
        with self.assertRaises(Bail):
            backup.finish(self.ctx, run, 'win-x', 'done line', ISO)
        self.assertEqual(open(os.path.join(state, KEY + '.backup-ok')).read(),
                         backup.hint_text('win-x', 'SERA', ISO))
        self.assertFalse(os.path.exists(os.path.join(state, KEY + '.hold')))
        self.assertFalse(os.path.exists(os.path.join(state, KEY + '.installed')))
        self.assertTrue(run.called('efibootmgr', '-n', '0007'))
        self.assertEqual(open(os.path.join(facts, 'bootnext.txt')).read(), '')

    def test_finish_ro_vlboot_warns_and_skips_hint(self):
        self.ctx.key = KEY
        self.ctx.mode = 'blank-single'
        self.ctx.dser = 'SERA'
        run = FakeRun({('mount', '-o', 'remount,rw', self.vlboot): R(1, '', 'ro')})
        with self.assertRaises(Bail):
            backup.finish(self.ctx, run, 'blank-single', 'done', ISO)
        self.assertFalse(os.path.exists(os.path.join(self.vlboot, 'vlanit')))
        self.assertTrue(self.log.info.called)


class TestBackupFlow(BackupCase):
    """Drive _backup end to end with a mocked run_fn for every issue-404 branch."""

    NV0, NV1 = '/dev/nvme0n1', '/dev/nvme1n1'

    def run_backup(self, run):
        with self.assertRaises(Bail):
            backup._backup(self.ctx, run)

    def test_blank_pair_records_mode_and_serials(self):
        run = self.make_run([self.NV0, self.NV1], ['blank', 'blank'],
                            {'nvme0n1': 'SERA', 'nvme1n1': 'SERB'})
        fin = mock.Mock(side_effect=Bail())
        with mock.patch.object(backup, 'finish', fin):
            with self.assertRaises(Bail):
                backup._backup(self.ctx, run)
        self.assertEqual(self.ctx.mode, 'blank-pair')
        self.assertEqual((self.ctx.disk, self.ctx.disk_b), (self.NV0, self.NV1))
        ok = open(os.path.join(self.us9, 'VLANIT', 'images', KEY, 'backup.ok')).read()
        self.assertEqual(ok, backup.blank_ok_text('blank-pair', KEY, SERIAL_RAW, self.NV0,
                                                  'SERA', 'NVME MODEL', '512110190592', 'SERB', ISO))
        name, done_line, finished = fin.call_args[0][2], fin.call_args[0][3], fin.call_args[0][4]
        self.assertEqual(name, 'blank-pair')
        self.assertEqual(done_line, 'no Windows found, blank-pair recorded (disk A SERA, disk B SERB).')
        self.assertEqual(finished, ISO)
        # nothing imaged
        self.assertFalse(run.called('ocs-sr'))

    def test_blank_single(self):
        run = self.make_run([self.NV0], ['blank'], {'nvme0n1': 'SERA'})
        fin = mock.Mock(side_effect=Bail())
        with mock.patch.object(backup, 'finish', fin):
            with self.assertRaises(Bail):
                backup._backup(self.ctx, run)
        self.assertEqual(self.ctx.mode, 'blank-single')
        self.assertEqual(self.ctx.disk, self.NV0)
        self.assertEqual(self.ctx.disk_b, '')
        ok = open(os.path.join(self.us9, 'VLANIT', 'images', KEY, 'backup.ok')).read()
        self.assertEqual(ok, backup.blank_ok_text('blank-single', KEY, SERIAL_RAW, self.NV0,
                                                  'SERA', 'NVME MODEL', '512110190592', '', ISO))

    def test_image_mode_full_flow(self):
        run = self.make_run([self.NV0], ['windows'], {'nvme0n1': 'SERA'})
        windows_partitions(run, self.NV0, self.NV0 + 'p1', self.NV0 + 'p2')
        df_free(run, self.us9, 900000000000)
        root = os.path.join(self.us9, 'VLANIT', 'images', KEY)
        img = os.path.join(root, 'win-test1')
        os.makedirs(img)
        with open(os.path.join(img, 'disk'), 'w') as f:
            f.write('nvme0n1\n')
        data = b'CLONEZILLA-DATA'
        with open(os.path.join(img, 'sda1.ntfs-ptcl-img.gz'), 'wb') as f:
            f.write(data)
        os.makedirs(os.path.join(self.vlboot, 'live'))
        with open(os.path.join(self.vlboot, 'live', 'Clonezilla-Live-Version'), 'w') as f:
            f.write('1.2.3-resolute\nmore\n')
        state = os.path.join(self.vlboot, 'vlanit', 'state')
        os.makedirs(state)
        for suffix in ('.hold', '.installed'):
            with open(os.path.join(state, KEY + suffix), 'w') as f:
                f.write('x')
        run.table[('ocs-chkimg', '-b', '-or', root, 'win-test1')] = R(0, 'check ok\n')
        with mock.patch.object(backup, 'image_name', return_value='win-test1'):
            self.run_backup(run)
        self.assertEqual(self.ctx.mode, 'image')
        ocs = run.called('ocs-sr')[0]
        self.assertEqual(ocs, ['ocs-sr', '-b', '-nogui', '-q2', '-j2', '-z9p', '-i', '0', '-sfsck',
                               '-senc', '-gs', '-p', 'true', '-or', root, 'savedisk', 'win-test1', 'nvme0n1'])
        self.assertTrue(run.called('ocs-chkimg', '-b', '-or', root, 'win-test1'))
        # SHA256SUMS: hashes of ./disk and ./sda1.ntfs-ptcl-img.gz (sorted), sha256sum format
        sha = ('%s  ./disk\n%s  ./sda1.ntfs-ptcl-img.gz\n'
               % (hashlib.sha256(b'nvme0n1\n').hexdigest(), hashlib.sha256(data).hexdigest()))
        self.assertEqual(open(os.path.join(img, 'SHA256SUMS')).read(), sha)
        img_bytes = (len(b'nvme0n1\n') + len(data) + len(sha))
        ok = open(os.path.join(root, 'backup.ok')).read()
        self.assertEqual(ok, backup.image_ok_text(KEY, SERIAL_RAW, self.NV0, 'SERA', 'NVME MODEL',
                                                  '512110190592', '', 'win-test1', img_bytes, ISO, ISO,
                                                  '1.2.3-resolute', sha))
        # GRUB hint + markers cleared
        self.assertEqual(open(os.path.join(state, KEY + '.backup-ok')).read(),
                         backup.hint_text('win-test1', 'SERA', ISO))
        self.assertFalse(os.path.exists(os.path.join(state, KEY + '.hold')))
        self.assertFalse(os.path.exists(os.path.join(state, KEY + '.installed')))
        # candidates file records the classification
        dc = open(os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS, 'disk-candidates.txt')).read()
        self.assertIn('windows=/dev/nvme0n1\nblank=\nother=\n', dc)

    def test_image_mode_with_second_blank_disk(self):
        run = self.make_run([self.NV0, self.NV1], ['windows', 'blank'],
                            {'nvme0n1': 'SERA', 'nvme1n1': 'SERB'})
        windows_partitions(run, self.NV0, self.NV0 + 'p1')
        df_free(run, self.us9, 90000000000)
        run.table[('ocs-sr',)] = R(1, '', 'fail')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(self.ctx.mode, 'image')
        self.assertEqual((self.ctx.disk, self.ctx.disk_b), (self.NV0, self.NV1))
        self.assertEqual(self.ctx.dser_b, 'SERB')
        self.assertIn('Clonezilla savedisk failed (rc=1)', cm.exception.reason)

    def test_other_disk_stops(self):
        run = self.make_run([self.NV0], ['other'], {'nvme0n1': 'SERA'})
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'a disk holds data that is not Windows: /dev/nvme0n1')
        self.assertEqual(cm.exception.details[0], 'Windows on: none; blank: none')
        self.assertIn('The stick never erases such a disk', cm.exception.details[1])

    def test_both_windows_stop_through_flow(self):
        run = self.make_run([self.NV0, self.NV1], ['windows', 'windows'],
                            {'nvme0n1': 'SERA', 'nvme1n1': 'SERB'})
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'both internal disks hold Windows')

    def test_three_disks_stop_through_flow(self):
        nv2 = '/dev/nvme2n1'
        run = self.make_run([self.NV0, self.NV1, nv2], ['windows', 'windows', 'blank'],
                            {'nvme0n1': 'SERA', 'nvme1n1': 'SERB', 'nvme2n1': 'SERC'})
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'internal disks not identified')
        self.assertIn('internal disk candidates (3)', cm.exception.details[0])

    def test_no_serial_stops(self):
        run = self.make_run([self.NV0], ['windows'], {'nvme0n1': ''})
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'internal disk /dev/nvme0n1 has no serial number')

    def test_second_disk_no_serial_stops_after_facts(self):
        run = self.make_run([self.NV0, self.NV1], ['windows', 'blank'],
                            {'nvme0n1': 'SERA', 'nvme1n1': ''})
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'second disk /dev/nvme1n1 has no serial number')
        # facts were gathered before the stop
        self.assertTrue(os.path.isdir(os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS)))

    def test_vlboot_missing(self):
        run = FakeRun({}, {})
        run.table[('blkid', '-L', 'VLBOOT')] = R(1, '', '')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'VLBOOT partition not found')

    def test_us9_missing(self):
        run = FakeRun(stick_table(self.us9), {})
        run.table[('blkid', '-L', 'US9')] = R(1, '', '')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'US9 data partition not found')
        self.assertEqual(cm.exception.details, ['Is the Netac stick plugged in?'])

    def test_us9_not_on_stick(self):
        run = FakeRun(stick_table(self.us9), {})
        run.table[('blkid', '-L', 'US9')] = R(0, '/dev/sdc1\n')
        run.table[('lsblk', '-dno', 'PKNAME', '/dev/sdc1')] = R(0, 'sdc\n')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'US9 is not on the boot stick')
        self.assertEqual(cm.exception.details, ['US9=/dev/sdc1 stick=/dev/sdb'])

    def test_us9_mount_failure(self):
        run = FakeRun(stick_table(self.us9), {})
        run.table[('mountpoint', '-q', self.us9)] = R(1)
        run.table[('mount', '-t', 'exfat', '-o', 'rw,noatime', US9_PART, self.us9)] = R(32, '', 'boom')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'cannot mount US9 (/dev/sdb2)')

    def test_not_enough_space(self):
        run = self.make_run([self.NV0], ['windows'], {'nvme0n1': 'SERA'})
        windows_partitions(run, self.NV0, self.NV0 + 'p1', self.NV0 + 'p2')
        # used = 2 * 107374182400, need = used/2 = 107374182400; free == need -> stop
        df_free(run, self.us9, 107374182400)
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'not enough space on US9')
        self.assertEqual(cm.exception.details, ['free=107374182400 need about 107374182400'])

    def _windows_run_for_checks(self):
        run = self.make_run([self.NV0], ['windows'], {'nvme0n1': 'SERA'})
        windows_partitions(run, self.NV0, self.NV0 + 'p1')
        df_free(run, self.us9, 90000000000)
        return run

    def test_bitlocker_stop(self):
        run = self._windows_run_for_checks()
        rb = mock.Mock(return_value=b'-FVE-FS-')
        with mock.patch.object(backup, 'read_bytes_at', rb):
            with self.assertRaises(backup.Stopped) as cm:
                backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'Windows is not ready for imaging')
        self.assertEqual(cm.exception.details, [backup.BITLOCKER_STOP % (self.NV0 + 'p1')])
        pc = open(os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS, 'partition-checks.txt')).read()
        self.assertIn('bitlocker=yes', pc)

    def test_ntfs_dirty_stop(self):
        run = self._windows_run_for_checks()
        run.table[('ntfsinfo', '-m', self.NV0 + 'p1')] = R(0, 'Volume Flags: Dirty\n')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.details, [backup.NTFS_DIRTY_STOP % (self.NV0 + 'p1')])

    def test_hibernated_stop(self):
        run = self._windows_run_for_checks()
        os.makedirs(self.ntfs)
        with open(os.path.join(self.ntfs, 'hiberfil.sys'), 'wb') as f:
            f.write(b'hibr-rest')
        def rb(path, offset, count):
            return b'hibr' if path.endswith('hiberfil.sys') else b''
        with mock.patch.object(backup, 'read_bytes_at', side_effect=rb):
            with self.assertRaises(backup.Stopped) as cm:
                backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.details, [backup.HIBERFIL_STOP % (self.NV0 + 'p1')])
        pc = open(os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS, 'partition-checks.txt')).read()
        self.assertIn("hiberfil=present magic='hibr'", pc)

    def test_ro_mount_failed_stop(self):
        run = self._windows_run_for_checks()
        run.table[('ntfs-3g', '-o', 'ro,norecover', self.NV0 + 'p1', self.ntfs)] = R(1, '', 'unclean')
        with self.assertRaises(backup.Stopped) as cm:
            backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.details, [backup.RO_MOUNT_STOP % (self.NV0 + 'p1')])
        pc = open(os.path.join(self.us9, 'VLANIT', 'machines', KEY, 'facts-' + TS, 'partition-checks.txt')).read()
        self.assertIn('ro_mount=failed', pc)

    def test_savedisk_metadata_mismatch(self):
        run = self._windows_run_for_checks()
        root = os.path.join(self.us9, 'VLANIT', 'images', KEY)
        img = os.path.join(root, 'win-test1')
        os.makedirs(img)
        with open(os.path.join(img, 'disk'), 'w') as f:
            f.write('sda\n')
        run.table[('ocs-sr',)] = R(0)
        with mock.patch.object(backup, 'image_name', return_value='win-test1'):
            with self.assertRaises(backup.Stopped) as cm:
                backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'image metadata does not name /dev/nvme0n1')

    def test_chkimg_failure(self):
        run = self._windows_run_for_checks()
        root = os.path.join(self.us9, 'VLANIT', 'images', KEY)
        img = os.path.join(root, 'win-test1')
        os.makedirs(img)
        with open(os.path.join(img, 'disk'), 'w') as f:
            f.write('nvme0n1\n')
        run.table[('ocs-chkimg', '-b', '-or', root, 'win-test1')] = R(1, 'broken image\n')
        with mock.patch.object(backup, 'image_name', return_value='win-test1'):
            with self.assertRaises(backup.Stopped) as cm:
                backup._backup(self.ctx, run)
        self.assertIn('Clonezilla image check FAILED (rc=1)', cm.exception.reason)

    def test_chkimg_broken_output(self):
        run = self._windows_run_for_checks()
        root = os.path.join(self.us9, 'VLANIT', 'images', KEY)
        img = os.path.join(root, 'win-test1')
        os.makedirs(img)
        with open(os.path.join(img, 'disk'), 'w') as f:
            f.write('nvme0n1\n')
        run.table[('ocs-chkimg', '-b', '-or', root, 'win-test1')] = R(0, 'image is broken!\n')
        with mock.patch.object(backup, 'image_name', return_value='win-test1'):
            with self.assertRaises(backup.Stopped) as cm:
                backup._backup(self.ctx, run)
        self.assertEqual(cm.exception.reason, 'image check reported a broken or failed image')


class TestMain(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='vl-lock-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        p = mock.patch.object(backup, 'LOCK_PATH', os.path.join(self.tmp, 'vlanit-stage1.lock'))
        p.start()
        self.addCleanup(p.stop)
        p = mock.patch.object(common, 'setup_logging', mock.Mock(return_value=mock.Mock()))
        p.start()
        self.addCleanup(p.stop)

    def test_refuses_non_root_before_anything(self):
        run = mock.Mock()
        with mock.patch('sys.stderr', mock.Mock()):
            self.assertEqual(backup.main([], euid=1000, run_fn=run), 1)
        run.assert_not_called()

    def test_root_proceeds_to_backup(self):
        run = mock.Mock(side_effect=Bail())
        with mock.patch('sys.stderr', mock.Mock()):
            with self.assertRaises(Bail):
                backup.main([], euid=0, run_fn=run)

    def test_second_instance_exits_zero(self):
        import fcntl
        lock = open(os.path.join(self.tmp, 'vlanit-stage1.lock'), 'w')
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        run = mock.Mock()
        self.assertEqual(backup.main([], euid=0, run_fn=run), 0)
        run.assert_not_called()


if __name__ == '__main__':
    unittest.main()
