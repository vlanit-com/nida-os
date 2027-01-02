#!/usr/bin/env python3
"""Check published license/source kit URLs and cron health.

Default run walks every published GitHub release (same sources as restore.py):
ISO sha256 assets, licence kits when present, source tar/sha256 when present.
The four v1.4.13 URLs stay in the check set. Small checksum files are
sample-downloaded and must be non-empty. Full ISOs are never downloaded.

Exit policy: a URL or asset that should exist (published ISO checksum, a kit
or source file listed on the release, required Debian kit/sources of the
current supported release) fails the job. Missing Alpine licence kits and
missing historical kits are recorded as FAIL gap rows in the audit JSON.
Those gaps are expected and do not make the weekly job look like a crash.

If the nida-os-sources API fails, source files are probed by direct URL.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import urllib.error
import urllib.request
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, github_headers, write_json  # noqa: E402

DEFAULT_URLS = [
    "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-amd64.iso.sha256",
    "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-alpine-amd64.iso.sha256",
    "https://github.com/vlanit-com/nida-os/releases/download/v1.4.13/Nida-OS-1.4.13-licences.tar.gz",
    "https://github.com/vlanit-com/nida-os-sources/releases/download/v1.4.13/Nida-OS-1.4.13-source.tar.sha256",
]
OS_RELEASES_API = "https://api.github.com/repos/vlanit-com/nida-os/releases?per_page=100"
SRC_RELEASES_API = (
    "https://api.github.com/repos/vlanit-com/nida-os-sources/releases?per_page=100"
)
OS_DOWNLOAD = "https://github.com/vlanit-com/nida-os/releases/download"
SRC_DOWNLOAD = "https://github.com/vlanit-com/nida-os-sources/releases/download"
RUNS_API = (
    "https://api.github.com/repos/vlanit-com/nida-os/actions/workflows/"
    "compliance-audit.yml/runs?status=success&per_page=5"
)
DEFAULT_HEALTH = ROOT / "build/compliance-audit-health.json"
MAX_AGE_DAYS = 8
SAMPLE_LIMIT = 64 * 1024
CURRENT_TAG = "v1.4.13"
SRC_FALLBACK_NOTE = "sources-api-fallback"

# Offline fixtures for unit tests. None means live HTTP.
_HTTP_MAP: dict | None = None
_OFFLINE = False


def download_url(repo_base: str, tag: str, name: str) -> str:
    return f"{repo_base}/{tag}/{name}"


def is_sample_url(url: str) -> bool:
    return url.endswith(".sha256")


def _fixture_response(url: str) -> dict:
    assert _HTTP_MAP is not None
    entry = _HTTP_MAP.get(url)
    if entry is None:
        return {"ok": False, "status": 404, "body": b""}
    status = entry.get("status", 200)
    body = entry.get("body", "")
    if isinstance(body, str):
        body = body.encode("utf-8")
    ok = isinstance(status, int) and 200 <= status < 400
    return {"ok": ok, "status": status, "body": body}


def http_request(url: str, method: str, limit: int | None = None) -> dict:
    if _HTTP_MAP is not None:
        return _fixture_response(url)
    if _OFFLINE:
        return {"ok": False, "status": "offline", "body": b""}
    headers = {"User-Agent": "nida-os-compliance"}
    req = urllib.request.Request(url, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = b""
            if method == "GET" and limit is not None:
                body = resp.read(limit)
            elif method == "GET":
                body = resp.read(SAMPLE_LIMIT)
            return {
                "ok": 200 <= resp.status < 400,
                "status": resp.status,
                "body": body,
            }
    except urllib.error.HTTPError as exc:
        return {"ok": False, "status": exc.code, "body": b""}
    except Exception as exc:  # noqa: BLE001
        return {"ok": False, "status": str(exc), "body": b""}


def head(url: str) -> dict:
    probed = probe(url, sample=is_sample_url(url))
    return {"url": url, "ok": probed["ok"], "status": probed["status"]}


def probe(url: str, sample: bool = False) -> dict:
    row = {"url": url, "ok": False, "status": "", "kind": "url"}
    # GitHub may reject HEAD; fall back to GET for small files and as a retry.
    first = http_request(url, "HEAD")
    if not first["ok"] and first["status"] in {403, 405, 404}:
        # 404 on HEAD can also be a GitHub quirk; retry GET for checksums only.
        if first["status"] in {403, 405} or sample:
            first = http_request(url, "GET", SAMPLE_LIMIT if sample else 0)
            if not sample and first["ok"]:
                first["body"] = b""
    if not first["ok"]:
        row["status"] = first["status"]
        return row
    if sample:
        got = first if first.get("body") else http_request(url, "GET", SAMPLE_LIMIT)
        body = got.get("body") or b""
        row["sample_bytes"] = len(body)
        if not got["ok"]:
            row["status"] = got["status"]
            return row
        if not body.strip():
            row["status"] = "empty-checksum"
            return row
        row["ok"] = True
        row["status"] = got["status"]
        return row
    row["ok"] = True
    row["status"] = first["status"]
    return row


def utcnow() -> dt.datetime:
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0)


def parse_ts(value: str) -> dt.datetime | None:
    if not value:
        return None
    text = value.replace("Z", "+00:00")
    try:
        parsed = dt.datetime.fromisoformat(text)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=dt.timezone.utc)
    return parsed


def load_health(path: Path) -> dict:
    if not path.is_file():
        return {}
    return json.loads(path.read_text(encoding="utf-8"))


def record_health(path: Path, ok: bool, results: list[dict]) -> dict:
    now = utcnow().isoformat()
    prev = load_health(path)
    health = {
        "last_run": now,
        "last_success": now if ok else prev.get("last_success", ""),
        "ok": ok,
        "results": results,
    }
    write_json(path, health)
    return health


def github_last_success() -> str:
    req = urllib.request.Request(RUNS_API, headers=github_headers())
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            data = json.loads(resp.read().decode())
    except Exception:
        return ""
    for run in data.get("workflow_runs") or []:
        if run.get("conclusion") == "success":
            return str(run.get("updated_at") or run.get("created_at") or "")
    return ""


def check_health(
    path: Path,
    max_age_days: int,
    now: dt.datetime | None = None,
    offline: bool = False,
) -> dict:
    now = now or utcnow()
    health = load_health(path)
    last = health.get("last_success") or ("" if offline else github_last_success())
    parsed = parse_ts(str(last))
    report = {
        "last_success": last,
        "max_age_days": max_age_days,
        "ok": False,
        "reason": "",
    }
    if parsed is None:
        report["reason"] = "cron-missing"
        return report
    age = now - parsed
    report["age_hours"] = int(age.total_seconds() // 3600)
    if age > dt.timedelta(days=max_age_days):
        report["reason"] = "cron-stale"
        return report
    report["ok"] = True
    report["reason"] = "ok"
    return report


def fetch_json(url: str):
    if _OFFLINE:
        raise RuntimeError("offline: GitHub API fetch refused")
    req = urllib.request.Request(url, headers=github_headers())
    with urllib.request.urlopen(req, timeout=30) as resp:
        remaining = resp.headers.get("X-RateLimit-Remaining")
        data = json.loads(resp.read().decode())
        return data, remaining


def load_json_file(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def load_releases(
    releases_path: Path | None,
    sources_path: Path | None,
) -> tuple[list[dict], dict[str, dict], str]:
    if releases_path is not None:
        releases = load_json_file(releases_path)
        sources_list = load_json_file(sources_path) if sources_path else []
        sources = {r["tag_name"]: r for r in sources_list}
        return [r for r in releases if not r.get("draft")], sources, ""
    releases, remaining = fetch_json(OS_RELEASES_API)
    published = [r for r in releases if not r.get("draft")]
    sources, note = load_sources(published)
    if remaining == "0" and "rate-limited" not in note:
        note = f"rate-limited {note}".strip()
    return published, sources, note


class SourcesProbeError(RuntimeError):
    """Fallback probe could not tell whether a source file exists."""


def probe_sources(releases: list[dict]) -> dict[str, dict]:
    """Rebuild the sources API listing from direct download URLs."""
    sources: dict[str, dict] = {}
    for rel in releases:
        if not any(is_debian_iso(n) for n in asset_names(rel)):
            continue
        tag = rel["tag_name"]
        tar = f"Nida-OS-{tag.removeprefix('v')}-source.tar"
        found = []
        for name in (tar, f"{tar}.sha256"):
            row = head(download_url(SRC_DOWNLOAD, tag, name))
            if row["ok"] or row["status"] == "empty-checksum":
                found.append({"name": name})
            elif row["status"] != 404:
                raise SourcesProbeError(f"sources probe {row['status']} {row['url']}")
        if found:
            sources[tag] = {"tag_name": tag, "assets": found}
    return sources


def load_sources(releases: list[dict]) -> tuple[dict[str, dict], str]:
    try:
        sources_list, remaining = fetch_json(SRC_RELEASES_API)
        sources = {r["tag_name"]: r for r in sources_list}
    except Exception:  # noqa: BLE001
        return probe_sources(releases), SRC_FALLBACK_NOTE
    return sources, "rate-limited" if remaining == "0" else ""


def asset_names(release: dict | None) -> list[str]:
    if not release:
        return []
    return [a["name"] for a in (release.get("assets") or [])]


def is_debian_iso(name: str) -> bool:
    return name.endswith("-amd64.iso") and "alpine" not in name


def is_alpine_iso(name: str) -> bool:
    return name.endswith("alpine-amd64.iso")


def is_debian_kit(name: str) -> bool:
    return "licen" in name and "alpine" not in name and not name.endswith(".sha256") and not name.endswith(".asc")


def is_alpine_kit(name: str) -> bool:
    return "alpine" in name and "licen" in name and not name.endswith(".sha256") and not name.endswith(".asc")


def is_source_tar(name: str) -> bool:
    return "source" in name and not name.endswith(".sha256") and not name.endswith(".asc")


def gap_row(tag: str, reason: str, current: bool) -> dict:
    return {
        "url": "",
        "ok": False,
        "status": "FAIL",
        "kind": "gap",
        "tag": tag,
        "reason": reason,
        "current": current,
        "job_fail": bool(current and reason in {
            "debian-license-kit-missing",
            "debian-sources-missing",
        }),
    }


def collect_release_checks(
    releases: list[dict],
    sources: dict[str, dict],
) -> tuple[list[dict], list[dict]]:
    checks: list[dict] = []
    gaps: list[dict] = []
    seen: set[str] = set()
    current_tag = releases[0]["tag_name"] if releases else CURRENT_TAG

    def add_url(url: str, sample: bool) -> None:
        if url in seen:
            return
        seen.add(url)
        checks.append({"url": url, "sample": sample})

    for url in DEFAULT_URLS:
        add_url(url, is_sample_url(url))

    for rel in releases:
        tag = rel["tag_name"]
        names = asset_names(rel)
        src = sources.get(tag)
        src_names = asset_names(src)
        current = tag == current_tag or tag == CURRENT_TAG
        debian_isos = [n for n in names if is_debian_iso(n)]
        alpine_isos = [n for n in names if is_alpine_iso(n)]
        debian_kits = [n for n in names if is_debian_kit(n)]
        alpine_kits = [n for n in names if is_alpine_kit(n)]
        source_tars = [n for n in src_names if is_source_tar(n)]

        for iso in debian_isos + alpine_isos:
            sha_name = f"{iso}.sha256"
            if sha_name not in names:
                checks.append(
                    {
                        "url": download_url(OS_DOWNLOAD, tag, sha_name),
                        "sample": True,
                        "missing_asset": True,
                        "tag": tag,
                    }
                )
            else:
                add_url(download_url(OS_DOWNLOAD, tag, sha_name), True)

        for kit in debian_kits + alpine_kits:
            add_url(download_url(OS_DOWNLOAD, tag, kit), False)
            sha_name = f"{kit}.sha256"
            if sha_name in names:
                add_url(download_url(OS_DOWNLOAD, tag, sha_name), True)

        for tar in source_tars:
            add_url(download_url(SRC_DOWNLOAD, tag, tar), False)
            sha_name = f"{tar}.sha256"
            if sha_name in src_names:
                add_url(download_url(SRC_DOWNLOAD, tag, sha_name), True)
            else:
                add_url(download_url(SRC_DOWNLOAD, tag, sha_name), True)

        if alpine_isos and not alpine_kits:
            gaps.append(gap_row(tag, "alpine-license-kit-missing", current))
        if debian_isos and not debian_kits:
            gaps.append(gap_row(tag, "debian-license-kit-missing", current))
        if debian_isos and not source_tars:
            row = gap_row(tag, "debian-sources-missing", current)
            # Next tags publish sources-urls.json; a source tar is not required then.
            if any(n.endswith("-sources-urls.json") and "alpine" not in n for n in names):
                row["job_fail"] = False
            gaps.append(row)

    return checks, gaps


def run_url_checks(checks: list[dict]) -> list[dict]:
    results = []
    for item in checks:
        url = item["url"]
        if item.get("missing_asset"):
            results.append(
                {
                    "url": url,
                    "ok": False,
                    "status": "missing-asset",
                    "kind": "url",
                    "tag": item.get("tag", ""),
                }
            )
            continue
        row = probe(url, sample=bool(item.get("sample")))
        results.append(row)
    return results


def main(argv: list[str] | None = None) -> int:
    global _HTTP_MAP, _OFFLINE
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "build/compliance-audit.json")
    parser.add_argument("--url", action="append", default=[])
    parser.add_argument("--health-file", type=Path, default=DEFAULT_HEALTH)
    parser.add_argument("--health", action="store_true")
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--max-age-days", type=int, default=MAX_AGE_DAYS)
    parser.add_argument("--releases", type=Path)
    parser.add_argument("--sources", type=Path)
    parser.add_argument("--http-map", type=Path)
    args = parser.parse_args(argv)
    if args.health:
        report = check_health(
            args.health_file, args.max_age_days, offline=args.offline
        )
        write_json(args.health_file.with_name("compliance-audit-cron.json"), report)
        if report["ok"]:
            print("OK cron", report["last_success"])
            return 0
        print("FAIL", report["reason"], report.get("last_success") or "never")
        return 1

    _OFFLINE = bool(args.offline)
    if args.http_map:
        _HTTP_MAP = load_json_file(args.http_map)
        _OFFLINE = True

    if args.url:
        results = [probe(u, sample=is_sample_url(u)) for u in args.url]
        write_json(args.out, {"results": results, "gaps": [], "ok": all(r["ok"] for r in results)})
        failed = [r for r in results if not r["ok"]]
        record_health(args.health_file, ok=not failed, results=results)
        for row in results:
            print(("OK" if row["ok"] else "FAIL"), row["status"], row["url"])
        return 1 if failed else 0

    note = ""
    try:
        if args.releases is None and args.offline:
            print("FAIL offline audit needs --releases fixtures")
            return 1
        releases, sources, note = load_releases(args.releases, args.sources)
    except urllib.error.HTTPError as exc:
        print("FAIL github-api", exc.code)
        if exc.code in {403, 429}:
            print("rate-limited or forbidden")
        write_json(
            args.out,
            {
                "results": [],
                "gaps": [],
                "ok": False,
                "error": f"github-api {exc.code}",
            },
        )
        return 1
    except SourcesProbeError as exc:
        print("FAIL", exc)
        print("NOTE", SRC_FALLBACK_NOTE)
        write_json(
            args.out,
            {"results": [], "gaps": [], "ok": False, "error": str(exc), "note": SRC_FALLBACK_NOTE},
        )
        return 1
    except Exception as exc:  # noqa: BLE001
        print("FAIL github-api", exc)
        write_json(
            args.out,
            {"results": [], "gaps": [], "ok": False, "error": str(exc)},
        )
        return 1

    checks, gaps = collect_release_checks(releases, sources)
    url_results = run_url_checks(checks)
    results = url_results + gaps
    url_failed = [r for r in url_results if not r["ok"]]
    job_failed_gaps = [g for g in gaps if g.get("job_fail")]
    ok = not url_failed and not job_failed_gaps
    payload = {
        "results": results,
        "gaps": gaps,
        "ok": ok,
        "url_count": len(url_results),
        "url_failures": len(url_failed),
        "gap_count": len(gaps),
        "note": note,
    }
    write_json(args.out, payload)
    record_health(args.health_file, ok=ok, results=results)
    for row in url_results:
        print(("OK" if row["ok"] else "FAIL"), row["status"], row["url"])
    for gap in gaps:
        print("FAIL", "gap", gap["tag"], gap["reason"])
    if note:
        print("NOTE", note)
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
