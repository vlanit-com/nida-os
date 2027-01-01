#!/usr/bin/env python3
"""Check published license/source kit URLs and cron health."""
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
RUNS_API = (
    "https://api.github.com/repos/vlanit-com/nida-os/actions/workflows/"
    "compliance-audit.yml/runs?status=success&per_page=5"
)
DEFAULT_HEALTH = ROOT / "build/compliance-audit-health.json"
MAX_AGE_DAYS = 8


def head(url: str) -> dict:
    req = urllib.request.Request(url, method="HEAD")
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return {"url": url, "ok": 200 <= resp.status < 400, "status": resp.status}
    except urllib.error.HTTPError as exc:
        # GitHub may reject HEAD; fall back to GET range-less small files only via GET for sha256.
        if exc.code in {403, 405}:
            try:
                with urllib.request.urlopen(url, timeout=30) as resp:
                    return {"url": url, "ok": 200 <= resp.status < 400, "status": resp.status}
            except Exception as inner:  # noqa: BLE001
                return {"url": url, "ok": False, "status": str(inner)}
        return {"url": url, "ok": False, "status": exc.code}
    except Exception as exc:  # noqa: BLE001
        return {"url": url, "ok": False, "status": str(exc)}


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


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=ROOT / "build/compliance-audit.json")
    parser.add_argument("--url", action="append", default=[])
    parser.add_argument("--health-file", type=Path, default=DEFAULT_HEALTH)
    parser.add_argument("--health", action="store_true")
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--max-age-days", type=int, default=MAX_AGE_DAYS)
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
    urls = args.url or DEFAULT_URLS
    results = [head(u) for u in urls]
    write_json(args.out, {"results": results})
    failed = [r for r in results if not r["ok"]]
    record_health(args.health_file, ok=not failed, results=results)
    for row in results:
        print(("OK" if row["ok"] else "FAIL"), row["status"], row["url"])
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
