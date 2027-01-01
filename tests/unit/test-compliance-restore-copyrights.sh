#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SRC="$ROOT/scripts/compliance/restore_copyrights.py"

mkdir -p "$TMP/offline/adduser"
cat > "$TMP/offline/adduser/copyright" <<'EOF'
Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/
Source: adduser

Files: *
License: GPL-2+
EOF

python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"kind":"deb","name":"adduser","version":"3.152","license":"","origin":"adduser","source":"adduser"},
  {"kind":"deb","name":"bsdutils","version":"1:2.41.5-0+deb13u1","license":"","origin":"util-linux",
   "source":"util-linux (2.41.5-0+deb13u1)"},
  {"kind":"t2","name":"nginx","version":"1.31.11","license":""},
]}
Path("$TMP/inv.json").write_text(json.dumps(inv))
PY

set +e
python3 "$SRC" --inventory "$TMP/inv.json" --copyright-dir "$TMP/copyrights" \
  --offline-dir "$TMP/offline" --out-inventory "$TMP/out.json"
rc=$?
set -e
test "$rc" -ne 0
python3 - <<PY
import json
from pathlib import Path
data=json.loads(Path("$TMP/out.json").read_text())
by={r["name"]: r for r in data["components"] if r.get("kind")=="deb"}
assert by["adduser"]["license"]=="GPL-2+", by["adduser"]
assert by["bsdutils"]["license"]==""
assert "GPL-2+" in (Path("$TMP/copyrights/adduser/copyright").read_text())
rep=json.loads(Path("$TMP/copyrights-restore.json").read_text())
assert any(m["name"]=="bsdutils" for m in rep["missing"]), rep
print("offline restore fills only fetched/local copyright")
PY

echo "PASS test-compliance-restore-copyrights"
