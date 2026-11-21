#!/usr/bin/env python3
"""QEMU tests for issue 404 (the stick adapts to the disks it finds).

Python port of run-adaptive-disks.sh. Secure Boot on, one VM at a time:
  t9  one disk with a Linux partition (not Windows, not blank): stage 1 must
      stop, the disk untouched
  t6  two blank NVMe of different sizes: stage 1 records blank-pair, stage 2
      builds a two-disk mirror sized by the smaller disk
  t8  one blank NVMe: blank-single, one-member md0
  t7  the Windows stand-in alone: Windows imaged, one-member md0
  t5  the Windows stand-in plus one blank disk (the D70 path, re-run on this
      branch): imaged, two-disk mirror

Each test gets its own copy of the test stick (APFS clone) and its own system
serial, so backup.ok files and markers never mix. Evidence in
tools/vm/logs/<test>-evidence.txt. Optionally write junit.xml (--junit).

Usage: run_adaptive_disks.py [t9 t6 t8 t7 t5] [--junit path]
"""
import argparse
import datetime
import hashlib
import os
import re
import signal
import socket
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from dataclasses import dataclass
from pathlib import Path
from typing import Callable, Dict, List, Optional, Sequence, Tuple

import qemu_run  # sibling module in this directory

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent.parent
VM_DIR = PROJ / "tools" / "vm"
SSH_KEY = Path.home() / ".ssh" / "id_ed25519"
STICK_NAME = "test-stick.img"
STANDIN = "nvme0-standin-clean.qcow2"
DEFAULT_TESTS = ["t9", "t6", "t8", "t7"]

SSH_OPTS = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null"]

INSTALL_MARK = re.compile(r"STAGE 1 STOPPED|STAGE 2 REFUSED")
SERIAL_MARK = re.compile(r"mode |disks: mode|backup.ok written|STAGE 1 (DONE|STOPPED)|gate PASSED|REFUSED")
T9_MARK = re.compile(r"STAGE 1 STOPPED")
T9_HEAD = re.compile(r"STAGE 1 STOPPED|not Windows|never erases")
NO_SSH_TAIL = re.compile(r"STOPPED|REFUSED|vlanit\]")

EVIDENCE_SECTIONS = [
    ("box-release", "cat /etc/vlanit/box-release"),
    ("mdstat", "cat /proc/mdstat"),
    ("md0", 'sudo mdadm --detail /dev/md0 | grep -E "Raid Devices|Intent Bitmap|State :|active sync"'),
    ("disks", "lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,PARTLABEL,SERIAL,MOUNTPOINTS"),
    ("vg0", "sudo vgs vg0; sudo lvs vg0"),
    ("efibootmgr", "sudo efibootmgr"),
    ("secure boot", "mokutil --sb-state"),
    ("failed units", "systemctl --failed --no-legend | wc -l"),
]


@dataclass
class DiskSpec:
    file: str            # file name inside the vm dir
    nvme_serial: str
    kind: str = "qcow2"  # qcow2 | clone | raw-somedata
    size: str = ""       # qemu-img size (qcow2) or mkfile size (raw)


@dataclass
class Recipe:
    name: str
    port: int            # host SSH port (t9 reserves 2239 but boots without --ssh)
    sys_serial: str
    disks: List[DiskSpec]


RECIPES: Dict[str, Recipe] = {
    "t5": Recipe("t5", 2235, "VLTESTM8SN015", [
        DiskSpec("t5-nvme0.qcow2", "VLTESTNVME1501", kind="clone"),
        DiskSpec("t5-nvme1.qcow2", "VLTESTNVME1502", kind="qcow2", size="20G"),
    ]),
    "t6": Recipe("t6", 2236, "VLTESTM8SN006", [
        DiskSpec("t6-nvme0.qcow2", "VLTESTNVME0601", kind="qcow2", size="20G"),
        DiskSpec("t6-nvme1.qcow2", "VLTESTNVME0602", kind="qcow2", size="21G"),
    ]),
    "t7": Recipe("t7", 2237, "VLTESTM8SN007", [
        DiskSpec("t7-nvme0.qcow2", "VLTESTNVME0701", kind="clone"),
    ]),
    "t8": Recipe("t8", 2238, "VLTESTM8SN008", [
        DiskSpec("t8-nvme0.qcow2", "VLTESTNVME0801", kind="qcow2", size="20G"),
    ]),
    "t9": Recipe("t9", 2239, "VLTESTM8SN009", [
        DiskSpec("t9-nvme0.img", "VLTESTNVME0901", kind="raw-somedata", size="20g"),
    ]),
}


@dataclass
class TestResult:
    name: str
    ok: bool
    message: str
    evidence: str = ""
    elapsed: float = 0.0


def log(msg: str) -> None:
    print(msg, flush=True)


def now_dmy() -> str:
    return datetime.datetime.now().strftime("%d.%m %H:%M:%S")


def now_hm() -> str:
    return datetime.datetime.now().strftime("%H:%M")


def run_cmd(argv, check=True, capture=True):
    return subprocess.run(argv, check=check, capture_output=capture, text=True)


def read_serial(path: Path) -> str:
    try:
        return path.read_text(errors="replace")
    except FileNotFoundError:
        return ""


def grep_lines(text: str, pattern) -> List[str]:
    rx = pattern if hasattr(pattern, "search") else re.compile(pattern)
    return [ln for ln in text.splitlines() if rx.search(ln)]


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def ssh_argv(port: int, command: str) -> List[str]:
    return (["ssh", "-n", "-p", str(port), "-i", str(SSH_KEY)] + SSH_OPTS +
            ["vlanit@127.0.0.1", command])


def ssh_box(port: int, command: str, runner=run_cmd) -> str:
    proc = runner(ssh_argv(port, command), check=False)
    return getattr(proc, "stdout", "") or ""


def ssh_probe_ok(port: int, runner=run_cmd) -> bool:
    proc = runner(ssh_argv(port, "true"), check=False)
    return getattr(proc, "returncode", 1) == 0


def collect_evidence(name: str, port: int, vm: Path, runner=run_cmd) -> None:
    e = vm / "logs" / (name + "-evidence.txt")
    with e.open("a") as fh:
        for header, cmd in EVIDENCE_SECTIONS:
            fh.write("== %s\n" % header)
            out = ssh_box(port, cmd, runner)
            fh.write(out if not out or out.endswith("\n") else out + "\n")
        fh.write("== stage 1 record on the stick\n")
        serial = read_serial(vm / "logs" / (name + ".serial.log"))
        for ln in grep_lines(serial, SERIAL_MARK)[-8:]:
            fh.write(ln + "\n")


def monitor_quit(mon: Path) -> None:
    """echo quit | nc -U run/<n>.mon — direct AF_UNIX write, no nc needed."""
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        s.settimeout(5)
        s.connect(str(mon))
        s.sendall(b"quit\n")
    except OSError:
        pass
    finally:
        s.close()


def stop_vm(name: str, vm: Path, sleep: Callable[[float], None] = time.sleep,
            kill: Callable[..., None] = os.kill) -> None:
    """stopvm(): monitor quit, wait up to 30x2s for exit, kill by pidfile."""
    mon = vm / "run" / (name + ".mon")
    if mon.is_socket():
        monitor_quit(mon)
    pidfile = vm / "run" / (name + ".pid")

    def _pid() -> Optional[int]:
        try:
            return int(pidfile.read_text().strip())
        except (OSError, ValueError):
            return None

    i = 0
    while pidfile.exists() and i < 30:
        pid = _pid()
        if pid is None:
            break
        try:
            os.kill(pid, 0)
        except OSError:
            break
        sleep(2)
        i += 1
    if pidfile.exists():
        pid = _pid()
        if pid is not None:
            try:
                kill(pid, signal.SIGTERM)
            except OSError:
                pass
        pidfile.unlink(missing_ok=True)


def wait_install(serial_log: Path, port: int,
                 sleep: Callable[[float], None],
                 probe: Callable[[int], bool],
                 max_iter: int = 480, interval: float = 20.0
                 ) -> Tuple[str, int]:
    """run_install wait loop: break on serial mark (no SSH) or SSH probe.

    Returns (outcome, iterations): 'mark', 'ssh' or 'timeout'.
    """
    i = 0
    while i < max_iter:
        if INSTALL_MARK.search(read_serial(serial_log)):
            return "mark", i
        if probe(port):
            return "ssh", i
        sleep(interval)
        i += 1
    return "timeout", max_iter


def wait_serial(serial_log: Path, pattern, sleep: Callable[[float], None],
                max_iter: int = 90, interval: float = 20.0) -> Tuple[bool, int]:
    i = 0
    while i < max_iter:
        if pattern.search(read_serial(serial_log)):
            return True, i
        sleep(interval)
        i += 1
    return False, max_iter


def prepare_disks(recipe: Recipe, vm: Path, runner=run_cmd) -> None:
    for d in recipe.disks:
        path = vm / d.file
        if d.kind == "clone":
            runner(["cp", "-c", str(vm / STANDIN), str(path)], check=True)
        elif d.kind == "qcow2":
            if path.exists():
                path.unlink()
            runner(["qemu-img", "create", "-q", "-f", "qcow2", str(path), d.size],
                   check=True)
        elif d.kind == "raw-somedata":
            if path.exists():
                path.unlink()
            runner(["mkfile", "-n", d.size, str(path)], check=True)
            runner(["sgdisk", "-n", "1:2048:+1G", "-t", "1:8300",
                    "-c", "1:somedata", str(path)], check=True)
        else:
            raise ValueError("unknown disk kind %r" % d.kind)


def launch(recipe: Recipe, vm: Path, runner=run_cmd,
           with_ssh: bool = True) -> str:
    """Clone the stick, build qemu args like qemu-run.sh, launch. Returns the
    'started ...' message."""
    stick_copy = vm / (recipe.name + "-stick.img")
    runner(["cp", "-c", str(vm / STICK_NAME), str(stick_copy)], check=True)
    args = [recipe.name, "--sb", "--fresh-vars", "--stick", str(stick_copy)]
    for d in recipe.disks:
        args += ["--nvme", "%s:%s" % (vm / d.file, d.nvme_serial)]
    if with_ssh:
        args += ["--ssh", str(recipe.port)]
    args += ["--serial", recipe.sys_serial]
    ns = qemu_run.parse_args(args)
    return qemu_run.prepare_and_launch(ns, vm, runner=runner)


def run_install(recipe: Recipe, vm: Path, *, runner=run_cmd,
                sleep: Callable[[float], None] = time.sleep,
                now: Callable[[], float] = time.time,
                probe: Optional[Callable[[int], bool]] = None) -> TestResult:
    name = recipe.name
    e = vm / "logs" / (name + "-evidence.txt")
    serial_log = vm / "logs" / (name + ".serial.log")
    t0 = now()
    e.write_text("%s start %s\n" % (name, now_dmy()))
    started = launch(recipe, vm, runner=runner, with_ssh=True)
    with e.open("a") as fh:
        fh.write(started + "\n")
    if probe is None:
        probe = lambda p: ssh_probe_ok(p, runner)
    outcome, _ = wait_install(serial_log, recipe.port, sleep, probe)
    mins = int((now() - t0) // 60)
    if outcome == "ssh":
        sleep(60)  # first boot settles (cloud-init, ufw)
        with e.open("a") as fh:
            fh.write("SSH up after %d min at %s\n" % (mins, now_hm()))
        collect_evidence(name, recipe.port, vm, runner)
        result = TestResult(name, True, "SSH up")
    else:
        with e.open("a") as fh:
            fh.write("NO SSH after %d min\n" % mins)
            for ln in grep_lines(read_serial(serial_log), NO_SSH_TAIL)[-15:]:
                fh.write(ln + "\n")
        msg = ("serial mark: STAGE 1 STOPPED/STAGE 2 REFUSED"
               if outcome == "mark" else "no SSH after %d min" % mins)
        result = TestResult(name, False, msg)
    stop_vm(name, vm, sleep=sleep)
    result.evidence = e.read_text(errors="replace")
    return result


def run_t9(recipe: Recipe, vm: Path, *, runner=run_cmd,
           sleep: Callable[[float], None] = time.sleep,
           now: Callable[[], float] = time.time) -> TestResult:
    name = recipe.name
    e = vm / "logs" / (name + "-evidence.txt")
    serial_log = vm / "logs" / (name + ".serial.log")
    disk = vm / recipe.disks[0].file
    if disk.exists():
        disk.unlink()
    runner(["mkfile", "-n", recipe.disks[0].size, str(disk)], check=True)
    runner(["sgdisk", "-n", "1:2048:+1G", "-t", "1:8300", "-c", "1:somedata",
            str(disk)], check=True)
    before = sha256_file(disk)
    e.write_text("t9 start %s\n" % now_dmy())
    started = launch(recipe, vm, runner=runner, with_ssh=False)
    with e.open("a") as fh:
        fh.write(started + "\n")
    stopped, _ = wait_serial(serial_log, T9_MARK, sleep)
    with e.open("a") as fh:
        for ln in grep_lines(read_serial(serial_log), T9_HEAD)[:4]:
            fh.write(ln + "\n")
    stop_vm(name, vm, sleep=sleep)
    after = sha256_file(disk)
    with e.open("a") as fh:
        if after == before:
            fh.write("t9 disk unchanged (sha256 equal)\n")
        else:
            fh.write("t9 DISK CHANGED\n")
    ok = stopped and after == before
    if not stopped:
        msg = "STAGE 1 STOPPED not seen in serial log"
    elif after != before:
        msg = "t9 DISK CHANGED"
    else:
        msg = "STAGE 1 STOPPED, disk unchanged"
    return TestResult(name, ok, msg, e.read_text(errors="replace"))


def write_junit(results: List[TestResult], path: Path) -> None:
    failures = sum(1 for r in results if not r.ok)
    suite = ET.Element("testsuite", {
        "name": "adaptive-disks",
        "tests": str(len(results)),
        "failures": str(failures),
        "time": "%.3f" % sum(r.elapsed for r in results),
    })
    for r in results:
        case = ET.SubElement(suite, "testcase", {
            "name": r.name, "time": "%.3f" % r.elapsed})
        if not r.ok:
            fail = ET.SubElement(case, "failure", {"message": r.message})
            fail.text = r.message
        out = ET.SubElement(case, "system-out")
        out.text = r.evidence
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    ET.ElementTree(suite).write(str(path), encoding="utf-8",
                                xml_declaration=True)


def run_one(name: str, vm: Path, **kwargs) -> TestResult:
    recipe = RECIPES[name]
    if name == "t9":
        return run_t9(recipe, vm, **kwargs)
    return run_install(recipe, vm, **kwargs)


def main(argv: Optional[Sequence[str]] = None) -> int:
    p = argparse.ArgumentParser(
        prog="run-adaptive-disks.py",
        usage="run-adaptive-disks.py [t9 t6 t8 t7 t5] [--junit path]")
    p.add_argument("tests", nargs="*")
    p.add_argument("--junit", default="", help="write junit.xml to this path")
    ns = p.parse_args(argv)
    tests = ns.tests or list(DEFAULT_TESTS)
    vm = VM_DIR
    stick = vm / STICK_NAME
    if not stick.exists() or stick.stat().st_size == 0:
        log("no test stick %s (make-test-stick.py first)" % stick)
        return 1
    (vm / "logs").mkdir(parents=True, exist_ok=True)
    results: List[TestResult] = []
    for t in tests:
        started = time.time()
        if t not in RECIPES:
            log("unknown test %s" % t)
            results.append(TestResult(t, False, "unknown test"))
            continue
        if t != "t9":
            prepare_disks(RECIPES[t], vm)  # t9 preps its own raw disk in run_t9
        result = run_one(t, vm)
        result.elapsed = time.time() - started
        results.append(result)
        log("== %s done %s" % (t, now_hm()))
        for ln in result.evidence.splitlines()[-30:]:
            log(ln)
    if ns.junit:
        write_junit(results, Path(ns.junit))
        log("junit written to %s" % ns.junit)
    return 0


if __name__ == "__main__":
    sys.exit(main())
