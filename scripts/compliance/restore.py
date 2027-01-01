#!/usr/bin/env python3
"""Build a matrix of published releases vs license/source kits."""
from __future__ import annotations

import argparse
import json
import urllib.request
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, github_headers, sha256_file, write_json  # noqa: E402

API = "https://api.github.com/repos/vlanit-com/nida-os/releases?per_page=100"
SRC = "https://api.github.com/repos/vlanit-com/nida-os-sources/releases?per_page=100"
LOCAL_ROOTS = (
    Path("/home/marvel/projects"),
    ROOT / "dist",
)


def fetch(url: str):
    req = urllib.request.Request(url, headers=github_headers())
    with urllib.request.urlopen(req, timeout=30) as resp:
        return json.loads(resp.read().decode())


def assets(release: dict) -> list[dict]:
    return list(release.get("assets") or [])


def names(release: dict) -> set[str]:
    return {a["name"] for a in assets(release)}


def digest_of(release: dict, pred) -> str:
    for asset in assets(release):
        if pred(asset["name"]):
            return asset.get("digest") or ""
    return ""


def asset_name(release: dict, pred) -> str:
    for asset in assets(release):
        if pred(asset["name"]):
            return asset["name"]
    return ""


def find_local(filename: str) -> Path | None:
    if not filename:
        return None
    for root in LOCAL_ROOTS:
        if not root.exists():
            continue
        direct = root / filename
        if direct.is_file():
            return direct
        dist = root / "dist" / filename
        if dist.is_file():
            return dist
        try:
            for path in root.glob(f"*/dist/{filename}"):
                if path.is_file():
                    return path
        except OSError:
            continue
    hist = ROOT / "build/historical"
    if hist.is_dir():
        for path in hist.rglob(filename):
            if path.is_file():
                return path
    return None


def local_evidence(filename: str, published_digest: str) -> dict:
    path = find_local(filename)
    if path is None:
        return {"local": False, "path": "", "sha256": "", "matches_published": False}
    digest = sha256_file(path)
    published = published_digest.removeprefix("sha256:")
    return {
        "local": True,
        "path": str(path),
        "sha256": digest,
        "matches_published": bool(published) and digest == published,
    }


def coverage_flag(present: bool, covered: bool) -> str:
    if not present:
        return "absent"
    return "covered" if covered else "missing"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "build/compliance-restore-matrix.json")
    args = parser.parse_args(argv)
    releases = fetch(API)
    try:
        sources = {r["tag_name"]: r for r in fetch(SRC)}
    except Exception:
        sources = {}
    matrix = []
    blockers = []
    for rel in releases:
        tag = rel["tag_name"]
        ver = tag[1:] if tag.startswith("v") else tag
        asset_names = names(rel)
        src = sources.get(tag)
        src_assets = names(src) if src else set()
        debian_iso = any(n.endswith("-amd64.iso") and "alpine" not in n for n in asset_names)
        alpine_iso = any("alpine-amd64.iso" in n for n in asset_names)
        licenses = any("licen" in n and "alpine" not in n for n in asset_names)
        alpine_licenses = any("alpine" in n and "licen" in n for n in asset_names)
        source_tar = any("source" in n for n in src_assets)
        ota_names = sorted(n for n in asset_names if n.startswith("nida-update-") and not n.endswith(".asc") and not n.endswith(".sha256"))
        ota = bool(ota_names)
        ota_licenses = any(n.startswith("nida-update-") and "licen" in n for n in asset_names)
        debian_name = asset_name(rel, lambda n: n.endswith("-amd64.iso") and "alpine" not in n)
        alpine_name = asset_name(rel, lambda n: "alpine-amd64.iso" in n)
        ota_name = ota_names[0] if ota_names else ""
        debian_digest = digest_of(rel, lambda n: n.endswith("-amd64.iso") and "alpine" not in n)
        alpine_digest = digest_of(rel, lambda n: "alpine-amd64.iso" in n)
        ota_digest = digest_of(rel, lambda n: n == ota_name) if ota_name else ""
        debian_local = local_evidence(debian_name or f"Nida-OS-{ver}-amd64.iso", debian_digest)
        alpine_local = local_evidence(alpine_name or f"Nida-OS-{ver}-alpine-amd64.iso", alpine_digest)
        ota_local = local_evidence(ota_name, ota_digest) if ota_name else {
            "local": False, "path": "", "sha256": "", "matches_published": False
        }
        status = "complete" if debian_iso and licenses and source_tar else "gap"
        row_blockers = []
        if alpine_iso and not alpine_licenses:
            status = "gap"
            row_blockers.append("alpine-license-kit-missing")
        if tag == "v1.4.13":
            row_blockers.append("mikopbx-t2-licenses-missing")
            status = "gap"
        if debian_iso and not licenses:
            row_blockers.append("debian-license-kit-missing")
        if debian_iso and not source_tar:
            row_blockers.append("debian-sources-missing")
        if ota and not ota_licenses:
            status = "gap"
            row_blockers.append("ota-license-kit-missing")
        if debian_iso and not debian_local["local"]:
            row_blockers.append("historical-debian-iso-not-local")
        elif debian_iso and debian_local["local"] and not debian_local["matches_published"]:
            row_blockers.append("historical-debian-iso-digest-mismatch")
        if alpine_iso and not alpine_local["local"]:
            row_blockers.append("historical-alpine-iso-not-local")
        elif alpine_iso and alpine_local["local"] and not alpine_local["matches_published"]:
            row_blockers.append("historical-alpine-iso-digest-mismatch")
        if ota and not ota_local["local"]:
            row_blockers.append("historical-ota-not-local")
        restore = "blocked"
        if debian_local.get("matches_published") or alpine_local.get("matches_published"):
            restore = "local-iso-evidence"
        if licenses and source_tar and tag == "v1.4.13":
            restore = "published-debian-kit"
        if status == "complete":
            restore = "complete"
        row = {
            "tag": tag,
            "debian_iso": debian_iso,
            "alpine_iso": alpine_iso,
            "ota": ota,
            "ota_assets": ota_names,
            "licenses": licenses,
            "alpine_licenses": alpine_licenses,
            "ota_licenses": ota_licenses,
            "debian_sources": source_tar,
            "debian_iso_digest": debian_digest,
            "alpine_iso_digest": alpine_digest,
            "ota_digest": ota_digest,
            "licenses_digest": digest_of(rel, lambda n: "licen" in n and "alpine" not in n and n.endswith((".tar.gz", ".tar"))),
            "alpine_licenses_digest": digest_of(rel, lambda n: "alpine" in n and "licen" in n),
            "sources_digest": digest_of(src, lambda n: n.endswith("-source.tar")) if src else "",
            "coverage": {
                "debian_iso": coverage_flag(debian_iso, licenses and source_tar),
                "alpine_iso": coverage_flag(alpine_iso, alpine_licenses),
                "ota": coverage_flag(ota, ota_licenses),
                "mikopbx": "missing" if tag == "v1.4.13" else ("unknown" if debian_iso or alpine_iso else "absent"),
            },
            "local": {
                "debian": debian_local,
                "alpine": alpine_local,
                "ota": ota_local,
            },
            "restore": restore,
            "html_url": rel.get("html_url", ""),
            "blockers": row_blockers,
            "status": status,
        }
        if row["status"] == "complete" and row_blockers:
            row["status"] = "gap"
        matrix.append(row)
        for reason in row_blockers:
            blockers.append({"tag": tag, "reason": reason})
    write_json(args.out, {"releases": matrix, "blockers": blockers})
    for row in matrix:
        print(
            f"{row['tag']}\tdebian={row['debian_iso']}\talpine={row['alpine_iso']}"
            f"\tota={row['ota']}\tlicenses={row['licenses']}\tsources={row['debian_sources']}"
            f"\t{row['status']}\t{row['restore']}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
