#!/usr/bin/env bash
# Offline test of the model gateway and the delegation (token exchange) path:
# a fake Keycloak (own signing key, JWKS and token exchange), a fake model and the real
# kb-tool, then requests with expected status codes. No Docker, no network. Used by CI.
# Usage: bash model-gateway/tests/run.sh   (needs python3 with aiohttp and PyJWT[crypto])
set -u
cd "$(dirname "$0")"
W=$(mktemp -d); cp -r fake.py mint.py dpop.py docs ../gateway.py ../../kb-tool/kb_tool.py "$W"/
sed 's#http://kb-tool:8080/search#http://127.0.0.1:9003/search#' ../policy.json > "$W/policy.json"; cd "$W"
MODEL_KEY=test-model-key python3 fake.py > fake.log 2>&1 & F=$!
sleep 2
ISS=http://127.0.0.1:9001/realms/slatff
OIDC_ISSUER=$ISS UPSTREAM_URL=http://127.0.0.1:9002/v1 GATEWAY_CLIENT_SECRET=test-secret DPOP_REQUIRED_CLIENTS=ide-bridge \
  UPSTREAM_API_KEY=test-model-key \
  POLICY_FILE=./policy.json AUDIT_FILE=./audit/audit.jsonl python3 gateway.py > gw.log 2>&1 & G=$!
# Second gateway with a wrong model key, for the locked-model checks.
OIDC_ISSUER=$ISS UPSTREAM_URL=http://127.0.0.1:9002/v1 UPSTREAM_API_KEY=wrong-key GATEWAY_PORT=8081 \
  POLICY_FILE=./policy.json AUDIT_FILE=./audit/audit-wrongkey.jsonl python3 gateway.py > gw2.log 2>&1 & G2=$!
OIDC_ISSUER=$ISS DOCS_DIR=./docs POLICY_FILE=./policy.json AUDIT_FILE=./audit/kb-tool.jsonl \
  python3 -c "import kb_tool, aiohttp.web as w; a=w.Application(); a.router.add_post('/search', kb_tool.search); w.run_app(a, host='127.0.0.1', port=9003, access_log=None)" > kb.log 2>&1 & K=$!
# Third gateway for the AI security checks (docs/AI-SECURITY.md): passkey-only model, prompt
# scanners, pinned model fingerprints, prompt text in the audit log.
mkdir -p models; printf 'weights-1b' > models/tiny-1b.gguf; printf 'weights-3b' > models/tiny-3b.gguf
python3 - <<'PY'
import json, hashlib
p = json.load(open("policy.json"))
p["models"]["llama3.2:3b"]["passkey"] = True
p["models"]["secret-model"] = {"roles": ["ai-user"]}
p["authentication"] = {"passkey_amr": ["passkey"]}
p["scanners"] = {"secrets": "block", "personal_data": "redact"}
json.dump(p, open("policy-sec.json", "w"))
h = lambda f: hashlib.sha256(open(f, "rb").read()).hexdigest()
json.dump({"llama3.2:1b": {"file": "tiny-1b.gguf", "sha256": h("models/tiny-1b.gguf")},
           "llama3.2:3b": {"file": "tiny-3b.gguf", "sha256": h("models/tiny-3b.gguf")}}, open("models.lock.json", "w"))
PY
OIDC_ISSUER=$ISS UPSTREAM_URL=http://127.0.0.1:9002/v1 UPSTREAM_API_KEY=test-model-key GATEWAY_PORT=8082 \
  POLICY_FILE=./policy-sec.json AUDIT_FILE=./audit/audit-sec.jsonl AUDIT_LOG_PROMPTS=true \
  MODEL_LOCK_FILE=./models.lock.json MODEL_DIR=./models MODEL_LOCK_REQUIRED=true python3 gateway.py > gw3.log 2>&1 & G3=$!
# Fourth and fifth gateway: tokens checked by asking Keycloak (TOKEN_CHECK=introspect), with a
# 2 s cache; the fifth cannot reach Keycloak.
OIDC_ISSUER=$ISS UPSTREAM_URL=http://127.0.0.1:9002/v1 UPSTREAM_API_KEY=test-model-key GATEWAY_PORT=8083 \
  GATEWAY_CLIENT_SECRET=test-secret TOKEN_CHECK=introspect INTROSPECT_CACHE_S=2 \
  POLICY_FILE=./policy.json AUDIT_FILE=./audit/audit-intro.jsonl python3 gateway.py > gw4.log 2>&1 & G4=$!
OIDC_ISSUER=$ISS UPSTREAM_URL=http://127.0.0.1:9002/v1 UPSTREAM_API_KEY=test-model-key GATEWAY_PORT=8084 \
  GATEWAY_CLIENT_SECRET=test-secret TOKEN_CHECK=introspect INTROSPECT_URL=http://127.0.0.1:9/introspect \
  POLICY_FILE=./policy.json AUDIT_FILE=./audit/audit-intro-down.jsonl python3 gateway.py > gw5.log 2>&1 & G5=$!
# Sixth gateway: a policy with a misspelt scanner name. Every request must be refused.
python3 -c 'import json; p=json.load(open("policy.json")); p["scanners"]={"secrets":"block","secerts":"block"}; json.dump(p, open("policy-badscan.json","w"))'
OIDC_ISSUER=$ISS UPSTREAM_URL=http://127.0.0.1:9002/v1 UPSTREAM_API_KEY=test-model-key GATEWAY_PORT=8085 \
  POLICY_FILE=./policy-badscan.json AUDIT_FILE=./audit/audit-badscan.jsonl python3 gateway.py > gw6.log 2>&1 & G6=$!
trap 'kill $F $G $G2 $G3 $G4 $G5 $G6 $K 2>/dev/null' EXIT
for i in 1 2 3 4 5 6 7 8 9 10; do curl -sf localhost:8080/healthz >/dev/null && break; sleep 1; done
sleep 1
A=$(python3 mint.py alice ai-user); C=$(python3 mint.py carol ai-admin,ai-user); B=$(python3 mint.py bob "")
X=$(python3 mint.py alice ai-user wrong-aud); E=$(python3 mint.py alice ai-user model-gateway http://evil/realms/slatff)
OLD=$(python3 mint.py alice ai-user model-gateway $ISS -600)
P='{"model":"llama3.2:1b","messages":[{"role":"user","content":"hi"}]}'
BOARD='{"model":"llama3.2:1b","messages":[{"role":"system","content":"CLASSIFICATION: BOARD-ONLY x"},{"role":"user","content":"q"}]}'
UNK='{"model":"llama3.2:1b","messages":[{"role":"user","content":"CLASSIFICATION: TOP-SECRET x"}]}'
U=localhost:8080/v1/chat/completions; fail=0
t(){ want=$1; name=$2; shift 2; got=$(curl -s -o /tmp/gw_out -w "%{http_code}" "$@")
     if [ "$got" = "$want" ]; then echo "PASS $name ($got)"; else echo "FAIL $name: got $got, want $want"; fail=1; fi; }
echo "--- model access"
t 200 "model list without token" localhost:8080/v1/models
t 200 "chat as alice (ai-user)" $U -H "Authorization: Bearer $A" -d "$P"
t 200 "streaming chat as alice" $U -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","stream":true,"messages":[]}'
t 401 "chat without token" $U -d "$P"
t 403 "chat as bob (no role)" $U -H "Authorization: Bearer $B" -d "$P"
t 403 "model not in policy" $U -H "Authorization: Bearer $A" -d '{"model":"secret-model","messages":[]}'
t 403 "BOARD-ONLY content for alice" $U -H "Authorization: Bearer $A" -d "$BOARD"
t 200 "BOARD-ONLY content for carol (ai-admin)" $U -H "Authorization: Bearer $C" -d "$BOARD"
t 403 "unknown label (fail closed)" $U -H "Authorization: Bearer $A" -d "$UNK"
t 401 "wrong audience" $U -H "Authorization: Bearer $X" -d "$P"
t 401 "wrong issuer" $U -H "Authorization: Bearer $E" -d "$P"
t 401 "expired token" $U -H "Authorization: Bearer $OLD" -d "$P"
SIG=${A##*.}; [ "${SIG:0:1}" = A ] && FIRST=B || FIRST=A
TAMPERED="${A%.*}.$FIRST${SIG:1}"      # first signature character: always a different signature
t 401 "tampered token" $U -H "Authorization: Bearer $TAMPERED" -d "$P"
curl -s localhost:8080/v1/models -H "Authorization: Bearer $B" | grep -q '"data": \[\]' && echo "PASS bob sees no models" || { echo "FAIL bob model list"; fail=1; }

echo "--- delegation: authority narrows"
T=localhost:8080/v1/tools/kb-search; Q='{"query":"holiday"}'
t 200 "alice calls kb-search through the gateway" $T -H "Authorization: Bearer $A" -d "$Q"
grep -q staff-holidays /tmp/gw_out && ! grep -q board-acquisition /tmp/gw_out && grep -q '"withheld": 1' /tmp/gw_out \
  && echo "PASS alice gets STAFF doc, BOARD-ONLY withheld" || { echo "FAIL alice result: $(cat /tmp/gw_out)"; fail=1; }
t 200 "carol calls kb-search" $T -H "Authorization: Bearer $C" -d "$Q"
grep -q board-acquisition /tmp/gw_out && echo "PASS carol also gets the BOARD-ONLY doc" || { echo "FAIL carol result"; fail=1; }
t 401 "tool call without token" $T -d "$Q"
t 403 "bob may not use the tool" $T -H "Authorization: Bearer $B" -d "$Q"
t 403 "tool not in policy" localhost:8080/v1/tools/delete-everything -H "Authorization: Bearer $A" -d "$Q"
t 401 "user's own token sent straight to the tool is refused" 127.0.0.1:9003/search -H "Authorization: Bearer $A" -d "$Q"
# get an exchanged token the way the gateway does, then try to misuse it
D=$(curl -s 127.0.0.1:9001/realms/slatff/protocol/openid-connect/token -d grant_type=urn:ietf:params:oauth:grant-type:token-exchange \
    -d client_id=model-gateway -d client_secret=test-secret -d subject_token="$A" \
    -d subject_token_type=urn:ietf:params:oauth:token-type:access_token -d audience=kb-tool -d scope=kb-search \
    | python3 -c 'import sys,json; print(json.load(sys.stdin)["access_token"])')
t 200 "exchanged token works at the tool" 127.0.0.1:9003/search -H "Authorization: Bearer $D" -d "$Q"
t 401 "exchanged token is refused by the model gateway (narrower audience)" $U -H "Authorization: Bearer $D" -d "$P"
python3 - "$D" "$A" <<'PY' && echo "PASS exchanged token: aud kb-tool only, scope kb-search, expires no later than the user token" || { echo "FAIL exchanged token claims"; fail=1; }
import sys, jwt
d, a = (jwt.decode(x, options={"verify_signature": False}) for x in sys.argv[1:3])
assert d["aud"] == "kb-tool" and d["scope"] == "kb-search" and d["exp"] <= a["exp"] and d["azp"] == "model-gateway"
PY
X2=$(curl -s -o /dev/null -w "%{http_code}" 127.0.0.1:9001/realms/slatff/protocol/openid-connect/token -d grant_type=urn:ietf:params:oauth:grant-type:token-exchange \
    -d client_id=model-gateway -d client_secret=test-secret -d subject_token="$A" \
    -d subject_token_type=urn:ietf:params:oauth:token-type:access_token -d audience=payments-api -d scope=kb-search)
[ "$X2" = "400" ] && echo "PASS exchange for an audience outside the policy is refused" || { echo "FAIL widen audience: $X2"; fail=1; }

echo "--- proof of possession (DPoP, RFC 9449)"
python3 dpop.py keygen k1.pem; python3 dpop.py keygen k2.pem
JKT=$(python3 dpop.py jkt k1.pem)
D1=$(CNF_JKT=$JKT AZP=ide-bridge python3 mint.py alice ai-user)
URL=http://localhost:8080/v1/chat/completions
pf(){ python3 dpop.py proof "$@"; }
t 401 "bound token as plain Bearer is refused (stolen token)" $U -H "Authorization: Bearer $D1" -d "$P"
t 401 "bound token without a proof is refused" $U -H "Authorization: DPoP $D1" -d "$P"
PR=$(pf k1.pem POST $URL "$D1")
t 200 "bound token with a valid proof" $U -H "Authorization: DPoP $D1" -H "DPoP: $PR" -d "$P"
t 401 "same proof twice is refused (replay)" $U -H "Authorization: DPoP $D1" -H "DPoP: $PR" -d "$P"
t 401 "proof signed by another key is refused" $U -H "Authorization: DPoP $D1" -H "DPoP: $(pf k2.pem POST $URL "$D1")" -d "$P"
t 401 "proof for another URL is refused" $U -H "Authorization: DPoP $D1" -H "DPoP: $(pf k1.pem POST http://localhost:8080/v1/other "$D1")" -d "$P"
t 401 "proof for another method is refused" $U -H "Authorization: DPoP $D1" -H "DPoP: $(pf k1.pem GET $URL "$D1")" -d "$P"
t 401 "old proof is refused" $U -H "Authorization: DPoP $D1" -H "DPoP: $(pf k1.pem POST $URL "$D1" -300)" -d "$P"
t 401 "proof for another token is refused (ath)" $U -H "Authorization: DPoP $D1" -H "DPoP: $(pf k1.pem POST $URL "$A")" -d "$P"
UB=$(AZP=ide-bridge python3 mint.py alice ai-user)
t 401 "client that must use DPoP sends an unbound token" $U -H "Authorization: Bearer $UB" -d "$P"
t 200 "other clients may still use Bearer (Open WebUI)" $U -H "Authorization: Bearer $A" -d "$P"
grep -q '"dpop": true' audit/audit.jsonl && echo "PASS audit records dpop true" || { echo "FAIL audit dpop"; fail=1; }

echo "--- agents acting for a user (act claim, step 10)"
P3='{"model":"llama3.2:3b","messages":[{"role":"user","content":"hi"}]}'
ACTJ='{"sub":"sa-research","client_id":"research-agent"}'
AG=$(ACT=$ACTJ AZP=research-agent python3 mint.py alice ai-user)
t 200 "research-agent for alice, allowed model" $U -H "Authorization: Bearer $AG" -d "$P3"
t 403 "research-agent for alice, model not allowed for the agent" $U -H "Authorization: Bearer $AG" -d "$P"
AGB=$(ACT=$ACTJ AZP=research-agent python3 mint.py bob "")
t 403 "research-agent for bob (user has no role)" $U -H "Authorization: Bearer $AGB" -d "$P3"
RG=$(ACT='{"sub":"sa-rogue","client_id":"rogue-agent"}' AZP=rogue-agent python3 mint.py alice ai-user)
t 403 "agent not in the policy" $U -H "Authorization: Bearer $RG" -d "$P3"
ALONE=$(AZP=research-agent python3 mint.py service-account-research-agent ai-user)
t 403 "research-agent on its own, no user (no act)" $U -H "Authorization: Bearer $ALONE" -d "$P3"
MIS=$(ACT=$ACTJ AZP=other-client python3 mint.py alice ai-user)
t 401 "act names another client than azp" $U -H "Authorization: Bearer $MIS" -d "$P3"
MAY=$(MAY_ACT=$ACTJ AZP=agent-console python3 mint.py alice ai-user)
t 401 "user token still carrying may_act" $U -H "Authorization: Bearer $MAY" -d "$P3"
t 403 "agent token cannot call tools (no second hop)" $T -H "Authorization: Bearer $AG" -d "$Q"
curl -s localhost:8080/v1/models -H "Authorization: Bearer $AG" | grep -q 'llama3.2:3b' \
  && ! curl -s localhost:8080/v1/models -H "Authorization: Bearer $AG" | grep -q 'llama3.2:1b' \
  && echo "PASS agent sees only its models" || { echo "FAIL agent model list"; fail=1; }
grep '"act": \["research-agent"\]' audit/audit.jsonl | grep -q '"user": "alice"' \
  && echo "PASS audit names user and agent" || { echo "FAIL audit act"; fail=1; }

echo "--- locked model: only the gateway reaches the model"
curl -s 127.0.0.1:9002/test/seen | grep -q '"only_key": true' && echo "PASS the model only ever saw the gateway's key, never a user's token" || { echo "FAIL model saw other credentials: $(curl -s 127.0.0.1:9002/test/seen)"; fail=1; }
M=127.0.0.1:9002/v1
t 401 "model called directly without the key" $M/chat/completions -d "$P"
t 401 "model called directly with alice's token" $M/chat/completions -H "Authorization: Bearer $A" -d "$P"
t 401 "model list called directly without the key" $M/models
t 200 "model called with the gateway's key" $M/chat/completions -H "Authorization: Bearer test-model-key" -d "$P"
t 502 "gateway holding a wrong model key" localhost:8081/v1/chat/completions -H "Authorization: Bearer $A" -d "$P"
grep -q "refused the gateway's key" /tmp/gw_out && echo "PASS wrong model key is reported as a gateway fault, not a user fault" || { echo "FAIL wrong-key message: $(cat /tmp/gw_out)"; fail=1; }

echo "--- AI security: passkey required for a model"
S=localhost:8082/v1/chat/completions
P3='{"model":"llama3.2:3b","messages":[{"role":"user","content":"hi"}]}'
APW=$(AMR="pwd" python3 mint.py alice ai-user); APK=$(AMR="passkey" python3 mint.py alice ai-user)
t 403 "passkey-only model, token does not say how alice signed in" $S -H "Authorization: Bearer $A" -d "$P3"
grep -q "requires a passkey" /tmp/gw_out && echo "PASS refusal names the passkey requirement" || { echo "FAIL passkey message: $(cat /tmp/gw_out)"; fail=1; }
t 403 "passkey-only model, alice signed in with a password" $S -H "Authorization: Bearer $APW" -d "$P3"
t 200 "passkey-only model, alice signed in with a passkey" $S -H "Authorization: Bearer $APK" -d "$P3"
t 200 "other model needs no passkey" $S -H "Authorization: Bearer $APW" -d "$P"

echo "--- AI security: prompt scanner"
AK="AKIA"; AK="${AK}IOSFODNN7EXAMPLE"; PK="-----BEGIN "; PK="${PK}RSA PRIVATE KEY-----"     # split so no secret-like literal is in this file
body(){ python3 -c 'import json,sys; print(json.dumps({"model":"llama3.2:1b","messages":[{"role":"user","content":sys.argv[1]}]}))' "$1"; }
lastbody(){ curl -s -H "Authorization: Bearer test-model-key" 127.0.0.1:9002/test/last-body; }
t 200 "plain prompt passes the scanner" $S -H "Authorization: Bearer $A" -d "$(body 'marker-plain what is 2+2')"
t 403 "prompt with an access key is blocked" $S -H "Authorization: Bearer $A" -d "$(body "deploy with $AK please")"
grep -q "aws_access_key" /tmp/gw_out && ! grep -q "$AK" /tmp/gw_out && echo "PASS refusal names the type, not the secret" || { echo "FAIL block message: $(cat /tmp/gw_out)"; fail=1; }
lastbody | grep -q "marker-plain" && echo "PASS the blocked prompt never reached the model" || { echo "FAIL model received: $(lastbody)"; fail=1; }
t 403 "prompt with a private key is blocked" $S -H "Authorization: Bearer $A" -d "$(body "$PK abc")"
t 200 "prompt with personal data is forwarded" $S -H "Authorization: Bearer $A" -d "$(body 'mail alice@example.org, card 4111 1111 1111 1111, iban GB82 WEST 1234 5698 7654 32, order 4111 1111 1111 1112')"
LB=$(lastbody)
echo "$LB" | grep -q 'REDACTED:email' && echo "$LB" | grep -q 'REDACTED:payment_card' && echo "$LB" | grep -q 'REDACTED:iban' \
  && ! echo "$LB" | grep -q -e 'alice@example.org' -e '4111 1111 1111 1111,' -e 'GB82 WEST' \
  && echo "PASS email, card and IBAN reached the model redacted" || { echo "FAIL redaction: $LB"; fail=1; }
echo "$LB" | grep -q '4111 1111 1111 1112' && echo "PASS a number that is not a valid card is left alone" || { echo "FAIL invalid card redacted: $LB"; fail=1; }
t 200 "personal data in a multi-part message" $S -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","messages":[{"role":"user","content":[{"type":"text","text":"write to bob@example.org"}]}]}'
lastbody | grep -q 'REDACTED:email' && ! lastbody | grep -q 'bob@example.org' && echo "PASS multi-part message redacted" || { echo "FAIL multi-part: $(lastbody)"; fail=1; }
python3 - "$AK" <<'PY' && echo "PASS audit: finding types and counts, redacted prompt text, no secret" || { echo "FAIL scanner audit"; fail=1; }
import json, sys
rows=[json.loads(l) for l in open("audit/audit-sec.jsonl")]
blocked=[r for r in rows if r.get("findings",{}).get("aws_access_key")]
red=[r for r in rows if r.get("findings",{}).get("iban")]
assert blocked and all(r["decision"]=="deny" and "prompt" not in r for r in blocked)
assert red and red[0]["findings"]=={"email":1,"payment_card":1,"iban":1} and "REDACTED:email" in red[0]["prompt"]
assert sys.argv[1] not in open("audit/audit-sec.jsonl").read() and "alice@example.org" not in open("audit/audit-sec.jsonl").read()
PY

echo "--- AI security: model fingerprint"
python3 - <<'PY' && echo "PASS audit records the fingerprint of the model that answered" || { echo "FAIL fingerprint in audit"; fail=1; }
import json, hashlib
want=hashlib.sha256(open("models/tiny-1b.gguf","rb").read()).hexdigest()
rows=[json.loads(l) for l in open("audit/audit-sec.jsonl")]
assert any(r.get("model_sha256")==want and r["decision"]=="allow" for r in rows)
PY
printf 'x' >> models/tiny-1b.gguf
t 503 "model file changed: refused" $S -H "Authorization: Bearer $A" -d "$P"
grep -q "does not match its pinned fingerprint" /tmp/gw_out && echo "PASS refusal names the fingerprint" || { echo "FAIL fingerprint message: $(cat /tmp/gw_out)"; fail=1; }
printf 'weights-1b' > models/tiny-1b.gguf
t 200 "model file restored: served again" $S -H "Authorization: Bearer $A" -d "$P"
mv models/tiny-1b.gguf models/away.gguf
t 503 "model file missing: refused" $S -H "Authorization: Bearer $A" -d "$P"
mv models/away.gguf models/tiny-1b.gguf
t 503 "model without a pinned fingerprint: refused when pins are required" $S -H "Authorization: Bearer $A" -d '{"model":"secret-model","messages":[]}'
t 200 "first gateway, no pins configured: still serves" $U -H "Authorization: Bearer $A" -d "$P"

echo "--- token check by introspection (docs/THREATS.md, cryptography)"
I=localhost:8083/v1/chat/completions
calls(){ curl -s "127.0.0.1:9001/test/introspect" | python3 -c 'import json,sys; print(json.load(sys.stdin)["calls"])'; }
D2=$(python3 mint.py dora ai-user)
FORGED=$(python3 - <<'PY'
import time, jwt
from cryptography.hazmat.primitives.asymmetric import rsa
k = rsa.generate_private_key(public_exponent=65537, key_size=2048)
n = int(time.time())
print(jwt.encode({"iss":"http://127.0.0.1:9001/realms/slatff","sub":"id-alice","aud":"model-gateway","azp":"open-webui",
                  "iat":n,"exp":n+300,"roles":["ai-user","ai-admin"],"preferred_username":"alice"}, k, algorithm="RS256", headers={"kid":"k1"}))
PY
)
c0=$(calls)
t 200 "introspection: chat as dora" $I -H "Authorization: Bearer $D2" -d "$P"
t 200 "introspection: second request" $I -H "Authorization: Bearer $D2" -d "$P"
t 200 "introspection: third request" $I -H "Authorization: Bearer $D2" -d "$P"
c1=$(calls); [ $((c1-c0)) = 1 ] && echo "PASS three requests, Keycloak asked once (answer remembered)" || { echo "FAIL introspection calls: $((c1-c0))"; fail=1; }
t 401 "introspection: no token" $I -d "$P"
t 401 "introspection: expired token" $I -H "Authorization: Bearer $OLD" -d "$P"
t 401 "introspection: token for another audience" $I -H "Authorization: Bearer $X" -d "$P"
t 401 "introspection: token signed with another key" $I -H "Authorization: Bearer $FORGED" -d "$P"
t 403 "introspection: policy still applies (bob, no role)" $I -H "Authorization: Bearer $B" -d "$P"
curl -s "127.0.0.1:9001/test/introspect?end=id-dora" >/dev/null; sleep 3
t 401 "introspection: session ended at Keycloak, token refused after the cache time" $I -H "Authorization: Bearer $D2" -d "$P"
grep -q "not active at the identity provider" /tmp/gw_out && echo "PASS refusal says the token is not active" || { echo "FAIL inactive message: $(cat /tmp/gw_out)"; fail=1; }
t 200 "signature check, same token: still accepted until it expires (the difference)" $U -H "Authorization: Bearer $D2" -d "$P"
t 503 "introspection: Keycloak not reachable, refused as a gateway fault" localhost:8084/v1/chat/completions -H "Authorization: Bearer $A" -d "$P"
grep -q '"decision": "deny"' audit/audit-intro-down.jsonl && echo "PASS the unreachable case is in the audit log" || { echo "FAIL audit for unreachable"; fail=1; }
curl -s localhost:8083/healthz | grep -q '"token_check": "introspect"' && echo "PASS health shows the token check mode" || { echo "FAIL health"; fail=1; }

echo "--- review of 22 Dec 2026: request shapes, scanner settings, start-up"
EMB=localhost:8080/v1/embeddings
t 403 "embeddings: BOARD-ONLY text in input refused for alice" $EMB -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","input":"CLASSIFICATION: BOARD-ONLY x"}'
t 403 "embeddings: label in a list of inputs refused" $EMB -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","input":["a","CLASSIFICATION: BOARD-ONLY x"]}'
t 400 "embeddings: input that is not text is refused" $EMB -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","input":[1,2,3]}'
t 403 "completions: label in a list of prompts refused" localhost:8080/v1/completions -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","prompt":["a","CLASSIFICATION: BOARD-ONLY x"]}'
t 400 "body that is a list, not an object" $U -H "Authorization: Bearer $A" -d '[1]'
t 400 "messages that are not objects" $U -H "Authorization: Bearer $A" -d '{"model":"llama3.2:1b","messages":["x"]}'
t 403 "embeddings: secret in input blocked by the scanner" localhost:8082/v1/embeddings -H "Authorization: Bearer $A" -d "{\"model\":\"llama3.2:1b\",\"input\":\"key $AK\"}"
grep -q "aws_access_key" /tmp/gw_out && echo "PASS refusal names the finding type" || { echo "FAIL embeddings scanner message: $(cat /tmp/gw_out)"; fail=1; }
t 503 "misspelt scanner name: request refused, not passed unscanned" localhost:8085/v1/chat/completions -H "Authorization: Bearer $A" -d "$P"
grep -q "scanner settings are not valid" /tmp/gw_out && grep -q "secerts" /tmp/gw_out && echo "PASS refusal names the setting" || { echo "FAIL scanner settings message: $(cat /tmp/gw_out)"; fail=1; }
grep '"decision": "deny"' audit/audit-badscan.jsonl | grep -q "scanner settings are not valid" && echo "PASS the refusal is in the audit log" || { echo "FAIL audit for scanner settings"; fail=1; }
OIDC_ISSUER=$ISS TOKEN_CHECK=introspekt GATEWAY_PORT=8086 POLICY_FILE=./policy.json AUDIT_FILE=./audit/x.jsonl timeout 10 python3 gateway.py > gw7.log 2>&1; rc=$?
[ "$rc" = 1 ] && grep -q "TOKEN_CHECK must be" gw7.log && echo "PASS misspelt TOKEN_CHECK stops the gateway at start" || { echo "FAIL TOKEN_CHECK typo: exit $rc"; fail=1; }

echo "--- evidence chain"
python3 - <<'PY' && echo "PASS gateway and tool audit lines join on correlation ID and token ID" || { echo "FAIL evidence chain"; fail=1; }
import json
g=[json.loads(l) for l in open("audit/audit.jsonl") if '"tool"' in l and '"allow"' in l]
k={r.get("correlation_id"): r for r in map(json.loads, open("audit/kb-tool.jsonl")) if r.get("decision")=="allow"}
assert g
for r in g:
    t=k[r["correlation_id"]]
    assert t["jti"]==r["delegated"]["jti"] and t["user"]==r["user"] and r["subject_jti"]
PY
n=$(wc -l < audit/audit.jsonl); [ "$n" -ge 16 ] && echo "PASS audit log has $n decisions" || { echo "FAIL audit lines $n"; fail=1; }
exit $fail
