#!/usr/bin/env bash
# Experimental (branch experimental/ai-security): make Keycloak say in the token how the user
# signed in, so the gateway can require a passkey for chosen models (docs/AI-SECURITY.md).
# Safe to re-run. Not run yet.
# - adds the "amr" mapper to the clients whose tokens reach the gateway
# - shows the browser flow, so you can see which step can carry the reference "passkey"
# What it cannot do for you: with passkeys built into the username form (how step 9 set them
# up), one step covers password and passkey, so Keycloak may not tell them apart. Check the
# gateway audit ("amr", "acr") after one sign-in of each kind before relying on this.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
docker compose exec -T keycloak bash -c '
  set -e
  k=/opt/keycloak/bin/kcadm.sh
  KC_CLI_PASSWORD="$KC_BOOTSTRAP_ADMIN_PASSWORD" $k config credentials --server http://localhost:8080 --realm master --user "$KC_BOOTSTRAP_ADMIN_USERNAME" >/dev/null 2>&1
  for c in open-webui ide-bridge; do
    id=$($k get clients -r slatff -q clientId=$c --fields id --format csv --noquotes)
    [ -n "$id" ] || { echo "client $c not found, skipped"; continue; }
    if $k get "clients/$id/protocol-mappers/models" -r slatff --fields name --format csv --noquotes | grep -qx "amr"; then
      echo "client $c: amr mapper already there"
    else
      $k create "clients/$id/protocol-mappers/models" -r slatff -s name=amr -s protocol=openid-connect \
        -s protocolMapper=oidc-amr-mapper -s "config.\"access.token.claim\"=true" -s "config.\"id.token.claim\"=true" >/dev/null
      echo "client $c: amr mapper added"
    fi
  done
  flow=$($k get realms/slatff --fields browserFlow --format csv --noquotes)
  echo; echo "browser flow \"$flow\", steps (set \"Authenticator Reference\" in the admin console, Authentication, $flow, gear icon of a step):"
  $k get "authentication/flows/$flow/executions" -r slatff --fields displayName,providerId,requirement,authenticationConfig --format csv --noquotes | sed "s/^/  /"
'
echo
echo "Next: sign in once with a passkey and once with a password, send one chat each, then"
echo "bash scripts/show-audit.sh and compare the amr and acr values of the two lines."
