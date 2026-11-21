import os
import shlex
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vm_sudo


class TestReadPassword(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env = Path(self.tmp.name) / "lab01.env"

    def tearDown(self):
        self.tmp.cleanup()

    def test_parses_password_line(self):
        self.env.write_text("# comment\nLAB01_CONSOLE_PASSWORD=s3cret\nOTHER=x\n")
        self.assertEqual(vm_sudo.read_password(self.env), "s3cret")

    def test_missing_key_raises(self):
        self.env.write_text("OTHER=x\n")
        with self.assertRaises(KeyError):
            vm_sudo.read_password(self.env)


class TestBuildCommand(unittest.TestCase):
    def test_remote_command_is_sudo_bash_c_quoted(self):
        remote = vm_sudo.build_remote("ls -la /root")
        self.assertEqual(remote, "sudo -S -p '' bash -c " + shlex.quote("ls -la /root"))
        self.assertIn("'ls -la /root'", remote)

    def test_remote_command_no_spaces_unquoted_by_shlex(self):
        remote = vm_sudo.build_remote("id")
        self.assertEqual(remote, "sudo -S -p '' bash -c id")

    def test_argv_shape(self):
        argv = vm_sudo.build_argv(2235, "id")
        self.assertEqual(argv[0], "ssh")
        self.assertIn("-p", argv)
        self.assertEqual(argv[argv.index("-p") + 1], "2235")
        for opt in ("StrictHostKeyChecking=no", "UserKnownHostsFile=/dev/null",
                    "LogLevel=ERROR", "BatchMode=yes", "ConnectTimeout=30"):
            self.assertIn(opt, argv)
        self.assertEqual(argv[-2], "vlanit@127.0.0.1")
        self.assertEqual(argv[-1], "sudo -S -p '' bash -c id")


class TestRunSudo(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.env = Path(self.tmp.name) / "lab01.env"
        self.env.write_text("LAB01_CONSOLE_PASSWORD=pw\n")

    def tearDown(self):
        self.tmp.cleanup()

    def test_password_piped_to_ssh_stdin(self):
        seen = {}

        def fake(argv, **kwargs):
            seen["argv"] = list(argv)
            seen["input"] = kwargs.get("input")
            return SimpleNamespace(returncode=0)
        rc = vm_sudo.run_sudo(2235, "id", runner=fake, env_path=self.env)
        self.assertEqual(rc, 0)
        self.assertEqual(seen["input"], b"pw\n")
        self.assertEqual(seen["argv"][-1], "sudo -S -p '' bash -c id")

    def test_main_joins_remainder(self):
        with mock.patch("vm_sudo.run_sudo", return_value=0) as m:
            rc = vm_sudo.main(["2236", "uname", "-a"])
        self.assertEqual(rc, 0)
        m.assert_called_once_with(2236, "uname -a")


if __name__ == "__main__":
    unittest.main()
