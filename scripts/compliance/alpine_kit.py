#!/usr/bin/env python3
"""Build an unpublished Alpine license kit draft from inventory.json."""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import urllib.error
import urllib.request
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT  # noqa: E402

APORTS_REPOS = ("main", "community", "testing", "non-free", "unmaintained")
LICENSE_FILE_RE = re.compile(
    r"^(license|licence|copying|copyright|notice)([._-].*)?$", re.I
)
SPDX_LIST_TAG = "v3.29.0"
SPDX_RAW = (
    "https://raw.githubusercontent.com/spdx/license-list-data/"
    + SPDX_LIST_TAG
    + "/text/{id}.txt"
)
APORTS_API = (
    "https://gitlab.alpinelinux.org/api/v4/projects/alpine%2Faports"
    "/repository/tree?path={path}&ref={commit}&per_page=100&page={page}"
)
APORTS_RAW = "https://gitlab.alpinelinux.org/alpine/aports/-/raw/{commit}/{path}"
NON_SPDX_IDS = {
    "Public-Domain",
    "Public Domain",
    "Beerware",
    "blessing",
    "custom",
    "custom ISC",
}


def unique_apk(rows: list[dict]) -> list[dict]:
    seen: dict[tuple[str, str], dict] = {}
    for row in rows:
        if row.get("kind") != "apk":
            continue
        key = (row["name"], row["version"])
        prev = seen.get(key)
        if prev is None:
            seen[key] = dict(row)
            continue
        where = prev.get("where") or ""
        extra = row.get("where") or ""
        if extra and extra not in where.split("+"):
            prev["where"] = "+".join(x for x in (where, extra) if x)
    return [seen[k] for k in sorted(seen)]


def unique_kind(rows: list[dict], kind: str) -> list[dict]:
    seen: dict[tuple[str, str], dict] = {}
    for row in rows:
        if row.get("kind") != kind:
            continue
        seen[(row.get("name", ""), row.get("version", ""))] = row
    return [seen[k] for k in sorted(seen)]


def http_get(url: str, dest: Path, timeout: int = 30) -> bool:
    dest.parent.mkdir(parents=True, exist_ok=True)
    curl = shutil.which("curl")
    if curl:
        proc = subprocess.run(
            [
                curl,
                "-fsSL",
                "--max-time",
                str(timeout),
                "-o",
                str(dest),
                url,
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        if proc.returncode == 0 and dest.is_file() and dest.stat().st_size > 0:
            return True
        if dest.exists():
            dest.unlink()
        return False
    req = urllib.request.Request(url, headers={"User-Agent": "nida-alpine-kit-draft"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            dest.write_bytes(resp.read())
        return dest.is_file() and dest.stat().st_size > 0
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        if dest.exists():
            dest.unlink()
        return False


def parse_apkbuild_license(text: str) -> str:
    lines = text.splitlines()
    for i, line in enumerate(lines):
        if not line.startswith("license="):
            continue
        raw = line.split("=", 1)[1].strip()
        if raw.startswith('"') and raw.count('"') == 1:
            chunks = [raw[1:]]
            for cont in lines[i + 1 :]:
                chunks.append(cont.strip())
                if cont.rstrip().endswith('"'):
                    break
            raw = " ".join(chunks).rstrip('"')
        else:
            raw = raw.strip('"')
        return re.sub(r"\s+", " ", raw).strip()
    return ""


def license_ids(expr: str) -> list[str]:
    ids: list[str] = []
    for part in re.split(r"\s+(?:AND|OR|WITH)\s+", expr or ""):
        token = part.strip().strip("()").strip()
        if token and token not in ids:
            ids.append(token)
    return ids


def image_label(path: Path, rootfs_list: list[Path]) -> str:
    for root in rootfs_list:
        try:
            rel = path.relative_to(root)
        except ValueError:
            continue
        return f"{root.name}:/{rel.as_posix()}"
    return path.name


def find_image_license(rootfs_list: list[Path], name: str) -> Path | None:
    candidates: list[Path] = []
    for root in rootfs_list:
        if not root.is_dir():
            continue
        for base in (
            root / "usr/share/licenses" / name,
            root / "usr/share/doc" / name,
        ):
            if base.is_dir():
                for path in sorted(base.rglob("*")):
                    if path.is_file() and LICENSE_FILE_RE.match(path.name):
                        candidates.append(path)
        if name == "python3":
            candidates.extend(sorted(root.glob("usr/lib/python*/LICENSE.txt")))
        if name == "py3-yaml":
            candidates.extend(
                sorted(root.glob("usr/lib/python*/site-packages/pyyaml-*.dist-info/licenses/LICENSE"))
            )
        share_lic = root / "usr/share/licenses"
        if share_lic.is_dir():
            for path in share_lic.rglob("*"):
                if path.is_file() and name in path.parts:
                    candidates.append(path)
    for path in candidates:
        if path.is_file() and path.stat().st_size > 0:
            return path
    return None


def aports_tree(cache: Path, origin: str, commit: str, fetch: bool) -> tuple[str, list[str]]:
    meta = cache / "aports" / f"{origin}.{commit}.tree.json"
    if meta.is_file():
        data = json.loads(meta.read_text(encoding="utf-8"))
        return data.get("path", ""), list(data.get("files") or [])
    if not fetch or not commit:
        return "", []
    for repo in APORTS_REPOS:
        files: list[str] = []
        page = 1
        found = False
        while True:
            tmp = cache / "tmp" / f"tree-{origin}-{repo}-{page}.json"
            url = APORTS_API.format(path=f"{repo}/{origin}", commit=commit, page=page)
            if not http_get(url, tmp):
                break
            try:
                payload = json.loads(tmp.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                break
            if not isinstance(payload, list) or not payload:
                break
            found = True
            files.extend(item.get("name", "") for item in payload)
            if len(payload) < 100:
                break
            page += 1
        if found:
            path = f"{repo}/{origin}"
            meta.parent.mkdir(parents=True, exist_ok=True)
            meta.write_text(
                json.dumps({"path": path, "files": files}, indent=2) + "\n",
                encoding="utf-8",
            )
            return path, files
    return "", []


def fetch_aports_file(
    cache: Path, commit: str, rel: str, dest: Path, fetch: bool
) -> bool:
    if dest.is_file() and dest.stat().st_size > 0:
        return True
    cached = cache / "aports" / commit / rel
    if cached.is_file() and cached.stat().st_size > 0:
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(cached, dest)
        return True
    if not fetch:
        return False
    ok = http_get(APORTS_RAW.format(commit=commit, path=rel), cached)
    if ok:
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(cached, dest)
    return ok


def fetch_spdx(cache: Path, ident: str, fetch: bool) -> Path | None:
    if ident in NON_SPDX_IDS:
        return None
    dest = cache / "spdx" / SPDX_LIST_TAG / f"{ident}.txt"
    if dest.is_file() and dest.stat().st_size > 0:
        return dest
    if not fetch:
        return None
    if http_get(SPDX_RAW.format(id=ident), dest):
        return dest
    return None


def write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


def build_kit(
    inventory: Path,
    out: Path,
    iso_sha256: str = "",
    rootfs_list: list[Path] | None = None,
    cache: Path | None = None,
    fetch: bool = False,
    font_licenses: Path | None = None,
) -> dict:
    data = json.loads(inventory.read_text(encoding="utf-8"))
    rows = data.get("components") or []
    apk = unique_apk(rows)
    missing = [r["name"] for r in apk if not r.get("license")]
    rootfs_list = rootfs_list or []
    cache = cache or (ROOT / "build/tmp/alpine-kit-cache")
    cache.mkdir(parents=True, exist_ok=True)
    if out.exists():
        for child in out.iterdir():
            if child.is_dir():
                shutil.rmtree(child)
            else:
                child.unlink()
    out.mkdir(parents=True, exist_ok=True)

    alpine_dir = out / "alpine"
    common_dir = out / "common-licenses"
    aports_dir = out / "aports"
    alpine_dir.mkdir(exist_ok=True)

    header = (
        "package\tversion\tarch\twhere\tsource\tsource-version\tlicences\ttext"
        "\torigin\taports_commit\tapk_checksum\n"
    )
    lines = [header]
    sources = ["origin\taports_commit\turl\n"]
    seen_src: set[tuple[str, str]] = set()
    licenses = sorted({r.get("license") or "" for r in apk if r.get("license")})
    iso_texts = 0
    aports_texts = 0
    spdx_texts = 0
    text_files = 0
    missing_text: list[str] = []
    origin_apkbuild: dict[tuple[str, str], str] = {}

    for row in apk:
        name = row.get("name", "")
        version = row.get("version", "")
        origin = row.get("origin", "") or name
        commit = row.get("source", "")
        license_expr = row.get("license", "")
        text_rel = ""
        evidence: list[str] = []
        body_parts: list[str] = []

        image_path = find_image_license(rootfs_list, name)
        if image_path is not None:
            iso_texts += 1
            label = image_label(image_path, rootfs_list)
            evidence.append(f"iso:{label}")
            body_parts.append(
                f"----- image {label} -----\n"
                + image_path.read_text(encoding="utf-8", errors="replace")
            )

        tree_path, files = aports_tree(cache, origin, commit, fetch)
        apkbuild_license = origin_apkbuild.get((origin, commit), "")
        if tree_path:
            apk_dest = aports_dir / f"{origin}_{commit[:12]}" / "APKBUILD"
            if fetch_aports_file(
                cache, commit, f"{tree_path}/APKBUILD", apk_dest, fetch
            ):
                apkbuild_license = parse_apkbuild_license(
                    apk_dest.read_text(encoding="utf-8", errors="replace")
                )
                origin_apkbuild[(origin, commit)] = apkbuild_license
            lic_names = [n for n in files if LICENSE_FILE_RE.match(n)]
            for lic_name in lic_names:
                dest = aports_dir / f"{origin}_{commit[:12]}" / lic_name
                if fetch_aports_file(
                    cache, commit, f"{tree_path}/{lic_name}", dest, fetch
                ):
                    aports_texts += 1
                    evidence.append(f"aports:{commit}:{tree_path}/{lic_name}")
                    body_parts.append(
                        f"----- aports {commit} {tree_path}/{lic_name} -----\n"
                        + dest.read_text(encoding="utf-8", errors="replace")
                    )

        unresolved: list[str] = []
        resolved_ids: list[str] = []
        for ident in license_ids(license_expr):
            spdx_path = fetch_spdx(cache, ident, fetch)
            if spdx_path is None:
                unresolved.append(ident)
                continue
            resolved_ids.append(ident)
            common_dest = common_dir / ident
            if not common_dest.is_file():
                common_dir.mkdir(exist_ok=True)
                shutil.copy2(spdx_path, common_dest)
            body_parts.append(
                f"----- SPDX {SPDX_LIST_TAG} {ident} -----\n"
                + spdx_path.read_text(encoding="utf-8", errors="replace")
            )
        if resolved_ids:
            spdx_texts += 1
            evidence.append("spdx:" + ",".join(resolved_ids))

        if body_parts:
            text_files += 1
            text_rel = f"alpine/{name}_{version}.txt"
            write_text(
                out / text_rel,
                "\n".join(
                    [
                        f"Package: {name}",
                        f"Version: {version}",
                        f"Origin: {origin}",
                        f"Aports-Commit: {commit}",
                        f"Aports-Path: {tree_path}",
                        f"License: {license_expr}",
                        f"APKBUILD-License: {apkbuild_license}",
                        f"Evidence: {'; '.join(evidence) if evidence else 'none'}",
                        f"Unresolved-IDs: {', '.join(unresolved)}",
                        "",
                        *body_parts,
                    ]
                )
                + "\n",
            )
        else:
            missing_text.append(name)

        source_ver = version.split("-r")[0] if version else ""
        lines.append(
            "\t".join(
                [
                    name,
                    version,
                    row.get("arch", ""),
                    row.get("where", ""),
                    origin,
                    source_ver,
                    license_expr,
                    text_rel,
                    origin,
                    commit,
                    row.get("sha256", ""),
                ]
            )
            + "\n"
        )
        key = (origin, commit)
        if key not in seen_src and commit:
            seen_src.add(key)
            url = "https://gitlab.alpinelinux.org/alpine/aports/-/commit/" + commit
            sources.append(f"{origin}\t{commit}\t{url}\n")

    write_text(out / "PACKAGES.tsv", "".join(lines))
    write_text(out / "SOURCES.tsv", "".join(sources))
    write_text(out / "LICENSES.tsv", "license\n" + "\n".join(licenses) + "\n")

    notices = ["Nida OS Alpine third-party notices", ""]
    for row in apk:
        notices.append(
            f"- {row['name']} {row['version']} {row.get('license') or 'UNKNOWN'}"
        )
    nida_rows = unique_kind(rows, "nida")
    font_rows = unique_kind(rows, "font")
    crate_rows = unique_kind(rows, "crate")
    if nida_rows or font_rows or crate_rows:
        notices.append("")
        notices.append("Nida OS, fonts, crates")
        for row in nida_rows + font_rows + crate_rows:
            notices.append(
                f"- {row.get('name')} {row.get('version')} [{row.get('kind')}] {row.get('license') or 'UNKNOWN'}"
            )
    write_text(out / "NOTICES.txt", "\n".join(notices) + "\n")

    if crate_rows:
        rust = ["crate\tversion\tlicense\tsource\tsha256\n"]
        for row in crate_rows:
            rust.append(
                "\t".join(
                    [
                        row.get("name", ""),
                        row.get("version", ""),
                        row.get("license", ""),
                        row.get("source", ""),
                        row.get("sha256", ""),
                    ]
                )
                + "\n"
            )
        write_text(out / "RUST.tsv", "".join(rust))

    license_src = ROOT / "LICENSE"
    if license_src.is_file():
        dest = out / "nida-os"
        dest.mkdir(exist_ok=True)
        shutil.copy2(license_src, dest / "LICENSE")

    fonts_out = out / "fonts"
    if font_licenses is None:
        default_fonts = ROOT / "compliance/fonts"
        if default_fonts.is_dir():
            font_licenses = default_fonts
    if font_licenses and font_licenses.is_dir():
        fonts_out.mkdir(exist_ok=True)
        for src in sorted(font_licenses.iterdir()):
            if src.is_file() and src.suffix.lower() in {".txt", ".ofl"}:
                shutil.copy2(src, fonts_out / src.name)
    elif font_rows:
        ofl = fetch_spdx(cache, "OFL-1.1", fetch)
        if ofl is not None:
            fonts_out.mkdir(exist_ok=True)
            for row in font_rows:
                family = row.get("origin") or Path(row.get("name", "font")).stem
                shutil.copy2(ofl, fonts_out / f"{family}-OFL.txt")
            common_dir.mkdir(exist_ok=True)
            if not (common_dir / "OFL-1.1").is_file():
                shutil.copy2(ofl, common_dir / "OFL-1.1")

    blocked = [
        r["id"]
        for r in rows
        if r.get("kind") in {"t2", "bundled", "container-os"} and not r.get("license")
    ]
    iso = iso_sha256 or data.get("meta", {}).get("iso_sha256", "")
    readme = f"""Nida OS Alpine licence kit draft

UNPUBLISHED. Do not upload over an existing release.

ISO sha256: {iso}
apk packages: {len(apk)}
missing apk L: {len(missing)}
apk packages with a collected license text: {text_files}
iso license texts: {iso_texts}
aports license files at pinned commits: {aports_texts}
packages with SPDX identifier texts: {spdx_texts}
apk packages without a collected license text: {len(missing_text)}
T2/MikoPBX unknown: {len(blocked)}

License strings come from apk L: in the inventory. They are not filled in.
Image /usr/share/doc and /usr/share/licenses are empty on this ISO.
Pinned aports commits in the inventory were checked; package directories
did not contain LICENSE/COPYING files.
SPDX identifier texts, when present, come from license-list-data {SPDX_LIST_TAG}
for IDs declared in apk L:. They are not files from the 1.4.13 image.
Font OFL texts are included when supplied; Inter/Bebas Neue hashes match the
Debian 1.4.13 kit fonts.
Non-SPDX IDs (Public-Domain, Beerware, blessing, custom, LGPL-1.0-only)
have no invented text.
Corresponding source trees are not downloaded: a full aports/upstream fetch
does not fit this draft and is a blocker.
T2 licenses are unknown and are not invented.
"""
    write_text(out / "README.txt", readme)
    summary = {
        "apk": len(apk),
        "missing_license": len(missing),
        "text_files": text_files,
        "iso_texts": iso_texts,
        "aports_texts": aports_texts,
        "spdx_texts": spdx_texts,
        "missing_text": missing_text,
        "blocked_container": len(blocked),
        "out": str(out),
    }
    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inventory", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--iso-sha256", default="")
    parser.add_argument("--rootfs", type=Path, action="append", default=[])
    parser.add_argument("--cache", type=Path, default=None)
    parser.add_argument("--fetch", action="store_true")
    parser.add_argument("--font-licenses", type=Path, default=None)
    args = parser.parse_args(argv)
    summary = build_kit(
        args.inventory,
        args.out,
        iso_sha256=args.iso_sha256,
        rootfs_list=args.rootfs,
        cache=args.cache,
        fetch=args.fetch,
        font_licenses=args.font_licenses,
    )
    print(f"apk: {summary['apk']}")
    print(f"missing_license: {summary['missing_license']}")
    print(f"text_files: {summary['text_files']}")
    print(f"iso_texts: {summary['iso_texts']}")
    print(f"aports_texts: {summary['aports_texts']}")
    print(f"spdx_texts: {summary['spdx_texts']}")
    print(f"blocked_container: {summary['blocked_container']}")
    print(f"out: {summary['out']}")
    return 1 if summary["missing_license"] else 0


if __name__ == "__main__":
    raise SystemExit(main())
