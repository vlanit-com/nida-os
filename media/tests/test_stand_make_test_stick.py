import hashlib
import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_test_stick as mts


class FakeRunner:
    """Records commands; canned stdout for hdiutil attach / diskutil info."""

    def __init__(self, mounts, fail_on=None):
        self.calls = []
        self.mounts = mounts
        self.fail_on = fail_on

    def __call__(self, argv, check=True, capture=True, text=True):
        self.calls.append(list(argv))
        if self.fail_on and self.fail_on in argv:
            raise RuntimeError("injected failure at %s" % self.fail_on)
        if argv[:2] == ["hdiutil", "attach"]:
            return SimpleNamespace(stdout="/dev/disk4\n", returncode=0)
        if argv[:2] == ["diskutil", "info"]:
            mp = self.mounts[argv[2]]
            return SimpleNamespace(
                stdout="Device: %s\nMount Point: %s\n" % (argv[2], mp),
                returncode=0)
        return SimpleNamespace(stdout="", returncode=0)

    def programs(self):
        return [c[0] for c in self.calls]


class TestBuildStick(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.vm = self.root / "vm"
        (self.vm / "staging" / "vlboot").mkdir(parents=True)
        (self.vm / "staging" / "vlboot" / "marker.txt").write_text("stage\n")
        self.img = self.vm / "test-stick.img"
        self.us9 = self.root / "mnt-us9"
        self.vlb = self.root / "mnt-vlboot"
        self.us9.mkdir()
        self.vlb.mkdir()
        self.fake = FakeRunner({"/dev/disk4s2": str(self.us9),
                                "/dev/disk4s3": str(self.vlb)})

    def tearDown(self):
        self.tmp.cleanup()

    def test_command_sequence(self):
        mts.build_stick(self.img, self.vm, runner=self.fake)
        progs = self.fake.programs()
        self.assertEqual(progs[:5], ["rm", "mkfile", "sgdisk", "sgdisk", "hdiutil"])
        self.assertEqual(progs[-1], "hdiutil")  # detach in finally
        for prog in ("newfs_msdos", "newfs_exfat", "rsync", "dot_clean", "sync"):
            self.assertIn(prog, progs)
        self.assertEqual(progs.count("diskutil"), 6)  # 2 mount + 2 info + 2 unmount

    def test_sgdisk_layout(self):
        mts.build_stick(self.img, self.vm, runner=self.fake)
        layout = [c for c in self.fake.calls
                  if c[0] == "sgdisk" and any(a.startswith("1:2048") for a in c)][0]
        joined = " ".join(layout)
        for token in ("1:2048:+200M", "1:EF00", "EFI System Partition",
                      "2:0:+8G", "2:0700", "US9",
                      "3:0:+5G", "3:0700", "VLBOOT"):
            self.assertIn(token, joined)
        self.assertIn(str(self.img), layout)
        zap = [c for c in self.fake.calls if c[0] == "sgdisk" and "-o" in c]
        self.assertEqual(len(zap), 1)
        mkfile = [c for c in self.fake.calls if c[0] == "mkfile"][0]
        self.assertEqual(mkfile[1:3], ["-n", "14g"])

    def test_filesystems_created_on_right_partitions(self):
        mts.build_stick(self.img, self.vm, runner=self.fake)
        newfs = [c for c in self.fake.calls if c[0].startswith("newfs")]
        self.assertEqual(newfs[0][:2], ["newfs_msdos", "-F"])
        self.assertIn("/dev/disk4s1", newfs[0])
        self.assertIn("/dev/disk4s2", newfs[1])
        self.assertEqual(newfs[1][0], "newfs_exfat")
        self.assertIn("/dev/disk4s3", newfs[2])

    def test_us9_payload_and_checksum_file(self):
        mts.build_stick(self.img, self.vm, runner=self.fake)
        payload = self.us9 / "Alina_pictures_TEST"
        photo = payload / "photo1.bin"
        note = payload / "note.txt"
        self.assertEqual(photo.stat().st_size, 3000000)
        self.assertEqual(note.read_text(), "hello\n")
        sums = self.vm / "test-stick-us9-before.sha256"
        self.assertTrue(sums.exists())
        lines = sums.read_text().splitlines()
        self.assertEqual(len(lines), 2)
        note_digest = hashlib.sha256(b"hello\n").hexdigest()
        self.assertIn("%s  Alina_pictures_TEST/note.txt" % note_digest, lines)
        photo_digest = hashlib.sha256(photo.read_bytes()).hexdigest()
        self.assertIn("%s  Alina_pictures_TEST/photo1.bin" % photo_digest, lines)

    def test_cfg_written_with_serial_console(self):
        mts.build_stick(self.img, self.vm, runner=self.fake)
        cfg = (self.vlb / "vlanit" / "grub" / "test.cfg").read_text()
        self.assertEqual(cfg, mts.TEST_CFG)
        self.assertIn('serial --unit=0 --speed=115200\n', cfg)
        self.assertIn('set vl_console="console=tty0 console=ttyS0,115200"\n', cfg)

    def test_apple_double_and_service_dirs_removed(self):
        (self.us9 / "._junk").write_text("x")
        (self.vlb / "._icons").write_text("x")
        (self.vlb / ".Trashes").mkdir()
        (self.vlb / ".Spotlight-V100").mkdir()
        mts.build_stick(self.img, self.vm, runner=self.fake)
        self.assertFalse((self.us9 / "._junk").exists())
        self.assertFalse((self.vlb / "._icons").exists())
        self.assertFalse((self.vlb / ".Trashes").exists())
        self.assertFalse((self.vlb / ".Spotlight-V100").exists())

    def test_detach_runs_even_on_failure(self):
        fake = FakeRunner({"/dev/disk4s2": str(self.us9),
                           "/dev/disk4s3": str(self.vlb)},
                          fail_on="rsync")
        with self.assertRaises(RuntimeError):
            mts.build_stick(self.img, self.vm, runner=fake)
        detaches = [c for c in fake.calls if c[:2] == ["hdiutil", "detach"]]
        self.assertEqual(detaches, [["hdiutil", "detach", "/dev/disk4"]])

    def test_mount_point_parser(self):
        self.assertEqual(mts.mount_point("Foo: bar\nMount Point: /Volumes/US9\n"),
                         "/Volumes/US9")
        with self.assertRaises(ValueError):
            mts.mount_point("nothing here")


if __name__ == "__main__":
    unittest.main()
