#!/usr/bin/env bash
# Upgrade the running Keycloak to the version in .env.example, or to the one given.
# Order: database backup, rebuild the ID-JAG issuer extension against that version, switch the
# version in .env, restart Keycloak, check it. Writes logs/mac-upgrade-keycloak.log.
# No secret is printed. Usage: bash scripts/mac-upgrade-keycloak.sh [version]
set -u
cd "$(dirname "$0")/.."
mkdir -p logs backups
exec > >(tee logs/mac-upgrade-keycloak.log) 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
setenv() { if grep -q "^$1=" .env; then sed -i '' "s|^$1=.*|$1=$2|" .env; else echo "$1=$2" >> .env; fi; }
NET=slatff_default
cu() { docker run --rm --network "$NET" --entrypoint sh curlimages/curl:latest -c "$1"; }
FAILS=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; FAILS=$((FAILS+1)); }

TARGET=${1:-$(grep '^KEYCLOAK_VERSION=' .env.example | cut -d= -f2-)}
case "$TARGET" in ''|*[!0-9.]*) echo "STOP: '$TARGET' is not a version number"; exit 1;; esac
BEFORE=$(val KEYCLOAK_VERSION)
POM=keycloak/extensions/id-jag-issuer/pom.xml
OIDC=http://keycloak:8080/realms/slatff/.well-known/openid-configuration

s date; date

s "0. Docker and the stack are running"
docker info > /dev/null 2>&1 || { echo "STOP: Docker is not running. Start Docker Desktop, wait until it is ready, then run this again. Nothing changed."; exit 1; }
[ -n "$(docker compose ps -q postgres 2>/dev/null)" ] && [ -n "$(docker compose ps -q keycloak 2>/dev/null)" ] \
  || { echo "STOP: the stack is not up. Start it with: docker compose up -d   Then run this again. Nothing changed."; exit 1; }
echo "ok"

s "1. versions"
echo "in .env now: ${BEFORE:-not set}    target: $TARGET"
docker compose ps keycloak --format 'running image: {{.Image}} ({{.Status}})'

s "2. the target image exists"
docker manifest inspect "quay.io/keycloak/keycloak:$TARGET" > /dev/null \
  && echo "found quay.io/keycloak/keycloak:$TARGET" || { echo "STOP: no such image"; exit 1; }

s "3. database backup"
umask 077
F="backups/keycloak-before-$TARGET-$(date +%Y%m%d-%H%M%S).sql"
docker compose exec -T postgres pg_dump -U keycloak keycloak > "$F" && [ -s "$F" ] \
  && echo "saved $F ($(wc -c < "$F") bytes, readable by you only)" || { echo "STOP: backup failed, nothing changed"; exit 1; }

s "4. extension built against $TARGET"
if grep -q "<keycloak.version>$TARGET</keycloak.version>" "$POM"; then
  bash scripts/build-id-jag-issuer.sh || { echo "STOP: build failed, nothing changed in .env"; exit 1; }
else
  echo "STOP: $POM names another Keycloak version than $TARGET. Nothing changed in .env."; exit 1
fi

s "5. switch to $TARGET and restart Keycloak"
setenv KEYCLOAK_VERSION "$TARGET"
docker compose pull keycloak
docker compose up -d keycloak
for i in $(seq 1 100); do cu "curl -sf -m 3 $OIDC" > /dev/null 2>&1 && break; sleep 3; done
if ! cu "curl -sf -m 3 $OIDC" > /dev/null 2>&1; then
  echo "STOP: Keycloak did not come up within five minutes."
  echo "Look at: docker compose logs --tail 80 keycloak"
  echo "To go back: set KEYCLOAK_VERSION=${BEFORE:-the old version} in .env, then: docker compose up -d keycloak"
  echo "The backup from before the upgrade is $F. Do not restore it without checking the logs first."
  exit 1
fi
echo "Keycloak answers"

s "6. checks"
LINE=$(docker compose logs keycloak 2>/dev/null | grep -E "Keycloak [0-9.]+ on JVM" | tail -1)
echo "     ${LINE:-no start line found in the log}"
echo "$LINE" | grep -q "Keycloak $TARGET " && ok "Keycloak reports version $TARGET" || bad "version in the start line is not $TARGET"
IMG=$(docker compose ps keycloak --format '{{.Image}}')
[ "$IMG" = "quay.io/keycloak/keycloak:$TARGET" ] && ok "container runs image $IMG" || bad "container image is $IMG"
cu "curl -sf -m 5 $OIDC" | grep -q '"issuer"' && ok "realm slatff answers" || bad "realm slatff does not answer"
cu "curl -sf -m 5 http://keycloak:8080/realms/slatff/protocol/openid-connect/certs" | grep -q '"keys"' \
  && ok "signing keys are served" || bad "signing keys not served"
if cu "curl -sf -m 5 http://keycloak:8080/realms/apps/.well-known/openid-configuration" > /dev/null 2>&1; then
  ok "realm apps answers"
else
  echo "     realm apps not found (only present after step 8); not counted"
fi
if docker compose logs keycloak 2>/dev/null | grep -qiE "slatff-id-jag|id-jag-issuer"; then
  ok "ID-JAG issuer extension appears in the start log"
else
  echo "     extension not named in the start log; run the app-to-app demo to confirm it works"
fi
CODE=$(cu 'curl -s -o /dev/null -w "%{http_code}" -m 10 -X POST -H "Content-Type: application/json" -d "{\"model\":\"x\",\"messages\":[]}" http://model-gateway:8080/v1/chat/completions')
[ "$CODE" = 401 ] && ok "gateway still refuses a request without a token ($CODE)" || bad "gateway without token: $CODE, want 401"

s "7. still to do by hand"
echo "- Sign in at Keycloak with a passkey in a private window, then open the chat and send one message."
echo "- Re-run the live steps you rely on (docs/TESTING.md) and note the date there."

s "done"
echo "Output saved in logs/mac-upgrade-keycloak.log. Backup: $F"
if [ "$FAILS" != 0 ]; then echo "Upgrade finished with $FAILS failed check(s)."; exit 1; fi
echo "Upgrade to $TARGET finished, all checks passed."
