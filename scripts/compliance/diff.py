#!/usr/bin/env python3
"""Diff two compliance inventories."""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import write_json  # noqa: E402


def load(path: Path) -> dict[str, dict]:
    data = json.loads(path.read_text(encoding="utf-8"))
    rows = data.get("components") if isinstance(data, dict) else data
    return {f"{r['id']}|{r.get('where','')}": r for r in rows}


def diff(old: dict, new: dict) -> dict:
    added = sorted(set(new) - set(old))
    removed = sorted(set(old) - set(new))
    changed = []
    for key in sorted(set(old) & set(new)):
        a, b = old[key], new[key]
        fields = {}
        for field in (
            "version",
            "license",
            "sha256",
            "source",
            "arch",
            "origin",
            "patch",
        ):
            if a.get(field) != b.get(field):
                fields[field] = {"old": a.get(field), "new": b.get(field)}
        if fields:
            changed.append({"id": key, "fields": fields})
    return {"added": added, "removed": removed, "changed": changed}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--old", type=Path, required=True)
    parser.add_argument("--new", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args(argv)
    result = diff(load(args.old), load(args.new))
    write_json(args.out / "inventory.diff.json", result)
    lines = [
        f"added: {len(result['added'])}",
        f"removed: {len(result['removed'])}",
        f"changed: {len(result['changed'])}",
        "",
    ]
    for key in result["added"]:
        lines.append(f"+ {key}")
    for key in result["removed"]:
        lines.append(f"- {key}")
    for item in result["changed"]:
        lines.append(f"~ {item['id']}")
        for field, delta in item["fields"].items():
            lines.append(f"    {field}: {delta.get('old')} -> {delta.get('new')}")
    (args.out / "inventory.diff.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines[:3]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
