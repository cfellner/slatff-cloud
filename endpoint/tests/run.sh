#!/usr/bin/env bash
# Offline test of endpoint/compare.py and a syntax check of the osquery query. No osquery needed.
set -u
cd "$(dirname "$0")/../.."
fail=0
ok(){ echo "PASS $*"; }; no(){ echo "FAIL $*"; fail=1; }
out=$(python3 endpoint/compare.py endpoint/tests/found-sample.json); code=$?
echo "$out" | sed 's/^/    /'
[ "$code" = 1 ] && ok "exit code 1 when something is blocked or unknown" || no "exit code $code"
echo "$out" | grep -q '^REGISTERED process   python3 .*research-agent' && ok "demo agent recognised as registered in Keycloak" || no "registered agent"
echo "$out" | grep -q '^BLOCKED    listener .*11434' && ok "open model port reported as blocked" || no "open port"
echo "$out" | grep -q '^UNKNOWN    process   cursor' && echo "$out" | grep -q '^UNKNOWN    config' && ok "tool and MCP config that nobody listed are unknown" || no "unknown findings"
echo "$out" | grep -q '6 findings: 1 registered, 2 allowed, 1 blocked, 2 unknown' && ok "summary line" || no "summary"
# an agent listed as registered but missing from the gateway policy must not count as registered
T=$(mktemp -d); python3 - "$T" <<'PY'
import json, sys
p = json.load(open("model-gateway/policy.json")); p["agents"] = {}
json.dump(p, open(sys.argv[1] + "/policy.json", "w"))
PY
python3 endpoint/compare.py endpoint/tests/found-sample.json --policy "$T/policy.json" | grep -q '^UNKNOWN    process   python3 .*not an agent in the gateway policy' \
  && ok "agent without a policy entry is not treated as registered" || no "missing policy entry"
echo '[]' | python3 endpoint/compare.py >/dev/null && ok "clean Mac: exit code 0" || no "clean Mac"
# The query must be valid SQL against osquery's column names (checked with SQLite and empty tables).
python3 - <<'PY' && ok "osquery query parses against the table columns it uses" || no "query syntax"
import sqlite3
db = sqlite3.connect(":memory:")
for t, cols in {"processes": "pid, name, path, cmdline", "signature": "path, team_identifier, identifier",
                "listening_ports": "pid, port, address", "apps": "name, path, bundle_identifier",
                "file": "path, filename", "users": "uid", "vscode_extensions": "uid, name, path, publisher, version"}.items():
    db.execute(f"CREATE TABLE {t} ({cols})")
sql = open("endpoint/osquery/ai-inventory.sql").read()
assert len(db.execute(sql).description) == 6
PY
exit $fail
