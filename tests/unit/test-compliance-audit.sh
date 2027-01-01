#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
AUDIT="$ROOT/scripts/compliance/audit.py"

python3 - <<PY
import json
from pathlib import Path

releases = [
  {
    "tag_name": "v1.4.13",
    "draft": False,
    "assets": [
      {"name": "Nida-OS-1.4.13-amd64.iso"},
      {"name": "Nida-OS-1.4.13-amd64.iso.sha256"},
      {"name": "Nida-OS-1.4.13-alpine-amd64.iso"},
      {"name": "Nida-OS-1.4.13-alpine-amd64.iso.sha256"},
      {"name": "Nida-OS-1.4.13-licences.tar.gz"},
      {"name": "Nida-OS-1.4.13-licences.tar.gz.sha256"},
    ],
  },
  {
    "tag_name": "v1.4.12",
    "draft": False,
    "assets": [
      {"name": "Nida-OS-1.4.12-amd64.iso"},
      {"name": "Nida-OS-1.4.12-amd64.iso.sha256"},
      {"name": "Nida-OS-1.4.12-alpine-amd64.iso"},
      {"name": "Nida-OS-1.4.12-alpine-amd64.iso.sha256"},
    ],
  },
]
sources = [
  {
    "tag_name": "v1.4.13",
    "assets": [
      {"name": "Nida-OS-1.4.13-source.tar"},
      {"name": "Nida-OS-1.4.13-source.tar.sha256"},
    ],
  }
]
ok_body = "abc123  artifact\\n"
http = {
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-amd64.iso.sha256": {"status": 200, "body": ok_body},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-alpine-amd64.iso.sha256": {"status": 200, "body": ok_body},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-licences.tar.gz": {"status": 200, "body": ""},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-licences.tar.gz.sha256": {"status": 200, "body": ok_body},
  "https://github.com/vlanit-com/nida-os-sources/releases/download/v1.4.13/Nida-OS-1.4.13-source.tar": {"status": 200, "body": ""},
  "https://github.com/vlanit-com/nida-os-sources/releases/download/v1.4.13/Nida-OS-1.4.13-source.tar.sha256": {"status": 200, "body": ok_body},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.12/Nida-OS-1.4.12-amd64.iso.sha256": {"status": 200, "body": ok_body},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.12/Nida-OS-1.4.12-alpine-amd64.iso.sha256": {"status": 200, "body": ok_body},
}
Path("$TMP/releases.json").write_text(json.dumps(releases))
Path("$TMP/sources.json").write_text(json.dumps(sources))
Path("$TMP/http-ok.json").write_text(json.dumps(http))
http_fail = dict(http)
http_fail["https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-amd64.iso.sha256"] = {"status": 404, "body": ""}
Path("$TMP/http-404.json").write_text(json.dumps(http_fail))
http_empty = dict(http)
http_empty["https://github.com/vlanit-com/nida-os/releases/download/v1.4.12/Nida-OS-1.4.12-amd64.iso.sha256"] = {"status": 200, "body": "   "}
Path("$TMP/http-empty.json").write_text(json.dumps(http_empty))
http_url = {
  "https://example.test/kit.sha256": {"status": 200, "body": ok_body},
  "https://example.test/missing.sha256": {"status": 503, "body": ""},
}
Path("$TMP/http-url.json").write_text(json.dumps(http_url))
PY

# Historical gaps and missing Alpine kit are FAIL rows, job still succeeds.
python3 "$AUDIT" --offline --releases "$TMP/releases.json" --sources "$TMP/sources.json" \
  --http-map "$TMP/http-ok.json" --out "$TMP/audit-ok.json" --health-file "$TMP/health-ok.json"
python3 - <<PY
import json
from pathlib import Path
data = json.loads(Path("$TMP/audit-ok.json").read_text())
urls = [r for r in data["results"] if r.get("kind") == "url"]
gaps = data["gaps"]
assert data["ok"] is True, data
assert data["url_failures"] == 0, data
assert all(r["ok"] for r in urls), urls
assert any(r["url"].endswith("Nida-OS-1.4.13-amd64.iso.sha256") and r.get("sample_bytes", 0) > 0 for r in urls), urls
assert any(r["url"].endswith("Nida-OS-1.4.12-amd64.iso.sha256") for r in urls), urls
reasons = {(g["tag"], g["reason"]) for g in gaps}
assert ("v1.4.13", "alpine-license-kit-missing") in reasons, reasons
assert ("v1.4.12", "debian-license-kit-missing") in reasons, reasons
assert ("v1.4.12", "debian-sources-missing") in reasons, reasons
assert ("v1.4.12", "alpine-license-kit-missing") in reasons, reasons
assert all(g["ok"] is False and g["status"] == "FAIL" for g in gaps), gaps
assert not any(g.get("job_fail") for g in gaps), gaps
print("gap rows recorded without failing the job")
PY

# Transport failure of a required checksum fails the job.
if python3 "$AUDIT" --offline --releases "$TMP/releases.json" --sources "$TMP/sources.json" \
  --http-map "$TMP/http-404.json" --out "$TMP/audit-404.json" --health-file "$TMP/health-404.json"; then
  echo "FAIL: missing current checksum must fail the job"
  exit 1
fi
python3 - <<PY
import json
from pathlib import Path
data = json.loads(Path("$TMP/audit-404.json").read_text())
assert data["ok"] is False, data
assert data["url_failures"] >= 1, data
assert any((not r["ok"]) and r.get("kind") == "url" for r in data["results"]), data
print("transport failure fails the job")
PY

# Empty checksum sample is a transport/asset failure, not a historical gap.
if python3 "$AUDIT" --offline --releases "$TMP/releases.json" --sources "$TMP/sources.json" \
  --http-map "$TMP/http-empty.json" --out "$TMP/audit-empty.json" --health-file "$TMP/health-empty.json"; then
  echo "FAIL: empty checksum must fail the job"
  exit 1
fi
python3 - <<PY
import json
from pathlib import Path
data = json.loads(Path("$TMP/audit-empty.json").read_text())
assert any(r.get("status") == "empty-checksum" for r in data["results"]), data
print("empty checksum recorded")
PY

# Explicit --url still records per-URL results.
python3 "$AUDIT" --offline --http-map "$TMP/http-url.json" --url "https://example.test/kit.sha256" \
  --out "$TMP/audit-url.json" --health-file "$TMP/health-url.json"
if python3 "$AUDIT" --offline --http-map "$TMP/http-url.json" --url "https://example.test/missing.sha256" \
  --out "$TMP/audit-url-fail.json" --health-file "$TMP/health-url-fail.json"; then
  echo "FAIL: --url transport error must exit 1"
  exit 1
fi
python3 - <<PY
import json
from pathlib import Path
ok = json.loads(Path("$TMP/audit-url.json").read_text())
bad = json.loads(Path("$TMP/audit-url-fail.json").read_text())
assert ok["results"][0]["ok"] is True, ok
assert ok["results"][0]["url"] == "https://example.test/kit.sha256", ok
assert bad["results"][0]["ok"] is False, bad
print("explicit --url recording ok")
PY

# Current Debian kit missing is a job-failing gap, unlike historical gaps.
python3 - <<PY
import json
from pathlib import Path
releases = json.loads(Path("$TMP/releases.json").read_text())
releases[0]["assets"] = [a for a in releases[0]["assets"] if "licen" not in a["name"]]
Path("$TMP/releases-nokit.json").write_text(json.dumps(releases))
http = json.loads(Path("$TMP/http-ok.json").read_text())
Path("$TMP/http-nokit.json").write_text(json.dumps(http))
PY
if python3 "$AUDIT" --offline --releases "$TMP/releases-nokit.json" --sources "$TMP/sources.json" \
  --http-map "$TMP/http-nokit.json" --out "$TMP/audit-nokit.json" --health-file "$TMP/health-nokit.json"; then
  echo "FAIL: current Debian kit missing must fail the job"
  exit 1
fi
python3 - <<PY
import json
from pathlib import Path
data = json.loads(Path("$TMP/audit-nokit.json").read_text())
assert any(g["reason"] == "debian-license-kit-missing" and g.get("job_fail") for g in data["gaps"]), data
print("current debian kit gap fails the job")
PY

# Next tag publishes sources-urls.json, not a new source tar. That must not fail weekly audit.
python3 - <<PY
import json
from pathlib import Path
releases = [
  {
    "tag_name": "v1.4.14",
    "draft": False,
    "assets": [
      {"name": "Nida-OS-1.4.14-amd64.iso"},
      {"name": "Nida-OS-1.4.14-amd64.iso.sha256"},
      {"name": "Nida-OS-1.4.14-licences.tar.gz"},
      {"name": "Nida-OS-1.4.14-sources-urls.json"},
    ],
  }
]
http = {
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-amd64.iso.sha256": {"status": 200, "body": "abc123  artifact\\n"},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-alpine-amd64.iso.sha256": {"status": 200, "body": "abc123  artifact\\n"},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-licences.tar.gz": {"status": 200, "body": ""},
  "https://github.com/vlanit-com/nida-os-sources/releases/download/v1.4.13/Nida-OS-1.4.13-source.tar.sha256": {"status": 200, "body": "abc123  artifact\\n"},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.14/Nida-OS-1.4.14-amd64.iso.sha256": {"status": 200, "body": "abc123  artifact\\n"},
  "https://github.com/vlanit-com/nida-os/releases/download/v1.4.14/Nida-OS-1.4.14-licences.tar.gz": {"status": 200, "body": ""},
}
Path("$TMP/releases-next.json").write_text(json.dumps(releases))
Path("$TMP/sources-next.json").write_text("[]")
Path("$TMP/http-next.json").write_text(json.dumps(http))
PY
python3 "$AUDIT" --offline --releases "$TMP/releases-next.json" --sources "$TMP/sources-next.json" \
  --http-map "$TMP/http-next.json" --out "$TMP/audit-next.json" --health-file "$TMP/health-next.json"
python3 - <<PY
import json
from pathlib import Path
data = json.loads(Path("$TMP/audit-next.json").read_text())
assert data["ok"] is True, data
assert not any(g.get("job_fail") for g in data["gaps"]), data
print("next tag with sources-urls does not fail weekly audit")
PY

# Sources API failure must fail the job as transport, not as missing 1.4.13 source tar.
python3 - <<PY
import importlib.util
from pathlib import Path
spec = importlib.util.spec_from_file_location("audit", "$AUDIT")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

def boom(url):
    if "nida-os-sources" in url:
        raise OSError("sources api down")
    return ([{"tag_name": "v1.4.13", "draft": False, "assets": [
        {"name": "Nida-OS-1.4.13-amd64.iso"},
        {"name": "Nida-OS-1.4.13-licences.tar.gz"},
    ]}], "1")

mod.fetch_json = boom
try:
    mod.load_releases(None, None)
except Exception as exc:
    print("sources api failure raised", type(exc).__name__)
else:
    raise SystemExit("sources API failure was treated as empty sources")
PY

echo "PASS test-compliance-audit"
