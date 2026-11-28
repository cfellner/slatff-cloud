#!/usr/bin/env bash
# Experimental (branch experimental/ai-security): prove the prompt scanner on the live stack.
# Turns the scanners on in model-gateway/policy.json, sends three requests with a real Keycloak
# token, checks the answers and the audit log, then puts policy.json back as it was.
# Usage: bash scripts/mac-scanner-check.sh
# Needs a running gateway built from this branch and a model that answers (Ollama or the locked
# model). Writes logs/mac-scanner-check.log. No token is printed; the "secret" is a fake test key.
cd "$(dirname "$0")/.."
mkdir -p logs
exec > >(tee logs/mac-scanner-check.log) 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
NET=slatff_default; ID=$(val ID_HOST); MODEL=${SCANNER_MODEL:-llama3.2:1b}
pass() { echo "PASS $*"; }; fail() { echo "FAIL $*"; FAILED=1; }; FAILED=0
POL=model-gateway/policy.json; BAK=logs/policy.before-scanner-check.json

s date; date

s "1. turn the scanners on (policy.json is restored at the end)"
cp "$POL" "$BAK"
restore() { cp "$BAK" "$POL" && echo "policy.json restored"; }
trap restore EXIT
python3 - "$POL" <<'PY'
import json, sys
p = json.load(open(sys.argv[1]))
p["scanners"] = {"secrets": "block", "personal_data": "redact"}
json.dump(p, open(sys.argv[1], "w"), indent=2)
PY
echo 'scanners: secrets = block, personal_data = redact (the gateway reloads the file on the next request)'

s "2. token for the test client"
kc_selftest() { docker compose exec -T keycloak bash -c '
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null 2>&1
  id=$($k get clients -r slatff -q clientId=gateway-selftest --fields id --format csv --noquotes)
  [ -n "$id" ] || { echo "NOCLIENT"; exit 0; }
  '"$1"; }
out=$(kc_selftest '$k update "clients/$id" -r slatff -s enabled=true >/dev/null 2>&1; $k get "clients/$id/client-secret" -r slatff --fields value --format csv --noquotes')
if [ "$out" = NOCLIENT ] || [ -z "$out" ]; then echo "STOP: test client gateway-selftest not found. Run scripts/mac-step3.sh once."; exit 1; fi
TOKEN=$(S="$out" docker run --rm --network "$NET" -e S --entrypoint sh curlimages/curl:latest -c \
  "curl -s -d grant_type=client_credentials -d client_id=gateway-selftest -d client_secret=\"\$S\" https://$ID/realms/slatff/protocol/openid-connect/token" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin).get("access_token",""))')
unset out
[ -n "$TOKEN" ] && echo "got a Keycloak access token (not shown)" || { echo "STOP: no token from Keycloak"; exit 1; }

s "3. three prompts through the gateway"
G=http://model-gateway:8080/v1/chat/completions
body() { python3 -c 'import json,sys; print(json.dumps({"model":sys.argv[1],"messages":[{"role":"user","content":sys.argv[2]}]}))' "$MODEL" "$1"; }
t() { want=$1; name=$2; b=$3
  got=$(T="$TOKEN" B="$b" docker run --rm --network "$NET" -e T -e B --entrypoint sh curlimages/curl:latest -c \
    'curl -s -m 180 -o /tmp/o -w "%{http_code}" -H "Authorization: Bearer $T" -H "Content-Type: application/json" -d "$B" '"$G"'; echo; head -c 200 /tmp/o')
  c=$(echo "$got" | head -1); OUT=$(echo "$got" | tail -n +2)
  if [ "$c" = "$want" ]; then pass "$name ($c)"; else fail "$name: got $c, want $want"; fi
  echo "     $OUT"; }
AK="AKIA"; AK="${AK}IOSFODNN7EXAMPLE"      # AWS's published example key, split so this file holds no key-shaped text
t 200 "plain prompt answered" "$(body 'Reply with the single word OK.')"
t 403 "prompt with an access key refused" "$(body "Deploy with $AK and reply OK.")"
echo "$OUT" | grep -q "aws_access_key" && ! echo "$OUT" | grep -q "$AK" && pass "the refusal names the type of secret, not the secret" || fail "refusal text"
t 200 "prompt with an email address answered" "$(body 'Reply with the single word OK. Contact: alice@example.org')"
unset TOKEN
kc_selftest '$k update "clients/$id" -r slatff -s enabled=false >/dev/null && echo "test client gateway-selftest disabled again"'

s "4. audit log"
docker compose exec -T model-gateway sh -c 'tail -6 /audit/audit.jsonl' | python3 -c '
import sys, json
key = sys.argv[1]
raw = sys.stdin.read()
rows = [json.loads(l) for l in raw.splitlines() if l.strip()]
blocked = [r for r in rows if r.get("findings", {}).get("aws_access_key")]
redacted = [r for r in rows if r.get("findings", {}).get("email")]
ok = True
def say(cond, text):
    global ok
    print(("PASS " if cond else "FAIL ") + text); ok = ok and cond
say(bool(blocked) and blocked[-1]["decision"] == "deny", "audit: the access key was found and the request denied")
say(bool(redacted) and redacted[-1]["decision"] == "allow", "audit: the email was found and the request allowed after redaction")
say(key not in raw and "alice@example.org" not in raw, "audit: neither the key nor the email address is in the log")
sys.exit(0 if ok else 1)' "$AK" || FAILED=1

s "done"
[ "$FAILED" = 0 ] && echo "All checks passed." || echo "Some checks FAILED, see above."
echo "Output saved in logs/mac-scanner-check.log."
