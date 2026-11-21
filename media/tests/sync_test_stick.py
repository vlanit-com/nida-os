#!/usr/bin/env python3
"""Refresh the VLANit files (not the big ISOs) on the QEMU test stick.

Python port of sync-test-stick.sh with the task-#572 contract: sync
boot/grub/grub.cfg and vlanit/{lib,stage1,stage2}/, plus
vlanit/py/ (the built zipapp lives in the staging tree, written by tooling
build — skipped when absent), plus
media/tests/prep-windows-standin.sh -> v:/vlanit-test/.

mtools is pointed at the image via MTOOLSRC with an offset at GPT partition 3.

Usage: sync_test_stick.py [IMG]   (default tools/vm/test-stick.img)
"""
import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path
from typing import Optional, Sequence

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent.parent
VM_DIR = PROJ / "tools" / "vm"

REFRESH_DIRS = ["lib", "stage1", "stage2"]
MTOOLS_DIRS = ["lib", "stage1", "stage2", "autoinstall", "grub"]
PREP_SCRIPT = "prep-windows-standin.sh"


def run(argv, check=True, capture=True, env=None):
    return subprocess.run(argv, check=check, capture_output=capture, text=True,
                          env=env)


def first_sector_p3(img: Path, runner=run) -> int:
    out = runner(["sgdisk", "-i", "3", str(img)]).stdout
    for line in out.splitlines():
        if "First sector" in line:
            return int(line.split()[2])
    raise ValueError("First sector not found in sgdisk -i 3 output: %r"
                     % out[:200])


def write_mtoolsrc(path: Path, img: Path, first_sector: int) -> None:
    path.write_text('drive v: file="%s" offset=%d\n' % (img, first_sector * 512))


def copy_files(src_dir: Path, dst_dir: Path) -> None:
    dst_dir.mkdir(parents=True, exist_ok=True)
    for f in sorted(src_dir.iterdir()):
        if f.is_file():
            shutil.copyfile(str(f), str(dst_dir / f.name))


def refresh_staging(proj: Path, stage: Path) -> None:
    vlb = proj / "media" / "vlboot"
    (stage / "boot" / "grub").mkdir(parents=True, exist_ok=True)
    shutil.copyfile(str(vlb / "boot" / "grub" / "grub.cfg"),
                    str(stage / "boot" / "grub" / "grub.cfg"))
    for d in REFRESH_DIRS:
        copy_files(vlb / "vlanit" / d, stage / "vlanit" / d)


def mcopy(runner, env, src: Path, dst: str) -> None:
    runner(["mcopy", "-o", str(src), dst], env=env)


def mcopy_dir(runner, env, src_dir: Path, dst_prefix: str) -> None:
    for f in sorted(src_dir.iterdir()):
        if f.is_file():
            mcopy(runner, env, f, dst_prefix + "/" + f.name)


def sync_stick(img: Path, vm: Path = VM_DIR, proj: Path = PROJ, runner=run,
               mtoolsrc: Optional[Path] = None) -> None:
    stage = vm / "staging" / "vlboot"
    start = first_sector_p3(img, runner)
    if mtoolsrc is None:
        mtoolsrc = vm / "run" / ("mtoolsrc.%d" % os.getpid())
    mtoolsrc.parent.mkdir(parents=True, exist_ok=True)
    write_mtoolsrc(mtoolsrc, img, start)
    env = dict(os.environ, MTOOLSRC=str(mtoolsrc))
    try:
        refresh_staging(proj, stage)
        mcopy(runner, env, stage / "boot" / "grub" / "grub.cfg",
              "v:/boot/grub/grub.cfg")
        for d in MTOOLS_DIRS:
            mcopy_dir(runner, env, stage / "vlanit" / d, "v:/vlanit/" + d)
        py_stage = stage / "vlanit" / "py"
        if py_stage.is_dir():
            mcopy_dir(runner, env, py_stage, "v:/vlanit/py")
        mcopy(runner, env, HERE / PREP_SCRIPT, "v:/vlanit-test/" + PREP_SCRIPT)
    finally:
        mtoolsrc.unlink(missing_ok=True)
    print("test stick refreshed")


def main(argv: Optional[Sequence[str]] = None) -> int:
    p = argparse.ArgumentParser(prog="sync-test-stick.py",
                                usage="sync_test_stick.py [IMG]")
    p.add_argument("img", nargs="?", default=None)
    ns = p.parse_args(argv)
    img = Path(ns.img) if ns.img else VM_DIR / "test-stick.img"
    sync_stick(img)
    return 0


if __name__ == "__main__":
    sys.exit(main())
