#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

python3 - <<PY
import json
from pathlib import Path
old={"components":[{"id":"a","name":"a","version":"1","license":"MIT","where":"x","sha256":"1","source":"","arch":""}]}
new={"components":[
  {"id":"a","name":"a","version":"2","license":"MIT","where":"x","sha256":"1","source":"","arch":""},
  {"id":"b","name":"b","version":"1","license":"GPL-2","where":"x","sha256":"2","source":"","arch":""},
]}
Path("$TMP/old.json").write_text(json.dumps(old))
Path("$TMP/new.json").write_text(json.dumps(new))
PY
python3 "$ROOT/scripts/compliance/diff.py" --old "$TMP/old.json" --new "$TMP/new.json" --out "$TMP"
python3 - <<PY
import json
from pathlib import Path
d=json.loads(Path("$TMP/inventory.diff.json").read_text())
assert d["added"] and d["changed"], d
print("diff ok")
PY

python3 - <<PY
import json
from pathlib import Path
old={"components":[
  {"id":"a","name":"a","version":"1","license":"MIT","where":"x","sha256":"1","source":"","arch":"","origin":"a"},
  {"id":"gone","name":"gone","version":"1","license":"MIT","where":"x","sha256":"9","source":"","arch":"","origin":"gone"},
]}
new={"components":[
  {"id":"a","name":"a","version":"1","license":"GPL-2.0","where":"x","sha256":"2","source":"","arch":"","origin":"b"},
]}
Path("$TMP/old2.json").write_text(json.dumps(old))
Path("$TMP/new2.json").write_text(json.dumps(new))
PY
python3 "$ROOT/scripts/compliance/diff.py" --old "$TMP/old2.json" --new "$TMP/new2.json" --out "$TMP/d2"
python3 - <<PY
import json
from pathlib import Path
d=json.loads(Path("$TMP/d2/inventory.diff.json").read_text())
assert d["removed"], d
fields=d["changed"][0]["fields"]
assert "license" in fields and "sha256" in fields and "origin" in fields, fields
print("diff remove/license/digest/origin ok")
PY
test -s "$TMP/d2/inventory.diff.txt"
grep -q '^- ' "$TMP/d2/inventory.diff.txt"
grep -q 'license:' "$TMP/d2/inventory.diff.txt"

python3 - <<PY
import json
from pathlib import Path
old={"components":[
  {"id":"a","name":"a","version":"1","license":"MIT","where":"x","sha256":"1","source":"","arch":"","origin":"a","patch":"p1"},
]}
new={"components":[
  {"id":"a","name":"a","version":"1","license":"MIT","where":"x","sha256":"1","source":"","arch":"","origin":"a","patch":"p2"},
]}
Path("$TMP/old3.json").write_text(json.dumps(old))
Path("$TMP/new3.json").write_text(json.dumps(new))
PY
python3 "$ROOT/scripts/compliance/diff.py" --old "$TMP/old3.json" --new "$TMP/new3.json" --out "$TMP/d3"
python3 - <<PY
import json
from pathlib import Path
d=json.loads(Path("$TMP/d3/inventory.diff.json").read_text())
assert "patch" in d["changed"][0]["fields"], d
print("diff patch ok")
PY
grep -q 'patch:' "$TMP/d3/inventory.diff.txt"
echo "PASS test-compliance-diff"
