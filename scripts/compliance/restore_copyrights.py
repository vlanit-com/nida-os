#!/usr/bin/env python3
"""Restore Debian copyright texts for an ISO that already slimmed /usr/share/doc.

Fetches debian/copyright for the exact source version from sources.debian.org.
If that file is gone, takes copyright from the matching snapshot.debian.org .deb.
Does not invent licence names. Unpublished; does not rewrite GitHub assets.
"""
from __future__ import annotations

import argparse
import io
import json
import re
import shutil
import subprocess
import tarfile
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import write_json  # noqa: E402
from inventory import license_from_copyright  # noqa: E402

SOURCE_RE = re.compile(r"^([^;(\s]+)(?:\s+\(([^)]+)\))?")
API = "https://sources.debian.org/api/src/{name}/"
COPYRIGHT = "https://sources.debian.org/data/{area}/{prefix}/{name}/{version}/debian/copyright"
SNAPSHOT_BIN = "https://snapshot.debian.org/mr/binary/{name}/{version}/binfiles?fileinfo=1"
SNAPSHOT_FILE = "https://snapshot.debian.org/file/{hash}"
UA = "nida-os-compliance"


def source_name_version(row: dict) -> tuple[str, str]:
    origin = (row.get("origin") or row.get("name") or "").split()[0]
    src = (row.get("source") or origin).strip()
    match = SOURCE_RE.match(src)
    name = match.group(1) if match else origin
    version = match.group(2) if match and match.group(2) else row.get("version", "")
    return name or origin, version


def pool_prefix(name: str) -> str:
    if name.startswith("lib") and len(name) > 3:
        return name[:4]
    return name[:1]


def http_get(url: str) -> bytes:
    last: Exception | None = None
    for attempt in range(3):
        req = urllib.request.Request(url, headers={"User-Agent": UA})
        try:
            with urllib.request.urlopen(req, timeout=12) as resp:
                return resp.read()
        except urllib.error.HTTPError as exc:
            last = exc
            if exc.code not in {429, 500, 502, 503, 504} or attempt == 2:
                raise
            time.sleep(0.8 * (attempt + 1))
        except (urllib.error.URLError, TimeoutError, OSError) as exc:
            last = exc
            if attempt == 2:
                raise
            time.sleep(0.8 * (attempt + 1))
    raise last or RuntimeError(url)


def area_for(name: str, version: str, cache: dict[str, dict]) -> str:
    if name not in cache:
        try:
            raw = http_get(API.format(name=urllib.parse.quote(name)))
            cache[name] = json.loads(raw.decode("utf-8"))
        except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError):
            cache[name] = {}
    for item in cache[name].get("versions") or []:
        if item.get("version") == version:
            return item.get("area") or "main"
    return ""


def fetch_copyright(name: str, version: str, cache: dict[str, dict]) -> tuple[str, str]:
    quoted = urllib.parse.quote(version, safe=".~+:")
    areas = ["main", "contrib", "non-free", "non-free-firmware"]
    last_url = ""
    for candidate in areas:
        url = COPYRIGHT.format(
            area=candidate, prefix=pool_prefix(name), name=name, version=quoted
        )
        last_url = url
        try:
            text = http_get(url).decode("utf-8", "replace")
        except urllib.error.HTTPError as exc:
            if exc.code == 404:
                continue
            continue
        except (urllib.error.URLError, TimeoutError, OSError):
            continue
        if text.strip():
            return text, url
    return "", last_url


def snapshot_deb_copyright(name: str, version: str, arch: str) -> tuple[str, str]:
    quoted = urllib.parse.quote(version, safe=".~+:")
    api = SNAPSHOT_BIN.format(name=urllib.parse.quote(name), version=quoted)
    try:
        meta = json.loads(http_get(api).decode("utf-8"))
    except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError, json.JSONDecodeError):
        return "", api
    chosen = ""
    chosen_hash = ""
    for digest, entries in (meta.get("fileinfo") or {}).items():
        for entry in entries:
            fname = entry.get("name") or ""
            if fname.endswith(f"_{arch}.deb") or fname.endswith("_all.deb"):
                chosen = fname
                chosen_hash = digest
                if fname.endswith(f"_{arch}.deb"):
                    break
        if chosen.endswith(f"_{arch}.deb"):
            break
    if not chosen_hash:
        return "", api
    file_url = SNAPSHOT_FILE.format(hash=chosen_hash)
    try:
        blob = http_get(file_url)
    except (urllib.error.HTTPError, urllib.error.URLError, TimeoutError, OSError):
        return "", file_url
    dpkg = shutil.which("dpkg-deb")
    if not dpkg:
        return "", file_url
    with tempfile.TemporaryDirectory(prefix="nida-deb-") as tmp:
        deb = Path(tmp) / chosen
        deb.write_bytes(blob)
        try:
            raw = subprocess.check_output([dpkg, "--fsys-tarfile", str(deb)])
        except subprocess.CalledProcessError:
            return "", file_url
        with tarfile.open(fileobj=io.BytesIO(raw)) as tf:
            for member in tf.getmembers():
                path = member.name.lstrip("./")
                if path.endswith("/copyright") and (
                    f"/{name}/copyright" in f"/{path}" or path.endswith("copyright")
                ):
                    extracted = tf.extractfile(member)
                    if extracted is None:
                        continue
                    text = extracted.read().decode("utf-8", "replace")
                    if text.strip():
                        return text, file_url
    return "", file_url


def unique_deb(rows: list[dict]) -> list[dict]:
    seen: dict[str, dict] = {}
    for row in rows:
        if row.get("kind") != "deb":
            continue
        seen[row.get("name", "")] = row
    return [seen[k] for k in sorted(seen) if k]


def restore(
    inventory: Path,
    copyright_dir: Path,
    fetch: bool,
    offline_dir: Path | None = None,
) -> dict:
    data = json.loads(inventory.read_text(encoding="utf-8"))
    rows = list(data.get("components") or [])
    packages = unique_deb(rows)
    copyright_dir.mkdir(parents=True, exist_ok=True)
    api_cache: dict[str, dict] = {}
    fetched = 0
    missing: list[dict] = []
    texts: dict[str, str] = {}
    source_cache: dict[tuple[str, str], tuple[str, str]] = {}

    for row in packages:
        name = row["name"]
        dest = copyright_dir / name / "copyright"
        if dest.is_file() and dest.stat().st_size > 0:
            texts[name] = dest.read_text(encoding="utf-8", errors="replace")
            continue
        if offline_dir is not None:
            local = offline_dir / name / "copyright"
            origin_local = offline_dir / (row.get("origin") or name) / "copyright"
            src = local if local.is_file() else origin_local
            if src.is_file():
                dest.parent.mkdir(parents=True, exist_ok=True)
                dest.write_text(src.read_text(encoding="utf-8", errors="replace"), encoding="utf-8")
                texts[name] = dest.read_text(encoding="utf-8", errors="replace")
                continue
        if not fetch:
            missing.append({"name": name, "reason": "no-local-copyright"})
            continue
        src_name, src_ver = source_name_version(row)
        key = (src_name, src_ver)
        if key not in source_cache:
            print(f"fetch {src_name} {src_ver}", flush=True)
            source_cache[key] = fetch_copyright(src_name, src_ver, api_cache)
            if source_cache[key][0]:
                fetched += 1
        text, url = source_cache[key]
        if not text:
            print(f"snapshot {name} {row.get('version')}", flush=True)
            text, url = snapshot_deb_copyright(
                name, row.get("version") or "", row.get("arch") or "amd64"
            )
            if text:
                fetched += 1
        if not text:
            missing.append({"name": name, "source": src_name, "version": src_ver, "url": url})
            continue
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(text, encoding="utf-8")
        texts[name] = text

    filled = 0
    for row in rows:
        if row.get("kind") != "deb":
            continue
        text = texts.get(row.get("name", "")) or texts.get(row.get("origin", ""))
        if not text:
            continue
        lic = license_from_copyright(text)
        if lic:
            row["license"] = lic
            filled += 1
    data["components"] = rows
    return {
        "packages": len(packages),
        "with_text": len(texts),
        "fetched_sources": fetched,
        "licenses_filled": filled,
        "missing": missing,
        "inventory": data,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inventory", type=Path, required=True)
    parser.add_argument("--copyright-dir", type=Path, required=True)
    parser.add_argument("--out-inventory", type=Path, default=None)
    parser.add_argument("--fetch", action="store_true")
    parser.add_argument("--offline-dir", type=Path, default=None)
    args = parser.parse_args(argv)
    summary = restore(
        args.inventory,
        args.copyright_dir,
        fetch=args.fetch,
        offline_dir=args.offline_dir,
    )
    out_inv = args.out_inventory or args.inventory.with_name("inventory-copyrights.json")
    write_json(out_inv, summary["inventory"])
    report = {k: v for k, v in summary.items() if k != "inventory"}
    write_json(out_inv.with_name("copyrights-restore.json"), report)
    print(f"packages: {summary['packages']}")
    print(f"with_text: {summary['with_text']}")
    print(f"fetched_sources: {summary['fetched_sources']}")
    print(f"licenses_filled: {summary['licenses_filled']}")
    print(f"missing: {len(summary['missing'])}")
    print(f"out: {out_inv}")
    return 1 if summary["missing"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
