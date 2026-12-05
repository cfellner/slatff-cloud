#!/usr/bin/env bash
# Offline test of the agent-network rules in caddy/Caddyfile (docs/AGENT-SANDBOX.md).
# Starts Caddy with the real Caddyfile, a throwaway certificate and no upstreams, twice:
# once with this machine's loopback counted as the agent network, once not.
# 403 = refused by the rule. 502 = let through (there is no upstream in this test).
# Usage: bash agents/tests/caddy-rules.sh   (needs caddy and openssl; CADDY=/path/to/caddy)
set -u
cd "$(dirname "$0")/../.."
CADDY=${CADDY:-caddy}
command -v "$CADDY" >/dev/null || { echo "SKIP: caddy not found (set CADDY=/path/to/caddy)"; exit 0; }
W=$(mktemp -d); trap 'kill $P 2>/dev/null; rm -rf "$W"' EXIT; P=
export ID_HOST=id.slatff.test AI_HOST=ai.slatff.test MEET_HOST=meet.slatff.test FILES_HOST=files.slatff.test TLS_MODE=local
export NO_PROXY='*' no_proxy='*'
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj "/CN=test" -keyout "$W/tls.key" -out "$W/tls.crt" \
  -addext "subjectAltName=DNS:$ID_HOST,DNS:$AI_HOST,DNS:$MEET_HOST,DNS:$FILES_HOST" 2>/dev/null
# test options go into the Caddyfile's own global block (its first line that is just "{")
sed -e "s|/certs/|$W/|g" -e 's|root \* /srv/well-known|root * '"$W"'|' caddy/Caddyfile \
  | awk '!done && $0=="{" {print; print "\thttps_port 8443"; print "\tauto_https disable_redirects"; print "\tadmin off"; done=1; next} {print}' > "$W/Caddyfile"
fail=0
code() { curl -sk -o /dev/null -m 5 -w '%{http_code}' --resolve "$1:8443:127.0.0.1" "https://$1:8443$2"; }
expect() {   # expect <want> <host> <path> <what>
  got=$(code "$2" "$3")
  if [ "$got" = "$1" ]; then echo "PASS $4 ($got)"; else echo "FAIL $4: got $got, want $1"; fail=1; fi
}
start() {
  [ -n "$P" ] && { kill $P 2>/dev/null; wait $P 2>/dev/null; }
  "$CADDY" run --config "$W/Caddyfile" --adapter caddyfile > "$W/caddy.log" 2>&1 & P=$!
  for i in $(seq 1 20); do [ "$(code $ID_HOST /)" != 000 ] && return 0; sleep 0.5; done
  echo "FAIL caddy did not start"; tail -5 "$W/caddy.log"; exit 1
}

echo "--- requests from the agent network"
AGENT_SUBNET=127.0.0.0/8 start
expect 502 $ID_HOST /realms/slatff/.well-known/openid-configuration "agent: Keycloak discovery let through"
expect 502 $ID_HOST /realms/slatff/protocol/openid-connect/token    "agent: Keycloak token endpoint let through"
expect 502 $AI_HOST /gateway/v1/models                              "agent: gateway models let through"
expect 502 $AI_HOST /gateway/v1/chat/completions                    "agent: gateway chat let through"
expect 403 $ID_HOST /realms/slatff/protocol/openid-connect/auth     "agent: Keycloak sign-in page refused"
expect 403 $ID_HOST /realms/slatff/protocol/openid-connect/certs    "agent: Keycloak signing keys refused"
expect 403 $ID_HOST /realms/slatff/protocol/openid-connect/token/introspect "agent: token introspection refused"
expect 403 $ID_HOST /admin/                                         "agent: admin console refused"
expect 403 $ID_HOST /realms/master/                                 "agent: master realm refused"
expect 403 $ID_HOST /realms/apps/protocol/openid-connect/token      "agent: other realm's token endpoint refused"
expect 403 $ID_HOST /.well-known/apple-app-site-association         "agent: association file refused"
expect 403 $AI_HOST /                                               "agent: chat workspace refused"
expect 403 $AI_HOST /gateway/v1/tools/kb-search                     "agent: other gateway paths refused"
expect 403 $AI_HOST /gateway/healthz                                "agent: gateway internals refused"
expect 403 $MEET_HOST /                                             "agent: meetings refused"
expect 403 $FILES_HOST /                                            "agent: files refused"
expect 403 $FILES_HOST /remote.php/dav/                             "agent: files API refused"

echo "--- requests from anywhere else"
AGENT_SUBNET=10.77.10.0/24 start
expect 502 $ID_HOST /realms/slatff/protocol/openid-connect/auth     "other: Keycloak sign-in page let through"
expect 502 $ID_HOST /admin/                                         "other: admin console let through"
expect 502 $AI_HOST /                                               "other: chat workspace let through"
expect 502 $AI_HOST /gateway/v1/models                              "other: gateway let through"
expect 502 $MEET_HOST /                                             "other: meetings let through"
expect 502 $FILES_HOST /                                            "other: files let through"
unset AGENT_SUBNET; start
expect 502 $AI_HOST /                                               "no AGENT_SUBNET set: chat workspace let through"
exit $fail
