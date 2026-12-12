#!/usr/bin/env bash
# Change the key type of Caddy's certificates (docs/THREATS.md, cryptography): p256 is the
# default, p384 or rsa4096 avoid a 256-bit curve. Caddy only uses a new key type for a new
# certificate, so this moves the current certificates aside (inside Caddy's volume) and lets
# Caddy request new ones. If no new certificate arrives in 3 minutes, the old ones are put back.
#   bash scripts/mac-cert-key.sh p384        (or rsa4096, p256)
#   bash scripts/mac-cert-key.sh show        current certificate key per host
# Not for local mode (its certificate comes from scripts/local-certs.sh).
# Writes logs/mac-cert-key.log. Let's Encrypt limits how often a certificate for the same names
# is issued (5 per week): do not run this repeatedly.
cd "$(dirname "$0")/.."
mkdir -p logs
exec > >(tee logs/mac-cert-key.log) 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
val() { grep "^$1=" .env | cut -d= -f2-; }
setenv() { if grep -q "^$1=" .env; then sed -i '' "s|^$1=.*|$1=$2|" .env; else echo "$1=$2" >> .env; fi; }
NET=slatff_default
HOSTS="$(val ID_HOST) $(val AI_HOST)"
keyof() { docker run --rm --network "$NET" --entrypoint sh alpine/openssl:latest -c \
  "echo | openssl s_client -connect $1:443 -servername $1 2>/dev/null | openssl x509 -noout -text 2>/dev/null | grep -E 'Public-Key|ASN1 OID|Not Before' | tr -s ' ' | tr '\n' ';'"; }
show() { for h in $HOSTS; do echo "$h: $(keyof "$h")"; done; }
T=${1:-show}
date
case "$(val COMPOSE_FILE)" in *local*) echo "STOP: local mode. Its certificate comes from scripts/local-certs.sh."; exit 1;; esac
case "$T" in
  show) show; exit 0 ;;
  p256|p384|rsa2048|rsa4096) ;;
  *) sed -n 2,10p "$0"; exit 1 ;;
esac
echo "before:"; show
OLD=$(val TLS_KEY_TYPE); OLD=${OLD:-p256}
setenv TLS_KEY_TYPE "$T"
STAMP=$(date +%Y%m%d-%H%M%S)
docker compose up -d caddy || { setenv TLS_KEY_TYPE "$OLD"; echo "STOP: Caddy did not start; setting put back"; exit 1; }
sleep 3
docker compose exec -T caddy sh -c "test \"\$TLS_KEY_TYPE\" = $T" || { echo "STOP: Caddy does not see TLS_KEY_TYPE=$T"; exit 1; }
docker compose exec -T caddy sh -c "mkdir -p /data/certs-before-$STAMP && if [ -d /data/caddy/certificates ]; then mv /data/caddy/certificates /data/certs-before-$STAMP/; fi" \
  || { echo "STOP: could not move the old certificates aside"; exit 1; }
echo "old certificates moved to /data/certs-before-$STAMP in Caddy's volume; restarting Caddy to request new ones ($T)"
docker compose restart caddy
want() { case "$T" in p256) echo prime256v1;; p384) echo secp384r1;; rsa2048) echo "(2048 bit)";; rsa4096) echo "(4096 bit)";; esac; }
ok=0
for i in $(seq 1 36); do
  sleep 5
  n=0; for h in $HOSTS; do keyof "$h" | grep -q -F "$(want)" && n=$((n+1)); done
  [ "$n" = 2 ] && { ok=1; break; }
done
if [ $ok = 1 ]; then
  echo "PASS new certificates with key type $T"; show
  echo "The old ones stay in /data/certs-before-$STAMP. Meet and files hosts get theirs when first used."
  exit 0
fi
echo "FAIL no new certificate with key type $T after 3 minutes. Putting the old ones back."
docker compose logs --tail 15 caddy 2>&1 | grep -iE "error|obtain|challenge" | tail -6
setenv TLS_KEY_TYPE "$OLD"
docker compose up -d caddy
docker compose exec -T caddy sh -c "rm -rf /data/caddy/certificates && mv /data/certs-before-$STAMP/certificates /data/caddy/certificates"
docker compose restart caddy; sleep 8
echo "after putting back:"; show
exit 1
