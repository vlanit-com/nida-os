#!/usr/bin/env python3
"""Build the QEMU test stick — Python port of make-test-stick.sh (macOS only).

Layout mirrors the Netac p1 EFI FAT32 (200M), p2 exFAT "US9" (8G) with a
dummy "Alina_pictures_TEST" payload that must never change, p3 FAT32 "VLBOOT"
(5G) with tools/vm/staging/vlboot plus a test-only grub/test.cfg (serial
console). Control sha256 of the US9 payload is written next to the image.

Usage: make_test_stick.py [IMG]   (default tools/vm/test-stick.img)
"""
import argparse
import hashlib
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Optional, Sequence

TEST_CFG = (
    'serial --unit=0 --speed=115200\n'
    'terminal_input console serial\n'
    'terminal_output console serial\n'
    'set vl_console="console=tty0 console=ttyS0,115200"\n'
)

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent.parent
VM_DIR = PROJ / "tools" / "vm"

PHOTO_NAME = "photo1.bin"
PHOTO_SIZE = 3000000
PAYLOAD_DIR = "Alina_pictures_TEST"


def run(argv, check=True, capture=True):
    return subprocess.run(argv, check=check, capture_output=capture, text=True)


def mount_point(info_output: str) -> str:
    for line in info_output.splitlines():
        if "Mount Point" in line:
            return line.split(":", 1)[1].strip()
    raise ValueError("no Mount Point in diskutil info output: %r"
                     % info_output[:200])


def us9_checksum_path(img: Path) -> Path:
    name = str(img)
    if name.endswith(".img"):
        name = name[:-4]
    return Path(name + "-us9-before.sha256")


def write_us9_checksums(us9: Path, img: Path) -> Path:
    root = us9 / PAYLOAD_DIR
    lines = []
    files = sorted(p for p in root.rglob("*")
                   if p.is_file() and not p.name.startswith("._"))
    for p in files:
        digest = hashlib.sha256(p.read_bytes()).hexdigest()
        lines.append("%s  %s" % (digest, p.relative_to(us9).as_posix()))
    out = us9_checksum_path(img)
    out.write_text("".join(l + "\n" for l in lines))
    return out


def delete_apple_double(root: Path) -> None:
    if not root.is_dir():
        return
    for dirpath, dirnames, filenames in os.walk(root, topdown=False):
        for name in filenames:
            if name.startswith("._"):
                try:
                    Path(dirpath, name).unlink()
                except OSError:
                    pass
        for name in dirnames:
            if name.startswith("._"):
                shutil.rmtree(Path(dirpath, name), ignore_errors=True)


def build_stick(img: Path, vm: Path = VM_DIR, runner=run) -> None:
    stage = vm / "staging" / "vlboot"
    runner(["rm", "-f", str(img)])
    runner(["mkfile", "-n", "14g", str(img)])
    runner(["sgdisk", "-o", str(img)])
    runner(["sgdisk",
            "-n", "1:2048:+200M", "-t", "1:EF00", "-c", "1:EFI System Partition",
            "-n", "2:0:+8G", "-t", "2:0700", "-c", "2:US9",
            "-n", "3:0:+5G", "-t", "3:0700", "-c", "3:VLBOOT",
            str(img)])
    out = runner(["hdiutil", "attach", "-imagekey",
                  "diskimage-class=CRawDiskImage", "-nomount", str(img)]).stdout
    dev = out.split()[0]
    print("attached %s" % dev)
    try:
        runner(["newfs_msdos", "-F", "32", "-v", "EFI", dev + "s1"])
        runner(["newfs_exfat", "-v", "US9", dev + "s2"])
        runner(["newfs_msdos", "-F", "32", "-v", "VLBOOT", dev + "s3"])
        runner(["diskutil", "mount", dev + "s2"])
        runner(["diskutil", "mount", dev + "s3"])
        us9 = Path(mount_point(runner(["diskutil", "info", dev + "s2"]).stdout))
        vlb = Path(mount_point(runner(["diskutil", "info", dev + "s3"]).stdout))
        print("US9=%s VLBOOT=%s" % (us9, vlb))
        payload = us9 / PAYLOAD_DIR
        payload.mkdir(parents=True, exist_ok=True)
        (payload / PHOTO_NAME).write_bytes(os.urandom(PHOTO_SIZE))
        (payload / "note.txt").write_text("hello\n")
        runner(["rsync", "-rt", str(stage) + "/", str(vlb) + "/"])
        (vlb / "vlanit" / "grub").mkdir(parents=True, exist_ok=True)
        (vlb / "vlanit" / "grub" / "test.cfg").write_text(TEST_CFG)
        write_us9_checksums(us9, img)
        runner(["dot_clean", str(vlb)], check=False)
        delete_apple_double(vlb)
        delete_apple_double(us9)
        for d in (".fseventsd", ".Spotlight-V100", ".Trashes"):
            shutil.rmtree(vlb / d, ignore_errors=True)
        runner(["sync"])
        runner(["diskutil", "unmount", dev + "s2"])
        runner(["diskutil", "unmount", dev + "s3"])
        print("test stick ready: %s" % img)
    finally:
        runner(["hdiutil", "detach", dev], check=False)


def main(argv: Optional[Sequence[str]] = None) -> int:
    p = argparse.ArgumentParser(prog="make-test-stick.py",
                                usage="make_test_stick.py [IMG]")
    p.add_argument("img", nargs="?", default=None)
    ns = p.parse_args(argv)
    img = Path(ns.img) if ns.img else VM_DIR / "test-stick.img"
    build_stick(img)
    return 0


if __name__ == "__main__":
    sys.exit(main())
