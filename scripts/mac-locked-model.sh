#!/usr/bin/env bash
# Experimental (branch experimental/ai-security, no step number yet): lock the model behind the gateway and prove it on the live stack.
# Starts llama.cpp's server with a key only the gateway knows, points the gateway at it and
# tests: direct calls refused, calls through the gateway answered.
# Usage: bash scripts/mac-locked-model.sh           start, switch the gateway, test
#        bash scripts/mac-locked-model.sh revert    back to the previous model server
# Two ways to run the model server, chosen automatically:
#   container  llama.cpp in Docker, CPU only, no port on the Mac (default; needs nothing installed)
#   native     llama-server on the Mac with GPU, if it is installed (LOCKED_MODEL_MODE=native)
# First run downloads the model (about 0.8 GB). Writes logs/mac-locked-model.log (revert: logs/mac-locked-model-revert.log). No key or token is printed.
cd "$(dirname "$0")/.."
mkdir -p logs
LOG=logs/mac-locked-model.log; [ "${1:-}" = "revert" ] && LOG=logs/mac-locked-model-revert.log
exec > >(tee "$LOG") 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
# Calls to this machine must not go through a proxy, if one is configured.
export NO_PROXY="127.0.0.1,localhost${NO_PROXY:+,$NO_PROXY}"; export no_proxy="$NO_PROXY"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
# setenv NAME VALUE: replace the line in .env, or add it. Values here contain no "|".
setenv() { if grep -q "^$1=" .env; then sed -i.bak "s|^$1=.*|$1=$2|" .env && rm -f .env.bak; else echo "$1=$2" >> .env; fi; }
NET=slatff_default
C() { docker run --rm --network "$NET" curlimages/curl:latest "$@"; }
MODE=${LOCKED_MODEL_MODE:-container}
PORT=${LOCKED_MODEL_PORT:-11436}              # native mode only
HOST=${LOCKED_MODEL_HOST:-127.0.0.1}          # native mode only; 0.0.0.0 if containers cannot reach 127.0.0.1
export LOCKED_MODEL_REPO=${LOCKED_MODEL_REPO:-bartowski/Llama-3.2-1B-Instruct-GGUF}
export LOCKED_MODEL_ALIAS=${LOCKED_MODEL_ALIAS:-llama3.2:1b}   # must be a model name in model-gateway/policy.json
pass() { echo "PASS $*"; }; fail() { echo "FAIL $*"; FAILED=1; }; FAILED=0

if [ "${1:-}" = "revert" ]; then
  s "revert to the previous model server"
  prev=$(cat logs/mac-locked-model.prev 2>/dev/null); [ -n "$prev" ] || prev="http://host.docker.internal:11434/v1"
  setenv MODEL_UPSTREAM_URL "$prev"; setenv MODEL_API_KEY ""; setenv MODEL_LOCK_REQUIRED false
  [ -f logs/llama-server.pid ] && kill "$(cat logs/llama-server.pid)" 2>/dev/null && echo "native llama-server stopped"
  rm -f logs/llama-server.pid
  docker compose --profile llama-container rm -sf llama 2>/dev/null && echo "llama container removed (the downloaded model stays in volume slatff_llama-models)"
  docker compose up -d model-gateway
  echo "Gateway points at $prev again, without a key. Start Ollama if you stopped it."
  exit 0
fi

s date; date

s "1. how the model server runs"
case "$MODE" in
  native)    command -v llama-server >/dev/null || { echo "STOP: llama-server not found. Use the default container mode, or install llama.cpp."; exit 1; }
             echo "native: llama-server on this Mac, $HOST:$PORT"; MURL=http://127.0.0.1:$PORT; UP=http://host.docker.internal:$PORT/v1;;
  container) docker info >/dev/null 2>&1 || { echo "STOP: Docker is not running."; exit 1; }
             echo "container: llama.cpp in Docker, CPU only, no port on the Mac"; MURL=http://llama:8080; UP=http://llama:8080/v1;;
  *)         echo "STOP: LOCKED_MODEL_MODE must be container or native"; exit 1;;
esac

s "2. key for the model server (kept in .env, not shown)"
KEY=$(val MODEL_API_KEY)
if [ -z "$KEY" ]; then KEY=$(openssl rand -hex 24); setenv MODEL_API_KEY "$KEY"; echo "generated MODEL_API_KEY"; else echo "using the existing MODEL_API_KEY"; fi

# mreq <none|wrong|key> <path> [json body]: HTTP status of a call straight to the model server.
# The key never appears on a command line: it travels in the environment or on standard input.
mreq() {
  local auth=""; case "$1" in key) auth="Bearer $KEY";; wrong) auth="Bearer wrong-key";; esac
  if [ "$MODE" = container ]; then
    AUTH="$auth" B="${3:-}" docker run --rm --network "$NET" -e AUTH -e B --entrypoint sh curlimages/curl:latest -c \
      'set -- -s -o /dev/null -m 60 -w "%{http_code}"
       [ -n "$AUTH" ] && set -- "$@" -H "Authorization: $AUTH"
       [ -n "$B" ] && set -- "$@" -H "Content-Type: application/json" -d "$B"
       curl "$@" '"$MURL$2"
  else
    if [ -n "${3:-}" ]; then set -- "$1" "$2" -H "Content-Type: application/json" -d "$3"; fi
    local path=$2; shift 2
    { [ -n "$auth" ] && printf 'header = "Authorization: %s"\n' "$auth"; true; } \
      | curl -s -o /dev/null -m 60 -w '%{http_code}' -K - "$@" "$MURL$path"
  fi
}

s "3. start the model server with that key"
if [ "$MODE" = container ]; then
  docker compose --profile llama-container up -d llama
else
  if curl -s -o /dev/null -m 2 "$MURL/health"; then echo "a server already answers on port $PORT; using it"; else
    LLAMA_API_KEY="$KEY" nohup llama-server -hf "$LOCKED_MODEL_REPO" --alias "$LOCKED_MODEL_ALIAS" --host "$HOST" --port "$PORT" \
      > logs/llama-server.log 2>&1 &
    echo $! > logs/llama-server.pid; echo "started (pid $(cat logs/llama-server.pid))"
  fi
fi
echo "waiting for the model (the first run downloads about 0.8 GB into the Docker volume slatff_llama-models)"
ready=no
for i in $(seq 1 180); do
  [ "$(mreq none /health)" = 200 ] && { ready=yes; break; }
  sleep 5
done
[ "$ready" = yes ] && echo "model server ready" || {
  echo "STOP: model server not ready after 15 minutes."
  [ "$MODE" = container ] && docker compose --profile llama-container logs --tail 20 llama || tail -20 logs/llama-server.log
  exit 1; }

s "4. direct calls to the model server"
BODY='{"model":"'"$LOCKED_MODEL_ALIAS"'","messages":[{"role":"user","content":"Reply with the single word OK."}]}'
c=$(mreq none /v1/models);                 [ "$c" = 401 ] && pass "model list without the key refused ($c)" || fail "model list without the key: got $c, want 401"
c=$(mreq wrong /v1/models);                [ "$c" = 401 ] && pass "model list with a wrong key refused ($c)" || fail "wrong key: got $c, want 401"
c=$(mreq none /v1/chat/completions "$BODY"); [ "$c" = 401 ] && pass "chat without the key refused ($c)" || fail "chat without the key: got $c, want 401"
c=$(mreq key /v1/models);                  [ "$c" = 200 ] && pass "model list with the key answered ($c)" || fail "model list with the key: got $c, want 200"
if [ "$MODE" = container ]; then
  [ -z "$(docker compose --profile llama-container port llama 8080 2>/dev/null)" ] \
    && pass "the model server has no port on the Mac" || fail "the model server has a published port"
fi

s "5. point the gateway at the locked model server"
[ -f logs/mac-locked-model.prev ] || val MODEL_UPSTREAM_URL > logs/mac-locked-model.prev
setenv MODEL_UPSTREAM_URL "$UP"
# Container mode: the gateway can read the model file, so it also checks its fingerprint against
# model-gateway/models.lock.json and refuses to serve the model if they differ.
if [ "$MODE" = container ]; then setenv MODEL_LOCK_REQUIRED true; else setenv MODEL_LOCK_REQUIRED false; fi
docker compose up -d --build model-gateway
for i in $(seq 1 20); do C -s -m 3 http://model-gateway:8080/healthz 2>/dev/null | grep -q '"ok": true' && break; sleep 2; done
if [ "$MODE" = native ]; then
  c=$(C -s -o /dev/null -m 5 -w '%{http_code}' "http://host.docker.internal:$PORT/v1/models")
  case "$c" in
    401) pass "a container reaches the model server and is refused without the key ($c)";;
    000) fail "containers cannot reach the model server on the Mac. Run 'revert', then start again with LOCKED_MODEL_HOST=0.0.0.0 (the key still protects it)";;
    *)   fail "container call without the key: got $c, want 401";;
  esac
fi

s "6. through the gateway with a real Keycloak token"
ID=$(val ID_HOST)
kc_selftest() { docker compose exec -T keycloak bash -c '
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null
  id=$($k get clients -r slatff -q clientId=gateway-selftest --fields id --format csv --noquotes)
  [ -n "$id" ] || { echo "NOCLIENT"; exit 0; }
  '"$1"; }
out=$(kc_selftest '$k update "clients/$id" -r slatff -s enabled=true >/dev/null 2>&1; $k get "clients/$id/client-secret" -r slatff --fields value --format csv --noquotes')
if [ "$out" = NOCLIENT ] || [ -z "$out" ]; then
  fail "test client gateway-selftest not found. Run scripts/mac-step3.sh once, then this script again"
else
  TOKEN=$(S="$out" docker run --rm --network "$NET" -e S --entrypoint sh curlimages/curl:latest -c \
    "curl -s -d grant_type=client_credentials -d client_id=gateway-selftest -d client_secret=\"\$S\" https://$ID/realms/slatff/protocol/openid-connect/token" \
    | python3 -c 'import sys,json; print(json.load(sys.stdin).get("access_token",""))')
  unset out
  [ -n "$TOKEN" ] && echo "got a Keycloak access token for the test client (not shown)" || fail "no token from Keycloak"
  G=http://model-gateway:8080/v1/chat/completions
  t() { want=$1; name=$2; body=$3; auth=$4
    got=$(T="$auth" B="$body" docker run --rm --network "$NET" -e T -e B --entrypoint sh curlimages/curl:latest -c \
      'if [ -n "$T" ]; then H="Authorization: Bearer $T"; else H="X-No-Token: 1"; fi; curl -s -m 180 -o /tmp/o -w "%{http_code}" -H "$H" -H "Content-Type: application/json" -d "$B" '"$G"'; echo; head -c 160 /tmp/o')
    c=$(echo "$got" | head -1)
    if [ "$c" = "$want" ]; then pass "$name ($c)"; else fail "$name: got $c, want $want"; fi
    echo "     $(echo "$got" | tail -n +2)"; }
  t 200 "locked model answers through the gateway" "$BODY" "$TOKEN"
  t 403 "model outside the policy still refused" '{"model":"not-in-policy","messages":[]}' "$TOKEN"
  t 401 "request without a token still refused" "$BODY" ""
  unset TOKEN
  kc_selftest '$k update "clients/$id" -r slatff -s enabled=false >/dev/null && echo "test client gateway-selftest disabled again"'
fi

s "7. model fingerprint"
if [ "$MODE" = container ]; then
  docker compose exec -T model-gateway sh -c 'tail -30 /audit/audit.jsonl' | python3 -c '
import sys, json
alias = sys.argv[1]
want = json.load(open("model-gateway/models.lock.json"))[alias]["sha256"]
rows = [json.loads(l) for l in sys.stdin if l.strip()]
seen = [r for r in rows if r.get("model") == alias and r.get("model_sha256")]
if not seen:
    print("FAIL no audit line with a model fingerprint. Did the chat in step 6 pass?"); sys.exit(1)
got = seen[-1]["model_sha256"]
if got == want and seen[-1]["decision"] == "allow":
    print("PASS the gateway checked the model file before serving it: sha256 " + got)
else:
    print("FAIL model file sha256 is " + got + ", pinned is " + want + ". Compare both with the model page before trusting either.")
    sys.exit(1)' "$LOCKED_MODEL_ALIAS" || FAILED=1
else
  echo "native mode: the gateway cannot read the model file, so no fingerprint check"
fi

s "8. is the old open path still there?"
if curl -s -o /dev/null -m 3 http://127.0.0.1:11434/api/version; then
  echo "WARN: Ollama still answers on port 11434 without a key. Quit Ollama to close that path."
else
  echo "Ollama does not answer on 11434."
fi

s "9. gateway audit log (last 4 decisions)"
docker compose exec -T model-gateway sh -c 'tail -4 /audit/audit.jsonl'

s "done"
[ "$FAILED" = 0 ] && echo "All checks passed." || echo "Some checks FAILED, see above."
echo "The model server keeps running. Back to the previous setup: bash scripts/mac-locked-model.sh revert"
echo "Output saved in logs/mac-locked-model.log."
