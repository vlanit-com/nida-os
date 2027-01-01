#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SRC="$ROOT/scripts/compliance/sources.py"

python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"id":"pkg:deb/debian/adduser@3.152","kind":"deb","name":"adduser","version":"3.152",
   "origin":"adduser","source":"adduser"},
  {"id":"pkg:deb/debian/bsdutils@1:2.41","kind":"deb","name":"bsdutils","version":"1:2.41.5-0+deb13u1",
   "origin":"util-linux","source":"util-linux (2.41.5-0+deb13u1)"},
  {"id":"pkg:deb/debian/busybox-static@1:1.37","kind":"deb","name":"busybox-static","version":"1:1.37.0-6+b9",
   "origin":"busybox","source":"busybox (1:1.37.0-6); Built-Using: glibc (= 2.41-12+deb13u4)"},
  {"id":"pkg:apk/alpine/musl@1.2.6-r7","kind":"apk","name":"musl","version":"1.2.6-r7",
   "origin":"musl","source":"deadbeefcafebabe"},
  {"id":"pkg:cargo/base64@0.22.1","kind":"crate","name":"base64","version":"0.22.1",
   "source":"https://crates.io/crates/base64/0.22.1"},
  {"id":"t2:nginx","kind":"t2","name":"nginx","version":"1.31.11","source":""},
]}
Path("$TMP/inv.json").write_text(json.dumps(inv))
PY

python3 "$SRC" --inventory "$TMP/inv.json" --out "$TMP/sources-urls.json"
python3 - <<PY
import json
from pathlib import Path
data=json.loads(Path("$TMP/sources-urls.json").read_text())
c=data["components"]
assert c["pkg:deb/debian/adduser@3.152"]["url"]=="https://snapshot.debian.org/package/adduser/3.152/"
assert c["pkg:deb/debian/bsdutils@1:2.41"]["url"]=="https://snapshot.debian.org/package/util-linux/2.41.5-0+deb13u1/"
assert c["pkg:deb/debian/busybox-static@1:1.37"]["url"]=="https://snapshot.debian.org/package/busybox/1.37.0-6/"
assert c["pkg:apk/alpine/musl@1.2.6-r7"]["url"].endswith("/deadbeefcafebabe")
assert "crates.io/crates/base64/0.22.1" in c["pkg:cargo/base64@0.22.1"]["url"]
assert "t2:nginx" not in c
assert data["missing_url"]==[]
print("source urls ok")
PY

echo "PASS test-compliance-sources"
