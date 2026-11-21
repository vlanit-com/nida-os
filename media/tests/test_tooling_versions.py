import io
import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))

from tooling import versions  # noqa: E402

REAL_VERSIONS = pathlib.Path(__file__).resolve().parent.parent / "versions.env"


class TestRealVersionsFile(unittest.TestCase):
    def test_load_real_file(self):
        v = versions.load(REAL_VERSIONS)
        self.assertEqual(v["MEDIA_VERSION"], "2026.10.2")
        self.assertEqual(v["VLBOOT_SIZE"], "16G")
        self.assertEqual(
            v["UBUNTU_ISO"], "ubuntu-26.04.1-live-server-amd64.iso")
        self.assertEqual(len(v["UBUNTU_ISO_SHA256"]), 64)
        self.assertEqual(
            v["UBUNTU_GPG_FPR"], "843938DF228D22F7B3742BC0D94AA3F0EFE21092")
        self.assertEqual(
            v["CLONEZILLA_GPG_FPR"], "54C0821A48715DAFD61BFCAF667857D045599AFD")
        self.assertIn("UBUNTU_BASE_URL", v)


class TestParseLines(unittest.TestCase):
    def test_basic_key_value(self):
        v = versions.parse_lines("A=1\nB=two\n")
        self.assertEqual(v, {"A": "1", "B": "two"})

    def test_comments_and_blank_lines_ignored(self):
        text = "# full-line comment\n\nA=1\n   \n# another\nB=2 # trailing hash stays in value\n"
        v = versions.parse_lines(text)
        self.assertEqual(v["A"], "1")
        self.assertEqual(v["B"], "2 # trailing hash stays in value")

    def test_whitespace_around_equals_stripped(self):
        v = versions.parse_lines("  KEY  =  value with spaces  \n")
        self.assertEqual(v["KEY"], "value with spaces")

    def test_value_may_be_empty(self):
        v = versions.parse_lines("EMPTY=\n")
        self.assertEqual(v["EMPTY"], "")

    def test_first_equals_wins_value_may_contain_equals(self):
        v = versions.parse_lines("URL=https://x/y?a=b\n")
        self.assertEqual(v["URL"], "https://x/y?a=b")

    def test_not_a_key_value_line_raises(self):
        with self.assertRaises(ValueError):
            versions.parse_lines("just some words\n")

    def test_empty_key_raises(self):
        with self.assertRaises(ValueError):
            versions.parse_lines("=oops\n")

    def test_missing_file_raises(self):
        with self.assertRaises(OSError):
            versions.load("/nonexistent/versions.env")


class TestRequire(unittest.TestCase):
    def test_require_present(self):
        self.assertEqual(versions.require({"A": "x"}, "A"), "x")

    def test_require_missing_or_empty(self):
        with self.assertRaises(ValueError):
            versions.require({}, "A")
        with self.assertRaises(ValueError):
            versions.require({"A": ""}, "A")


if __name__ == "__main__":
    unittest.main()
