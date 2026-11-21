import pathlib
import plistlib
import subprocess
import sys
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from tooling import ToolingError, macos  # noqa: E402

FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures"


def load_fixture(name):
    return plistlib.loads((FIXTURES / name).read_bytes())


def completed(rc=0, stdout=""):
    return types.SimpleNamespace(returncode=rc, stdout=stdout, stderr="")


class TestDiskutilListPlist(unittest.TestCase):
    def test_all_disks_and_partitions_structure(self):
        listing = load_fixture("diskutil_list_external.plist")
        disks = macos.all_disks(listing)
        self.assertEqual(len(disks), 1)
        disk4 = disks[0]
        self.assertEqual(disk4["DeviceIdentifier"], "disk4")
        self.assertEqual(disk4["Size"], 512110190592)
        self.assertEqual(disk4["Content"], "GUID_partition_scheme")
        parts = macos.partitions(disk4)
        self.assertEqual([p["DeviceIdentifier"] for p in parts], ["disk4s1", "disk4s2"])
        self.assertEqual(parts[1]["VolumeName"], "US9")
        self.assertEqual(parts[0]["Size"], 209715200)

    def test_missing_keys_are_tolerated(self):
        self.assertEqual(macos.all_disks({}), [])
        self.assertEqual(macos.all_disks({"AllDisksAndPartitions": [{}]}), [{}])
        self.assertEqual(macos.partitions({}), [])
        self.assertIsNone(macos.uuid_of({}))
        self.assertIsNone(macos.volume_name({}))
        self.assertIsNone(macos.mount_point({}))

    def test_diskutil_list_uses_plist_flag(self):
        payload = plistlib.dumps({"AllDisksAndPartitions": []})
        with mock.patch.object(macos.subprocess, "run",
                               return_value=completed(0, payload)) as run_mock:
            result = macos.diskutil_list("external", "physical")
        self.assertEqual(result, {"AllDisksAndPartitions": []})
        cmd = run_mock.call_args[0][0]
        self.assertEqual(cmd[:3], ["diskutil", "list", "-plist"])
        self.assertEqual(cmd[3:], ["external", "physical"])

    def test_failing_command_raises_with_tail(self):
        with mock.patch.object(macos.subprocess, "run",
                               return_value=completed(1, "boom")):
            with self.assertRaises(ToolingError) as ctx:
                macos.diskutil_list()
        self.assertIn("boom", str(ctx.exception))


class TestDiskutilInfoPlist(unittest.TestCase):
    def test_info_keys(self):
        info = load_fixture("diskutil_info_disk4.plist")
        self.assertEqual(info["DeviceIdentifier"], "disk4")
        self.assertEqual(info["DeviceNode"], "/dev/disk4")
        self.assertEqual(info["MediaName"], "DISK 3.2")
        self.assertEqual(info["Protocol"], "USB")
        self.assertEqual(info["DeviceLocation"], "External")
        self.assertFalse(macos.is_internal(info))

    def test_uuid_of_accepts_both_spellings(self):
        self.assertEqual(macos.uuid_of({"DiskUUID": "A"}), "A")
        self.assertEqual(macos.uuid_of({"VolumeUUID": "B"}), "B")
        self.assertEqual(macos.uuid_of({"DiskUUID": "A", "VolumeUUID": "B"}), "A")

    def test_missing_internal_key_means_internal(self):
        # a disk we cannot classify must never be written to
        self.assertTrue(macos.is_internal({}))
        self.assertTrue(macos.is_internal({"Internal": True}))
        self.assertFalse(macos.is_internal({"Internal": False}))


class TestFindPartition(unittest.TestCase):
    def test_find_by_volume_name(self):
        listing = load_fixture("diskutil_list_external.plist")
        self.assertEqual(
            macos.find_partition(listing, "disk4", "US9")["DeviceIdentifier"], "disk4s2")
        self.assertIsNone(macos.find_partition(listing, "disk4", "VLBOOT"))
        self.assertIsNone(macos.find_partition(listing, "disk9", "US9"))


class TestSgdisk(unittest.TestCase):
    def test_print_never_raises(self):
        with mock.patch.object(macos.subprocess, "run",
                               return_value=completed(13, "You must run this program as root")):
            rc, out = macos.sgdisk_print("disk4")
        self.assertEqual(rc, 13)
        self.assertIn("root", out)

    def test_device_path_prefix(self):
        with mock.patch.object(macos.subprocess, "run",
                               return_value=completed(0, "")) as run_mock:
            macos.sgdisk_print("disk4")
        self.assertEqual(run_mock.call_args[0][0], ["sgdisk", "-p", "/dev/disk4"])


class TestRenderInfo(unittest.TestCase):
    def test_volatile_keys_filtered(self):
        info = {
            "DeviceIdentifier": "disk4s2",
            "VolumeUUID": "8F8A3024-C230-46ED-9595-102EBFCC9D12",
            "FreeSpace": 123456789,
            "VolumeFreeSpace": 42,
            "VolumeUsedSpace": 43,
            "ContainerFreeSpace": 44,
            "AllocationBlockSize": 4096,
        }
        lines = macos.render_info(info)
        text = "\n".join(lines)
        self.assertIn("DeviceIdentifier: disk4s2", text)
        self.assertIn("VolumeUUID: 8F8A3024-C230-46ED-9595-102EBFCC9D12", text)
        for banned in ("FreeSpace", "VolumeFree", "VolumeUsed",
                       "ContainerFree", "AllocationBlock"):
            self.assertNotIn(banned, text)
        # sorted, deterministic
        keys = [line.split(":", 1)[0] for line in lines]
        self.assertEqual(keys, sorted(keys))

    def test_bools_render_yes_no(self):
        lines = macos.render_info({"Internal": True, "Whole": False})
        self.assertIn("Internal: Yes", lines)
        self.assertIn("Whole: No", lines)

    def test_fixture_has_free_space_filtered(self):
        lines = macos.render_info(load_fixture("diskutil_info_disk4s2.plist"))
        text = "\n".join(lines)
        self.assertNotIn("FreeSpace", text)
        self.assertIn("MountPoint: /Volumes/US9", text)


class TestRenderDisk(unittest.TestCase):
    def test_render_structure(self):
        listing = load_fixture("diskutil_list_external.plist")
        lines = macos.render_disk(macos.all_disks(listing)[0])
        self.assertEqual(lines[0], "/dev/disk4:")
        self.assertTrue(any("disk4s1" in line and "EFI" in line for line in lines))
        self.assertTrue(any("disk4s2" in line and "US9" in line for line in lines))


if __name__ == "__main__":
    unittest.main()
