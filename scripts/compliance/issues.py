#!/usr/bin/env python3
"""Plan one GitHub issue per compliance gap fingerprint. Default: dry-run."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, write_json  # noqa: E402


def fingerprint(tag: str, reason: str, evidence: str) -> str:
    raw = f"{tag}|{reason}|{evidence}".encode()
    return hashlib.sha256(raw).hexdigest()[:16]


def gaps_from_matrix(matrix: dict) -> list[dict]:
    gaps = []
    for row in matrix.get("releases") or []:
        tag = row.get("tag", "")
        if row.get("status") == "complete":
            continue
        reasons = []
        if row.get("debian_iso") and not row.get("licenses"):
            reasons.append("missing-license-kit")
        if row.get("debian_iso") and not row.get("debian_sources"):
            reasons.append("missing-debian-sources")
        if row.get("alpine_iso") and not row.get("alpine_licenses"):
            reasons.append("missing-alpine-license-kit")
        if row.get("ota") and not row.get("ota_licenses"):
            reasons.append("missing-ota-license-kit")
        if not reasons:
            reasons.append("incomplete-kit")
        for reason in reasons:
            gaps.append(
                {
                    "tag": tag,
                    "reason": reason,
                    "fingerprint": fingerprint(tag, reason, reason),
                    "title": f"Compliance gap {tag}: {reason}",
                }
            )
    return gaps


def load_store(path: Path) -> dict:
    if path.is_file():
        return json.loads(path.read_text(encoding="utf-8"))
    return {"issues": {}}


def apply_local(store: dict, gaps: list[dict]) -> dict:
    issues = dict(store.get("issues") or {})
    wanted = {g["fingerprint"]: g for g in gaps}
    created = updated = closed = unchanged = 0
    for fp, gap in wanted.items():
        current = issues.get(fp)
        if not current or current.get("state") == "closed":
            issues[fp] = {
                "title": gap["title"],
                "state": "open",
                "updates": 1 if current else 0,
            }
            created += 1
        else:
            current = dict(current)
            current["title"] = gap["title"]
            current["updates"] = int(current.get("updates") or 0) + 1
            issues[fp] = current
            updated += 1
    for fp, current in list(issues.items()):
        if fp not in wanted and current.get("state") != "closed":
            current = dict(current)
            current["state"] = "closed"
            current["updates"] = int(current.get("updates") or 0) + 1
            issues[fp] = current
            closed += 1
    return {
        "issues": issues,
        "created": created,
        "updated": updated,
        "closed": closed,
        "unchanged": unchanged,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--matrix", type=Path, default=ROOT / "build/compliance-restore-matrix.json")
    parser.add_argument("--out", type=Path, default=ROOT / "build/compliance-issue-plan.json")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument(
        "--store",
        type=Path,
        help="Local issue store for unit tests. GitHub writes stay disabled.",
    )
    args = parser.parse_args(argv)
    matrix = json.loads(args.matrix.read_text(encoding="utf-8")) if args.matrix.is_file() else {"releases": []}
    gaps = gaps_from_matrix(matrix)
    plan = {"apply": bool(args.apply), "gaps": gaps, "created": 0, "updated": 0, "closed": 0, "unchanged": 0}
    if args.apply and args.store:
        result = apply_local(load_store(args.store), gaps)
        write_json(args.store, {"issues": result["issues"]})
        plan.update({k: result[k] for k in ("created", "updated", "closed", "unchanged")})
        plan["store"] = str(args.store)
    elif args.apply:
        plan["error"] = "GitHub issue writes disabled; pass --store for a local dry apply"
    write_json(args.out, plan)
    for gap in gaps:
        print(f"PLAN {gap['fingerprint']} {gap['title']}")
    if args.apply and args.store:
        print(
            f"APPLY local created={plan['created']} updated={plan['updated']} "
            f"closed={plan['closed']} unchanged={plan['unchanged']}"
        )
    elif not gaps:
        print("no gaps")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
