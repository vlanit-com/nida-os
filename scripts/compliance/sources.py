#!/usr/bin/env python3
"""Index corresponding-source URLs from an inventory. Does not download tarballs."""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import write_json  # noqa: E402

SOURCE_RE = re.compile(r"^([^;(\s]+)(?:\s+\(([^)]+)\))?")
SNAPSHOT = "https://snapshot.debian.org/package/{name}/{version}/"
APORTS = "https://gitlab.alpinelinux.org/alpine/aports/-/commit/{commit}"
CRATE = "https://crates.io/crates/{name}/{version}"


def source_name_version(row: dict) -> tuple[str, str]:
    origin = (row.get("origin") or row.get("name") or "").split()[0]
    src = (row.get("source") or origin).strip()
    match = SOURCE_RE.match(src)
    name = match.group(1) if match else origin
    version = match.group(2) if match and match.group(2) else row.get("version", "")
    if ":" in version:
        version = version.split(":", 1)[1]
    return name or origin, version


def url_for(row: dict) -> str:
    kind = row.get("kind")
    if kind == "deb":
        name, version = source_name_version(row)
        if name and version:
            return SNAPSHOT.format(name=name, version=version)
        return ""
    if kind == "apk":
        commit = row.get("source") or ""
        if commit:
            return APORTS.format(commit=commit)
        return ""
    if kind == "crate":
        src = row.get("source") or ""
        if src.startswith("http"):
            return src
        name = row.get("name") or ""
        version = row.get("version") or ""
        if name and version:
            return CRATE.format(name=name, version=version)
        return ""
    src = row.get("source") or ""
    return src if str(src).startswith("http") else ""


def build_index(inventory: Path) -> dict:
    data = json.loads(inventory.read_text(encoding="utf-8"))
    rows = data.get("components") or []
    components = {}
    missing = []
    seen: set[tuple[str, str, str]] = set()
    for row in rows:
        kind = row.get("kind")
        if kind not in {"deb", "apk", "crate"}:
            continue
        key = (kind, row.get("name", ""), row.get("version", ""))
        if key in seen:
            continue
        seen.add(key)
        url = url_for(row)
        item = {
            "kind": kind,
            "name": row.get("name"),
            "version": row.get("version"),
            "origin": row.get("origin"),
            "source": row.get("source"),
            "url": url,
            "sha256": row.get("sha256"),
        }
        components[row.get("id") or f"{kind}:{row.get('name')}@{row.get('version')}"] = item
        if not url:
            missing.append(item)
    return {
        "inventory": str(inventory),
        "components": components,
        "missing_url": missing,
        "note": "URLs only. Source tarballs are not downloaded by this script.",
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inventory", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args(argv)
    index = build_index(args.inventory)
    write_json(args.out, index)
    print(f"components: {len(index['components'])}")
    print(f"missing_url: {len(index['missing_url'])}")
    print(f"out: {args.out}")
    return 1 if index["missing_url"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
