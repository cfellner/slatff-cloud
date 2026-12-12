#!/usr/bin/env python3
"""Compare AI tools found on a Mac with what is expected (experimental, docs/ENDPOINT.md).

Usage: osqueryi --json < endpoint/osquery/ai-inventory.sql | python3 endpoint/compare.py
       python3 endpoint/compare.py found.json [--agents endpoint/agents.json] [--policy model-gateway/policy.json]

Every finding is one of:
  registered  an agent that has a Keycloak client and an entry in the gateway policy
  allowed     known and accepted, not governed by the gateway
  blocked     known and must not be there
  unknown     not in agents.json: shadow AI until someone decides
Exit code 1 if anything is blocked or unknown, or if a "registered" agent is missing from the policy.
"""
import argparse
import json
import sys


def classify(finding, known, policy_agents):
    hay = " ".join(str(finding.get(k, "")) for k in ("name", "path", "detail")).lower()
    for entry in known:
        m = entry.get("match", {})
        if m.get("kind") == finding.get("kind") and m.get("contains", "\0").lower() in hay:
            status = entry.get("status", "unknown")
            if status == "registered" and entry.get("keycloak_client") not in policy_agents:
                return "unknown", entry, "listed as registered, but not an agent in the gateway policy"
            return status, entry, entry.get("note", "")
    return "unknown", None, ""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("found", nargs="?", help="osquery JSON output; standard input if omitted")
    ap.add_argument("--agents", default="endpoint/agents.json")
    ap.add_argument("--policy", default="model-gateway/policy.json")
    a = ap.parse_args()
    findings = json.load(open(a.found) if a.found else sys.stdin)
    known = json.load(open(a.agents)).get("known", [])
    policy_agents = set(json.load(open(a.policy)).get("agents", {}))
    counts = {"registered": 0, "allowed": 0, "blocked": 0, "unknown": 0}
    for f in findings:
        status, entry, note = classify(f, known, policy_agents)
        counts[status] = counts.get(status, 0) + 1
        label = entry["id"] if entry else "-"
        where = f.get("detail") or f.get("path") or ""
        print(f"{status.upper():<10} {f.get('kind', '?'):<9} {f.get('name', '?'):<22} {label:<20} {where[:60]} {('(' + note + ')') if note else ''}".rstrip())
    print(f"\n{len(findings)} findings: " + ", ".join(f"{v} {k}" for k, v in counts.items()))
    return 1 if counts["blocked"] or counts["unknown"] else 0


if __name__ == "__main__":
    sys.exit(main())
