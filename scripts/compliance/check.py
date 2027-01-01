#!/usr/bin/env python3
"""Check inventory against license policy and decisions."""
from __future__ import annotations

import argparse
import datetime as dt
import json
from pathlib import Path
from typing import Any

import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import ROOT, dump_yaml, load_yaml, write_json  # noqa: E402


def is_unknown(license_id: str) -> bool:
    val = (license_id or "").strip()
    return val == "" or val.upper() in {"UNKNOWN", "NOASSERTION", "NONE"}


def needs_source(license_id: str, prefixes: list[str]) -> bool:
    text = license_id or ""
    return any(p.rstrip("-") in text or text.startswith(p) or p in text for p in prefixes)


def load_inventory(path: Path) -> list[dict[str, Any]]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if isinstance(data, dict):
        return list(data.get("components") or [])
    return list(data)


def decision_map(doc: dict[str, Any]) -> dict[str, dict[str, Any]]:
    out = {}
    for item in doc.get("decisions") or []:
        out[item["id"]] = item
    return out


def active_exceptions(doc: dict[str, Any], today: dt.date) -> dict[str, dict[str, Any]]:
    out = {}
    for item in doc.get("exceptions") or []:
        expires = item.get("expires")
        if expires:
            exp = dt.date.fromisoformat(str(expires))
            if exp < today:
                item = dict(item)
                item["_expired"] = True
        out[item["id"]] = item
    return out


def generate_decisions(rows: list[dict[str, Any]], policy: dict[str, Any]) -> dict[str, Any]:
    prefixes = list(policy.get("source_required_prefixes") or [])
    decisions = []
    for row in rows:
        lic = row.get("license") or ""
        status = "accepted"
        reason = "engineering-triage"
        if is_unknown(lic):
            status = "block"
            reason = "unknown-license"
        elif lic == "SEE-LICENSE-FILE" and policy.get("allow_see_license_file"):
            status = "review"
            reason = "license-file-present"
        elif lic in {"mixed-or-firmware", "LicenseRef-boot-aggregate"}:
            status = "review"
            reason = "boot-firmware"
        decisions.append(
            {
                "id": row["id"],
                "name": row.get("name"),
                "version": row.get("version"),
                "sha256": row.get("sha256"),
                "license": lic,
                "source_required": needs_source(lic, prefixes),
                "status": status,
                "owner": policy.get(
                    "owner",
                    "VLANIT FOR INFORMATION TECHNOLOGY (Nida), support@nida.ae",
                ),
                "reason": reason,
            }
        )
    return {"decisions": decisions, "exceptions": []}


def check(
    rows: list[dict[str, Any]],
    policy: dict[str, Any],
    decisions_doc: dict[str, Any],
    sources_index: dict[str, Any] | None = None,
    copyrights: dict[str, str] | None = None,
) -> dict[str, Any]:
    today = dt.date.today()
    decisions = decision_map(decisions_doc)
    exceptions = active_exceptions(decisions_doc, today)
    blocked_lic = {x.upper() for x in policy.get("block_licenses") or []}
    prefixes = list(policy.get("source_required_prefixes") or [])
    findings: list[dict[str, Any]] = []

    for row in rows:
        cid = row["id"]
        lic = row.get("license") or ""
        if is_unknown(lic) and policy.get("unknown_license") == "block":
            findings.append({"id": cid, "level": "BLOCK", "reason": "unknown-license"})
        if lic.upper() in blocked_lic:
            findings.append({"id": cid, "level": "BLOCK", "reason": f"blocked-license:{lic}"})
        dec = decisions.get(cid)
        if not dec:
            findings.append({"id": cid, "level": "BLOCK", "reason": "missing-decision"})
        elif dec.get("status") == "block" and not is_unknown(lic):
            findings.append({"id": cid, "level": "BLOCK", "reason": dec.get("reason", "decision-block")})
        exc = exceptions.get(cid)
        if exc and exc.get("_expired"):
            findings.append({"id": cid, "level": "BLOCK", "reason": "expired-exception"})
        if policy.get("copyleft_requires_source") and needs_source(lic, prefixes):
            src_ok = False
            if sources_index and cid in sources_index.get("components", {}):
                src_ok = True
            if row.get("kind") == "apk" and row.get("source"):
                src_ok = True
            if str(row.get("source", "")).startswith("http"):
                src_ok = True
            if exc and not exc.get("_expired") and exc.get("allow_missing_source"):
                findings.append({"id": cid, "level": "BLOCK", "reason": "exception-cannot-waive-source"})
            elif not src_ok and row.get("kind") == "deb" and row.get("source"):
                src_ok = True
            elif not src_ok and row.get("kind") in {"deb", "apk", "crate", "container", "composer"}:
                findings.append({"id": cid, "level": "BLOCK", "reason": "missing-source"})
        if sources_index:
            exp = (sources_index.get("components") or {}).get(cid)
            if exp:
                if exp.get("sha256") and row.get("sha256") and exp["sha256"] != row["sha256"]:
                    findings.append({"id": cid, "level": "BLOCK", "reason": "source-hash-mismatch"})
                if exp.get("version") and row.get("version") and str(exp["version"]) != str(row["version"]):
                    findings.append({"id": cid, "level": "BLOCK", "reason": "source-version-mismatch"})
        if dec:
            if dec.get("sha256") and row.get("sha256") and dec["sha256"] != row["sha256"]:
                findings.append({"id": cid, "level": "BLOCK", "reason": "decision-hash-mismatch"})
            if dec.get("version") and row.get("version") and str(dec["version"]) != str(row["version"]):
                findings.append({"id": cid, "level": "BLOCK", "reason": "decision-version-mismatch"})
            if dec.get("license") and (row.get("license") or "") != dec.get("license"):
                findings.append({"id": cid, "level": "BLOCK", "reason": "decision-license-mismatch"})
        if copyrights is not None and row.get("kind") == "deb":
            if row["name"] not in copyrights and row.get("origin") not in copyrights:
                findings.append({"id": cid, "level": "BLOCK", "reason": "missing-copyright"})

    blocked = [f for f in findings if f["level"] == "BLOCK"]
    return {
        "ok": not blocked,
        "blocked": len(blocked),
        "findings": findings,
        "components": len(rows),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--inventory", type=Path, required=True)
    parser.add_argument("--policy", type=Path, default=ROOT / "compliance/policy.yaml")
    parser.add_argument("--decisions", type=Path, default=ROOT / "compliance/decisions.yaml")
    parser.add_argument("--sources-index", type=Path)
    parser.add_argument("--write-decisions", action="store_true")
    parser.add_argument("--out", type=Path)
    parser.add_argument("--allow-missing-source", action="store_true")
    parser.add_argument("--rootfs", type=Path)
    args = parser.parse_args(argv)

    rows = load_inventory(args.inventory)
    policy = load_yaml(args.policy)
    decisions_doc = load_yaml(args.decisions) if args.decisions.is_file() else {"decisions": []}
    if args.write_decisions or not decisions_doc.get("decisions"):
        decisions_doc = generate_decisions(rows, policy)
        if args.write_decisions:
            dump_yaml(args.decisions, decisions_doc)

    sources_index = None
    if args.sources_index and args.sources_index.is_file():
        sources_index = json.loads(args.sources_index.read_text(encoding="utf-8"))
    if args.allow_missing_source:
        policy = dict(policy)
        policy["copyleft_requires_source"] = False

    copyrights = None
    if args.rootfs:
        from inventory import debian_copyrights  # noqa: WPS433

        copyrights = debian_copyrights(args.rootfs)
    report = check(rows, policy, decisions_doc, sources_index, copyrights)
    if args.out:
        write_json(args.out, report)
    print(f"components: {report['components']}")
    print(f"blocked: {report['blocked']}")
    for item in report["findings"][:50]:
        print(f"{item['level']} {item['reason']} {item['id']}")
    if report["blocked"] > 50:
        print(f"... {report['blocked'] - 50} more")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
