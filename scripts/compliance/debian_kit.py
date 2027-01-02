#!/usr/bin/env python3
"""Build an unpublished Debian licence kit draft from inventory.json."""
from __future__ import annotations

import argparse
import json
import re
import shutil
import tempfile
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT  # noqa: E402
from inventory import (  # noqa: E402
    _extract_iso,
    _extract_squash,
    _extract_tar_zst,
    apply_license_map,
)

SOURCE_RE = re.compile(r"^([^;(\s]+)(?:\s+\(([^)]+)\))?")
WHERE_MAP = {
    "debian-live": "installer",
    "live": "installer",
    "installer": "installer",
    "debian-golden": "system",
    "golden": "system",
    "system": "system",
}
PROGRAM_MAP = {
    "nida-tui": "installer",
    "nida-validate": "installer",
    "nida-gui": "installer",
    "installer": "installer",
    "nida-onboard": "nida-onboard",
    "nida-probe": "nida-probe",
    "nida-doctor": "nida-doctor",
}


def write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def map_where(raw: str) -> str:
    parts: list[str] = []
    for token in (raw or "").replace(",", "+").split("+"):
        label = WHERE_MAP.get(token.strip(), token.strip())
        if label and label not in parts:
            parts.append(label)
    order = [x for x in ("installer", "system") if x in parts]
    extra = [x for x in parts if x not in order]
    return "+".join(order + extra)


def merge_where(left: str, right: str) -> str:
    return map_where("+".join(x for x in (left, right) if x))


def source_name_version(row: dict) -> tuple[str, str]:
    origin = (row.get("origin") or row.get("name") or "").split()[0]
    src = (row.get("source") or origin).strip()
    match = SOURCE_RE.match(src)
    name = match.group(1) if match else origin
    version = match.group(2) if match and match.group(2) else row.get("version", "")
    return name or origin, version


def file_version(version: str) -> str:
    # Debian kit filenames drop the epoch: 1:1.37.0-6 → 1.37.0-6
    return version.split(":", 1)[1] if ":" in (version or "") else (version or "")


def copyright_filename(origin: str, source_ver: str) -> str:
    return f"{origin}_{file_version(source_ver)}.txt"


def unique_deb(rows: list[dict]) -> list[dict]:
    seen: dict[tuple[str, str], dict] = {}
    for row in rows:
        if row.get("kind") != "deb":
            continue
        key = (row.get("name", ""), row.get("version", ""))
        prev = seen.get(key)
        if prev is None:
            item = dict(row)
            item["where"] = map_where(row.get("where", ""))
            seen[key] = item
            continue
        prev["where"] = merge_where(prev.get("where", ""), row.get("where", ""))
        if not prev.get("license") and row.get("license"):
            prev["license"] = row["license"]
        if not prev.get("origin") and row.get("origin"):
            prev["origin"] = row["origin"]
        if not prev.get("source") and row.get("source"):
            prev["source"] = row["source"]
    return [seen[k] for k in sorted(seen)]


def unique_crates(rows: list[dict]) -> list[dict]:
    seen: dict[tuple[str, str], dict] = {}
    for row in rows:
        if row.get("kind") != "crate":
            continue
        key = (row.get("name", ""), row.get("version", ""))
        program = PROGRAM_MAP.get(row.get("where", ""), row.get("where", ""))
        prev = seen.get(key)
        if prev is None:
            item = dict(row)
            item["where"] = program
            seen[key] = item
            continue
        places = []
        for token in (prev.get("where", ""), program):
            if token and token not in places:
                places.append(token)
        order = [x for x in ("installer", "nida-onboard", "nida-probe", "nida-doctor") if x in places]
        extra = [x for x in places if x not in order]
        prev["where"] = "+".join(order + extra)
        if not prev.get("license") and row.get("license"):
            prev["license"] = row["license"]
    return [seen[k] for k in sorted(seen)]


def index_copyrights(copyright_dir: Path | None) -> dict[str, Path]:
    found: dict[str, Path] = {}
    if copyright_dir is None or not copyright_dir.is_dir():
        return found

    def remember(key: str, path: Path) -> None:
        if key and key not in found and path.is_file() and path.stat().st_size > 0:
            found[key] = path

    debian_dir = copyright_dir / "debian"
    if debian_dir.is_dir():
        for path in sorted(debian_dir.glob("*.txt")):
            remember(path.name, path)
            remember(path.stem, path)
        for path in sorted(debian_dir.glob("*/copyright")):
            remember(path.parent.name, path)

    for base in (
        copyright_dir / "usr/share/licenses/nida/debian",
        copyright_dir / "usr/share/doc",
        copyright_dir,
    ):
        if not base.is_dir():
            continue
        for path in sorted(base.glob("*/copyright")):
            remember(path.parent.name, path)
        for path in sorted(base.glob("*_*.txt")):
            remember(path.name, path)
            remember(path.stem, path)
    return found


def find_copyright(
    index: dict[str, Path], name: str, version: str, origin: str, source_ver: str
) -> Path | None:
    candidates = [
        copyright_filename(origin, source_ver),
        f"{origin}_{file_version(source_ver)}",
        f"{origin}_{source_ver}.txt",
        f"{origin}_{source_ver}",
        copyright_filename(name, version),
        f"{name}_{file_version(version)}",
        f"{name}_{version}.txt",
        f"{name}_{version}",
        origin,
        name,
    ]
    for key in candidates:
        path = index.get(key)
        if path is not None:
            return path
    return None


def copy_tree_files(src: Path, dest: Path) -> int:
    if not src.is_dir():
        return 0
    dest.mkdir(parents=True, exist_ok=True)
    count = 0
    for path in sorted(src.rglob("*")):
        if not path.is_file():
            continue
        target = dest / path.relative_to(src)
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, target)
        count += 1
    return count


def clear_out(out: Path) -> None:
    if out.exists():
        for child in out.iterdir():
            if child.is_dir():
                shutil.rmtree(child)
            else:
                child.unlink()
    out.mkdir(parents=True, exist_ok=True)


def _copy_missing_copyrights(src_root: Path, dest_root: Path) -> None:
    for rel in (
        Path("usr/share/doc"),
        Path("usr/share/licenses/nida/debian"),
    ):
        src = src_root / rel
        if not src.is_dir():
            continue
        for copyright in sorted(src.glob("*/copyright")):
            dest = dest_root / rel / copyright.parent.name / "copyright"
            if dest.is_file() and dest.stat().st_size > 0:
                continue
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(copyright, dest)


def merge_rootfs_copyrights(golden: Path, live: Path, dest: Path) -> Path:
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    if golden.is_dir():
        _copy_missing_copyrights(golden, dest)
    if live.is_dir():
        _copy_missing_copyrights(live, dest)
    return dest


def copyright_dir_from_iso(iso: Path, work: Path) -> Path:
    iso_dir = work / "iso"
    _extract_iso(iso, iso_dir)
    golden_tar = iso_dir / "payload/golden.tar.zst"
    live_squash = iso_dir / "live/rootfs.squashfs"
    golden = work / "golden"
    live = work / "live"
    if golden_tar.is_file():
        _extract_tar_zst(golden_tar, golden)
    if live_squash.is_file():
        _extract_squash(live_squash, live)
    if golden.is_dir() or live.is_dir():
        return merge_rootfs_copyrights(golden, live, work / "merged")
    return iso_dir


def build_kit(
    inventory: Path,
    out: Path,
    iso_sha256: str = "",
    copyright_dir: Path | None = None,
    license_map: Path | None = None,
    font_licenses: Path | None = None,
) -> dict:
    data = json.loads(inventory.read_text(encoding="utf-8"))
    rows = list(data.get("components") or [])
    if license_map is not None:
        apply_license_map(rows, license_map)
    deb = unique_deb(rows)
    missing = [r["name"] for r in deb if not r.get("license")]
    crates = unique_crates(rows)
    clear_out(out)

    index = index_copyrights(copyright_dir)
    debian_out = out / "debian"
    copied: dict[str, str] = {}
    text_count = 0
    missing_text: list[str] = []

    header = "package\tversion\tarch\twhere\tsource\tsource version\tlicences\ttext\n"
    lines = [header]
    for row in deb:
        origin, source_ver = source_name_version(row)
        src_path = find_copyright(
            index, row.get("name", ""), row.get("version", ""), origin, source_ver
        )
        text_rel = ""
        if src_path is not None:
            dest_name = copyright_filename(origin, source_ver)
            dest = debian_out / dest_name
            if dest_name not in copied:
                debian_out.mkdir(exist_ok=True)
                shutil.copy2(src_path, dest)
                copied[dest_name] = dest_name
            text_rel = f"debian/{dest_name}"
            text_count += 1
        else:
            missing_text.append(row.get("name", ""))
        lines.append(
            "\t".join(
                [
                    row.get("name", ""),
                    row.get("version", ""),
                    row.get("arch", ""),
                    row.get("where", ""),
                    origin,
                    source_ver,
                    row.get("license", ""),
                    text_rel,
                ]
            )
            + "\n"
        )
    write_text(out / "PACKAGES.tsv", "".join(lines))

    if copyright_dir is not None:
        kit_debian = copyright_dir / "debian"
        if kit_debian.is_dir():
            for path in sorted(kit_debian.glob("*.txt")):
                dest = debian_out / path.name
                if not dest.is_file():
                    debian_out.mkdir(exist_ok=True)
                    shutil.copy2(path, dest)
        copy_tree_files(copyright_dir / "common-licenses", out / "common-licenses")
        copy_tree_files(copyright_dir / "rust", out / "rust")

    license_src = ROOT / "LICENSE"
    if license_src.is_file():
        dest = out / "nida-os"
        dest.mkdir(exist_ok=True)
        shutil.copy2(license_src, dest / "LICENSE")

    if font_licenses is None:
        default_fonts = ROOT / "compliance/fonts"
        if default_fonts.is_dir():
            font_licenses = default_fonts
    if font_licenses and font_licenses.is_dir():
        fonts_out = out / "fonts"
        fonts_out.mkdir(exist_ok=True)
        for src in sorted(font_licenses.iterdir()):
            if src.is_file() and src.suffix.lower() in {".txt", ".ofl"}:
                shutil.copy2(src, fonts_out / src.name)
    elif copyright_dir is not None:
        copy_tree_files(copyright_dir / "fonts", out / "fonts")

    if crates:
        rust_lines = ["crate\tversion\tprogram\tlicence\ttext\n"]
        for row in crates:
            crate_dir = out / "rust" / f"{row.get('name')}-{row.get('version')}"
            text_rel = ""
            if crate_dir.is_dir():
                text_rel = f"rust/{row.get('name')}-{row.get('version')}/"
            elif (out / "rust").is_dir():
                text_rel = ""
            rust_lines.append(
                "\t".join(
                    [
                        row.get("name", ""),
                        row.get("version", ""),
                        row.get("where", ""),
                        row.get("license", ""),
                        text_rel,
                    ]
                )
                + "\n"
            )
        write_text(out / "RUST.tsv", "".join(rust_lines))

    iso = iso_sha256 or data.get("meta", {}).get("iso_sha256", "")
    blocked = [
        r.get("name", "")
        for r in rows
        if r.get("kind") in {"t2", "bundled", "container-os"} and not r.get("license")
    ]
    debian_files = len(list(debian_out.glob("*.txt"))) if debian_out.is_dir() else 0
    readme = f"""Nida OS Debian licence kit draft

UNPUBLISHED. Do not upload over an existing release.

ISO sha256: {iso}

This folder is a draft of the Debian edition licence kit. It is not a
published release asset.

Nida OS itself
  Apache License 2.0, text in nida-os/LICENSE.

Debian 13
  PACKAGES.tsv lists every unique Debian package from the inventory:
  version, licences, source package and source version.
  debian/ holds copyright texts when they were available locally.
  Debian packages: {len(deb)}
  Packages with a copyright text: {text_count}
  Copyright files in debian/: {debian_files}
  Packages without a copyright text: {len(missing_text)}

The corresponding Debian source tar is separate. This draft does not
include source tarballs and does not download them.

Rust parts
  RUST.tsv lists crates from the inventory lock files.

Fonts
  OFL texts are included when supplied.

T2 licenses are unknown and are not invented.
Unknown T2/MikoPBX rows in the inventory: {len(blocked)}.

The programs come without warranty, as each licence says.
"""
    write_text(out / "README.txt", readme)
    return {
        "deb": len(deb),
        "missing_license": missing,
        "text_files": text_count,
        "missing_text": missing_text,
        "debian_files": debian_files,
        "crates": len(crates),
        "blocked_container": len(blocked),
        "out": str(out),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inventory", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--iso-sha256", default="")
    parser.add_argument("--copyright-dir", type=Path, default=None)
    parser.add_argument("--license-map", type=Path, default=None)
    parser.add_argument("--font-licenses", type=Path, default=None)
    parser.add_argument("--iso", type=Path, default=None)
    args = parser.parse_args(argv)
    copyright_dir = args.copyright_dir
    tmp_iso = None
    if copyright_dir is None and args.iso is not None:
        tmp_root = ROOT / "build/tmp"
        tmp_root.mkdir(parents=True, exist_ok=True)
        tmp_iso = Path(tempfile.mkdtemp(prefix="nida-debkit-", dir=tmp_root))
        copyright_dir = copyright_dir_from_iso(args.iso, tmp_iso)
    try:
        summary = build_kit(
            args.inventory,
            args.out,
            iso_sha256=args.iso_sha256,
            copyright_dir=copyright_dir,
            license_map=args.license_map,
            font_licenses=args.font_licenses,
        )
    finally:
        if tmp_iso is not None:
            shutil.rmtree(tmp_iso, ignore_errors=True)
    print(f"deb: {summary['deb']}")
    print(f"missing_license: {len(summary['missing_license'])}")
    print(f"text_files: {summary['text_files']}")
    print(f"debian_files: {summary['debian_files']}")
    print(f"missing_text: {len(summary['missing_text'])}")
    print(f"crates: {summary['crates']}")
    print(f"blocked_container: {summary['blocked_container']}")
    print(f"out: {summary['out']}")
    return 1 if summary["missing_license"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
