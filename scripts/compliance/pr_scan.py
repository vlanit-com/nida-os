#!/usr/bin/env python3
"""Fast PR scan: pins, lockfiles, policy present. No ISO build."""
from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, load_yaml  # noqa: E402


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.parse_args(argv)
    started = time.perf_counter()
    errors = []
    policy = ROOT / "compliance/policy.yaml"
    if not policy.is_file():
        errors.append("нет compliance/policy.yaml")
    else:
        data = load_yaml(policy)
        if data.get("unknown_license") != "block":
            errors.append("policy.unknown_license должен быть block")
        if data.get("enforce") not in {"report", "block"}:
            errors.append("policy.enforce должен быть report или block")
    build = (ROOT / "config/build.yaml").read_text(encoding="utf-8")
    if "digest:" not in build or "mikopbx" not in build:
        errors.append("config/build.yaml без pin MikoPBX")
    crate_map = ROOT / "compliance/crate-licenses.json"
    mapped = {}
    if crate_map.is_file():
        mapped = json.loads(crate_map.read_text(encoding="utf-8"))
    else:
        errors.append("нет compliance/crate-licenses.json")
    for lock in (ROOT / "onboard/Cargo.lock", ROOT / "installer/tui-cursive/Cargo.lock",
                 ROOT / "rust/Cargo.lock"):
        if not lock.is_file():
            errors.append(f"нет {lock.relative_to(ROOT)}")
            continue
        name = version = ""
        for line in lock.read_text(encoding="utf-8").splitlines():
            if line.startswith("name = "):
                name = line.split("=", 1)[1].strip().strip('"')
            elif line.startswith("version = "):
                version = line.split("=", 1)[1].strip().strip('"')
            elif line.startswith("[[package]]") or line == "":
                if name and f"{name}@{version}" not in mapped and name not in {"nida-onboard", "nida-tui", "nida-probe", "nida-validate", "nida-gui", "nida-doctor"}:
                    errors.append(f"нет лицензии crate {name}@{version}")
                if line.startswith("[[package]]"):
                    name = version = ""
        if name and f"{name}@{version}" not in mapped and name not in {"nida-onboard", "nida-tui", "nida-probe", "nida-validate", "nida-gui", "nida-doctor"}:
            errors.append(f"нет лицензии crate {name}@{version}")
    slim = (ROOT / "scripts/slim-rootfs.sh").read_text(encoding="utf-8")
    if "usr/share/licenses/nida" not in slim:
        errors.append("slim-rootfs.sh не сохраняет copyright")
    elapsed_ms = int((time.perf_counter() - started) * 1000)
    if errors:
        for err in errors:
            print("FAIL", err)
        print(f"duration_ms={elapsed_ms}")
        return 1
    print("OK pr-scan")
    print(f"duration_ms={elapsed_ms}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
