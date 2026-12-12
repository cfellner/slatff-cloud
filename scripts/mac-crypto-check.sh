#!/usr/bin/env bash
# Which cryptography is this stack using right now? (docs/THREATS.md, cryptography)
# Read-only: changes nothing. Writes logs/mac-crypto-check.log.
#   1. TLS at the front door: is a hybrid post-quantum key exchange (X25519MLKEM768) negotiated?
#   2. The certificate's key and signature.
#   3. Keycloak's realm keys and the realm's token signature algorithm.
cd "$(dirname "$0")/.."
mkdir -p logs
exec > >(tee logs/mac-crypto-check.log) 2>&1
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
s() { echo; echo "=== $* ==="; }
val() { grep "^$1=" .env | cut -d= -f2-; }
NET=slatff_default
ID=$(val ID_HOST); AI=$(val AI_HOST)
ossl() { docker run --rm --network "$NET" --entrypoint sh alpine/openssl:latest -c "$1"; }

s date; date

s "1. TLS key exchange at the front door"
ossl 'openssl version'
docker compose exec -T caddy caddy version 2>/dev/null | sed 's/^/caddy /'
for h in "$ID" "$AI"; do
  out=$(ossl "echo | openssl s_client -connect $h:443 -servername $h -groups X25519MLKEM768 2>&1")
  if echo "$out" | grep -q "X25519MLKEM768"; then echo "PASS $h: hybrid post-quantum key exchange negotiated (X25519MLKEM768)"
  else echo "OPEN $h: no hybrid key exchange when it is the only one offered"; echo "$out" | grep -iE "alert|error|group" | head -3 | sed 's/^/     /'; fi
  out=$(ossl "echo | openssl s_client -connect $h:443 -servername $h 2>&1")
  echo "     default offer: $(echo "$out" | grep -iE 'Negotiated TLS1.3 group|Server Temp Key|Peer Temp Key' | head -1 | sed 's/^ *//')"
  echo "     $(echo "$out" | grep -E '^ *Protocol *:|^New, ' | head -1 | sed 's/^ *//')"
done

s "2. certificate at the front door (signatures stay classical: no public CA issues post-quantum ones yet)"
ossl "echo | openssl s_client -connect $ID:443 -servername $ID 2>/dev/null | openssl x509 -noout -text" \
  | grep -E "Signature Algorithm|Public Key Algorithm|Public-Key|ASN1 OID|Not After" | sort -u | sed 's/^ */  /'

s "3. Keycloak realm slatff: token signature algorithm and keys"
docker compose exec -T keycloak bash -c '
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null 2>&1
  echo "realm default signature algorithm: $($k get realms/slatff --fields defaultSignatureAlgorithm --format csv --noquotes)"
  echo "keys (provider, algorithm, use, status):"
  $k get keys -r slatff 2>/dev/null' | python3 -c '
import json, sys
raw = sys.stdin.read()
i = raw.find("{")
print(raw[:i].rstrip())
try:
    for k in json.loads(raw[i:]).get("keys", []):
        print("  %-10s %-8s %-4s %s" % (k.get("type"), k.get("algorithm"), k.get("use"), k.get("status")))
except ValueError:
    print("  could not read the key list")'

s "4. where classical signatures are used (nothing to run, for the record)"
cat <<'TXT'
  Keycloak tokens            the algorithm shown in 3
  agent key (step 10)        RSA 2048, RS256
  passkeys, DPoP             P-256, ES256 (set by the device and the browser)
  local mode certificate     RSA 2048
TXT
echo; echo "Output saved in logs/mac-crypto-check.log."
