import os
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import run_adaptive_disks as rad


class FakeClock:
    def __init__(self, t0=1000000.0):
        self.t = t0
        self.sleeps = []

    def time(self):
        return self.t

    def sleep(self, seconds):
        self.sleeps.append(seconds)
        self.t += seconds


class TestRecipes(unittest.TestCase):
    def test_ports_and_serials(self):
        expected = {"t5": (2235, "VLTESTM8SN015"),
                    "t6": (2236, "VLTESTM8SN006"),
                    "t7": (2237, "VLTESTM8SN007"),
                    "t8": (2238, "VLTESTM8SN008"),
                    "t9": (2239, "VLTESTM8SN009")}
        for name, (port, serial) in expected.items():
            recipe = rad.RECIPES[name]
            self.assertEqual(recipe.port, port)
            self.assertEqual(recipe.sys_serial, serial)

    def test_nvme_serials(self):
        self.assertEqual([d.nvme_serial for d in rad.RECIPES["t5"].disks],
                         ["VLTESTNVME1501", "VLTESTNVME1502"])
        self.assertEqual([d.nvme_serial for d in rad.RECIPES["t6"].disks],
                         ["VLTESTNVME0601", "VLTESTNVME0602"])
        self.assertEqual([d.nvme_serial for d in rad.RECIPES["t7"].disks],
                         ["VLTESTNVME0701"])
        self.assertEqual([d.nvme_serial for d in rad.RECIPES["t8"].disks],
                         ["VLTESTNVME0801"])
        self.assertEqual([d.nvme_serial for d in rad.RECIPES["t9"].disks],
                         ["VLTESTNVME0901"])

    def test_disk_specs(self):
        t5 = rad.RECIPES["t5"].disks
        self.assertEqual(t5[0].kind, "clone")
        self.assertEqual(t5[0].file, "t5-nvme0.qcow2")
        self.assertEqual(t5[1].kind, "qcow2")
        self.assertEqual(t5[1].size, "20G")
        t6 = rad.RECIPES["t6"].disks
        self.assertEqual([(d.kind, d.size) for d in t6],
                         [("qcow2", "20G"), ("qcow2", "21G")])
        self.assertEqual(rad.RECIPES["t7"].disks[0].kind, "clone")
        self.assertEqual(rad.RECIPES["t8"].disks[0].size, "20G")
        t9 = rad.RECIPES["t9"].disks[0]
        self.assertEqual((t9.kind, t9.file, t9.size),
                         ("raw-somedata", "t9-nvme0.img", "20g"))

    def test_default_order(self):
        self.assertEqual(rad.DEFAULT_TESTS, ["t9", "t6", "t8", "t7"])


class TestWaitInstall(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.log = Path(self.tmp.name) / "t.serial.log"

    def tearDown(self):
        self.tmp.cleanup()

    def test_breaks_on_serial_mark_without_ssh(self):
        clock = FakeClock()
        state = {"n": 0}

        def sleepy(seconds):
            state["n"] += 1
            if state["n"] == 3:
                self.log.write_text("blah\nSTAGE 1 STOPPED\n")
            clock.sleep(seconds)
        outcome, iters = rad.wait_install(self.log, 2236, sleepy,
                                          probe=lambda port: False)
        self.assertEqual(outcome, "mark")
        self.assertEqual(iters, 3)
        self.assertEqual(clock.sleeps, [20.0, 20.0, 20.0])

    def test_breaks_on_ssh_up(self):
        clock = FakeClock()
        attempts = {"n": 0}

        def probe(port):
            attempts["n"] += 1
            return attempts["n"] > 2
        outcome, iters = rad.wait_install(self.log, 2236, clock.sleep, probe)
        self.assertEqual(outcome, "ssh")
        self.assertEqual(iters, 2)

    def test_timeout(self):
        clock = FakeClock()
        outcome, iters = rad.wait_install(self.log, 2236, clock.sleep,
                                          probe=lambda port: False,
                                          max_iter=5, interval=20.0)
        self.assertEqual(outcome, "timeout")
        self.assertEqual(iters, 5)
        self.assertEqual(len(clock.sleeps), 5)

    def test_refused_mark_counts_as_mark(self):
        clock = FakeClock()
        self.log.write_text("STAGE 2 REFUSED by gate\n")
        outcome, iters = rad.wait_install(self.log, 2236, clock.sleep,
                                          probe=lambda port: False)
        self.assertEqual((outcome, iters), ("mark", 0))


class TestWaitSerial(unittest.TestCase):
    def test_finds_stage1_stopped_after_polls(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "t9.serial.log"
            clock = FakeClock()
            state = {"n": 0}

            def sleepy(seconds):
                state["n"] += 1
                if state["n"] == 2:
                    log.write_text("kernel boot\nSTAGE 1 STOPPED — disk kept\n")
                clock.sleep(seconds)
            found, iters = rad.wait_serial(log, rad.T9_MARK, sleepy)
            self.assertTrue(found)
            self.assertEqual(iters, 2)

    def test_timeout_returns_false(self):
        with tempfile.TemporaryDirectory() as tmp:
            log = Path(tmp) / "t9.serial.log"
            clock = FakeClock()
            found, iters = rad.wait_serial(log, rad.T9_MARK, clock.sleep,
                                           max_iter=4)
            self.assertFalse(found)
            self.assertEqual(iters, 4)


class TestStopVm(unittest.TestCase):
    def test_quit_sent_to_monitor_socket_and_pid_killed(self):
        with tempfile.TemporaryDirectory() as tmp:
            vm = Path(tmp)
            (vm / "run").mkdir()
            (vm / "logs").mkdir()
            received = []
            srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            mon = vm / "run" / "t9.mon"
            srv.bind(str(mon))
            srv.listen(1)

            def accept_one():
                conn, _ = srv.accept()
                received.append(conn.recv(100))
                conn.close()
            t = threading.Thread(target=accept_one)
            t.start()
            victim = subprocess.Popen(["sleep", "30"])
            (vm / "run" / "t9.pid").write_text("%d\n" % victim.pid)
            clock = FakeClock()
            rad.stop_vm("t9", vm, sleep=clock.sleep)
            t.join(5)
            srv.close()
            self.assertEqual(received, [b"quit\n"])
            victim.wait(timeout=5)
            self.assertIsNotNone(victim.poll())  # killed
            self.assertFalse((vm / "run" / "t9.pid").exists())

    def test_no_socket_no_pidfile_is_noop(self):
        with tempfile.TemporaryDirectory() as tmp:
            vm = Path(tmp)
            (vm / "run").mkdir(parents=True)
            rad.stop_vm("t1", vm, sleep=lambda s: None)  # must not raise


class TestEvidence(unittest.TestCase):
    SSH_OUTPUTS = {
        "box-release": "VLANit box 0.9.1 (issue404)\n",
        "mdstat": "md0 : active raid1 nvme0n1p3[0] nvme1n1p3[1]\n",
        "mdadm": "Raid Devices : 2\nIntent Bitmap : Internal\nState : clean\n",
        "lsblk": "NAME   SIZE TYPE\nnvme0n1 20G  disk\n",
        "vgs": "VG  #PV #LV #SN Attr   VSize   VFree\nvg0   2   1   0 wz--n- 19.00g 4.00g\n",
        "efibootmgr": "BootCurrent: 0001\n",
        "mokutil": "SecureBoot enabled\n",
        "systemctl": "0\n",
    }

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.vm = Path(self.tmp.name)
        (self.vm / "logs").mkdir(parents=True)
        (self.vm / "logs" / "t6.serial.log").write_text(
            "noise\nmode blank-pair disks: mode=blank-pair\n"
            "STAGE 1 DONE\nbackup.ok written\n")
        self.calls = []

        def fake(argv, **kwargs):
            self.calls.append(list(argv))
            cmd = argv[-1]
            for key, out in self.SSH_OUTPUTS.items():
                if key in cmd:
                    return SimpleNamespace(stdout=out, returncode=0)
            return SimpleNamespace(stdout="", returncode=0)
        self.fake = fake

    def tearDown(self):
        self.tmp.cleanup()

    def test_evidence_file_has_all_sections_with_stubbed_ssh(self):
        rad.collect_evidence("t6", 2236, self.vm, runner=self.fake)
        text = (self.vm / "logs" / "t6-evidence.txt").read_text()
        headers = [ln for ln in text.splitlines() if ln.startswith("== ")]
        self.assertEqual(headers, ["== " + h for h, _ in rad.EVIDENCE_SECTIONS] +
                         ["== stage 1 record on the stick"])
        self.assertIn("VLANit box 0.9.1 (issue404)\n", text)
        self.assertIn("Raid Devices : 2\n", text)
        self.assertIn("SecureBoot enabled\n", text)
        self.assertIn("mode blank-pair disks: mode=blank-pair\n", text)
        self.assertIn("STAGE 1 DONE\n", text)
        self.assertNotIn("backup.ok written", headers)  # marker inside section, not header

    def test_ssh_argv_shape(self):
        rad.collect_evidence("t6", 2236, self.vm, runner=self.fake)
        first = self.calls[0]
        self.assertEqual(first[:4], ["ssh", "-n", "-p", "2236"])
        self.assertIn(str(rad.SSH_KEY), first)
        self.assertEqual(first[-2:], ["vlanit@127.0.0.1", "cat /etc/vlanit/box-release"])

    def test_serial_tail_limited_to_8(self):
        many = "".join("STAGE 1 DONE tick %d\n" % i for i in range(20))
        (self.vm / "logs" / "t6.serial.log").write_text(many)
        rad.collect_evidence("t6", 2236, self.vm, runner=self.fake)
        text = (self.vm / "logs" / "t6-evidence.txt").read_text()
        tail = text.split("== stage 1 record on the stick\n")[1].splitlines()
        self.assertEqual(len(tail), 8)
        self.assertIn("tick 19", tail[-1])


class VmCase(unittest.TestCase):
    """Shared fake runner for the end-to-end t9/t8 runs."""

    SERIAL_T9 = "boot\nSTAGE 1 STOPPED (not Windows, never erases Linux data)\n"
    SERIAL_T8 = "boot\ncloud-init done\n"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.vm = Path(self.tmp.name)
        (self.vm / "run").mkdir(parents=True)
        (self.vm / "logs").mkdir()
        (self.vm / "fw").mkdir()
        for name in ("OVMF_CODE_4M.fd", "OVMF_VARS_4M.fd",
                     "OVMF_CODE_4M.secboot.fd", "OVMF_VARS_4M.ms.fd"):
            (self.vm / "fw" / name).write_bytes(name.encode())
        (self.vm / "test-stick.img").write_bytes(b"STICK")
        (self.vm / rad.STANDIN).write_bytes(b"STANDIN")
        self.clock = FakeClock()
        self.probe_seq = []
        self.probe_always_fail = False
        self.victims = []
        self.qemu_argv = None
        self.tamper_disk = False

    def tearDown(self):
        for v in self.victims:
            if v.poll() is None:
                v.kill()
                v.wait()
        self.tmp.cleanup()

    def fake(self, argv, check=True, capture=True, text=True):
        argv = list(argv)
        prog = argv[0]
        if prog == "cp":
            src, dst = Path(argv[-2]), Path(argv[-1])
            dst.write_bytes(src.read_bytes())
        elif prog == "qemu-img":
            Path(argv[-2]).write_bytes(b"QCOW2")
        elif prog == "mkfile":
            Path(argv[-1]).write_bytes(b"\0" * 4096)
        elif prog == "rm":
            pass
        elif prog == "sgdisk":
            pass
        elif prog == "qemu-system-x86_64":
            self.qemu_argv = argv
            name = argv[argv.index("-name") + 1]
            victim = subprocess.Popen(["sleep", "30"])
            self.victims.append(victim)
            (self.vm / "run" / (name + ".pid")).write_text("%d\n" % victim.pid)
            serial = self.SERIAL_T9 if name == "t9" else self.SERIAL_T8
            (self.vm / "logs" / (name + ".serial.log")).write_text(serial)
            if self.tamper_disk:
                with (self.vm / "t9-nvme0.img").open("ab") as fh:
                    fh.write(b"x")
        elif prog == "ssh":
            cmd = argv[-1]
            if cmd == "true":
                if self.probe_always_fail:
                    return SimpleNamespace(stdout="", returncode=1)
                self.probe_seq.append(1)
                rc = 0 if len(self.probe_seq) > 2 else 1
                return SimpleNamespace(stdout="", returncode=rc)
            return SimpleNamespace(stdout="stub: %s\n" % cmd, returncode=0)
        return SimpleNamespace(stdout="", returncode=0)


class TestT9EndToEnd(VmCase):
    def test_disk_unchanged_passes(self):
        result = rad.run_t9(rad.RECIPES["t9"], self.vm, runner=self.fake,
                            sleep=self.clock.sleep, now=self.clock.time)
        self.assertTrue(result.ok)
        self.assertEqual(result.message, "STAGE 1 STOPPED, disk unchanged")
        text = (self.vm / "logs" / "t9-evidence.txt").read_text()
        self.assertIn("t9 start ", text)
        self.assertIn("started t9 pid ", text)
        self.assertIn("STAGE 1 STOPPED (not Windows", text)
        self.assertIn("t9 disk unchanged (sha256 equal)\n", text)
        self.assertNotIn("--ssh", self.qemu_argv or [])
        self.assertTrue(any("VLTESTM8SN009" in a for a in self.qemu_argv))

    def test_disk_changed_fails(self):
        self.tamper_disk = True
        result = rad.run_t9(rad.RECIPES["t9"], self.vm, runner=self.fake,
                            sleep=self.clock.sleep, now=self.clock.time)
        self.assertFalse(result.ok)
        self.assertEqual(result.message, "t9 DISK CHANGED")
        self.assertIn("t9 DISK CHANGED\n",
                      (self.vm / "logs" / "t9-evidence.txt").read_text())

    def test_no_stop_mark_fails(self):
        self.SERIAL_T9 = "just booting\n"
        result = rad.run_t9(rad.RECIPES["t9"], self.vm, runner=self.fake,
                            sleep=self.clock.sleep, now=self.clock.time)
        self.assertFalse(result.ok)
        self.assertEqual(result.message, "STAGE 1 STOPPED not seen in serial log")


class TestRunInstallEndToEnd(VmCase):
    def test_ssh_up_collects_evidence(self):
        rad.prepare_disks(rad.RECIPES["t8"], self.vm, runner=self.fake)
        result = rad.run_install(rad.RECIPES["t8"], self.vm, runner=self.fake,
                                 sleep=self.clock.sleep, now=self.clock.time)
        self.assertTrue(result.ok)
        text = (self.vm / "logs" / "t8-evidence.txt").read_text()
        self.assertIn("t8 start ", text)
        self.assertIn("started t8 pid ", text)
        self.assertIn("SSH up after ", text)
        self.assertIn("== box-release\n", text)
        self.assertIn("stub: cat /etc/vlanit/box-release\n", text)
        self.assertIn("== stage 1 record on the stick\n", text)
        self.assertIn("user,id=n0,hostfwd=tcp:127.0.0.1:2238-:22", self.qemu_argv)
        self.assertTrue(any("VLTESTM8SN008" in a for a in self.qemu_argv))
        self.assertTrue((self.vm / "t8-nvme0.qcow2").exists())
        self.assertTrue((self.vm / "t8-stick.img").exists())

    def test_no_ssh_writes_serial_tail_and_fails(self):
        self.probe_always_fail = True
        result = rad.run_install(rad.RECIPES["t8"], self.vm, runner=self.fake,
                                 sleep=self.clock.sleep, now=self.clock.time)
        self.assertFalse(result.ok)
        self.assertIn("no SSH after", result.message)
        text = (self.vm / "logs" / "t8-evidence.txt").read_text()
        self.assertIn("NO SSH after ", text)


class TestJunit(unittest.TestCase):
    def test_structure(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "junit.xml"
            results = [
                rad.TestResult("t9", True, "STAGE 1 STOPPED, disk unchanged",
                               evidence="t9 evidence\n", elapsed=1.0),
                rad.TestResult("t6", False, "no SSH after 160 min",
                               evidence="t6 evidence\n", elapsed=2.5),
            ]
            rad.write_junit(results, out)
            raw = out.read_bytes()
            self.assertTrue(raw.startswith(b"<?xml"))
            root = ET.fromstring(raw)
            self.assertEqual(root.tag, "testsuite")
            self.assertEqual(root.get("name"), "adaptive-disks")
            self.assertEqual(root.get("tests"), "2")
            self.assertEqual(root.get("failures"), "1")
            cases = root.findall("testcase")
            self.assertEqual([c.get("name") for c in cases], ["t9", "t6"])
            self.assertEqual(cases[0].get("time"), "1.000")
            self.assertIsNone(cases[0].find("failure"))
            fail = cases[1].find("failure")
            self.assertIsNotNone(fail)
            self.assertEqual(fail.get("message"), "no SSH after 160 min")
            self.assertEqual(cases[0].find("system-out").text, "t9 evidence\n")


class TestMain(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.vm = Path(self.tmp.name)
        (self.vm / "logs").mkdir(parents=True)
        (self.vm / "test-stick.img").write_bytes(b"x")

    def tearDown(self):
        self.tmp.cleanup()

    def test_no_stick_returns_1(self):
        (self.vm / "test-stick.img").unlink()
        with mock.patch.object(rad, "VM_DIR", self.vm):
            self.assertEqual(rad.main([]), 1)

    def test_unknown_test_recorded_as_failure(self):
        out = self.vm / "junit.xml"
        with mock.patch.object(rad, "VM_DIR", self.vm):
            rc = rad.main(["bogus", "--junit", str(out)])
        self.assertEqual(rc, 0)
        root = ET.fromstring(out.read_bytes())
        case = root.find("testcase")
        self.assertEqual(case.get("name"), "bogus")
        self.assertIsNotNone(case.find("failure"))

    def test_default_set_is_t9_t6_t8_t7(self):
        self.assertEqual(rad.DEFAULT_TESTS, ["t9", "t6", "t8", "t7"])


if __name__ == "__main__":
    unittest.main()
