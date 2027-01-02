#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
export ROOT
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
CHK="$ROOT/scripts/compliance/check.py"

python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"id":"pkg:deb/debian/foo@1","name":"foo","version":"1","kind":"deb","where":"debian-golden","license":"MIT","source":"foo"},
  {"id":"pkg:deb/debian/bar@1","name":"bar","version":"1","kind":"deb","where":"debian-golden","license":"","source":"bar"},
]}
Path("$TMP/inv.json").write_text(json.dumps(inv))
PY

# unknown license must fail
if python3 "$CHK" --inventory "$TMP/inv.json" --decisions "$TMP/dec.yaml" --write-decisions --allow-missing-source --out "$TMP/check.json"; then
  echo "FAIL: unknown license must BLOCK"
  exit 1
fi

python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"id":"pkg:deb/debian/foo@1","name":"foo","version":"1","kind":"deb","where":"debian-golden","license":"MIT","source":"foo"},
]}
Path("$TMP/inv2.json").write_text(json.dumps(inv))
PY
python3 "$CHK" --inventory "$TMP/inv2.json" --decisions "$TMP/dec2.yaml" --write-decisions --allow-missing-source --out "$TMP/check2.json"

# digest mismatch via diff helper is covered separately; expired exception:
python3 - <<PY
from pathlib import Path
Path("$TMP/dec3.yaml").write_text("""
decisions:
  - id: pkg:deb/debian/foo@1
    status: accepted
    reason: ok
exceptions:
  - id: pkg:deb/debian/foo@1
    expires: "2000-01-01"
    reason: stale
""")
PY
if python3 "$CHK" --inventory "$TMP/inv2.json" --decisions "$TMP/dec3.yaml" --allow-missing-source --out "$TMP/check3.json"; then
  echo "FAIL: expired exception must BLOCK"
  exit 1
fi

# hash mismatch against sources index
python3 - <<PY
import json
from pathlib import Path
Path("$TMP/src.json").write_text(json.dumps({"components":{"pkg:deb/debian/foo@1":{"sha256":"aaa","version":"1"}}}))
inv={"components":[
  {"id":"pkg:deb/debian/foo@1","name":"foo","version":"1","kind":"deb","where":"debian-golden","license":"MIT","source":"foo","sha256":"bbb"},
]}
Path("$TMP/inv4.json").write_text(json.dumps(inv))
PY
if python3 "$CHK" --inventory "$TMP/inv4.json" --decisions "$TMP/dec4.yaml" --write-decisions --sources-index "$TMP/src.json" --allow-missing-source --out "$TMP/check4.json"; then
  echo "FAIL: source hash mismatch must BLOCK"
  exit 1
fi

# missing copyright path
mkdir -p "$TMP/rootfs/usr/share/licenses/nida/debian"
if python3 "$CHK" --inventory "$TMP/inv2.json" --decisions "$TMP/dec5.yaml" --write-decisions --allow-missing-source --rootfs "$TMP/rootfs" --out "$TMP/check5.json"; then
  echo "FAIL: missing copyright path must BLOCK"
  exit 1
fi

# license change against a frozen decision
python3 - <<PY
from pathlib import Path
Path("$TMP/dec6.yaml").write_text("""
decisions:
  - id: pkg:deb/debian/foo@1
    status: accepted
    reason: ok
    license: MIT
    version: "1"
exceptions: []
""")
inv={"components":[
  {"id":"pkg:deb/debian/foo@1","name":"foo","version":"1","kind":"deb","where":"debian-golden","license":"GPL-2.0","source":"foo"},
]}
Path("$TMP/inv6.json").write_text(__import__("json").dumps(inv))
PY
if python3 "$CHK" --inventory "$TMP/inv6.json" --decisions "$TMP/dec6.yaml" --allow-missing-source --out "$TMP/check6.json"; then
  echo "FAIL: license mismatch must BLOCK"
  exit 1
fi

python3 "$ROOT/scripts/compliance/issues.py" --matrix "$TMP/missing-matrix.json" --out "$TMP/issue-plan.json" || true
python3 - <<PY
import json
from pathlib import Path
Path("$TMP/matrix.json").write_text(json.dumps({"releases":[
  {"tag":"v1.4.12","debian_iso":True,"alpine_iso":True,"licenses":False,"debian_sources":False,"alpine_licenses":False,"status":"gap"}
]}))
PY
python3 "$ROOT/scripts/compliance/issues.py" --matrix "$TMP/matrix.json" --out "$TMP/issue-plan.json"
python3 "$ROOT/scripts/compliance/alpine_kit.py" --inventory "$TMP/inv2.json" --out "$TMP/akit" || true

# policy change: blocked license
python3 - <<PY
from pathlib import Path
Path("$TMP/policy-block.yaml").write_text("""
unknown_license: block
copyleft_requires_source: false
block_licenses:
  - MIT
source_required_prefixes: []
""")
Path("$TMP/dec-pol.yaml").write_text("""
decisions:
  - id: pkg:deb/debian/foo@1
    status: accepted
    reason: ok
    license: MIT
    version: "1"
exceptions: []
""")
PY
if python3 "$CHK" --inventory "$TMP/inv2.json" --policy "$TMP/policy-block.yaml" --decisions "$TMP/dec-pol.yaml" --allow-missing-source --out "$TMP/check-pol.json"; then
  echo "FAIL: policy block_licenses must BLOCK"
  exit 1
fi

# cache reuse and invalidation
python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"id":"pkg:deb/debian/foo@1","name":"foo","version":"1","kind":"deb","where":"debian-golden","license":"MIT","source":"foo","sha256":"aaa"},
]}
Path("$TMP/inv-cache.json").write_text(json.dumps(inv))
Path("$TMP/dec-cache.yaml").write_text("decisions: []\nexceptions: []\n")
Path("$TMP/policy-cache.yaml").write_text(Path("$ROOT/compliance/policy.yaml").read_text())
PY
python3 "$ROOT/scripts/compliance/bundle.py" --inventory "$TMP/inv-cache.json" --out "$TMP/b1" --cache "$TMP/cache" --policy "$TMP/policy-cache.yaml" --decisions "$TMP/dec-cache.yaml" >/dev/null
python3 "$ROOT/scripts/compliance/bundle.py" --inventory "$TMP/inv-cache.json" --out "$TMP/b2" --cache "$TMP/cache" --policy "$TMP/policy-cache.yaml" --decisions "$TMP/dec-cache.yaml" >/dev/null
python3 - <<PY
import json
from pathlib import Path
m=json.loads(Path("$TMP/b2/compliance-manifest.json").read_text())
assert m["cache_reused"] is True, m
print("cache reused ok")
PY
python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"id":"pkg:deb/debian/foo@1","name":"foo","version":"1","kind":"deb","where":"debian-golden","license":"MIT","source":"foo","sha256":"bbb"},
]}
Path("$TMP/inv-cache.json").write_text(json.dumps(inv))
PY
python3 "$ROOT/scripts/compliance/bundle.py" --inventory "$TMP/inv-cache.json" --out "$TMP/b3" --cache "$TMP/cache" --policy "$TMP/policy-cache.yaml" --decisions "$TMP/dec-cache.yaml" >/dev/null
python3 - <<PY
import json
from pathlib import Path
m=json.loads(Path("$TMP/b3/compliance-manifest.json").read_text())
assert m["cache_reused"] is False, m
print("cache invalid on evidence change ok")
PY
python3 - <<PY
from pathlib import Path
Path("$TMP/dec-exp.yaml").write_text("""
decisions: []
exceptions:
  - id: pkg:deb/debian/foo@1
    expires: "2000-01-01"
    reason: stale
""")
PY
python3 "$ROOT/scripts/compliance/bundle.py" --inventory "$TMP/inv-cache.json" --out "$TMP/b4" --cache "$TMP/cache" --policy "$TMP/policy-cache.yaml" --decisions "$TMP/dec-exp.yaml" >/dev/null
python3 "$ROOT/scripts/compliance/bundle.py" --inventory "$TMP/inv-cache.json" --out "$TMP/b5" --cache "$TMP/cache" --policy "$TMP/policy-cache.yaml" --decisions "$TMP/dec-exp.yaml" >/dev/null
python3 - <<PY
import json
from pathlib import Path
m=json.loads(Path("$TMP/b5/compliance-manifest.json").read_text())
assert m["cache_reused"] is False, m
print("cache invalid on expired decision ok")
PY

# cron health
python3 - <<PY
import json, datetime as dt
from pathlib import Path
old=(dt.datetime.now(dt.timezone.utc)-dt.timedelta(days=20)).replace(microsecond=0).isoformat()
Path("$TMP/health-stale.json").write_text(json.dumps({"last_success": old}))
now=dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat()
Path("$TMP/health-ok.json").write_text(json.dumps({"last_success": now}))
PY
if python3 "$ROOT/scripts/compliance/audit.py" --health --offline --health-file "$TMP/health-stale.json"; then
  echo "FAIL: stale cron must be diagnosed"
  exit 1
fi
python3 "$ROOT/scripts/compliance/audit.py" --health --offline --health-file "$TMP/health-ok.json"
if python3 "$ROOT/scripts/compliance/audit.py" --health --offline --health-file "$TMP/health-missing.json"; then
  echo "FAIL: missing cron timestamp must be diagnosed"
  exit 1
fi

# local issue apply: one create, repeat unchanged, fix closes
python3 - <<PY
import json
from pathlib import Path
Path("$TMP/matrix-gap.json").write_text(json.dumps({"releases":[
  {"tag":"v1.4.12","debian_iso":True,"alpine_iso":False,"licenses":False,"debian_sources":True,"alpine_licenses":False,"ota":False,"status":"gap"}
]}))
Path("$TMP/matrix-ok.json").write_text(json.dumps({"releases":[
  {"tag":"v1.4.12","debian_iso":True,"alpine_iso":False,"licenses":True,"debian_sources":True,"alpine_licenses":False,"ota":False,"status":"complete"}
]}))
PY
python3 "$ROOT/scripts/compliance/issues.py" --matrix "$TMP/matrix-gap.json" --out "$TMP/plan1.json" --apply --store "$TMP/issue-store.json"
python3 "$ROOT/scripts/compliance/issues.py" --matrix "$TMP/matrix-gap.json" --out "$TMP/plan2.json" --apply --store "$TMP/issue-store.json"
python3 "$ROOT/scripts/compliance/issues.py" --matrix "$TMP/matrix-ok.json" --out "$TMP/plan3.json" --apply --store "$TMP/issue-store.json"
python3 - <<PY
import json
from pathlib import Path
p1=json.loads(Path("$TMP/plan1.json").read_text())
p2=json.loads(Path("$TMP/plan2.json").read_text())
p3=json.loads(Path("$TMP/plan3.json").read_text())
assert p1["created"]==1 and p1["updated"]==0, p1
assert p2["created"]==0 and p2["updated"]==1, p2
assert p3["closed"]==1, p3
print("local issue fingerprint lifecycle ok")
PY

# --apply without --store must not write GitHub
python3 "$ROOT/scripts/compliance/issues.py" --matrix "$TMP/matrix-gap.json" --out "$TMP/plan-apply.json" --apply
python3 - <<PY
import json
from pathlib import Path
p=json.loads(Path("$TMP/plan-apply.json").read_text())
assert "disabled" in p.get("error",""), p
print("github apply stays disabled")
PY

python3 "$ROOT/scripts/compliance/pr_scan.py" | tee "$TMP/pr-scan.log"
grep -q '^duration_ms=' "$TMP/pr-scan.log"

# rust/Cargo.lock входит в проверку лицензий
for f in scripts/compliance scripts/slim-rootfs.sh config/build.yaml compliance \
         onboard/Cargo.lock installer/tui-cursive/Cargo.lock rust/Cargo.lock; do
    mkdir -p "$TMP/scan/$(dirname "$f")"
    cp -r "$ROOT/$f" "$TMP/scan/$f"
done
python3 "$TMP/scan/scripts/compliance/pr_scan.py" >/dev/null
printf '\n[[package]]\nname = "unlicensed-crate"\nversion = "0.0.1"\n' >> "$TMP/scan/rust/Cargo.lock"
if python3 "$TMP/scan/scripts/compliance/pr_scan.py" > "$TMP/scan.log"; then
    echo "FAIL: pr_scan не видит rust/Cargo.lock"; exit 1
fi
grep -q 'unlicensed-crate@0.0.1' "$TMP/scan.log"

# CI verify follows policy.enforce: report keeps going after BLOCK
python3 - <<PY
import json
from pathlib import Path
inv={"components":[
  {"id":"pkg:deb/debian/bar@1","name":"bar","version":"1","kind":"deb","where":"debian-golden","license":"","source":"bar"},
]}
Path("$TMP/inv-report.json").write_text(json.dumps(inv))
PY
make -C "$ROOT" compliance-verify INVENTORY="$TMP/inv-report.json" OUT="$TMP/verify-report" ALLOW_MISSING_SOURCE=1
python3 - <<PY
import json
from pathlib import Path
chk=json.loads(Path("$TMP/verify-report/check.json").read_text())
assert chk["blocked"] >= 1, chk
print("report-only verify keeps BLOCK in check.json")
PY

# Alpine tag publish must name assets with the tag version
python3 - <<'PY'
from pathlib import Path
import os
root = os.environ["ROOT"]
text = Path(root, ".github/workflows/build-iso-alpine.yml").read_text()
assert "\n  push:" not in text, "Alpine track is frozen"
assert 'TAG="${GITHUB_REF_NAME}"' in text
assert 'VER="${TAG#v}"' in text
print("alpine tag publish sets VER from TAG")
PY

grep -q 'python3-yaml\|import yaml' "$ROOT/scripts/build-update-package.sh" \
  || { echo "FAIL: OTA build must require PyYAML before compliance-verify"; exit 1; }

# Published Alpine ISO means the release is immutable: do not add new assets.
python3 - <<'PY'
from pathlib import Path
import os
root = os.environ["ROOT"]
text = Path(root, ".github/workflows/build-iso-alpine.yml").read_text()
assert "alpine-amd64.iso" in text
assert "skip_compliance_upload" in text
print("alpine publish skips new assets on a published ISO")
PY

# Next tag must fetch the previous inventory instead of always writing a stub.
python3 - <<'PY'
from pathlib import Path
import os
root = os.environ["ROOT"]
for rel in (".github/workflows/build-iso.yml", ".github/workflows/build-iso-alpine.yml"):
    text = Path(root, rel).read_text()
    assert "gh release download" in text, rel
    assert "inventory.json" in text, rel
print("ISO workflows download previous inventory for diff")
PY

python3 - <<'PY'
from pathlib import Path
import os
root = os.environ["ROOT"]
for rel in (".github/workflows/build-iso.yml", ".github/workflows/build-iso-alpine.yml"):
    text = Path(root, rel).read_text()
    assert "previous inventory download failed" in text, rel
print("previous inventory fetch error fails the job")
PY

echo "PASS test-compliance-check"
