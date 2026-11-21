import pathlib
import plistlib
import re
import sys
import tempfile
import types
import unittest
from unittest import mock

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from tooling import snapshot  # noqa: E402

FIXTURES = pathlib.Path(__file__).resolve().parent / "fixtures"


def load_fixture(name):
    return plistlib.loads((FIXTURES / name).read_bytes())


def completed(rc=0, stdout=""):
    return types.SimpleNamespace(returncode=rc, stdout=stdout, stderr="")


INFO_BY_DEVICE = {
    "disk4": load_fixture("diskutil_info_disk4.plist"),
    "disk4s1": load_fixture("diskutil_info_disk4s1.plist"),
    "disk4s2": load_fixture("diskutil_info_disk4s2.plist"),
}


class SnapshotTestCase(unittest.TestCase):
    def setUp(self):
        self.us9 = pathlib.Path(tempfile.mkdtemp())
        listing = load_fixture("diskutil_list_external.plist")
        self.patches = [
            mock.patch.object(snapshot.macos, "diskutil_list", return_value=listing),
            mock.patch.object(snapshot.macos, "diskutil_info",
                              side_effect=lambda d: INFO_BY_DEVICE[d]),
            mock.patch.object(snapshot.macos, "sgdisk_print",
                              return_value=(0, "Disk /dev/disk4: 1000215216 sectors")),
            mock.patch.object(snapshot, "US9_MOUNT", str(self.us9)),
        ]
        for patcher in self.patches:
            patcher.start()
        self.addCleanup(lambda: [p.stop() for p in self.patches])

    def take(self):
        out = self.us9.parent / "snap.txt"
        count = snapshot.take_snapshot("disk4", out)
        return out.read_text().splitlines(), count


class TestListUs9(unittest.TestCase):
    def test_listing_format_and_system_folder_prune(self):
        root = pathlib.Path(tempfile.mkdtemp())
        (root / "dir").mkdir()
        (root / "dir/b.txt").write_text("bb")
        (root / "a.txt").write_text("a")
        (root / ".Spotlight-V100").mkdir()
        (root / ".Spotlight-V100/x").write_text("hidden")
        (root / ".fseventsd").mkdir()
        lines = snapshot.list_us9(root)
        paths = [line.split(" ", 2)[2] for line in lines]
        self.assertEqual(paths, [".", "./a.txt", "./dir", "./dir/b.txt"])
        a_txt = next(line for line in lines if line.endswith(" ./a.txt"))
        self.assertRegex(a_txt, r"^\d+ \d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2} \./a\.txt$")
        self.assertTrue(a_txt.startswith("1 "))  # single byte file

    def test_system_folder_lines(self):
        root = pathlib.Path(tempfile.mkdtemp())
        self.assertEqual(snapshot.system_folder_lines(root, ".Spotlight-V100"), [])
        folder = root / ".Spotlight-V100"
        folder.mkdir()
        (folder / "idx").write_bytes(b"x" * 3000)
        lines = snapshot.system_folder_lines(root, ".Spotlight-V100")
        self.assertEqual(len(lines), 1)
        kbytes, path = lines[0].split("\t")
        self.assertEqual(path, "./.Spotlight-V100")
        self.assertGreaterEqual(int(kbytes), 2)


class TestTakeSnapshot(SnapshotTestCase):
    def test_section_headers_in_order(self):
        (self.us9 / "VLANIT").mkdir()
        (self.us9 / "VLANIT/README.txt").write_text("hello")
        lines, count = self.take()
        self.assertEqual(count, len(lines))
        self.assertRegex(lines[0], r"^### snapshot \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} [+-]\d{4} disk=disk4$")
        headers = [line for line in lines if line.startswith("### ")]
        self.assertEqual(headers[1], "### diskutil list disk4")
        self.assertEqual(headers[2], "### gpt (sgdisk -p, read-only)")
        self.assertIn("### diskutil info disk4", headers)
        self.assertIn("### diskutil info disk4s1", headers)
        self.assertIn("### diskutil info disk4s2", headers)
        self.assertEqual(headers[-2], "### US9 recursive listing: size path (system folders "
                                      ".Spotlight-V100 .fseventsd listed separately)")
        self.assertEqual(headers[-1], "### US9 system folders (macOS managed, may change on their own)")

    def test_volatile_fields_filtered_from_info(self):
        lines, _ = self.take()
        text = "\n".join(lines)
        self.assertNotIn("FreeSpace", text)
        self.assertIn("VolumeUUID: 8F8A3024-C230-46ED-9595-102EBFCC9D12", text)
        self.assertIn("MediaName: DISK 3.2", text)
        self.assertIn("Internal: No", text)
        self.assertIn("Disk /dev/disk4: 1000215216 sectors", text)

    def test_us9_listing_in_snapshot(self):
        (self.us9 / "file.txt").write_text("data")
        lines, _ = self.take()
        us9_lines = [line for line in lines if line.startswith("4 ")]
        self.assertTrue(any(line.endswith(" ./file.txt") for line in us9_lines))

    def test_sgdisk_failure_does_not_abort(self):
        with mock.patch.object(snapshot.macos, "sgdisk_print",
                               return_value=(13, "You must run this program as root")):
            lines, _ = self.take()
        text = "\n".join(lines)
        self.assertIn("You must run this program as root", text)


class TestDiffSnapshots(unittest.TestCase):
    def test_only_snapshot_header_changes_produce_no_diff(self):
        with tempfile.TemporaryDirectory() as tmp:
            before = pathlib.Path(tmp) / "before.txt"
            after = pathlib.Path(tmp) / "after.txt"
            diff = pathlib.Path(tmp) / "diff.txt"
            body = ["### diskutil list disk4", "line2", "line3"]
            before.write_text("### snapshot 2026-10-18 00:10:41 +0400 disk=disk4\n" + "\n".join(body) + "\n")
            after.write_text("### snapshot 2026-10-19 09:00:00 +0400 disk=disk4\n" + "\n".join(body) + "\n")
            self.assertEqual(snapshot.diff_snapshots(before, after, diff), 0)
            self.assertEqual(diff.read_text(), "")

    def test_real_diff_is_written(self):
        with tempfile.TemporaryDirectory() as tmp:
            before = pathlib.Path(tmp) / "before.txt"
            after = pathlib.Path(tmp) / "after.txt"
            diff = pathlib.Path(tmp) / "diff.txt"
            before.write_text("### snapshot x disk=disk4\nsame\nold-line\n")
            after.write_text("### snapshot y disk=disk4\nsame\nnew-line\n")
            n = snapshot.diff_snapshots(before, after, diff)
            self.assertGreater(n, 0)
            text = diff.read_text()
            self.assertIn("-old-line", text)
            self.assertIn("+new-line", text)


if __name__ == "__main__":
    unittest.main()
