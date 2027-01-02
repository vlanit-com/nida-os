#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nida-dkit.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
KIT="$ROOT/scripts/compliance/debian_kit.py"

mkdir -p "$TMP/copyrights/debian" "$TMP/copyrights/usr/share/licenses/nida/debian/slim-pkg" "$TMP/fonts"
echo "ADDUSER COPYRIGHT FIXTURE" > "$TMP/copyrights/debian/adduser_3.152.txt"
echo "SLIM COPYRIGHT FIXTURE" > "$TMP/copyrights/usr/share/licenses/nida/debian/slim-pkg/copyright"
echo "BUSYBOX COPYRIGHT FIXTURE" > "$TMP/copyrights/debian/busybox_1.37.0-6.txt"
echo "OFL FIXTURE" > "$TMP/fonts/Inter-OFL.txt"

python3 - <<PY
import json
from pathlib import Path
inv = {
  "meta": {"iso_sha256": "abc"},
  "components": [
    {"kind":"deb","name":"adduser","version":"3.152","arch":"all",
     "where":"debian-live","license":"GPL-2+","origin":"adduser","source":"adduser"},
    {"kind":"deb","name":"adduser","version":"3.152","arch":"all",
     "where":"debian-golden","license":"GPL-2+","origin":"adduser","source":"adduser"},
    {"kind":"deb","name":"bsdutils","version":"1:2.41.5-0+deb13u1","arch":"amd64",
     "where":"debian-live","license":"GPL-2+","origin":"util-linux",
     "source":"util-linux (2.41.5-0+deb13u1)"},
    {"kind":"deb","name":"slim-pkg","version":"1.0","arch":"amd64",
     "where":"debian-golden","license":"MIT","origin":"slim-pkg","source":"slim-pkg"},
    {"kind":"deb","name":"busybox-static","version":"1:1.37.0-6+b9","arch":"amd64",
     "where":"debian-live","license":"GPL-2","origin":"busybox",
     "source":"busybox (1:1.37.0-6)"},
    {"kind":"nida","name":"nida-os","version":"","license":"Apache-2.0","where":"debian-live"},
    {"kind":"font","name":"Inter-400.woff","version":"","license":"OFL-1.1",
     "origin":"Inter","where":"debian-live"},
    {"kind":"crate","name":"base64","version":"0.22.1","license":"MIT OR Apache-2.0",
     "where":"nida-onboard","source":"https://crates.io/crates/base64/0.22.1"},
    {"kind":"crate","name":"base64","version":"0.22.1","license":"MIT OR Apache-2.0",
     "where":"nida-probe"},
    {"kind":"crate","name":"itoa","version":"1.0.0","license":"MIT","where":"nida-probe"},
    {"kind":"crate","name":"memchr","version":"2.0.0","license":"MIT","where":"nida-doctor"},
    {"kind":"crate","name":"memchr","version":"2.0.0","license":"MIT","where":"nida-probe"},
    {"kind":"crate","name":"cc","version":"1.0.0","license":"MIT OR Apache-2.0",
     "where":"nida-tui"},
    {"kind":"t2","name":"nginx","version":"1.31.11","license":"","where":"debian-mikopbx",
     "id":"t2:nginx"},
  ],
}
Path("$TMP/inv.json").write_text(json.dumps(inv))
Path("$TMP/license-map.tsv").write_text(
    "package\tversion\tarch\twhere\tsource\tsource version\tlicences\ttext\n"
    "adduser\t3.152\tall\tinstaller+system\tadduser\t3.152\tGPL-2+\tdebian/adduser_3.152.txt\n"
)
empty = json.loads(Path("$TMP/inv.json").read_text())
for row in empty["components"]:
    if row.get("kind")=="deb" and row["name"]=="bsdutils":
        row["license"] = ""
Path("$TMP/inv-empty.json").write_text(json.dumps(empty))
PY

python3 "$KIT" --inventory "$TMP/inv.json" --out "$TMP/kit" \
  --copyright-dir "$TMP/copyrights" --font-licenses "$TMP/fonts" \
  --iso-sha256 abc

python3 - <<PY
from pathlib import Path
kit = Path("$TMP/kit")
readme = (kit / "README.txt").read_text()
assert "UNPUBLISHED" in readme
assert "T2 licenses are unknown" in readme
assert "not invented" in readme
assert "corresponding Debian source tar is separate" in readme
pkg = (kit / "PACKAGES.tsv").read_text().splitlines()
assert pkg[0].split("\t") == [
    "package", "version", "arch", "where", "source", "source version", "licences", "text"
], pkg[0]
rows = {line.split("\t")[0]: line.split("\t") for line in pkg[1:]}
assert set(rows) == {"adduser", "bsdutils", "slim-pkg", "busybox-static"}
assert rows["adduser"][3] == "installer+system"
assert rows["adduser"][7] == "debian/adduser_3.152.txt"
assert "ADDUSER COPYRIGHT FIXTURE" in (kit / rows["adduser"][7]).read_text()
assert rows["bsdutils"][4] == "util-linux"
assert rows["bsdutils"][5] == "2.41.5-0+deb13u1"
assert rows["bsdutils"][7] == ""
assert rows["slim-pkg"][7] == "debian/slim-pkg_1.0.txt"
assert "SLIM COPYRIGHT FIXTURE" in (kit / rows["slim-pkg"][7]).read_text()
assert rows["busybox-static"][5] == "1:1.37.0-6"
assert rows["busybox-static"][7] == "debian/busybox_1.37.0-6.txt"
assert "BUSYBOX COPYRIGHT FIXTURE" in (kit / rows["busybox-static"][7]).read_text()
assert (kit / "nida-os/LICENSE").is_file()
assert (kit / "fonts/Inter-OFL.txt").read_text().startswith("OFL FIXTURE")
rust = (kit / "RUST.tsv").read_text().splitlines()
assert rust[0].split("\t")[:4] == ["crate", "version", "program", "licence"]
crates = {line.split("\t")[0]: line.split("\t") for line in rust[1:]}
assert crates["base64"][2] == "nida-onboard+nida-probe"
assert crates["itoa"][2] == "nida-probe"
assert crates["memchr"][2] == "nida-probe+nida-doctor"
assert crates["cc"][2] == "installer"
assert "nginx" not in (kit / "PACKAGES.tsv").read_text()
assert not (kit / "nginx").exists()
print("debian kit fixture ok")
PY

set +e
python3 "$KIT" --inventory "$TMP/inv-empty.json" --out "$TMP/kit-empty" \
  --license-map "$TMP/license-map.tsv" --iso-sha256 abc
rc=$?
set -e
# empty inventory license, no map fill for bsdutils → non-zero
test "$rc" -ne 0
python3 - <<PY
from pathlib import Path
rows = Path("$TMP/kit-empty/PACKAGES.tsv").read_text().splitlines()[1:]
by = {line.split("\t")[0]: line.split("\t") for line in rows}
assert by["bsdutils"][6] == ""
print("empty license returns non-zero")
PY

# --iso must keep live-only copyrights, not golden alone
python3 - <<PY
import importlib.util
from pathlib import Path
spec = importlib.util.spec_from_file_location(
    "debian_kit", "$ROOT/scripts/compliance/debian_kit.py"
)
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
golden = Path("$TMP/golden")
live = Path("$TMP/live")
merged = Path("$TMP/merged")
(golden / "usr/share/doc/adduser").mkdir(parents=True)
(golden / "usr/share/doc/adduser/copyright").write_text("GOLDEN ADDUSER\n")
(live / "usr/share/doc/adduser").mkdir(parents=True)
(live / "usr/share/doc/adduser/copyright").write_text("LIVE ADDUSER\n")
(live / "usr/share/doc/dialog").mkdir(parents=True)
(live / "usr/share/doc/dialog/copyright").write_text("LIVE DIALOG\n")
mod.merge_rootfs_copyrights(golden, live, merged)
assert (merged / "usr/share/doc/adduser/copyright").read_text() == "GOLDEN ADDUSER\n"
assert (merged / "usr/share/doc/dialog/copyright").read_text() == "LIVE DIALOG\n"
print("live-only copyright merged")
PY

# Default kit build must include shipped OFL texts without --font-licenses.
python3 "$KIT" --inventory "$TMP/inv.json" --out "$TMP/kit-ofl" \
  --copyright-dir "$TMP/copyrights" --iso-sha256 abc
python3 - <<PY
from pathlib import Path
fonts = Path("$TMP/kit-ofl/fonts")
assert (fonts / "Inter-OFL.txt").is_file(), fonts
assert (fonts / "BebasNeue-OFL.txt").is_file(), fonts
assert "SIL OPEN FONT LICENSE" in (fonts / "Inter-OFL.txt").read_text()
print("default debian kit includes OFL texts")
PY

echo "PASS test-compliance-debian-kit"
