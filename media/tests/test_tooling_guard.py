import io
import pathlib
import plistlib
import sys
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from tooling import ToolingError, guard  # noqa: E402

FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures"


def load_fixture(name):
    return plistlib.loads((FIXTURES / name).read_bytes())


def stick_info(**overrides):
    info = load_fixture("diskutil_info_disk4.plist")
    info.update(overrides)
    return info


def listing(*disk_ids):
    return {"AllDisksAndPartitions": [{"DeviceIdentifier": d, "Size": 512110190592}
                                      for d in disk_ids]}


def make_info_map(**overrides):
    """disk4 + disk4s1 (EFI uuid) + disk4s2 (US9 uuid), with per-device overrides."""
    whole = stick_info(**overrides.get("disk4", {}))
    s1 = load_fixture("diskutil_info_disk4s1.plist")
    s1.update(overrides.get("disk4s1", {}))
    s2 = load_fixture("diskutil_info_disk4s2.plist")
    s2.update(overrides.get("disk4s2", {}))
    return {"disk4": whole, "disk4s1": s1, "disk4s2": s2}


class GuardTestCase(unittest.TestCase):
    def run_guard(self, disk_ids, info_map, verbose=False):
        err = io.StringIO()
        with mock.patch.object(guard.macos, "diskutil_list", return_value=listing(*disk_ids)), \
             mock.patch.object(guard.macos, "diskutil_info",
                               side_effect=lambda d: info_map.get(d) or stick_info()):
            found = guard.find_stick(verbose=verbose, err=err)
        return found, err.getvalue()


class TestPositive(GuardTestCase):
    def test_one_matching_stick_returns_disk_id(self):
        found, err = self.run_guard(["disk4"], make_info_map())
        self.assertEqual(found, "disk4")
        self.assertEqual(err, "")

    def test_verbose_prints_fingerprint_line_to_stderr(self):
        found, err = self.run_guard(["disk4"], make_info_map(), verbose=True)
        self.assertEqual(found, "disk4")
        self.assertIn("OK: disk4 media='DISK 3.2' bytes=512110190592", err)
        self.assertIn("7D82F0B5-7226-4003-BD04-E527D3340B7F", err)
        self.assertIn("8F8A3024-C230-46ED-9595-102EBFCC9D12", err)

    def test_non_matching_disks_are_skipped(self):
        other = stick_info(MediaName="Some USB stick")
        info_map = make_info_map()
        info_map["disk2"] = other
        found, err = self.run_guard(["disk2", "disk4"], info_map)
        self.assertEqual(found, "disk4")


class TestNegative(GuardTestCase):
    def test_internal_disk_refused_even_with_full_fingerprint(self):
        info_map = make_info_map()
        info_map["disk4"] = stick_info(Internal=True)
        err = io.StringIO()
        with mock.patch.object(guard.macos, "diskutil_list", return_value=listing("disk4")), \
             mock.patch.object(guard.macos, "diskutil_info", side_effect=lambda d: info_map[d]):
            with self.assertRaises(ToolingError) as ctx:
                guard.find_stick(err=err)
        self.assertIn("Netac stick not found", str(ctx.exception))
        self.assertIn("REFUSE: disk4 is internal", err.getvalue())

    def test_wrong_partuuid_reports_mismatch(self):
        info_map = make_info_map()
        info_map["disk4s2"] = load_fixture("diskutil_info_disk4s2.plist")
        info_map["disk4s2"]["VolumeUUID"] = "00000000-0000-0000-0000-000000000000"
        err = io.StringIO()
        with mock.patch.object(guard.macos, "diskutil_list", return_value=listing("disk4")), \
             mock.patch.object(guard.macos, "diskutil_info", side_effect=lambda d: info_map[d]):
            with self.assertRaises(ToolingError) as ctx:
                guard.find_stick(err=err)
        self.assertIn("fingerprint mismatch", str(ctx.exception))
        self.assertIn("MISMATCH on disk4", err.getvalue())

    def test_wrong_media_name_aborts(self):
        info_map = make_info_map()
        info_map["disk4"] = stick_info(MediaName="SanDisk")
        err = io.StringIO()
        with mock.patch.object(guard.macos, "diskutil_list", return_value=listing("disk4")), \
             mock.patch.object(guard.macos, "diskutil_info", side_effect=lambda d: info_map[d]):
            with self.assertRaises(ToolingError) as ctx:
                guard.find_stick(err=err)
        self.assertIn("not found or fingerprint mismatch", str(ctx.exception))

    def test_two_matching_sticks_abort(self):
        disk5_map = {"disk5": stick_info(DeviceIdentifier="disk5"),
                     "disk5s1": load_fixture("diskutil_info_disk4s1.plist"),
                     "disk5s2": load_fixture("diskutil_info_disk4s2.plist")}
        info_map = make_info_map()
        info_map.update(disk5_map)

        def info_for(d):
            if d in info_map:
                return info_map[d]
            return stick_info(DeviceIdentifier=d)

        err = io.StringIO()
        with mock.patch.object(guard.macos, "diskutil_list",
                               return_value=listing("disk4", "disk5")), \
             mock.patch.object(guard.macos, "diskutil_info", side_effect=info_for):
            with self.assertRaises(ToolingError) as ctx:
                guard.find_stick(err=err)
        self.assertIn("more than one matching disk (disk4, disk5)", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
