#!/usr/bin/env bash
# Experimental (branch experimental/ai-security): token check by introspection on the live stack
# (docs/MODEL-GATEWAY.md, "Token check by introspection").
# Usage: bash scripts/mac-introspect-check.sh          switch the gateway to introspection, run the checks, leave it on
#        bash scripts/mac-introspect-check.sh audit    last audit lines (user, agent, DPoP, decision)
#        bash scripts/mac-introspect-check.sh off      back to the signature check
# Between the first and the last call, run the agent demo and one prompt from Xcode: they show
# whether Keycloak's answer carries the agent (act) and the key binding (cnf).
# Writes logs/mac-introspect-check.log. No token or secret is printed.
cd "$(dirname "$0")/.."
mkdir -p logs
exec > >(tee -a logs/mac-introspect-check.log) 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
setenv() { if grep -q "^$1=" .env; then sed -i '' "s|^$1=.*|$1=$2|" .env; else echo "$1=$2" >> .env; fi; }
NET=slatff_default; ID=$(val ID_HOST); MODEL=${INTROSPECT_MODEL:-llama3.2:3b}
CACHE=$(val INTROSPECT_CACHE_S); CACHE=${CACHE:-30}
pass() { echo "PASS $*"; }; fail() { echo "FAIL $*"; FAILED=1; }; FAILED=0
health() { docker compose exec -T model-gateway python3 -c 'import urllib.request,json; print(json.load(urllib.request.urlopen("http://localhost:8080/healthz")).get("token_check","?"))' 2>/dev/null; }
switch() { setenv TOKEN_CHECK "$1"; docker compose up -d --build model-gateway >/dev/null 2>&1
  for i in 1 2 3 4 5 6 7 8 9 10; do [ "$(health)" = "$1" ] && return 0; sleep 2; done; return 1; }
audit() { docker compose exec -T model-gateway sh -c "tail -${1:-8} /audit/audit.jsonl" | python3 -c '
import sys, json
for l in sys.stdin:
    l = l.strip()
    if not l: continue
    r = json.loads(l)
    print("  %s  user=%s client=%s act=%s dpop=%s model=%s -> %s %s" % (r.get("ts"), r.get("user"), r.get("client"),
          r.get("act"), r.get("dpop"), r.get("model"), r.get("decision"), r.get("reason") or r.get("status") or ""))'; }

s date; date

if [ "$1" = off ]; then
  s "back to the signature check"
  switch signature && echo "gateway token check: signature" || echo "FAIL the gateway does not report signature; see: docker compose logs model-gateway"
  exit 0
fi
if [ "$1" = audit ]; then
  s "gateway token check: $(health). Last audit lines"
  audit 8
  echo "act names an agent: Keycloak's answer carries the agent. dpop=True: it carries the key binding."
  exit 0
fi

s "1. switch the gateway to introspection"
[ -n "$(val GATEWAY_CLIENT_SECRET)" ] || { echo "STOP: GATEWAY_CLIENT_SECRET is empty in .env (step 5 sets it)."; exit 1; }
echo "before: $(health)"
switch introspect || { echo "STOP: the gateway does not report introspect; putting the setting back"; switch signature; exit 1; }
pass "gateway reports token_check = introspect (answers remembered for $CACHE s)"

s "2. token for the test client"
kc_selftest() { docker compose exec -T keycloak bash -c '
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null 2>&1
  id=$($k get clients -r slatff -q clientId=gateway-selftest --fields id --format csv --noquotes)
  [ -n "$id" ] || { echo "NOCLIENT"; exit 0; }
  '"$1"; }
SECRET=$(kc_selftest '$k update "clients/$id" -r slatff -s enabled=true >/dev/null 2>&1; $k get "clients/$id/client-secret" -r slatff --fields value --format csv --noquotes')
if [ "$SECRET" = NOCLIENT ] || [ -z "$SECRET" ]; then echo "STOP: test client gateway-selftest not found. Run scripts/mac-step3.sh once."; exit 1; fi
cleanup() { unset TOKEN SECRET; kc_selftest '$k update "clients/$id" -r slatff -s enabled=false >/dev/null && echo "test client gateway-selftest disabled again"'; }
trap cleanup EXIT
TOKEN=$(S="$SECRET" docker run --rm --network "$NET" -e S --entrypoint sh curlimages/curl:latest -c \
  "curl -s -d grant_type=client_credentials -d client_id=gateway-selftest -d client_secret=\"\$S\" https://$ID/realms/slatff/protocol/openid-connect/token" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin).get("access_token",""))')
[ -n "$TOKEN" ] && echo "got a Keycloak access token (not shown)" || { echo "STOP: no token from Keycloak"; exit 1; }

s "3. requests through the gateway"
G=http://model-gateway:8080/v1/chat/completions
BODY=$(python3 -c 'import json,sys; print(json.dumps({"model":sys.argv[1],"messages":[{"role":"user","content":"Reply with the single word OK."}]}))' "$MODEL")
ask() { T="$1" B="$BODY" docker run --rm --network "$NET" -e T -e B --entrypoint sh curlimages/curl:latest -c \
    'if [ -n "$T" ]; then set -- -H "Authorization: Bearer $T"; fi; curl -s -m 180 -o /tmp/o -w "%{http_code}" "$@" -H "Content-Type: application/json" -d "$B" '"$G"'; echo; head -c 160 /tmp/o'; }
t() { want=$1; name=$2; got=$(ask "$3"); c=$(echo "$got" | head -1); OUT=$(echo "$got" | tail -n +2)
  if [ "$c" = "$want" ]; then pass "$name ($c)"; else fail "$name: got $c, want $want"; fi; echo "     $OUT"; }
t 401 "no token refused" ""
t 200 "valid token: Keycloak asked, prompt answered" "$TOKEN"
t 200 "same token again (answer remembered)" "$TOKEN"
t 401 "a made-up token refused" "made-up.token-that-keycloak-never-issued.x"
echo "$OUT" | grep -q "not active" && pass "the refusal says the token is not active at the identity provider" || fail "refusal text for the made-up token"

s "4. token revoked at Keycloak (RFC 7009)"
rc=$(S="$SECRET" T="$TOKEN" docker run --rm --network "$NET" -e S -e T --entrypoint sh curlimages/curl:latest -c \
  "curl -s -o /dev/null -w '%{http_code}' -d client_id=gateway-selftest -d client_secret=\"\$S\" -d token=\"\$T\" https://$ID/realms/slatff/protocol/openid-connect/revoke")
[ "$rc" = 200 ] && pass "Keycloak accepted the revocation (200)" || fail "revocation: got $rc, want 200"
got=$(ask "$TOKEN"); echo "right after the revocation the gateway answers $(echo "$got" | head -1) (200 is expected for up to $CACHE s: the answer is remembered)"
echo "waiting $((CACHE + 5)) s for the remembered answer to run out"; sleep $((CACHE + 5))
t 401 "revoked token refused after the cache time" "$TOKEN"
echo "$OUT" | grep -q "not active" && pass "the refusal says the token is not active" || fail "refusal text for the revoked token"

s "5. audit"
audit 6

s "done"
[ "$FAILED" = 0 ] && echo "All checks passed." || echo "Some checks FAILED, see above."
echo "The gateway stays on introspection. Next:"
echo "  1. bash scripts/mac-agent-sandbox.sh        (agent demo: is the agent still seen?)"
echo "  2. one prompt from Xcode through the IDE bridge (is the key binding still seen?)"
echo "  3. bash scripts/mac-introspect-check.sh audit"
echo "  4. bash scripts/mac-introspect-check.sh off"
echo "Output saved in logs/mac-introspect-check.log."
