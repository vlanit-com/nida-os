#!/usr/bin/env python3
"""Build license notices, source index and cache."""
from __future__ import annotations

import argparse
import datetime as dt
import json
import shutil
import tarfile
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, sha256_file, write_json  # noqa: E402


def cache_dir(cache: Path, digest: str) -> Path:
    return cache / digest


def expired_decision_ids(decisions: Path, today: dt.date) -> list[str]:
    if not decisions.is_file():
        return []
    from common import load_yaml  # noqa: WPS433

    doc = load_yaml(decisions)
    expired = []
    for item in list(doc.get("decisions") or []) + list(doc.get("exceptions") or []):
        expires = item.get("expires")
        if not expires:
            continue
        if dt.date.fromisoformat(str(expires)) < today:
            expired.append(str(item.get("id", "")))
    return expired


def build_bundle(
    inventory: Path,
    out: Path,
    cache: Path,
    policy: Path | None = None,
    decisions: Path | None = None,
    today: dt.date | None = None,
) -> dict:
    data = json.loads(inventory.read_text(encoding="utf-8"))
    rows = data.get("components") or []
    out.mkdir(parents=True, exist_ok=True)
    cache.mkdir(parents=True, exist_ok=True)
    policy = policy or (ROOT / "compliance/policy.yaml")
    decisions = decisions or (ROOT / "compliance/decisions.yaml")
    today = today or dt.date.today()
    digest = sha256_file(inventory)
    extra = ""
    if policy.is_file():
        extra += sha256_file(policy)
    if decisions.is_file():
        extra += sha256_file(decisions)
    expired = expired_decision_ids(decisions, today)
    if extra:
        import hashlib

        digest = hashlib.sha256((digest + extra).encode()).hexdigest()
    cached = cache_dir(cache, digest)
    reused = (
        not expired
        and cached.is_dir()
        and (cached / "THIRD_PARTY_NOTICES.txt").is_file()
    )
    if reused:
        for name in (
            "THIRD_PARTY_NOTICES.txt",
            "LICENSE",
            "sources-index.json",
            "compliance-manifest.json",
        ):
            src = cached / name
            if src.is_file():
                shutil.copy2(src, out / name)
    else:
        notices = ["Nida OS third-party notices", ""]
        source_components = {}
        missing_copyright = []
        for row in rows:
            notices.append(
                f"- {row.get('name')} {row.get('version')} [{row.get('kind')}/{row.get('where')}] {row.get('license') or 'UNKNOWN'}"
            )
            if row.get("kind") in {"deb", "apk", "container", "composer", "crate"} and row.get("source"):
                source_components[row["id"]] = {
                    "source": row.get("source"),
                    "version": row.get("version"),
                    "sha256": row.get("sha256"),
                    "origin": row.get("origin"),
                }
            if row.get("kind") == "deb" and not row.get("license"):
                missing_copyright.append(row["id"])
        (out / "THIRD_PARTY_NOTICES.txt").write_text("\n".join(notices) + "\n", encoding="utf-8")
        license_src = ROOT / "LICENSE"
        if license_src.is_file():
            shutil.copy2(license_src, out / "LICENSE")
        index = {
            "inventory": str(inventory),
            "components": source_components,
            "missing_license": missing_copyright,
        }
        write_json(out / "sources-index.json", index)
        manifest = {
            "inventory_sha256": digest,
            "cache_reused": False,
            "notices": str(out / "THIRD_PARTY_NOTICES.txt"),
            "sources_index": str(out / "sources-index.json"),
        }
        write_json(out / "compliance-manifest.json", manifest)
        cached.mkdir(parents=True, exist_ok=True)
        for name in (
            "THIRD_PARTY_NOTICES.txt",
            "LICENSE",
            "sources-index.json",
            "compliance-manifest.json",
        ):
            src = out / name
            if src.is_file():
                shutil.copy2(src, cached / name)
    tar_path = out / "compliance-bundle.tar"
    with tarfile.open(tar_path, "w") as tf:
        for name in ("THIRD_PARTY_NOTICES.txt", "LICENSE", "sources-index.json", "compliance-manifest.json"):
            p = out / name
            if p.is_file():
                tf.add(p, arcname=name)
    manifest = json.loads((out / "compliance-manifest.json").read_text(encoding="utf-8"))
    manifest["cache_reused"] = reused
    manifest["notices"] = str(out / "THIRD_PARTY_NOTICES.txt")
    manifest["sources_index"] = str(out / "sources-index.json")
    write_json(out / "compliance-manifest.json", manifest)
    return manifest


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inventory", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cache", type=Path, default=ROOT / "build/compliance-cache")
    parser.add_argument("--policy", type=Path, default=ROOT / "compliance/policy.yaml")
    parser.add_argument("--decisions", type=Path, default=ROOT / "compliance/decisions.yaml")
    args = parser.parse_args(argv)
    manifest = build_bundle(
        args.inventory,
        args.out,
        args.cache,
        policy=args.policy,
        decisions=args.decisions,
    )
    print(json.dumps(manifest, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
