#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nida-akit.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
KIT="$ROOT/scripts/compliance/alpine_kit.py"

mkdir -p "$TMP/rootfs/usr/lib/python3.14" "$TMP/fonts" "$TMP/cache"
echo "PSF LICENSE FIXTURE" > "$TMP/rootfs/usr/lib/python3.14/LICENSE.txt"
echo "OFL FIXTURE" > "$TMP/fonts/Inter-OFL.txt"

python3 - <<PY
import json
from pathlib import Path
inv = {
  "meta": {"iso_sha256": "abc"},
  "components": [
    {"kind":"apk","name":"python3","version":"3.14.11-r0","arch":"x86_64",
     "where":"alpine-live","license":"PSF-2.0","origin":"python3",
     "source":"deadbeefcafebabe","sha256":"Q1aaa"},
    {"kind":"apk","name":"musl","version":"1.2.6-r7","arch":"x86_64",
     "where":"alpine-golden","license":"MIT","origin":"musl",
     "source":"cafebabedeadbeef","sha256":"Q1bbb"},
    {"kind":"apk","name":"libelf","version":"0.8.13-r0","arch":"x86_64",
     "where":"alpine-live","license":"GPL-3.0-or-later AND ( GPL-2.0-or-later OR LGPL-3.0-or-later )",
     "origin":"elfutils","source":"abc123","sha256":"Q1ccc"},
    {"kind":"nida","name":"nida-os","version":"","license":"Apache-2.0","where":"alpine-live"},
    {"kind":"font","name":"Inter-400.woff","version":"","license":"OFL-1.1",
     "origin":"Inter","where":"alpine-live"},
    {"kind":"crate","name":"base64","version":"0.22.1","license":"MIT OR Apache-2.0",
     "source":"https://crates.io/crates/base64/0.22.1","sha256":"fff"},
    {"kind":"t2","name":"nginx","version":"1.31.11","license":"","where":"alpine-mikopbx",
     "id":"t2:nginx"},
  ],
}
Path("$TMP/inv.json").write_text(json.dumps(inv))
# cached SPDX text so the unit test stays offline
spdx = Path("$TMP/cache/spdx/v3.29.0")
spdx.mkdir(parents=True)
(spdx / "MIT.txt").write_text("MIT FIXTURE TEXT\n")
(spdx / "PSF-2.0.txt").write_text("PSF SPDX FIXTURE\n")
(spdx / "OFL-1.1.txt").write_text("OFL SPDX FIXTURE\n")
(spdx / "GPL-3.0-or-later.txt").write_text("GPL3 FIXTURE\n")
(spdx / "GPL-2.0-or-later.txt").write_text("GPL2+ FIXTURE\n")
(spdx / "LGPL-3.0-or-later.txt").write_text("LGPL3+ FIXTURE\n")
PY

python3 "$KIT" --inventory "$TMP/inv.json" --out "$TMP/kit" \
  --rootfs "$TMP/rootfs" --cache "$TMP/cache" --font-licenses "$TMP/fonts" \
  --iso-sha256 abc

python3 - <<PY
from pathlib import Path
kit = Path("$TMP/kit")
readme = (kit / "README.txt").read_text()
assert "UNPUBLISHED" in readme
assert "T2 licenses are unknown" in readme
assert "not invented" in readme
pkg = (kit / "PACKAGES.tsv").read_text().splitlines()
assert pkg[0].split("\t")[7] == "text", pkg[0]
rows = {line.split("\t")[0]: line.split("\t") for line in pkg[1:]}
assert rows["python3"][7] == "alpine/python3_3.14.11-r0.txt"
text = (kit / rows["python3"][7]).read_text()
assert "PSF LICENSE FIXTURE" in text
assert rows["musl"][7] == "alpine/musl_1.2.6-r7.txt"
assert "MIT FIXTURE TEXT" in (kit / rows["musl"][7]).read_text()
assert rows["libelf"][7] == "alpine/libelf_0.8.13-r0.txt"
assert "GPL2+ FIXTURE" in (kit / rows["libelf"][7]).read_text()
notices = (kit / "NOTICES.txt").read_text()
assert "nida-os" in notices
assert "Inter-400.woff" in notices
assert "base64 0.22.1" in notices
assert (kit / "RUST.tsv").read_text().splitlines()[0].startswith("crate\t")
assert (kit / "fonts/Inter-OFL.txt").read_text().startswith("OFL FIXTURE")
assert (kit / "nida-os/LICENSE").is_file()
# T2 stays unknown: no invented nginx license file
assert not (kit / "nginx").exists()
assert "nginx" not in (kit / "PACKAGES.tsv").read_text()
print("alpine kit fixture ok")
PY

# Default kit build must ship Inter/Bebas notices, not generic SPDX OFL.
python3 "$KIT" --inventory "$TMP/inv.json" --out "$TMP/kit-ofl" \
  --rootfs "$TMP/rootfs" --cache "$TMP/cache" --iso-sha256 abc
python3 - <<PY
from pathlib import Path
fonts = Path("$TMP/kit-ofl/fonts")
inter = (fonts / "Inter-OFL.txt").read_text()
bebas = (fonts / "BebasNeue-OFL.txt").read_text()
assert "The Inter Project Authors" in inter, inter[:80]
assert "Dharma Type" in bebas, bebas[:80]
print("default alpine kit includes Inter/Bebas OFL notices")
PY

echo "PASS test-compliance-alpine-kit"
