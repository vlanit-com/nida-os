import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sync_test_stick as sts


class FakeRunner:
    def __init__(self, first_sector=4096):
        self.calls = []
        self.first_sector = first_sector

    def __call__(self, argv, check=True, capture=True, text=True, env=None):
        self.calls.append({"argv": list(argv), "env": env})
        if argv[:3] == ["sgdisk", "-i", "3"]:
            return SimpleNamespace(
                stdout="Partition GUID code: 0700\nFirst sector: %d\n" % self.first_sector,
                returncode=0)
        return SimpleNamespace(stdout="", returncode=0)

    def mcopy_destinations(self):
        return [c["argv"][-1] for c in self.calls
                if c["argv"][:2] == ["mcopy", "-o"]]


class SyncCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.proj = self.root / "proj"
        self.vm = self.root / "vm"
        self.stage = self.vm / "staging" / "vlboot"
        vlb = self.proj / "media" / "vlboot"
        for d in ("lib", "stage1", "stage2", "autoinstall", "grub"):
            (vlb / "vlanit" / d).mkdir(parents=True)
            (vlb / "vlanit" / d / ("f-%s.txt" % d)).write_text("new-%s\n" % d)
        (vlb / "boot" / "grub").mkdir(parents=True)
        (vlb / "boot" / "grub" / "grub.cfg").write_text("new-grub\n")
        # staging starts with stale but COMPLETE copies (make-test-stick rsyncs
        # the full vlboot tree into staging, autoinstall/grub included)
        for d in ("lib", "stage1", "stage2", "autoinstall", "grub"):
            (self.stage / "vlanit" / d).mkdir(parents=True)
            (self.stage / "vlanit" / d / ("f-%s.txt" % d)).write_text("stale\n")
        (self.stage / "boot" / "grub").mkdir(parents=True)
        (self.stage / "boot" / "grub" / "grub.cfg").write_text("stale\n")
        self.img = self.vm / "test-stick.img"
        self.img.parent.mkdir(parents=True, exist_ok=True)
        self.mtoolsrc = self.root / "mtoolsrc"
        self.fake = FakeRunner()

    def tearDown(self):
        self.tmp.cleanup()

    def sync(self):
        sts.sync_stick(self.img, self.vm, self.proj, runner=self.fake,
                       mtoolsrc=self.mtoolsrc)


class TestMtoolsrc(SyncCase):
    def test_mtoolsrc_content_during_sync(self):
        captured = {}
        orig_write = sts.write_mtoolsrc

        def spy(path, img, sector):
            orig_write(path, img, sector)
            captured["content"] = path.read_text()
        with mock.patch.object(sts, "write_mtoolsrc", spy):
            self.sync()
        self.assertEqual(captured["content"],
                         'drive v: file="%s" offset=%d\n' % (self.img, 4096 * 512))

    def test_mtoolsrc_removed_after_sync(self):
        self.sync()
        self.assertFalse(self.mtoolsrc.exists())

    def test_first_sector_parser(self):
        self.assertEqual(sts.first_sector_p3(self.img, runner=self.fake), 4096)
        with self.assertRaises(ValueError):
            sts.first_sector_p3(self.img, runner=lambda *a, **k:
                                SimpleNamespace(stdout="nothing useful\n"))


class TestCopiedFiles(SyncCase):
    def test_grub_cfg_and_vlanit_dirs_copied(self):
        self.sync()
        dst = self.fake.mcopy_destinations()
        self.assertIn("v:/boot/grub/grub.cfg", dst)
        for d in ("lib", "stage1", "stage2", "autoinstall", "grub"):
            self.assertIn("v:/vlanit/%s/f-%s.txt" % (d, d), dst)

    def test_prep_script_copied_to_vlanit_test(self):
        self.sync()
        dst = self.fake.mcopy_destinations()
        self.assertIn("v:/vlanit-test/prep-windows-standin.sh", dst)
        mcopy_calls = [c["argv"] for c in self.fake.calls
                       if c["argv"][:2] == ["mcopy", "-o"]]
        src = mcopy_calls[-1][2]
        self.assertTrue(src.endswith("prep-windows-standin.sh"))

    def test_py_dir_copied_when_present(self):
        # the built zipapp lives in the staging tree (tooling build writes it
        # there); sync copies it to the stick
        py_stage = self.stage / "vlanit" / "py"
        py_stage.mkdir(parents=True)
        (py_stage / "vlanit.pyz").write_bytes(b"PK\x03\x04")
        self.sync()
        dst = self.fake.mcopy_destinations()
        self.assertIn("v:/vlanit/py/vlanit.pyz", dst)

    def test_py_dir_skipped_when_absent(self):
        self.sync()
        dst = self.fake.mcopy_destinations()
        self.assertFalse(any("v:/vlanit/py" in d for d in dst))
        self.assertFalse((self.stage / "vlanit" / "py").exists())

    def test_staging_refreshed_from_media_vlboot(self):
        self.sync()
        self.assertEqual((self.stage / "boot" / "grub" / "grub.cfg").read_text(),
                         "new-grub\n")
        for d in ("lib", "stage1", "stage2"):
            self.assertEqual((self.stage / "vlanit" / d / ("f-%s.txt" % d)).read_text(),
                             "new-%s\n" % d)

    def test_mtoolsrc_env_passed_to_mcopy(self):
        self.sync()
        for c in self.fake.calls:
            if c["argv"][:2] == ["mcopy", "-o"]:
                self.assertIsNotNone(c["env"])
                self.assertEqual(c["env"]["MTOOLSRC"], str(self.mtoolsrc))

    def test_only_sgdisk_then_mcopy_calls(self):
        self.sync()
        programs = [c["argv"][0] for c in self.fake.calls]
        self.assertEqual(programs[0], "sgdisk")
        self.assertEqual(programs.count("mcopy"), 7)  # grub.cfg + 5 dirs + prep


if __name__ == "__main__":
    unittest.main()
