#!/usr/bin/env python3
"""Inventory shipped Nida OS artifacts for license compliance."""
from __future__ import annotations

import argparse
import gzip
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path
from typing import Any, Iterable

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, git_sha, sha256_file, write_json, write_tsv  # noqa: E402

COLUMNS = [
    "id",
    "name",
    "version",
    "arch",
    "kind",
    "where",
    "license",
    "origin",
    "source",
    "sha256",
]


def component(**kwargs: Any) -> dict[str, Any]:
    row = {k: "" for k in COLUMNS}
    row.update({k: v for k, v in kwargs.items() if v is not None})
    if not row["id"]:
        row["id"] = f"{row['kind']}:{row['name']}@{row['version']}"
    return row


def parse_dpkg_status(text: str, where: str) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    blocks = re.split(r"\n\n+", text.strip())
    for block in blocks:
        fields: dict[str, str] = {}
        key = ""
        for line in block.splitlines():
            if line.startswith(" ") and key:
                fields[key] += "\n" + line[1:]
                continue
            if ":" not in line:
                continue
            key, val = line.split(":", 1)
            fields[key] = val.strip()
        name = fields.get("Package", "")
        if not name:
            continue
        status = fields.get("Status", "install ok installed")
        if "installed" not in status or "not-installed" in status:
            continue
        source = fields.get("Source", name)
        source_name = source.split()[0]
        built = fields.get("Built-Using") or fields.get("Static-Built-Using") or ""
        if built:
            source = f"{source}; Built-Using: {built}"
        rows.append(
            component(
                id=f"pkg:deb/debian/{name}@{fields.get('Version', '')}?arch={fields.get('Architecture', '')}",
                name=name,
                version=fields.get("Version", ""),
                arch=fields.get("Architecture", ""),
                kind="deb",
                where=where,
                origin=source_name,
                source=source,
            )
        )
    return rows


def parse_apk_installed(text: str, where: str) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    for block in text.split("\n\n"):
        fields: dict[str, str] = {}
        for line in block.splitlines():
            if len(line) >= 2 and line[1] == ":":
                fields[line[0]] = line[2:]
        name = fields.get("P", "")
        if not name:
            continue
        rows.append(
            component(
                id=f"pkg:apk/alpine/{name}@{fields.get('V', '')}?arch={fields.get('A', '')}",
                name=name,
                version=fields.get("V", ""),
                arch=fields.get("A", ""),
                kind="apk",
                where=where,
                license=fields.get("L", ""),
                origin=fields.get("o", name),
                source=fields.get("c", ""),
                sha256=fields.get("C", ""),
            )
        )
    return rows


def parse_cargo_lock(path: Path, program: str) -> list[dict[str, Any]]:
    if not path.is_file():
        return []
    rows: list[dict[str, Any]] = []
    name = version = checksum = ""
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("name = "):
            name = line.split("=", 1)[1].strip().strip('"')
        elif line.startswith("version = "):
            version = line.split("=", 1)[1].strip().strip('"')
        elif line.startswith("checksum = "):
            checksum = line.split("=", 1)[1].strip().strip('"')
        elif line.startswith("[[package]]") or line == "":
            if name:
                rows.append(
                    component(
                        id=f"pkg:cargo/{name}@{version}",
                        name=name,
                        version=version,
                        kind="crate",
                        where=program,
                        sha256=checksum,
                        source=f"https://crates.io/crates/{name}/{version}",
                    )
                )
            if line.startswith("[[package]]"):
                name = version = checksum = ""
    if name:
        rows.append(
            component(
                id=f"pkg:cargo/{name}@{version}",
                name=name,
                version=version,
                kind="crate",
                where=program,
                sha256=checksum,
                source=f"https://crates.io/crates/{name}/{version}",
            )
        )
    return rows


def debian_copyrights(rootfs: Path) -> dict[str, str]:
    found: dict[str, str] = {}
    for base in (
        rootfs / "usr/share/doc",
        rootfs / "usr/share/licenses/nida/debian",
    ):
        if not base.is_dir():
            continue
        for copyright in base.glob("*/copyright"):
            found[copyright.parent.name] = copyright.read_text(
                encoding="utf-8", errors="replace"
            )
    return found


def license_from_copyright(text: str) -> str:
    licenses: list[str] = []
    for line in text.splitlines():
        if line.lower().startswith("license:"):
            val = line.split(":", 1)[1].strip()
            if val and val not in licenses:
                licenses.append(val)
    return " AND ".join(licenses)


def attach_debian_licenses(rows: list[dict[str, Any]], rootfs: Path) -> None:
    copies = debian_copyrights(rootfs)
    for row in rows:
        if row["kind"] != "deb":
            continue
        text = copies.get(row["name"]) or copies.get(row["origin"])
        if text:
            row["license"] = license_from_copyright(text)


def nida_owned(rootfs: Path | None, where: str) -> list[dict[str, Any]]:
    rows = [
        component(
            id="pkg:generic/nida-os",
            name="nida-os",
            version="",
            kind="nida",
            where=where,
            license="Apache-2.0",
            origin="nida-os",
        )
    ]
    font_dir_candidates = []
    if rootfs:
        font_dir_candidates.append(rootfs / "usr/share/nida/fonts")
    font_dir_candidates.append(ROOT / "branding/nida/fonts")
    seen = set()
    for font_dir in font_dir_candidates:
        if not font_dir.is_dir():
            continue
        for font in sorted(font_dir.glob("*")):
            if font.suffix.lower() not in {".woff", ".woff2", ".ttf", ".otf"}:
                continue
            key = font.name
            if key in seen:
                continue
            seen.add(key)
            family = "Inter" if font.name.lower().startswith("inter") else (
                "BebasNeue" if "bebas" in font.name.lower() else font.stem
            )
            rows.append(
                component(
                    id=f"pkg:generic/font/{font.name}",
                    name=font.name,
                    kind="font",
                    where=where,
                    license="OFL-1.1",
                    origin=family,
                    sha256=sha256_file(font) if font.is_file() else "",
                )
            )
    return rows


def inventory_rootfs(rootfs: Path, edition: str, where: str) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    dpkg = rootfs / "var/lib/dpkg/status"
    apk = rootfs / "lib/apk/db/installed"
    if dpkg.is_file():
        parsed = parse_dpkg_status(dpkg.read_text(encoding="utf-8", errors="replace"), where)
        attach_debian_licenses(parsed, rootfs)
        rows.extend(parsed)
    elif apk.is_file():
        rows.extend(
            parse_apk_installed(apk.read_text(encoding="utf-8", errors="replace"), where)
        )
    elif edition == "debian":
        raise SystemExit(f"нет dpkg status в {rootfs}")
    elif edition == "alpine":
        raise SystemExit(f"нет apk installed в {rootfs}")
    rows.extend(nida_owned(rootfs, where))
    return rows


def _extract_iso(iso: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    seven = shutil.which("7z")
    if not seven:
        raise SystemExit("нужен 7z для разбора ISO")
    subprocess.check_call([seven, "x", "-y", f"-o{dest}", str(iso)], stdout=subprocess.DEVNULL)


def _extract_squash(squash: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    unsquash = shutil.which("unsquashfs")
    if unsquash:
        # Without root, device nodes and trusted.* xattrs make unsquashfs fail.
        subprocess.check_call(
            [unsquash, "-no-xattrs", "-excludes", "-d", str(dest), str(squash), "dev"],
            stdout=subprocess.DEVNULL,
        )
        return
    seven = shutil.which("7z")
    if not seven:
        raise SystemExit("нужен unsquashfs или 7z")
    # 7z returns 2 on absolute/relative symlink warnings; the tree is still usable.
    proc = subprocess.run(
        [seven, "x", "-y", f"-o{dest}", str(squash)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    if proc.returncode not in (0, 1, 2) or not any(dest.iterdir()):
        raise SystemExit(f"не удалось разобрать squashfs {squash}: 7z={proc.returncode}")


def _extract_tar_zst(archive: Path, dest: Path) -> None:
    dest.mkdir(parents=True, exist_ok=True)
    zstd = shutil.which("zstd")
    if not zstd:
        raise SystemExit("нужен zstd")
    raw = dest.parent / (archive.name + ".tar")
    with raw.open("wb") as out:
        subprocess.check_call([zstd, "-dc", str(archive)], stdout=out)
    subprocess.check_call(
        ["tar", "-C", str(dest), "--no-same-owner", "--exclude=dev/*", "-xf", str(raw)]
    )
    raw.unlink(missing_ok=True)


def _layer_bytes(tf: tarfile.TarFile, name: str) -> bytes:
    data = tf.extractfile(name).read()
    try:
        return gzip.decompress(data)
    except OSError:
        return data


def _license_text(value: Any) -> str:
    if isinstance(value, list):
        return " AND ".join(str(x) for x in value if x)
    return str(value or "")


def inventory_mikopbx(archive: Path, where: str = "mikopbx") -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    digest = sha256_file(archive)
    opener = archive
    tmp_tar = None
    if archive.suffix == ".zst" or archive.name.endswith(".tar.zst"):
        tmp_tar = Path(tempfile.mkstemp(suffix=".tar")[1])
        subprocess.check_call(["zstd", "-dc", str(archive)], stdout=tmp_tar.open("wb"))
        opener = tmp_tar
    license_names = {
        "license",
        "licence",
        "copying",
        "copyright",
        "notice",
        "license.txt",
        "licence.txt",
        "copying.txt",
    }
    app_license = ""
    try:
        with tarfile.open(opener) as tf:
            manifest = json.loads(tf.extractfile("manifest.json").read())
            layers = manifest[0]["Layers"]
            os_release = ""
            license_files: list[str] = []
            pkg_db = False
            composer_pkgs: list[dict[str, Any]] = []
            t2_pkgs: list[tuple[str, str, str]] = []
            bundled_pkgs: list[tuple[str, str, str]] = []
            python_psf = False
            for layer in layers:
                raw = _layer_bytes(tf, layer)
                with tarfile.open(fileobj=io.BytesIO(raw)) as lt:
                    for member in lt.getmembers():
                        if not member.isfile():
                            continue
                        name = member.name.lstrip("./")
                        base = name.rsplit("/", 1)[-1].lower()
                        if name.endswith("etc/os-release"):
                            os_release = lt.extractfile(member).read().decode("utf-8", "replace")
                        if name.endswith("var/lib/dpkg/status") or name.endswith(
                            "lib/apk/db/installed"
                        ):
                            pkg_db = True
                        if name.endswith("usr/www/composer.json"):
                            try:
                                app = json.loads(lt.extractfile(member).read().decode("utf-8"))
                                app_license = _license_text(app.get("license"))
                            except (json.JSONDecodeError, UnicodeDecodeError):
                                pass
                        if name.endswith("vendor/composer/installed.json"):
                            try:
                                inst = json.loads(lt.extractfile(member).read().decode("utf-8"))
                                composer_pkgs = list(inst.get("packages") or inst or [])
                            except (json.JSONDecodeError, UnicodeDecodeError, TypeError):
                                composer_pkgs = []
                        if "python" in name and name.endswith("LICENSE.txt"):
                            try:
                                lic_txt = lt.extractfile(member).read().decode("utf-8", "replace")
                            except Exception:
                                lic_txt = ""
                            if "PYTHON SOFTWARE FOUNDATION LICENSE" in lic_txt:
                                python_psf = True
                        if name.endswith("package-manifest.tsv"):
                            text = lt.extractfile(member).read().decode("utf-8", "replace")
                            for line in text.splitlines():
                                parts = line.split("\t")
                                if len(parts) >= 3 and parts[0] == "t2":
                                    t2_pkgs.append((parts[1], parts[2], parts[3] if len(parts) > 3 else ""))
                                elif len(parts) >= 3 and parts[0] == "bundled":
                                    bundled_pkgs.append((parts[1], parts[2], parts[3] if len(parts) > 3 else ""))
                        if base in license_names or "/licenses/" in name.lower():
                            license_files.append(name)
            pretty = ""
            for line in os_release.splitlines():
                if line.startswith("PRETTY_NAME="):
                    pretty = line.split("=", 1)[1].strip().strip('"')
            rows.append(
                component(
                    id=f"pkg:oci/mikopbx@{digest}",
                    name="mikopbx",
                    version=archive.name,
                    kind="container",
                    where=where,
                    license=app_license,
                    origin="mikopbx",
                    sha256=digest,
                    source="https://github.com/mikopbx/Core",
                )
            )
            rows.append(
                component(
                    id="pkg:generic/mikopbx-os",
                    name="mikopbx-os",
                    version=pretty,
                    kind="container-os",
                    where=where,
                    license="" if not pkg_db else "see-pkg-db",
                    origin="t2-linux" if "T2" in pretty else pretty,
                    source="no-package-db" if not pkg_db else "pkg-db",
                )
            )
            for pkg in composer_pkgs:
                if not isinstance(pkg, dict) or not pkg.get("name"):
                    continue
                src = ""
                dist = pkg.get("dist") or {}
                source = pkg.get("source") or {}
                src = dist.get("url") or source.get("url") or ""
                rows.append(
                    component(
                        id=f"pkg:composer/{pkg['name']}@{pkg.get('version', '')}",
                        name=pkg["name"],
                        version=str(pkg.get("version") or ""),
                        kind="composer",
                        where=where,
                        license=_license_text(pkg.get("license")),
                        origin=pkg["name"],
                        source=src,
                    )
                )
            for name, version, origin in t2_pkgs:
                origin = origin or name
                lic = ""
                src = "offload/package-manifest.tsv"
                if python_psf and name == "python":
                    lic = "PSF-2.0"
                    src = "offload/rootfs/usr/lib64/python3.14/LICENSE.txt"
                rows.append(
                    component(
                        id=f"pkg:generic/t2/{name}@{version}?origin={origin}",
                        name=name,
                        version=version,
                        kind="t2",
                        where=where,
                        license=lic,
                        origin=origin,
                        source=src,
                    )
                )
            for name, version, origin in bundled_pkgs:
                origin = origin or name
                rows.append(
                    component(
                        id=f"pkg:generic/bundled/{name}@{version}?origin={origin}",
                        name=name,
                        version=version,
                        kind="bundled",
                        where=where,
                        license="",
                        origin=origin,
                        source="offload/package-manifest.tsv",
                    )
                )
            for path in sorted(set(license_files)):
                vendor = path
                parts = path.split("/")
                if "vendor" in parts:
                    i = parts.index("vendor")
                    vendor = "/".join(parts[i + 1 : i + 3]) or path
                rows.append(
                    component(
                        id=f"pkg:generic/mikopbx-license/{path}",
                        name=vendor,
                        kind="container-license",
                        where=where,
                        license="SEE-LICENSE-FILE",
                        origin=path,
                        source=path,
                    )
                )
    finally:
        if tmp_tar:
            tmp_tar.unlink(missing_ok=True)
    return rows


def inventory_ota(path: Path) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    with tarfile.open(path) as tf:
        names = tf.getnames()
        manifest = {}
        if "manifest.json" in names:
            manifest = json.loads(tf.extractfile("manifest.json").read())
        rows.append(
            component(
                id=f"pkg:generic/ota/{path.name}",
                name=path.name,
                kind="ota",
                where="ota",
                license="Apache-2.0",
                sha256=sha256_file(path),
                source=json.dumps(manifest, sort_keys=True),
            )
        )
        for name in names:
            if name.endswith(".tar.zst") or name.endswith(".tar"):
                member = tf.extractfile(name)
                tmp = Path(tempfile.mkstemp(suffix="-" + Path(name).name)[1])
                tmp.write_bytes(member.read())
                try:
                    rows.extend(inventory_mikopbx(tmp, where="ota-mikopbx"))
                finally:
                    tmp.unlink(missing_ok=True)
    return rows


def inventory_iso(iso: Path, edition: str, work: Path) -> list[dict[str, Any]]:
    iso_dir = work / "iso"
    _extract_iso(iso, iso_dir)
    rows: list[dict[str, Any]] = [
        component(
            id=f"pkg:generic/iso/{iso.name}",
            name=iso.name,
            kind="iso",
            where=edition,
            license="Apache-2.0",
            sha256=sha256_file(iso),
        )
    ]
    live_squash = iso_dir / "live/rootfs.squashfs"
    if live_squash.is_file():
        live_root = work / "live"
        _extract_squash(live_squash, live_root)
        rows.extend(inventory_rootfs(live_root, edition, f"{edition}-live"))
    golden = iso_dir / "payload/golden.tar.zst"
    if golden.is_file():
        golden_root = work / "golden"
        _extract_tar_zst(golden, golden_root)
        rows.extend(inventory_rootfs(golden_root, edition, f"{edition}-golden"))
    payload = iso_dir / "payload"
    if payload.is_dir():
        for tar in sorted(payload.glob("mikopbx-*.tar.zst")):
            rows.extend(inventory_mikopbx(tar, where=f"{edition}-mikopbx"))
    boot_files = [
        iso_dir / "live/vmlinuz",
        iso_dir / "live/initrd",
        iso_dir / "boot/grub/unicode.pf2",
        iso_dir / "boot/grub/efi.img",
    ]
    for boot in boot_files:
        if boot.is_file():
            rows.append(
                component(
                    id=f"pkg:generic/boot/{edition}/{boot.name}",
                    name=boot.name,
                    kind="boot",
                    where=f"{edition}-boot",
                    sha256=sha256_file(boot),
                    license="LicenseRef-boot-aggregate",
                    origin=boot.name,
                )
            )
    return rows


def apply_license_map(rows: list[dict[str, Any]], tsv: Path) -> None:
    mapping: dict[tuple[str, str], str] = {}
    lines = tsv.read_text(encoding="utf-8").splitlines()
    if not lines:
        return
    header = lines[0].split("\t")
    try:
        i_pkg = header.index("package")
        i_ver = header.index("version")
        i_lic = header.index("licences") if "licences" in header else header.index("license")
    except ValueError:
        i_pkg, i_ver, i_lic = 0, 1, 6
        start = 0
    else:
        start = 1
    for line in lines[start:]:
        parts = line.split("\t")
        if len(parts) <= max(i_pkg, i_ver, i_lic):
            continue
        mapping[(parts[i_pkg], parts[i_ver])] = parts[i_lic]
    for row in rows:
        if row["kind"] == "deb" and not row["license"]:
            row["license"] = mapping.get((row["name"], row["version"]), "")


def crate_licenses_from_cargo(lock_dir: Path) -> dict[tuple[str, str], str]:
    cargo = shutil.which("cargo")
    if not cargo:
        return {}
    try:
        out = subprocess.check_output(
            [cargo, "metadata", "--format-version", "1", "--locked"],
            cwd=lock_dir,
            text=True,
            stderr=subprocess.DEVNULL,
        )
    except subprocess.CalledProcessError:
        return {}
    data = json.loads(out)
    found: dict[tuple[str, str], str] = {}
    for pkg in data.get("packages", []):
        found[(pkg["name"], pkg["version"])] = pkg.get("license") or ""
    return found


def attach_crate_licenses(rows: list[dict[str, Any]]) -> None:
    maps = []
    committed = ROOT / "compliance/crate-licenses.json"
    if committed.is_file():
        raw = json.loads(committed.read_text(encoding="utf-8"))
        maps.append({tuple(k.split("@", 1)): v for k, v in raw.items() if "@" in k})
    if (ROOT / "onboard/Cargo.toml").is_file():
        maps.append(crate_licenses_from_cargo(ROOT / "onboard"))
    if (ROOT / "installer/tui-cursive/Cargo.toml").is_file():
        maps.append(crate_licenses_from_cargo(ROOT / "installer/tui-cursive"))
    if (ROOT / "rust/Cargo.toml").is_file():
        maps.append(crate_licenses_from_cargo(ROOT / "rust"))
    merged: dict[tuple[str, str], str] = {}
    for m in maps:
        merged.update(m)
    for row in rows:
        if row["kind"] == "crate" and not row["license"]:
            row["license"] = merged.get((row["name"], row["version"]), "")


def to_spdx(rows: list[dict[str, Any]], meta: dict[str, Any] | str) -> dict[str, Any]:
    if isinstance(meta, str):
        meta = {"name": meta}
    name = meta.get("name", "nida")
    packages = []
    for i, row in enumerate(rows, start=1):
        packages.append(
            {
                "SPDXID": f"SPDXRef-Package-{i}",
                "name": row["name"],
                "versionInfo": row["version"],
                "licenseDeclared": row["license"] or "NOASSERTION",
                "licenseConcluded": row["license"] or "NOASSERTION",
                "downloadLocation": "NOASSERTION",
                "filesAnalyzed": False,
                "comment": f"{row['kind']} {row['where']}",
                "checksums": (
                    [{"algorithm": "SHA256", "checksumValue": row["sha256"]}]
                    if row.get("sha256")
                    else []
                ),
            }
        )
    comment = f"git_sha={meta.get('git_sha', '')} iso_sha256={meta.get('iso_sha256', '')}"
    return {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": name,
        "documentNamespace": f"https://nida.local/spdx/{name}",
        "creationInfo": {
            "creators": ["Tool: nida-compliance-inventory"],
            "comment": comment,
        },
        "packages": packages,
    }


def write_outputs(out: Path, rows: list[dict[str, Any]], meta: dict[str, Any]) -> None:
    out.mkdir(parents=True, exist_ok=True)
    payload = {"meta": meta, "components": rows}
    write_json(out / "inventory.json", payload)
    write_tsv(out / "inventory.tsv", rows, COLUMNS)
    write_json(out / "sbom.spdx.json", to_spdx(rows, meta))
    for label in ("live", "golden"):
        subset = [r for r in rows if str(r.get("where", "")).endswith("-" + label)]
        if not subset:
            continue
        part_meta = dict(meta)
        part_meta["name"] = f"{meta.get('name', 'nida')}-{label}"
        write_json(out / f"inventory-{label}.json", {"meta": part_meta, "components": subset})
        write_tsv(out / f"inventory-{label}.tsv", subset, COLUMNS)
        write_json(out / f"sbom-{label}.spdx.json", to_spdx(subset, part_meta))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--iso", type=Path)
    parser.add_argument("--edition", choices=["debian", "alpine"])
    parser.add_argument("--rootfs", type=Path)
    parser.add_argument("--where", default="rootfs")
    parser.add_argument("--mikopbx", type=Path)
    parser.add_argument("--ota", type=Path)
    parser.add_argument("--license-map", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args(argv)

    rows: list[dict[str, Any]] = []
    meta: dict[str, Any] = {"git_sha": git_sha(), "name": "nida-inventory"}

    if args.rootfs:
        edition = args.edition or (
            "alpine" if (args.rootfs / "lib/apk/db/installed").is_file() else "debian"
        )
        rows.extend(inventory_rootfs(args.rootfs, edition, args.where))
        meta["rootfs"] = str(args.rootfs)
    if args.iso:
        if not args.edition:
            args.edition = "alpine" if "alpine" in args.iso.name else "debian"
        work = Path(tempfile.mkdtemp(prefix="nida-inv-"))
        try:
            rows.extend(inventory_iso(args.iso, args.edition, work))
        finally:
            shutil.rmtree(work, ignore_errors=True)
        meta["iso"] = str(args.iso)
        meta["iso_sha256"] = sha256_file(args.iso)
        meta["name"] = args.iso.name
    if args.mikopbx:
        rows.extend(inventory_mikopbx(args.mikopbx))
        meta["mikopbx"] = str(args.mikopbx)
    if args.ota:
        rows.extend(inventory_ota(args.ota))
        meta["ota"] = str(args.ota)

    # crates from lockfiles always, even without ISO
    rows.extend(parse_cargo_lock(ROOT / "onboard/Cargo.lock", "nida-onboard"))
    # Crates nida-gui и nida-doctor (бинари nida-doctor и nida-doctor-scheduled) ставятся
    # только в Debian; зависимости у crates общие.
    debian = "alpine" not in (args.edition or "")
    own = ("nida-probe", "nida-validate", "nida-gui", "nida-doctor")
    for row in parse_cargo_lock(ROOT / "rust/Cargo.lock", "nida-probe"):
        for program in own:
            if program in ("nida-doctor", "nida-gui") and not debian:
                continue
            if row["name"] == program or row["name"] not in own:
                rows.append({**row, "where": program})
    if "alpine" not in (args.edition or ""):
        rows.extend(parse_cargo_lock(ROOT / "installer/tui-cursive/Cargo.lock", "nida-tui"))
    attach_crate_licenses(rows)
    if args.license_map:
        apply_license_map(rows, args.license_map)
        meta["license_map"] = str(args.license_map)

    # de-dup by id+where
    uniq: dict[tuple[str, str], dict[str, Any]] = {}
    for row in rows:
        uniq[(row["id"], row["where"])] = row
    final = list(uniq.values())
    write_outputs(args.out, final, meta)
    print(f"components: {len(final)}")
    print(f"out: {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
