#!/usr/bin/env python3
"""Run a command as root in a test VM over SSH — Python port of vm-sudo.sh.

Key login as vlanit, sudo password from secrets/lab01.env
(LAB01_CONSOLE_PASSWORD). Usage: vm_sudo.py PORT 'command'
"""
import argparse
import re
import shlex
import subprocess
import sys
from pathlib import Path
from typing import List, Optional, Sequence

HERE = Path(__file__).resolve().parent
PROJ = HERE.parent.parent
ENV_PATH = PROJ / "secrets" / "lab01.env"

SSH_OPTS = ["-o", "StrictHostKeyChecking=no",
            "-o", "UserKnownHostsFile=/dev/null",
            "-o", "LogLevel=ERROR",
            "-o", "BatchMode=yes",
            "-o", "ConnectTimeout=30"]


def read_password(env_path: Path = ENV_PATH) -> str:
    for line in Path(env_path).read_text().splitlines():
        m = re.match(r"^LAB01_CONSOLE_PASSWORD=(.*)$", line)
        if m:
            return m.group(1)
    raise KeyError("LAB01_CONSOLE_PASSWORD not found in %s" % env_path)


def build_remote(command: str) -> str:
    """bash: sudo -S -p '' bash -c $(printf '%q' "$*") — shlex.quote == %q."""
    return "sudo -S -p '' bash -c " + shlex.quote(command)


def build_argv(port: int, command: str) -> List[str]:
    return ["ssh"] + SSH_OPTS + ["-p", str(port), "vlanit@127.0.0.1",
                                 build_remote(command)]


def run_sudo(port: int, command: str, runner=subprocess.run,
             env_path: Path = ENV_PATH) -> int:
    pw = read_password(env_path)
    proc = runner(build_argv(port, command), input=(pw + "\n").encode(),
                  check=False)
    return int(getattr(proc, "returncode", 0))


def main(argv: Optional[Sequence[str]] = None) -> int:
    p = argparse.ArgumentParser(prog="vm-sudo.py", usage="vm-sudo.py PORT 'command'")
    p.add_argument("port", type=int)
    p.add_argument("command", nargs=argparse.REMAINDER)
    ns = p.parse_args(argv)
    return run_sudo(ns.port, " ".join(ns.command))


if __name__ == "__main__":
    sys.exit(main())
