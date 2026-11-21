#!/usr/bin/env python3
"""Start a QEMU x86_64 (TCG) test VM in the background — Python port of qemu-run.sh.

q35 machine, OVMF firmware (from tools/vm/fw), the test stick as a USB 3
usb-storage device, internal disks as NVMe with fixed serial numbers,
virtio-net with hostfwd to the SSH port, serial log + monitor socket + pidfile
under tools/vm. macOS/Linux host with qemu-system-x86_64 installed.

Usage: qemu_run.py NAME [--sb] [--fresh-vars] [--stick IMG]
             [--nvme FILE:SERIAL]... [--ssh PORT] [--serial SYS_SERIAL]
             [--kernel K --initrd I --append A] [--mem MB] [--smp N]
"""
import argparse
import shutil
import subprocess
import sys
from pathlib import Path
from typing import List, Optional, Sequence, Tuple

DEFAULT_SYS_SERIAL = "VLTESTM8SN001"
DEFAULT_MEM = 4096
DEFAULT_SMP = 4
SMBIOS_UUID = "5a1e6c3e-1111-4222-8333-944455556666"
NET_MAC = "52:54:00:7e:57:01"

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent.parent
VM_DIR = PROJ / "tools" / "vm"


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        prog="qemu-run.py",
        usage="qemu-run.py NAME [--sb] [--fresh-vars] [--stick IMG] "
              "[--nvme FILE:SERIAL]... [--ssh PORT] [--serial SYS_SERIAL] "
              "[--kernel K --initrd I --append A] [--mem MB] [--smp N]")
    p.add_argument("name")
    p.add_argument("--sb", action="store_true",
                   help="Secure Boot enforcing (Microsoft keys)")
    p.add_argument("--fresh-vars", action="store_true",
                   help="re-copy the OVMF vars template before boot")
    p.add_argument("--stick", default="", help="test stick raw image")
    p.add_argument("--nvme", action="append", default=[],
                   help="NVMe disk FILE:SERIAL (repeatable)")
    p.add_argument("--ssh", default="", help="host port forwarded to guest :22")
    p.add_argument("--serial", default=DEFAULT_SYS_SERIAL, help="SMBIOS serial")
    p.add_argument("--kernel", default="")
    p.add_argument("--initrd", default="")
    p.add_argument("--append", default="")
    p.add_argument("--mem", type=int, default=DEFAULT_MEM)
    p.add_argument("--smp", type=int, default=DEFAULT_SMP)
    return p.parse_args(argv)


def fw_paths(ns: argparse.Namespace, vm: Path) -> Tuple[Path, Path, Path]:
    fw = vm / "fw"
    if ns.sb:
        code = fw / "OVMF_CODE_4M.secboot.fd"
        template = fw / "OVMF_VARS_4M.ms.fd"
    else:
        code = fw / "OVMF_CODE_4M.fd"
        template = fw / "OVMF_VARS_4M.fd"
    return code, template, vm / "run" / (ns.name + ".vars.fd")


def nvme_spec(spec: str) -> Tuple[str, str]:
    f, _, s = spec.partition(":")
    return f, s


def build_argv(ns: argparse.Namespace, vm: Path = VM_DIR) -> List[str]:
    """Build the qemu-system-x86_64 argument vector (pure, no side effects)."""
    code, _, vars_fd = fw_paths(ns, vm)
    argv: List[str] = [
        "-name", ns.name,
        "-machine", "q35,smm=on",
        "-accel", "tcg,thread=multi,tb-size=1024",
        "-cpu", "max",
        "-smp", str(ns.smp),
        "-m", str(ns.mem),
        "-global", "driver=cfi.pflash01,property=secure,value=on",
        "-global", "ICH9-LPC.disable_s3=1",
        "-drive", "if=pflash,format=raw,unit=0,readonly=on,file=%s" % code,
        "-drive", "if=pflash,format=raw,unit=1,file=%s" % vars_fd,
        "-smbios", "type=1,manufacturer=GMKtec,product=NucBox M8,"
                   "serial=%s,uuid=%s" % (ns.serial, SMBIOS_UUID),
        "-device", "qemu-xhci,id=xhci",
        "-display", "none",
        "-vga", "std",
        "-serial", "file:%s" % (vm / "logs" / (ns.name + ".serial.log")),
        "-monitor", "unix:%s,server,nowait" % (vm / "run" / (ns.name + ".mon")),
        "-pidfile", str(vm / "run" / (ns.name + ".pid")),
        "-daemonize",
    ]
    if ns.stick:
        argv += ["-drive", "if=none,id=stick,format=raw,file=%s,cache=writeback" % ns.stick,
                 "-device", "usb-storage,bus=xhci.0,drive=stick"]
    for n, spec in enumerate(ns.nvme):
        f, s = nvme_spec(spec)
        fmt = "raw" if f.endswith(".img") else "qcow2"
        argv += ["-drive", "if=none,id=nv%d,format=%s,file=%s,cache=writeback" % (n, fmt, f),
                 "-device", "nvme,serial=%s,drive=nv%d" % (s, n)]
    net = "user,id=n0"
    if ns.ssh:
        net += ",hostfwd=tcp:127.0.0.1:%s-:22" % ns.ssh
    argv += ["-netdev", net, "-device", "virtio-net-pci,netdev=n0,mac=" + NET_MAC]
    if ns.kernel:
        argv += ["-kernel", ns.kernel, "-initrd", ns.initrd, "-append", ns.append]
    return argv


def prepare_and_launch(ns: argparse.Namespace, vm: Path = VM_DIR,
                       runner=subprocess.run) -> str:
    """Prepare run/logs dirs, pflash vars, serial log, then launch qemu.

    Returns the "started ..." message (the caller decides where to print it).
    """
    (vm / "run").mkdir(parents=True, exist_ok=True)
    (vm / "logs").mkdir(parents=True, exist_ok=True)
    _, template, vars_fd = fw_paths(ns, vm)
    if ns.fresh_vars or not vars_fd.exists():
        shutil.copyfile(str(template), str(vars_fd))
    serial_log = vm / "logs" / (ns.name + ".serial.log")
    serial_log.write_bytes(b"")
    argv = build_argv(ns, vm)
    (vm / "logs" / (ns.name + ".cmdline")).write_text(
        "qemu-system-x86_64 " + " ".join(argv) + "\n")
    runner(["qemu-system-x86_64"] + argv, check=True)
    pid = (vm / "run" / (ns.name + ".pid")).read_text().strip()
    return "started %s pid %s serial log %s" % (ns.name, pid, serial_log)


def main(argv: Optional[Sequence[str]] = None) -> int:
    ns = parse_args(argv)
    print(prepare_and_launch(ns))
    return 0


if __name__ == "__main__":
    sys.exit(main())
