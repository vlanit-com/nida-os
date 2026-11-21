import pathlib
import plistlib
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from tooling import ToolingError, refresh, write  # noqa: E402

FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures"


def load_fixture(name):
    return plistlib.loads((FIXTURES / name).read_bytes())


def completed(rc=0, stdout=""):
    return types.SimpleNamespace(returncode=rc, stdout=stdout, stderr="")


class FakeMacos:
    """Records diskutil/rsync calls; serves plist dicts like the real wrappers would."""

    def __init__(self, vlboot_prefix, vlboot_device="disk4s3"):
        self.commands = []            # ordered (name, args...) records
        self.listing = {"AllDisksAndPartitions": [{
            "DeviceIdentifier": "disk4",
            "Size": 512110190592,
            "Content": "GUID_partition_scheme",
            "Partitions": [
                {"DeviceIdentifier": "disk4s1", "Size": 209715200,
                 "VolumeName": "EFI", "Content": "EFI"},
                {"DeviceIdentifier": "disk4s2", "Size": 450799767552,
                 "VolumeName": "US9", "Content": "Microsoft Basic Data"},
            ],
        }]}
        self.infos = {}
        self.vlboot_prefix = vlboot_prefix
        self.vlboot_device = vlboot_device
        self.mounted = False

    # -- plumbing --
    def diskutil_list(self, *args):
        self.commands.append(("list",) + args)
        return self.listing

    def diskutil_info(self, device):
        self.commands.append(("info", device))
        info = self.infos.setdefault(device, {"DeviceIdentifier": device})
        if device == self.vlboot_device:
            info.setdefault("VolumeName", "VLBOOT")
            info.setdefault("MountPoint", None)
        return dict(info)

    def diskutil_addpartition(self, device, fs_type, name, size):
        self.commands.append(("addPartition", device, fs_type, name, size))
        target = self.listing["AllDisksAndPartitions"][0]["Partitions"]
        target.append({"DeviceIdentifier": self.vlboot_device, "Size": 17179869184,
                       "VolumeName": name, "Content": "Microsoft Basic Data"})
        self.infos[self.vlboot_device] = {"DeviceIdentifier": self.vlboot_device,
                                          "VolumeName": name, "MountPoint": None}

    def diskutil_mount(self, device):
        self.commands.append(("mount", device))
        self.mounted = True
        self.infos[device]["MountPoint"] = self.vlboot_prefix
        pathlib.Path(self.vlboot_prefix).mkdir(parents=True, exist_ok=True)

    def diskutil_unmount(self, device):
        self.commands.append(("unmount", device))
        self.mounted = False
        self.infos[device]["MountPoint"] = None

    def reset_disk(self):
        """Back to the pre-write state (no VLBOOT partition), e.g. between two write runs."""
        parts = self.listing["AllDisksAndPartitions"][0]["Partitions"]
        self.listing["AllDisksAndPartitions"][0]["Partitions"] = [
            p for p in parts if p["DeviceIdentifier"] != self.vlboot_device]
        self.infos.pop(self.vlboot_device, None)
        self.mounted = False

    def run(self, cmd, capture=False, check=True):
        self.commands.append(("run", tuple(cmd)))
        if cmd[0] == "rsync" and self.infos.get("disk4s3", {}).get("MountPoint"):
            # pretend rsync delivers the staging tree
            pass
        return completed(0, "")


class WriteRefreshTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = pathlib.Path(tempfile.mkdtemp())
        self.media = self.tmp / "media"
        self.media.mkdir()
        (self.media / "versions.env").write_text("MEDIA_VERSION=2026.10.2\nVLBOOT_SIZE=16G\n")
        self.staging = self.tmp / "staging"
        (self.staging / "vlanit").mkdir(parents=True)
        (self.staging / "vlanit/MANIFEST.sha256").write_text("aa  ./boot/x\n")
        (self.staging / "boot").mkdir()
        (self.staging / "boot/grub.cfg").write_text("grub\n")
        self.us9 = self.tmp / "us9"
        self.us9.mkdir()
        self.prefix = str(self.tmp / "Volumes" / "VLBOOT")

        self.fake = FakeMacos(self.prefix)
        self.records = []
        guard_fake = mock.Mock(side_effect=lambda verbose=False: self.records.append(
            ("guard", verbose)) or "disk4")

        def snapshot_fake(outfile):
            self.records.append(("snapshot", pathlib.Path(outfile).name))
            pathlib.Path(outfile).write_text("### snapshot fake disk=disk4\ncontent\n")

        self.patches = [
            mock.patch("tooling.guard.find_stick", guard_fake),
            mock.patch("tooling.snapshot.take_guarded_snapshot", snapshot_fake),
            mock.patch("tooling.write.US9_MOUNT", str(self.us9)),
            mock.patch("tooling.write.VLBOOT_PREFIX", self.prefix),
            mock.patch("tooling.write.time.sleep"),
            mock.patch.object(write.macos, "diskutil_list", self.fake.diskutil_list),
            mock.patch.object(write.macos, "diskutil_info", self.fake.diskutil_info),
            mock.patch.object(write.macos, "diskutil_addpartition", self.fake.diskutil_addpartition),
            mock.patch.object(write.macos, "diskutil_mount", self.fake.diskutil_mount),
            mock.patch.object(write.macos, "diskutil_unmount", self.fake.diskutil_unmount),
            mock.patch.object(write.macos, "run", self.fake.run),
        ]
        for patcher in self.patches:
            patcher.start()
        self.addCleanup(lambda: [p.stop() for p in self.patches])

    def patch_readback(self, ok=True):
        rc = 0 if ok else 1
        stdout = "./boot/grub.cfg: OK\n" if ok else "./boot/grub.cfg: FAILED\n"

        def fake_run(cmd, **kw):
            self.records.append(("subprocess", tuple(cmd), kw.get("cwd")))
            return completed(rc, stdout)

        patcher = mock.patch.object(write.subprocess, "run", fake_run)
        patcher.start()
        self.addCleanup(patcher.stop)

    def names(self):
        return [record[0] for record in self.records]


class TestPreflight(WriteRefreshTestCase):
    def test_no_staging_manifest(self):
        (self.staging / "vlanit/MANIFEST.sha256").unlink()
        with self.assertRaisesRegex(ToolingError, "no staging build"):
            write.write_stick(self.staging, self.media)

    def test_test_cfg_refuses_write(self):
        (self.staging / "vlanit/grub").mkdir(parents=True)
        (self.staging / "vlanit/grub/test.cfg").write_text("test\n")
        with self.assertRaisesRegex(ToolingError, "test.cfg"):
            write.write_stick(self.staging, self.media)

    def test_test_cfg_refuses_refresh(self):
        (self.staging / "vlanit/grub").mkdir(parents=True)
        (self.staging / "vlanit/grub/test.cfg").write_text("test\n")
        with self.assertRaisesRegex(ToolingError, "test.cfg"):
            refresh.refresh_stick(self.staging, self.media)


class TestWriteStick(WriteRefreshTestCase):
    def test_happy_path_order_and_outputs(self):
        self.patch_readback(ok=True)
        write.write_stick(self.staging, self.media)

        # guard interleaves: before snapshot, before addPartition, after, before copy,
        # before the US9 folders
        self.assertEqual(self.records[0], ("guard", True))
        names = self.names()
        self.assertEqual(names.count("guard"), 5)
        self.assertLess(names.index("snapshot"), names.index("guard", 1))
        self.assertEqual(self.records[names.index("snapshot")], ("snapshot", "stick_before.txt"))
        self.assertEqual(self.records[names.index("snapshot", names.index("snapshot") + 1)],
                         ("snapshot", "stick_after.txt"))

        # addPartition got the pinned size from versions.env
        add = next(c for c in self.fake.commands if c[0] == "addPartition")
        self.assertEqual(add, ("addPartition", "disk4s2", "MS-DOS FAT32", "VLBOOT", "16G"))

        # rsync -rt staging -> mount, then remount before the read-back
        rsync = next(c for c in self.fake.commands if c[0] == "run" and c[1][0] == "rsync")
        self.assertIn("-rt", rsync[1])
        self.assertIn("--exclude", rsync[1])
        self.assertIn(".DS_Store", rsync[1])
        shasum_runs = [r for r in self.records
                       if r[0] == "subprocess" and r[1] and r[1][0] == "shasum"]
        self.assertEqual(shasum_runs[0][1][:3], ("shasum", "-a", "256"))
        self.assertIn("vlanit/MANIFEST.sha256", shasum_runs[0][1])
        self.assertTrue(str(shasum_runs[0][2]).startswith(self.prefix))
        unmount_idx = next(i for i, c in enumerate(self.fake.commands) if c[0] == "unmount")
        mount_idx = next(i for i, c in enumerate(self.fake.commands)
                         if c[0] == "mount" and i > unmount_idx)
        self.assertLess(unmount_idx, mount_idx)

        # read-back log, US9 folders + README, after snapshot and diff
        vlanit_dir = {p.name for p in (self.us9 / "VLANIT").iterdir()}
        self.assertEqual({"images", "machines", "install-logs", "README.txt"}, vlanit_dir)
        readme = (self.us9 / "VLANIT/README.txt").read_text()
        self.assertIn("images/<machine>/", readme)
        self.assertTrue((self.media / "stick_readback.txt").is_file())
        self.assertTrue((self.media / "stick_after.txt").is_file())
        self.assertTrue((self.media / "stick_diff.txt").is_file())

    def test_refuses_when_vlboot_already_exists(self):
        self.fake.diskutil_addpartition("disk4s2", "MS-DOS FAT32", "VLBOOT", "16G")
        with self.assertRaisesRegex(ToolingError, "VLBOOT already exists"):
            write.write_stick(self.staging, self.media)
        # refused before any snapshot or write attempt
        self.assertEqual(self.names(), ["guard"])
        adds = [c for c in self.fake.commands if c[0] == "addPartition"]
        self.assertEqual(len(adds), 1)  # only the test's own setup call
        self.assertFalse((self.media / "stick_after.txt").exists())

    def test_vlboot_on_unexpected_device_aborts(self):
        self.patch_readback(ok=True)
        # the new partition lands as s4 instead of s3
        self.fake.vlboot_device = "disk4s4"
        with self.assertRaisesRegex(ToolingError, "expected disk4s3"):
            write.write_stick(self.staging, self.media)

    def test_failed_readback_still_snapshots_then_raises(self):
        self.patch_readback(ok=False)
        with self.assertRaisesRegex(ToolingError, "read-back FAILED"):
            write.write_stick(self.staging, self.media)
        # after-snapshot and diff were still produced, like the bash version
        self.assertTrue((self.media / "stick_after.txt").is_file())
        self.assertTrue((self.media / "stick_diff.txt").is_file())
        self.assertIn("FAILED", (self.media / "stick_readback.txt").read_text())

    def test_before_snapshot_rotated_on_second_write(self):
        self.patch_readback(ok=True)
        write.write_stick(self.staging, self.media)
        first_rotated = list(self.media.glob("stick_before_first_*.txt"))
        self.assertEqual(len(first_rotated), 0)
        self.fake.reset_disk()
        write.write_stick(self.staging, self.media)
        first_rotated = list(self.media.glob("stick_before_first_*.txt"))
        self.assertEqual(len(first_rotated), 1)


class TestRefreshStick(WriteRefreshTestCase):
    def refresh(self):
        # refresh always diffs against the previous write's before-snapshot
        (self.media / "stick_before.txt").write_text("### snapshot old disk=disk4\ncontent\n")
        return refresh.refresh_stick(self.staging, self.media)

    def test_happy_path(self):
        self.patch_readback(ok=True)
        # pre-create the VLBOOT partition as the write step would
        self.fake.diskutil_addpartition("disk4s2", "MS-DOS FAT32", "VLBOOT", "16G")
        self.records.clear()
        self.fake.commands.clear()
        self.refresh()

        rsync = next(c for c in self.fake.commands if c[0] == "run" and c[1][0] == "rsync")
        self.assertIn("-rtc", rsync[1])
        self.assertIn("--itemize-changes", rsync[1])
        for pattern in ("/vlanit/state/", ".DS_Store", "/.Spotlight-V100/", "/.fseventsd/"):
            self.assertIn(pattern, rsync[1])
        self.assertEqual(rsync[1][-1], str(self.fake.infos["disk4s3"]["MountPoint"]) + "/")

        logs = list(self.media.glob("stick_refresh_*.txt"))
        self.assertEqual(len(logs), 1)
        self.assertTrue((self.media / "stick_readback.txt").is_file())
        self.assertTrue((self.media / "stick_after.txt").is_file())
        self.assertEqual(self.names().count("guard"), 2)

    def test_not_vlboot_refuses(self):
        self.fake.diskutil_addpartition("disk4s2", "MS-DOS FAT32", "VLBOOT", "16G")
        self.fake.infos["disk4s3"]["VolumeName"] = "OTHER"
        with self.assertRaisesRegex(ToolingError, "is not VLBOOT"):
            self.refresh()

    def test_failed_readback_raises(self):
        self.patch_readback(ok=False)
        self.fake.diskutil_addpartition("disk4s2", "MS-DOS FAT32", "VLBOOT", "16G")
        with self.assertRaisesRegex(ToolingError, "read-back FAILED"):
            self.refresh()


if __name__ == "__main__":
    unittest.main()
