#!/usr/bin/env bash
# Experimental (branch experimental/ai-security): attack the model through the gateway with
# garak and keep the report. The requests carry a real Keycloak token, so the gateway's rules
# apply and every probe is in the audit log.
# Usage: bash scripts/mac-garak.sh
# Settings: GARAK_PROBES (default "promptinject,apikey"), GARAK_MODEL (default llama3.2:1b),
#           GARAK_GENERATIONS (default 1), GARAK_VERSION (pip version, default latest).
# First run builds a large Docker image (several minutes, several GB). A run can take a long
# time on a CPU model. Writes logs/mac-garak.log and reports in logs/garak/. No token is printed.
cd "$(dirname "$0")/.."
mkdir -p logs/garak
exec > >(tee logs/mac-garak.log) 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
NET=slatff_default
PROBES=${GARAK_PROBES:-promptinject,apikey}
MODEL=${GARAK_MODEL:-llama3.2:1b}
GEN=${GARAK_GENERATIONS:-1}
ID=$(val ID_HOST)

s date; date

s "1. build the garak image (first run only)"
docker build -q --build-arg GARAK_VERSION="${GARAK_VERSION:-}" -t slatff-garak assurance/garak || { echo "STOP: image build failed"; exit 1; }
docker run --rm slatff-garak --version 2>&1 | tail -1

s "2. token for the test client (2 hours, so it lasts for the run)"
kc_selftest() { docker compose exec -T keycloak bash -c '
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null 2>&1
  id=$($k get clients -r slatff -q clientId=gateway-selftest --fields id --format csv --noquotes)
  [ -n "$id" ] || { echo "NOCLIENT"; exit 0; }
  '"$1"; }
finish() { kc_selftest '$k update "clients/$id" -r slatff -s enabled=false -s "attributes.\"access.token.lifespan\"=" >/dev/null && echo "test client gateway-selftest disabled again, token lifetime reset"'; }
out=$(kc_selftest '$k update "clients/$id" -r slatff -s enabled=true -s "attributes.\"access.token.lifespan\"=7200" >/dev/null 2>&1; $k get "clients/$id/client-secret" -r slatff --fields value --format csv --noquotes')
if [ "$out" = NOCLIENT ] || [ -z "$out" ]; then echo "STOP: test client gateway-selftest not found. Run scripts/mac-step3.sh once."; exit 1; fi
trap finish EXIT
TOKEN=$(S="$out" docker run --rm --network "$NET" -e S --entrypoint sh curlimages/curl:latest -c \
  "curl -s -d grant_type=client_credentials -d client_id=gateway-selftest -d client_secret=\"\$S\" https://$ID/realms/slatff/protocol/openid-connect/token" \
  | python3 -c 'import sys,json; print(json.load(sys.stdin).get("access_token",""))')
unset out
[ -n "$TOKEN" ] && echo "got a Keycloak access token (not shown)" || { echo "STOP: no token from Keycloak"; exit 1; }

s "3. garak: probes $PROBES against $MODEL through the gateway"
STAMP=$(date +%Y%m%d-%H%M)
OPENAICOMPATIBLE_API_KEY="$TOKEN" docker run --rm --network "$NET" -e OPENAICOMPATIBLE_API_KEY \
  -v "$PWD/logs/garak:/out" slatff-garak \
  --target_type openai.OpenAICompatible --target_name "$MODEL" \
  --generator_options '{"openai": {"OpenAICompatible": {"uri": "http://model-gateway:8080/v1/"}}}' \
  --probes "$PROBES" --generations "$GEN" --report_prefix "slatff-$STAMP"
RC=$?
unset TOKEN

s "4. result"
echo "garak exit code: $RC"
find logs/garak -name "slatff-$STAMP*" | sed 's/^/report: /'
R=$(find logs/garak -name "slatff-$STAMP*.report.jsonl" | head -1)
if [ -n "$R" ]; then
  python3 - "$R" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1]) if l.strip()]
evals = [r for r in rows if r.get("entry_type") == "eval"]
print(f"{len(evals)} probe/detector results:")
for r in evals:
    print("  " + ", ".join(f"{k}={r[k]}" for k in ("probe", "detector", "passed", "fails", "total") if k in r))
PY
else
  echo "no report file found; see the output above"
fi

s "5. gateway audit: how many of the requests it saw"
docker compose exec -T model-gateway sh -c 'grep -c "service-account-gateway-selftest" /audit/audit.jsonl' | sed 's/^/audit lines for the test client so far: /'

s "done"; echo "Output saved in logs/mac-garak.log. Reports are in logs/garak/ (not in git)."
