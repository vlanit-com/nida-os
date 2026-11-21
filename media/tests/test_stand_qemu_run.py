import os
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import qemu_run


class VmDirCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.vm = Path(self.tmp.name)
        (self.vm / "fw").mkdir(parents=True)
        (self.vm / "run").mkdir()
        (self.vm / "logs").mkdir()
        for name in ("OVMF_CODE_4M.fd", "OVMF_VARS_4M.fd",
                     "OVMF_CODE_4M.secboot.fd", "OVMF_VARS_4M.ms.fd"):
            (self.vm / "fw" / name).write_bytes(name.encode())

    def tearDown(self):
        self.tmp.cleanup()

    def build(self, args):
        return qemu_run.build_argv(qemu_run.parse_args(args), self.vm)


class TestParseArgs(unittest.TestCase):
    def test_defaults(self):
        ns = qemu_run.parse_args(["t1"])
        self.assertEqual(ns.name, "t1")
        self.assertFalse(ns.sb)
        self.assertFalse(ns.fresh_vars)
        self.assertEqual(ns.stick, "")
        self.assertEqual(ns.nvme, [])
        self.assertEqual(ns.ssh, "")
        self.assertEqual(ns.serial, "VLTESTM8SN001")
        self.assertEqual(ns.kernel, "")
        self.assertEqual(ns.mem, 4096)
        self.assertEqual(ns.smp, 4)

    def test_all_flags(self):
        ns = qemu_run.parse_args([
            "t2", "--sb", "--fresh-vars", "--stick", "stick.img",
            "--nvme", "a.qcow2:SER1", "--nvme", "b.img:SER2",
            "--ssh", "2236", "--serial", "VLTESTM8SN006",
            "--kernel", "vmlinuz", "--initrd", "initrd.img",
            "--append", "console=ttyS0", "--mem", "8192", "--smp", "8"])
        self.assertTrue(ns.sb)
        self.assertTrue(ns.fresh_vars)
        self.assertEqual(ns.stick, "stick.img")
        self.assertEqual(ns.nvme, ["a.qcow2:SER1", "b.img:SER2"])
        self.assertEqual(ns.ssh, "2236")
        self.assertEqual(ns.serial, "VLTESTM8SN006")
        self.assertEqual(ns.kernel, "vmlinuz")
        self.assertEqual(ns.initrd, "initrd.img")
        self.assertEqual(ns.append, "console=ttyS0")
        self.assertEqual(ns.mem, 8192)
        self.assertEqual(ns.smp, 8)

    def test_bad_arg_exits_2(self):
        with self.assertRaises(SystemExit) as cm:
            qemu_run.parse_args(["t1", "--bogus"])
        self.assertEqual(cm.exception.code, 2)


class TestBuildArgv(VmDirCase):
    def test_base_machine_and_pflash_pairs(self):
        argv = self.build(["t1"])
        self.assertEqual(argv[0:2], ["-name", "t1"])
        self.assertIn("q35,smm=on", argv)
        self.assertIn("tcg,thread=multi,tb-size=1024", argv)
        self.assertIn("max", argv)
        drives = [argv[i + 1] for i, a in enumerate(argv) if a == "-drive"]
        code = [d for d in drives if "unit=0" in d]
        varsf = [d for d in drives if "unit=1" in d]
        self.assertEqual(len(code), 1)
        self.assertEqual(len(varsf), 1)
        self.assertIn("readonly=on", code[0])
        self.assertIn("OVMF_CODE_4M.fd", code[0])
        self.assertIn("run/t1.vars.fd", varsf[0])
        self.assertIn("format=raw", code[0])

    def test_sb_selects_secboot_fw(self):
        ns = qemu_run.parse_args(["t1", "--sb"])
        argv = qemu_run.build_argv(ns, self.vm)
        drives = [argv[i + 1] for i, a in enumerate(argv) if a == "-drive"]
        code = [d for d in drives if "unit=0" in d][0]
        varsf = [d for d in drives if "unit=1" in d][0]
        self.assertIn("OVMF_CODE_4M.secboot.fd", code)
        self.assertIn("run/t1.vars.fd", varsf)
        _, template, _ = qemu_run.fw_paths(ns, self.vm)
        self.assertEqual(template.name, "OVMF_VARS_4M.ms.fd")
        _, template, _ = qemu_run.fw_paths(qemu_run.parse_args(["t1"]), self.vm)
        self.assertEqual(template.name, "OVMF_VARS_4M.fd")

    def test_smbios_string(self):
        argv = self.build(["t1", "--serial", "VLTESTM8SN006"])
        smbios = argv[argv.index("-smbios") + 1]
        self.assertEqual(
            smbios,
            "type=1,manufacturer=GMKtec,product=NucBox M8,"
            "serial=VLTESTM8SN006,uuid=5a1e6c3e-1111-4222-8333-944455556666")

    def test_default_smbios_serial(self):
        argv = self.build(["t1"])
        smbios = argv[argv.index("-smbios") + 1]
        self.assertIn("serial=VLTESTM8SN001", smbios)

    def test_stick_as_usb_storage(self):
        argv = self.build(["t1", "--stick", "stick.img"])
        drives = [argv[i + 1] for i, a in enumerate(argv) if a == "-drive"]
        stick = [d for d in drives if "id=stick" in d]
        self.assertEqual(len(stick), 1)
        self.assertIn("file=stick.img", stick[0])
        self.assertIn("cache=writeback", stick[0])
        self.assertIn("usb-storage,bus=xhci.0,drive=stick", argv)
        self.assertIn("qemu-xhci,id=xhci", argv)

    def test_no_stick_no_usb_storage(self):
        argv = self.build(["t1"])
        self.assertNotIn("usb-storage,bus=xhci.0,drive=stick", argv)

    def test_nvme_fmt_by_extension(self):
        argv = self.build(["t1", "--nvme", "a.qcow2:SER1", "--nvme", "b.img:SER2"])
        drives = [argv[i + 1] for i, a in enumerate(argv) if a == "-drive"]
        nv0 = [d for d in drives if "id=nv0" in d][0]
        nv1 = [d for d in drives if "id=nv1" in d][0]
        self.assertIn("format=qcow2", nv0)
        self.assertIn("file=a.qcow2", nv0)
        self.assertIn("format=raw", nv1)
        self.assertIn("file=b.img", nv1)
        devices = [argv[i + 1] for i, a in enumerate(argv) if a == "-device"]
        self.assertIn("nvme,serial=SER1,drive=nv0", devices)
        self.assertIn("nvme,serial=SER2,drive=nv1", devices)

    def test_hostfwd_only_with_ssh(self):
        argv = self.build(["t1", "--ssh", "2236"])
        netdev = argv[argv.index("-netdev") + 1]
        self.assertEqual(netdev, "user,id=n0,hostfwd=tcp:127.0.0.1:2236-:22")
        argv = self.build(["t1"])
        netdev = argv[argv.index("-netdev") + 1]
        self.assertEqual(netdev, "user,id=n0")
        self.assertIn("virtio-net-pci,netdev=n0,mac=52:54:00:7e:57:01", argv)

    def test_serial_log_monitor_pidfile(self):
        argv = self.build(["t1"])
        self.assertIn("file:%s" % (self.vm / "logs" / "t1.serial.log"), argv)
        self.assertIn("unix:%s,server,nowait" % (self.vm / "run" / "t1.mon"), argv)
        self.assertIn(str(self.vm / "run" / "t1.pid"), argv)
        self.assertIn("-daemonize", argv)
        self.assertIn("none", argv)  # -display none
        self.assertIn("ICH9-LPC.disable_s3=1", argv)

    def test_kernel_initrd_append(self):
        argv = self.build(["t1", "--kernel", "k", "--initrd", "i",
                           "--append", "console=ttyS0"])
        self.assertEqual(argv[argv.index("-kernel") + 1], "k")
        self.assertEqual(argv[argv.index("-initrd") + 1], "i")
        self.assertEqual(argv[argv.index("-append") + 1], "console=ttyS0")
        argv = self.build(["t1"])
        self.assertNotIn("-kernel", argv)


class TestPrepareAndLaunch(VmDirCase):
    def make_runner(self):
        calls = []
        vm = self.vm

        def fake(argv, **kwargs):
            calls.append(list(argv))
            if argv[0] == "qemu-system-x86_64":
                name = argv[argv.index("-name") + 1]
                (vm / "run" / (name + ".pid")).write_text("4242\n")
            return SimpleNamespace(returncode=0, stdout="", stderr="")
        return calls, fake

    def test_fresh_vars_copies_template(self):
        calls, fake = self.make_runner()
        ns = qemu_run.parse_args(["t1", "--sb", "--fresh-vars"])
        msg = qemu_run.prepare_and_launch(ns, self.vm, runner=fake)
        vars_fd = self.vm / "run" / "t1.vars.fd"
        self.assertTrue(vars_fd.exists())
        self.assertEqual(vars_fd.read_bytes(),
                         (self.vm / "fw" / "OVMF_VARS_4M.ms.fd").read_bytes())
        self.assertEqual(calls[0][0], "qemu-system-x86_64")
        self.assertIn("-name", calls[0])
        cmdline = (self.vm / "logs" / "t1.cmdline").read_text()
        self.assertTrue(cmdline.startswith("qemu-system-x86_64 -name t1 "))
        self.assertTrue(cmdline.endswith("\n"))
        self.assertEqual((self.vm / "logs" / "t1.serial.log").read_bytes(), b"")
        self.assertIn("started t1 pid 4242", msg)

    def test_existing_vars_kept_without_fresh(self):
        _, fake = self.make_runner()
        ns = qemu_run.parse_args(["t1"])
        qemu_run.prepare_and_launch(ns, self.vm, runner=fake)
        vars_fd = self.vm / "run" / "t1.vars.fd"
        self.assertTrue(vars_fd.exists())
        vars_fd.write_bytes(b"MODIFIED")
        qemu_run.prepare_and_launch(ns, self.vm, runner=fake)
        self.assertEqual(vars_fd.read_bytes(), b"MODIFIED")


if __name__ == "__main__":
    unittest.main()
