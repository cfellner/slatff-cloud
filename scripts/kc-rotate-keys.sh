#!/usr/bin/env bash
# Move realm slatff to another token signature algorithm, or to a fresh key
# (docs/THREATS.md, cryptography). Not run yet. Backs up the Keycloak database first.
#   bash scripts/kc-rotate-keys.sh show             list keys and the current algorithm
#   bash scripts/kc-rotate-keys.sh ES384            new P-384 key, realm signs with ES384
#   bash scripts/kc-rotate-keys.sh ES512            new P-521 key, realm signs with ES512
#   bash scripts/kc-rotate-keys.sh RS256 [bits]     new RSA key (default 4096), realm signs with RS256
#   bash scripts/kc-rotate-keys.sh back RS256       realm signs with RS256 again (keys stay)
# Old keys stay in the realm, so tokens already issued still verify. The gateway and tools accept
# RS256, PS256, ES256, ES384, ES512 (TOKEN_ALGS) and pick the key by its id, so no restart there.
# A client with its own "access token signature algorithm" keeps that setting.
# Check after a change: sign in to the chat, one message; Platform SSO and the IDE bridge again.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
ALG=${1:-show}; ARG=${2:-}
case "$ALG" in
  show) ;;
  ES384) PROV=ecdsa-generated; CFG='"ecdsaEllipticCurveKey":["P-384"]' ;;
  ES512) PROV=ecdsa-generated; CFG='"ecdsaEllipticCurveKey":["P-521"]' ;;
  RS256) PROV=rsa-generated;   CFG="\"keySize\":[\"${ARG:-4096}\"],\"algorithm\":[\"RS256\"]" ;;
  back)  case "$ARG" in RS256|ES256|ES384|ES512|PS256) ;; *) echo "usage: back RS256|ES256|ES384|ES512|PS256"; exit 1;; esac ;;
  *) sed -n 2,13p "$0"; exit 1 ;;
esac
if [ "$ALG" != show ]; then
  mkdir -p backups
  F="backups/keycloak-$(date +%Y%m%d-%H%M%S).sql"
  docker compose exec -T postgres pg_dump -U keycloak keycloak > "$F" && chmod 600 "$F" && echo "backup: $F" \
    || { echo "STOP: backup failed"; exit 1; }
fi
docker compose exec -T -e ALG="$ALG" -e ARG="$ARG" -e PROV="${PROV:-}" -e CFG="${CFG:-}" -e STAMP="$(date +%Y%m%d-%H%M)" keycloak bash -c '
  set -e
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null 2>&1
  show() {
    echo "realm default signature algorithm: $($k get realms/slatff --fields defaultSignatureAlgorithm --format csv --noquotes)"
    echo "key providers (name, type, priority):"
    $k get components -r slatff -q type=org.keycloak.keys.KeyProvider --fields name,providerId,config --format csv --noquotes 2>/dev/null | sed "s/^/  /" || true
  }
  case "$ALG" in
  show) show; exit 0 ;;
  back) $k update realms/slatff -s defaultSignatureAlgorithm="$ARG"; echo "realm signs with $ARG again"; show; exit 0 ;;
  esac
  rid=$($k get realms/slatff --fields id --format csv --noquotes)
  $k create components -r slatff -f - >/dev/null <<JSON
{"name":"$PROV-$STAMP","providerId":"$PROV","providerType":"org.keycloak.keys.KeyProvider","parentId":"$rid",
 "config":{"priority":["200"],"enabled":["true"],"active":["true"],$CFG}}
JSON
  $k update realms/slatff -s defaultSignatureAlgorithm="$ALG"
  echo "new key provider $PROV-$STAMP (priority 200); realm signs new tokens with $ALG"
  show
'
[ "$ALG" = show ] || echo "Undo: bash scripts/kc-rotate-keys.sh back RS256   (the new key can stay, or delete it in the admin console: Realm settings, Keys, Providers)"
