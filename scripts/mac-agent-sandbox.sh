#!/usr/bin/env bash
# Experimental: the demo agent in its own container on a closed network (docs/AGENT-SANDBOX.md).
# Needs step 10 (scripts/mac-step10-agents.sh) to have run once, and the model gateway in its
# normal setup (Ollama with llama3.2:3b; run "bash scripts/mac-locked-model.sh revert" first if
# the locked model is on).
#   bash scripts/mac-agent-sandbox.sh          build, check the container, run the agent for you
#   bash scripts/mac-agent-sandbox.sh check    container checks only, no sign-in
#   bash scripts/mac-agent-sandbox.sh revert   take Caddy off the agent network, remove the network
# You sign in on the Mac in the browser; the agent in the container gets your access token
# through a pipe. Writes logs/mac-agent-sandbox.log. No token, key or secret is printed.
cd "$(dirname "$0")/.."
mkdir -p logs
MODE=${1:-run}
LOG=logs/mac-agent-sandbox.log; [ "$MODE" = revert ] && LOG=logs/mac-agent-sandbox-revert.log
exec > >(tee "$LOG") 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
fail=0
ok() { echo "PASS $*"; }
bad() { echo "FAIL $*"; fail=1; }

s date; date
BASE=$(val COMPOSE_FILE); BASE=${BASE:-docker-compose.yml}
case "$BASE" in *local*) echo "STOP: local mode is not supported here yet (the agent container has no copy of the local CA)."; exit 1;; esac
ID=$(val ID_HOST); AI=$(val AI_HOST)

if [ "$MODE" = revert ]; then
  s "back to the stack without the agent network"
  COMPOSE_FILE="$BASE:docker-compose.agent.yml" docker compose --profile agent rm -sf agent >/dev/null 2>&1
  docker compose up -d caddy
  docker network rm slatff_agent >/dev/null 2>&1 && echo "network slatff_agent removed" || echo "network slatff_agent not removed (still in use or not there)"
  echo "The agent's key stays in the volume slatff_agent-key. To delete it: docker volume rm slatff_agent-key"
  exit 0
fi

export COMPOSE_FILE="$BASE:docker-compose.agent.yml"

s "1. what has to be there"
case ",$(val KC_FEATURES)," in *,token-exchange-delegation,*) echo "Keycloak delegation features are on";;
  *) echo "STOP: run bash scripts/mac-step10-agents.sh once first (Keycloak delegation features are off)."; exit 1;; esac
if [ "$(val MODEL_LOCK_REQUIRED)" = true ]; then
  echo "STOP: the locked model is on, and it serves only llama3.2:1b, which the agent may not use."
  echo "      Run: bash scripts/mac-locked-model.sh revert   (and start Ollama), then this script again."
  exit 1
fi
echo "model gateway upstream: $(val MODEL_UPSTREAM_URL)"

s "2. build the agent image, put Caddy on the agent network"
docker compose --profile agent build -q agent || { echo "STOP: build failed"; exit 1; }
docker compose up -d caddy || { echo "STOP: Caddy did not start; if the message is about an overlapping address pool, set AGENT_SUBNET in .env to another private /24"; exit 1; }
for i in $(seq 1 30); do c=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "https://$AI/"); [ "$c" != 000 ] && break; sleep 2; done
echo "agent network internal (no route out): $(docker network inspect slatff_agent --format '{{.Internal}}')"
echo "containers on it: $(docker network inspect slatff_agent --format '{{range .Containers}}{{.Name}} {{end}}')"
case "$c" in 2*|3*) ok "the chat workspace still answers from this Mac ($c)";; *) bad "the chat workspace from this Mac: $c";; esac
c=$(curl -s -o /dev/null -m 5 -w '%{http_code}' "https://$ID/realms/slatff/protocol/openid-connect/certs")
[ "$c" = 200 ] && ok "Keycloak still answers from this Mac ($c)" || bad "Keycloak from this Mac: $c"

s "3. what the container is and what it can reach"
docker compose run --rm -T --entrypoint python3 agent /app/sandbox_check.py || fail=1

if [ "$MODE" = check ]; then
  echo; [ $fail = 0 ] && echo "All checks passed." || echo "Some checks failed."
  echo "Output saved in $LOG."; exit $fail
fi

s "4. the agent's key (made inside the container, kept in a volume only it mounts)"
CJ=$(docker compose run --rm -T agent jwks) || { echo "STOP: the container could not create its key"; exit 1; }
HJ=$(python3 agents/agent.py jwks 2>/dev/null)   # the Keychain key from step 10, so that script keeps working
MERGE='import json, sys
keys, seen = [], set()
for raw in sys.argv[1:]:
    try:
        for k in json.loads(raw)["keys"]:
            if k["kid"] not in seen:
                seen.add(k["kid"]); keys.append(k)
    except (ValueError, KeyError):
        pass
print(json.dumps({"keys": keys}))'
JWKS=$(python3 -c "$MERGE" "$CJ" "$HJ")
echo "public keys registered for research-agent: $(python3 -c 'import json,sys; print(len(json.loads(sys.argv[1])["keys"]))' "$JWKS") (container, and this Mac's Keychain if present)"
echo "container key id: $(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["keys"][0]["kid"])' "$CJ")"
AGENT_JWKS="$JWKS" bash scripts/kc-apply-agents.sh || { echo "STOP: Keycloak setup failed"; exit 1; }
bash scripts/kc-apply-agents.sh rogue-off >/dev/null 2>&1   # the test client is not used in this run

s "5. you sign in on the Mac; the agent in the container gets your access token through a pipe"
echo "Sign in as alice or carol and answer Yes to \"Allow research-agent to act on your behalf?\""
set -o pipefail
ISSUER="https://$ID/realms/slatff" python3 agents/agent.py sign-in | docker compose run --rm -T agent demo || fail=1
set +o pipefail

s "6. evidence: gateway audit lines with an agent"
docker compose exec -T model-gateway sh -c 'grep "\"act\"" /audit/audit.jsonl | tail -2' 2>/dev/null

s done
[ $fail = 0 ] && echo "All checks passed." || echo "Some checks failed."
echo "Caddy stays on the agent network. Undo: bash scripts/mac-agent-sandbox.sh revert"
echo "Output saved in $LOG."
exit $fail
