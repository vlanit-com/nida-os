#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
INV="$ROOT/scripts/compliance/inventory.py"

mkdir -p "$TMP/deb/var/lib/dpkg" "$TMP/deb/usr/share/doc/foo" "$TMP/deb/usr/share/nida/fonts"
cat > "$TMP/deb/var/lib/dpkg/status" <<'EOF'
Package: foo
Status: install ok installed
Architecture: amd64
Version: 1.0
Source: foo

EOF
echo "License: MIT" > "$TMP/deb/usr/share/doc/foo/copyright"
python3 "$INV" --rootfs "$TMP/deb" --edition debian --where debian-golden --out "$TMP/out1"
python3 - <<PY
import json
from pathlib import Path
rows=json.loads(Path("$TMP/out1/inventory.json").read_text())["components"]
fo=[r for r in rows if r["name"]=="foo"]
assert fo and fo[0]["license"]=="MIT", fo
doctor=[r for r in rows if r["name"]=="nida-doctor"][0]
assert doctor["where"]=="nida-doctor" and doctor["license"]=="Apache-2.0", doctor
assert any(r["name"]=="serde_json" and r["where"]=="nida-doctor" for r in rows)
gui=[r for r in rows if r["name"]=="nida-gui"][0]
assert gui["where"]=="nida-gui" and gui["license"]=="Apache-2.0", gui
print("deb license ok")
PY

# add package
cat >> "$TMP/deb/var/lib/dpkg/status" <<'EOF'
Package: bar
Status: install ok installed
Architecture: amd64
Version: 2.0

EOF
python3 "$INV" --rootfs "$TMP/deb" --edition debian --where debian-golden --out "$TMP/out2"
python3 - <<PY
import json
from pathlib import Path
rows=json.loads(Path("$TMP/out2/inventory.json").read_text())["components"]
assert any(r["name"]=="bar" for r in rows)
print("added package detected")
PY

mkdir -p "$TMP/apk/lib/apk/db"
cat > "$TMP/apk/lib/apk/db/installed" <<'EOF'
C:Q1abc
P:musl
V:1.2.5-r0
A:x86_64
L:MIT
o:musl
c:deadbeef

EOF
python3 "$INV" --rootfs "$TMP/apk" --edition alpine --where alpine-golden --out "$TMP/out3"
python3 - <<PY
import json
from pathlib import Path
rows=json.loads(Path("$TMP/out3/inventory.json").read_text())["components"]
musl=[r for r in rows if r["name"]=="musl"][0]
assert musl["license"]=="MIT"
assert musl["source"]=="deadbeef"
probe=[r for r in rows if r["name"]=="nida-probe"][0]
assert probe["where"]=="nida-probe" and probe["license"]=="Apache-2.0", probe
assert not any(r["where"] in ("nida-doctor","nida-gui") for r in rows)
val=[r for r in rows if r["name"]=="nida-validate"]
assert [r["where"] for r in val]==["nida-validate"] and val[0]["license"]=="Apache-2.0", val
print("apk ok")
PY

python3 - <<PY
import tarfile, io, json, gzip
from pathlib import Path
stage=Path("$TMP/miko")
stage.mkdir()
# minimal docker-save-like tar
manifest=[{"Config":"blobs/sha256/cfg","RepoTags":["mikopbx"],"Layers":["blobs/sha256/layer"]}]
layer_raw=io.BytesIO()
with tarfile.open(fileobj=layer_raw, mode="w") as lt:
    data=b"PRETTY_NAME=\"T2/Linux mikopbx\"\n"
    info=tarfile.TarInfo("./etc/os-release")
    info.size=len(data)
    lt.addfile(info, io.BytesIO(data))
    lic=b"GPL"
    info=tarfile.TarInfo("./usr/www/vendor/acme/lib/LICENSE")
    info.size=len(lic)
    lt.addfile(info, io.BytesIO(lic))
    man=b"t2\tnginx\t1.31.11\tnginx\torigin\nbundled\tpjproject\t2.17\tpjsip\tteluu\n"
    info=tarfile.TarInfo("./offload/package-manifest.tsv")
    info.size=len(man)
    lt.addfile(info, io.BytesIO(man))
gz=gzip.compress(layer_raw.getvalue())
outer=Path("$TMP/mikopbx.tar")
with tarfile.open(outer,"w") as tf:
    raw=json.dumps(manifest).encode()
    info=tarfile.TarInfo("manifest.json")
    info.size=len(raw)
    tf.addfile(info, io.BytesIO(raw))
    info=tarfile.TarInfo("blobs/sha256/layer")
    info.size=len(gz)
    tf.addfile(info, io.BytesIO(gz))
print(outer)
PY
python3 "$INV" --mikopbx "$TMP/mikopbx.tar" --out "$TMP/out5"
python3 - <<PY
import json, hashlib
from pathlib import Path
rows=json.loads(Path("$TMP/out5/inventory.json").read_text())["components"]
assert any(r["kind"]=="container" for r in rows)
assert any(r["kind"]=="container-license" for r in rows)
assert any(r["kind"]=="t2" and r["name"]=="nginx" and not r["license"] for r in rows)
assert any(r["kind"]=="bundled" and r["name"]=="pjproject" for r in rows)
sha=hashlib.sha256(Path("$TMP/mikopbx.tar").read_bytes()).hexdigest()
assert any(r["kind"]=="container" and r["sha256"]==sha for r in rows)
print("mikopbx tar ok")
PY

# digest change: second valid docker-save with different layer bytes
python3 - <<PY
import tarfile, io, json, gzip
from pathlib import Path
manifest=[{"Config":"blobs/sha256/cfg","RepoTags":["mikopbx"],"Layers":["blobs/sha256/layer"]}]
layer_raw=io.BytesIO()
with tarfile.open(fileobj=layer_raw, mode="w") as lt:
    data=b"PRETTY_NAME=\"T2/Linux mikopbx\"\n#changed\n"
    info=tarfile.TarInfo("./etc/os-release")
    info.size=len(data)
    lt.addfile(info, io.BytesIO(data))
gz=gzip.compress(layer_raw.getvalue())
outer=Path("$TMP/mikopbx-b.tar")
with tarfile.open(outer,"w") as tf:
    raw=json.dumps(manifest).encode()
    info=tarfile.TarInfo("manifest.json")
    info.size=len(raw)
    tf.addfile(info, io.BytesIO(raw))
    info=tarfile.TarInfo("blobs/sha256/layer")
    info.size=len(gz)
    tf.addfile(info, io.BytesIO(gz))
PY
python3 "$INV" --mikopbx "$TMP/mikopbx-b.tar" --out "$TMP/out6"
python3 - <<PY
import json, hashlib
from pathlib import Path
old=json.loads(Path("$TMP/out5/inventory.json").read_text())["components"]
new=json.loads(Path("$TMP/out6/inventory.json").read_text())["components"]
old_sha=[r["sha256"] for r in old if r["kind"]=="container"][0]
new_sha=[r["sha256"] for r in new if r["kind"]=="container"][0]
assert new_sha==hashlib.sha256(Path("$TMP/mikopbx-b.tar").read_bytes()).hexdigest()
assert new_sha!=old_sha
print("digest change detected")
PY

# Распаковка live-образа без root: файлы устройств и xattr trusted.* пропускаются.
if command -v mksquashfs >/dev/null && command -v unsquashfs >/dev/null; then
  mksquashfs "$TMP/deb" "$TMP/live.sq" -quiet -noappend \
    -p "dev d 755 0 0" -p "dev/null c 666 0 0 1 3" -p "var x trusted.nida=1" >/dev/null
  python3 - "$ROOT/scripts/compliance" "$TMP/live.sq" "$TMP/live" <<'PY'
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
from inventory import _extract_squash
dest = Path(sys.argv[3])
_extract_squash(Path(sys.argv[2]), dest)
assert (dest / "var/lib/dpkg/status").is_file()
assert not (dest / "dev").exists()
print("squashfs extracted without dev and xattrs")
PY
else
  echo "SKIP squashfs: нет mksquashfs/unsquashfs"
fi

echo "PASS test-compliance-inventory"
