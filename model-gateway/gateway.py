"""SLATFF.Cloud model gateway.

Sits between Open WebUI and the model runtime (Ollama's OpenAI-compatible API) and makes
the access decision at the model boundary, independent of the chat application:

1. Identity: every inference request must carry the user's own Keycloak access token
   (Open WebUI forwards it with connection auth type "system_oauth"). The gateway checks
   signature (realm keys), issuer, audience "model-gateway" and expiry.
2. Model policy: the user's realm roles must allow the requested model (policy.json).
3. Label policy: if the prompt contains "CLASSIFICATION: <LABEL>" markers (for example from
   retrieved documents), the user's roles must allow every label found. Unknown labels are
   refused (fail closed).
4. Audit: one JSON line per decision (who, which model, labels, allow or deny, why).
   Prompt text is not logged unless AUDIT_LOG_PROMPTS=true.
5. Delegation (tools): POST /v1/tools/<name> calls a tool on the user's behalf. The gateway
   never forwards the user's token. It exchanges it at Keycloak (RFC 8693 standard token
   exchange) for a new token that is only valid for that one tool (audience), carries only
   that tool's scope, and expires no later than the user's token. Authority gets narrower
   as it moves: the tool cannot reuse it against the model gateway or another tool.
   Both token IDs and a correlation ID are written to the audit log (the evidence chain).

6. Proof of possession (DPoP, RFC 9449): a token bound to a key (claim cnf.jkt) is only
   accepted with "Authorization: DPoP" and a valid DPoP proof signed by that key, for this
   method and URL, recent, not replayed. A copied token alone is refused. Clients listed in
   DPOP_REQUIRED_CLIENTS must use bound tokens.

7. Agents acting for a user (RFC 8693 delegation, Keycloak 26.8 preview): a token with an
   "act" claim was issued to an agent for the user in "sub". Both must be allowed: the user's
   roles decide as usual, and policy.json "agents" lists the agents and the models each may
   use for a user. An agent in that list may not call the gateway on its own (no "act"), and a
   token that still carries "may_act" (the user's grant to the agent) is refused. The audit
   line names the user and the agent.

Model listing (GET /v1/models) is answered without a token so the chat application can
build its model list; with a token the list is filtered to what that user may use.
"""
import asyncio
import base64
import hashlib
import json
import logging
import os
import re
import time
import uuid

import jwt
from aiohttp import ClientSession, ClientTimeout, web
from jwt import PyJWKClient

UPSTREAM = os.environ.get("UPSTREAM_URL", "http://host.docker.internal:11434/v1").rstrip("/")
# Locked model (docs/MODEL-GATEWAY.md): a key only the gateway holds. A model server started
# with the same key refuses every request that does not come through the gateway.
UPSTREAM_API_KEY = os.environ.get("UPSTREAM_API_KEY", "")
# Model fingerprints (docs/AI-SECURITY.md): pinned SHA-256 per model name, and where the model
# files are mounted. Checked only when MODEL_LOCK_REQUIRED=true; then a model is served only if
# it has a pinned fingerprint and its file matches.
MODEL_LOCK_FILE = os.environ.get("MODEL_LOCK_FILE", "/config/models.lock.json")
MODEL_DIR = os.environ.get("MODEL_DIR", "/models")
MODEL_LOCK_REQUIRED = os.environ.get("MODEL_LOCK_REQUIRED", "false").lower() == "true"
ISSUER = os.environ["OIDC_ISSUER"].rstrip("/")
# Token signature algorithms accepted from Keycloak. Asymmetric only. Several are listed so the
# realm can move to another algorithm without a code change (docs/THREATS.md, cryptography).
TOKEN_ALGS = [a.strip() for a in os.environ.get("TOKEN_ALGS", "RS256,PS256,ES256,ES384,ES512").split(",")
              if a.strip() in ("RS256", "RS384", "RS512", "PS256", "PS384", "PS512", "ES256", "ES384", "ES512")]

AUDIENCE = os.environ.get("GATEWAY_AUDIENCE", "model-gateway")
# How a token is checked (docs/THREATS.md, cryptography). "signature": verify it here with
# Keycloak's public key. "introspect": ask Keycloak over TLS (RFC 7662), remember the answer for
# INTROSPECT_CACHE_S seconds. Then no trust rests on the token's signature algorithm, and an
# ended session is noticed within the cache time. Needs GATEWAY_CLIENT_SECRET.
TOKEN_CHECK = os.environ.get("TOKEN_CHECK", "signature").lower()
if TOKEN_CHECK not in ("signature", "introspect"):
    raise SystemExit(f"TOKEN_CHECK must be 'signature' or 'introspect', not {TOKEN_CHECK!r}")
INTROSPECT_URL = os.environ.get("INTROSPECT_URL", f"{ISSUER}/protocol/openid-connect/token/introspect")
INTROSPECT_CACHE_S = max(0, int(os.environ.get("INTROSPECT_CACHE_S", "30")))
_introspected = {}
POLICY_FILE = os.environ.get("POLICY_FILE", "/config/policy.json")
AUDIT_FILE = os.environ.get("AUDIT_FILE", "/audit/audit.jsonl")
LOG_PROMPTS = os.environ.get("AUDIT_LOG_PROMPTS", "false").lower() == "true"
# Token exchange: the gateway is a confidential Keycloak client (client ID = AUDIENCE).
TOKEN_URL = os.environ.get("TOKEN_URL", f"{ISSUER}/protocol/openid-connect/token")
CLIENT_SECRET = os.environ.get("GATEWAY_CLIENT_SECRET", "")
LABEL_RE = re.compile(r"CLASSIFICATION:\s*([A-Z][A-Z0-9-]*)")
TOOL_RE = re.compile(r"^[a-z0-9][a-z0-9-]{0,40}$")

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("gateway")
DPOP_HTU_BASE = os.environ.get("DPOP_HTU_BASE", "").rstrip("/")   # public base, e.g. https://ai.example/gateway
DPOP_REQUIRED_CLIENTS = {c.strip() for c in os.environ.get("DPOP_REQUIRED_CLIENTS", "").split(",") if c.strip()}
DPOP_MAX_AGE = 60
_dpop_seen = {}      # proof jti -> expiry (replay check)
jwks = PyJWKClient(f"{ISSUER}/protocol/openid-connect/certs", lifespan=300)   # key set kept 300 s; no per-key cache, it has no expiry

_policy = {"mtime": 0.0, "data": {}}


def policy():
    """Load policy.json, reloading when the file changes."""
    try:
        m = os.path.getmtime(POLICY_FILE)
        if m != _policy["mtime"]:
            with open(POLICY_FILE) as f:
                _policy["data"] = json.load(f)
            _policy["mtime"] = m
            d = _policy["data"]
            log.info("policy loaded: %d models, %d labels, %d tools", len(d.get("models", {})),
                     len(d.get("labels", {})), len(d.get("tools", {})))
            if d.get("agents"):
                log.info("policy: %d agents", len(d["agents"]))
            for e in scanner_errors(d):
                log.error("policy: scanner setting not valid: %s. Requests are refused until it is fixed", e)
    except Exception as e:  # keep the last good policy, or deny everything if none
        log.error("policy load failed: %s", e)
    return _policy["data"]


def audit(record):
    record["ts"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    line = json.dumps(record, ensure_ascii=False)
    log.info("AUDIT %s", line)
    try:
        with open(AUDIT_FILE, "a") as f:
            f.write(line + "\n")
    except Exception as e:
        log.error("audit write failed: %s", e)


def bearer(request):
    """(scheme, token) from Authorization: Bearer or DPoP."""
    auth = request.headers.get("Authorization", "")
    for scheme in ("Bearer", "DPoP"):
        if auth.startswith(scheme + " ") and len(auth) > len(scheme) + 13:
            return scheme, auth[len(scheme) + 1:]
    return None, None


def _b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def jwk_thumbprint(jwk):
    """RFC 7638."""
    members = {"RSA": ("e", "kty", "n"), "EC": ("crv", "kty", "x", "y"), "OKP": ("crv", "kty", "x")}[jwk["kty"]]
    canon = json.dumps({m: jwk[m] for m in members}, separators=(",", ":"), sort_keys=True)
    return _b64u(hashlib.sha256(canon.encode()).digest())


def check_dpop(request, scheme, token, claims):
    """None if fine, else the reason. RFC 9449 sections 4.3 and 7.1."""
    jkt = (claims.get("cnf") or {}).get("jkt")
    if not jkt:
        if claims.get("azp") in DPOP_REQUIRED_CLIENTS:
            return f"client {claims.get('azp')} must use a DPoP-bound token"
        return "DPoP scheme used with a token that is not bound" if scheme == "DPoP" else None
    if scheme != "DPoP":
        return "token is DPoP-bound: send it as Authorization: DPoP with a DPoP proof"
    proof = request.headers.get("DPoP", "")
    try:
        h = jwt.get_unverified_header(proof)
        jwk, alg = h.get("jwk") or {}, h.get("alg")
        if h.get("typ") != "dpop+jwt" or alg not in ("RS256", "PS256", "ES256") or "d" in jwk:
            return "DPoP proof header not acceptable"
        c = jwt.decode(proof, jwt.PyJWK(jwk, algorithm=alg).key, algorithms=[alg],
                       options={"verify_aud": False, "require": ["iat", "jti", "htm", "htu"]})
    except Exception as e:
        return f"DPoP proof missing or invalid ({type(e).__name__})"
    if jwk_thumbprint(jwk) != jkt:
        return "DPoP key does not match the token (cnf.jkt)"
    expected = (DPOP_HTU_BASE + request.path) if DPOP_HTU_BASE else str(request.url).split("?")[0]
    if c["htm"] != request.method or c["htu"].split("?")[0].split("#")[0] != expected:
        return "DPoP proof is for another method or URL"
    now = time.time()
    if abs(now - c["iat"]) > DPOP_MAX_AGE:
        return "DPoP proof too old or from the future"
    if c.get("ath") != _b64u(hashlib.sha256(token.encode()).digest()):
        return "DPoP proof is for another token (ath)"
    for k in [k for k, exp in _dpop_seen.items() if exp < now]:
        del _dpop_seen[k]
    if c["jti"] in _dpop_seen:
        return "DPoP proof replayed"
    _dpop_seen[c["jti"]] = now + 2 * DPOP_MAX_AGE
    return None


def _provider_fault(request, why):
    """The token could not be checked at all: refuse with 503, not 401 (the user is not at fault)."""
    audit({"path": request.path, "decision": "deny", "reason": why})
    raise web.HTTPServiceUnavailable(
        text=json.dumps({"error": {"message": f"SLATFF model gateway: {why}", "type": "access_denied"}}),
        content_type="application/json")


async def introspect(request, token):
    """RFC 7662: Keycloak says whether the token is active and returns its claims. -> (claims, why)"""
    now = time.time()
    k = hashlib.sha256(token.encode()).hexdigest()
    hit = _introspected.get(k)
    if hit and hit[1] > now:
        return hit[0], None
    if not CLIENT_SECRET:
        _provider_fault(request, "token check by introspection is on, but GATEWAY_CLIENT_SECRET is empty")
    try:
        async with request.app["http"].post(
                INTROSPECT_URL, data={"token": token, "client_id": AUDIENCE, "client_secret": CLIENT_SECRET},
                timeout=ClientTimeout(total=10)) as r:
            status, body = r.status, await r.json(content_type=None)
    except Exception as e:
        _provider_fault(request, f"the identity provider could not be asked about the token ({type(e).__name__})")
    if status != 200 or not isinstance(body, dict):
        _provider_fault(request, f"the identity provider refused the gateway's introspection request ({status})")
    if body.get("active") is not True:
        return None, "token not active at the identity provider"
    aud = body.get("aud")
    aud = aud if isinstance(aud, list) else [aud]
    exp = body.get("exp")
    if body.get("iss") != ISSUER or AUDIENCE not in aud or not body.get("sub") \
            or not isinstance(exp, (int, float)) or exp < now - 30:
        return None, "token rejected (issuer, audience, subject or expiry)"
    if len(_introspected) > 5000:
        _introspected.clear()
    if INTROSPECT_CACHE_S:
        _introspected[k] = (body, min(now + INTROSPECT_CACHE_S, exp))
    return body, None


async def verify(request):
    scheme, token = bearer(request)
    if not token:
        return None, "no user token"
    if TOKEN_CHECK == "introspect":
        claims, why = await introspect(request, token)
        if not claims:
            return None, why
    else:
        try:
            key = await asyncio.to_thread(jwks.get_signing_key_from_jwt, token)
            claims = jwt.decode(
                token, key.key, algorithms=TOKEN_ALGS,
                audience=AUDIENCE, issuer=ISSUER, leeway=30,
                options={"require": ["exp", "iat", "iss", "sub"]},
            )
        except Exception as e:
            return None, f"token rejected ({type(e).__name__})"
    why = check_dpop(request, scheme, token, claims)
    if why:
        return None, why
    return claims, None


def roles_of(claims):
    roles = set(claims.get("roles") or [])
    roles |= set((claims.get("realm_access") or {}).get("roles") or [])
    return roles


def who(claims):
    if not claims:
        return {"user": None}
    return {
        "user": claims.get("preferred_username"),
        "sub": claims.get("sub"),
        "client": claims.get("azp"),
        "roles": sorted(r for r in roles_of(claims) if not r.startswith("default-roles")),
        "groups": claims.get("groups"),
        "dpop": bool((claims.get("cnf") or {}).get("jkt")),
        **({"amr": sorted(amr_of(claims))} if amr_of(claims) else {}),
        **({"acr": claims["acr"]} if claims.get("acr") is not None else {}),
        **({"act": actor_chain(claims)} if claims.get("act") else {}),
    }


def actor_chain(claims):
    """Actors in "act", outermost (the one presenting the token) first."""
    chain, a = [], claims.get("act")
    while isinstance(a, dict) and len(chain) < 5:
        chain.append(a.get("client_id") or a.get("sub"))
        a = a.get("act")
    return chain


def agent_check(claims, model=None):
    """(status, reason) if the agent part of the token is not allowed, else None."""
    agents = policy().get("agents", {})
    if "may_act" in claims:
        return 401, "token carries may_act: it is the user's grant to an agent, not an access token"
    act = claims.get("act")
    if act is None:
        if claims.get("azp") in agents:
            return 403, f"agent '{claims['azp']}' may only act for a user (token has no act claim)"
        return None
    if not isinstance(act, dict) or not (act.get("client_id") or act.get("sub")):
        return 401, "malformed act claim"
    actor = act.get("client_id") or act.get("sub")
    if act.get("client_id") and act["client_id"] != claims.get("azp"):
        return 401, "act claim does not match the client presenting the token"
    rule = agents.get(actor)
    if not rule:
        return 403, f"agent '{actor}' is not allowed to act for users"
    if model is not None and model not in rule.get("models", []):
        return 403, f"agent '{actor}' may not use model '{model}'"
    return None


def allows(rule, roles):
    return bool(rule) and bool(set(rule.get("roles", [])) & roles)


def prompt_text(body):
    parts = []
    for m in body.get("messages") or []:
        c = m.get("content")
        if isinstance(c, str):
            parts.append(c)
        elif isinstance(c, list):
            parts += [p.get("text", "") for p in c if isinstance(p, dict)]
    for field in ("prompt", "input"):
        v = body.get(field)
        if isinstance(v, str):
            parts.append(v)
        elif isinstance(v, list):
            parts += [x for x in v if isinstance(x, str)]
    return "\n".join(parts)


def bad_shape(body):
    """Reason if the request holds text in a form the gateway does not read, else None.
    Read: messages[].content (text or parts), prompt and input (text or a list of texts)."""
    msgs = body.get("messages")
    if msgs is not None and not (isinstance(msgs, list) and all(isinstance(m, dict) for m in msgs)):
        return "'messages' must be a list of objects"
    for field in ("prompt", "input"):
        v = body.get(field)
        if v is None or isinstance(v, str):
            continue
        if not (isinstance(v, list) and all(isinstance(x, str) for x in v)):
            return f"'{field}' must be text or a list of texts"
    return None


def amr_of(claims):
    """Authentication methods of the sign-in behind this token (OIDC 'amr'), as a set."""
    a = claims.get("amr")
    return set(a.split()) if isinstance(a, str) else set(a or [])


def passkey_signin(claims, pol):
    """True if the token says the user signed in with a passkey. Which claim values count is
    set in policy.json ("authentication"); with nothing configured only amr "passkey" counts."""
    cfg = pol.get("authentication") or {}
    if amr_of(claims) & set(cfg.get("passkey_amr", ["passkey"])):
        return True
    return claims.get("acr") is not None and str(claims["acr"]) in {str(v) for v in cfg.get("passkey_acr", [])}


# --- Prompt scanner (docs/AI-SECURITY.md). Patterns are kept narrow to avoid false alarms.
def _luhn(s):
    d = [int(c) for c in s if c.isdigit()]
    if not 13 <= len(d) <= 19:
        return False
    total = sum(d[-1::-2]) + sum(sum(divmod(2 * x, 10)) for x in d[-2::-2])
    return total % 10 == 0


def _iban(s):
    s = re.sub(r"\s", "", s).upper()
    if not 15 <= len(s) <= 34:
        return False
    n = "".join(str(int(c, 36)) for c in s[4:] + s[:4])
    return int(n) % 97 == 1


SCANNERS = {
    "secrets": [
        ("private_key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"), None),
        ("aws_access_key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"), None),
        ("github_token", re.compile(r"\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})\b"), None),
        ("slack_token", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b"), None),
        ("jwt", re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\b"), None),
    ],
    "personal_data": [
        ("email", re.compile(r"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b"), None),
        ("payment_card", re.compile(r"\b\d(?:[ -]?\d){12,18}\b"), _luhn),
        ("iban", re.compile(r"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]){11,30}\b"), _iban),
    ],
}


def scan_text(text, group):
    """Findings of one scanner group in a text: list of (type, start, end)."""
    found = []
    for kind, rx, valid in SCANNERS.get(group, []):
        for m in rx.finditer(text):
            if valid is None or valid(m.group(0)):
                found.append((kind, m.start(), m.end()))
    return found


def redact_text(text, findings):
    for kind, a, b in sorted(findings, key=lambda f: f[1], reverse=True):
        text = text[:a] + f"[REDACTED:{kind}]" + text[b:]
    return text


def map_texts(body, fn):
    """Apply fn to every prompt text in an OpenAI-style request body, in place."""
    for m in body.get("messages") or []:
        c = m.get("content")
        if isinstance(c, str):
            m["content"] = fn(c)
        elif isinstance(c, list):
            for p in c:
                if isinstance(p, dict) and isinstance(p.get("text"), str):
                    p["text"] = fn(p["text"])
    for field in ("prompt", "input"):
        v = body.get(field)
        if isinstance(v, str):
            body[field] = fn(v)
        elif isinstance(v, list):
            body[field] = [fn(x) if isinstance(x, str) else x for x in v]


def scanner_errors(pol):
    """Scanner settings in policy.json that are not valid. Any entry here refuses requests."""
    s = pol.get("scanners") or {}
    if not isinstance(s, dict):
        return ["scanners must be an object"]
    return [f"{g}={a}" for g, a in s.items() if g not in SCANNERS or a not in ("block", "redact", "report")]


def scan_prompt(body, pol):
    """Run the scanners switched on in policy.json ("scanners": {group: block|redact|report}).
    Returns (blocked_types, counts). Redaction changes the body before it goes to the model."""
    counts, blocked = {}, set()
    for group, action in (pol.get("scanners") or {}).items():
        if group not in SCANNERS or action not in ("block", "redact", "report"):
            continue                                 # refused before this point, see scanner_errors()

        def fn(text, group=group, action=action):
            f = scan_text(text, group)
            for kind, _, _ in f:
                counts[kind] = counts.get(kind, 0) + 1
                if action == "block":
                    blocked.add(kind)
            return redact_text(text, f) if action == "redact" else text
        map_texts(body, fn)
    return sorted(blocked), counts


# --- Model fingerprints
_lock = {"mtime": None, "data": {}}
_hashes = {}        # file path -> (size, mtime_ns, sha256)


def model_lock():
    try:
        m = os.path.getmtime(MODEL_LOCK_FILE)
        if m != _lock["mtime"]:
            with open(MODEL_LOCK_FILE) as f:
                _lock["data"] = json.load(f)
            _lock["mtime"] = m
            log.info("model lock loaded: %d pinned models", len(_lock["data"]))
    except FileNotFoundError:
        _lock.update(mtime=None, data={})
    except Exception as e:      # unreadable lock file: keep the last good one
        log.error("model lock load failed: %s", e)
    return _lock["data"]


def _sha256_file(path):
    st = os.stat(path)
    cached = _hashes.get(path)
    if cached and cached[:2] == (st.st_size, st.st_mtime_ns):
        return cached[2]
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    _hashes[path] = (st.st_size, st.st_mtime_ns, h.hexdigest())
    return _hashes[path][2]


async def model_fingerprint(model):
    """(ok, sha256 or None, reason). With MODEL_LOCK_REQUIRED off nothing is checked. With it on,
    ok is True only when the model has a pinned SHA-256 and its file matches."""
    if not MODEL_LOCK_REQUIRED:
        return True, None, None
    entry = model_lock().get(model)
    if not entry:
        return False, None, f"model '{model}' has no pinned fingerprint"
    path = os.path.join(MODEL_DIR, os.path.basename(str(entry.get("file", ""))))
    try:
        actual = await asyncio.to_thread(_sha256_file, path)
    except OSError:
        return False, None, f"the file for model '{model}' is missing, so its fingerprint cannot be checked"
    if actual != str(entry.get("sha256", "")).lower():
        return False, actual, f"the file for model '{model}' does not match its pinned fingerprint"
    return True, actual, None


def upstream_headers(extra=None):
    """Headers for the model server. The user's token is never sent upstream."""
    h = dict(extra or {})
    if UPSTREAM_API_KEY:
        h["Authorization"] = f"Bearer {UPSTREAM_API_KEY}"
    return h


def deny(status, message, record):
    record.update(decision="deny", reason=message)
    audit(record)
    return web.json_response(
        {"error": {"message": f"SLATFF model gateway: {message}", "type": "access_denied"}},
        status=status)


async def list_models(request):
    claims, _ = await verify(request)
    pol = policy().get("models", {})
    async with request.app["http"].get(f"{UPSTREAM}/models", headers=upstream_headers()) as r:
        upstream = await r.json(content_type=None)
    data = [m for m in upstream.get("data", []) if m.get("id") in pol]
    if claims:
        roles = roles_of(claims)
        data = [m for m in data if allows(pol.get(m["id"]), roles)]
        if claims.get("act") or "may_act" in claims:
            data = [m for m in data if not agent_check(claims, m["id"])]
    return web.json_response({"object": "list", "data": data})


async def inference(request):
    started = time.monotonic()
    record = {"path": request.path, "chat_id": request.headers.get("X-OpenWebUI-Chat-Id")}
    if request.headers.get("X-SLATFF-IDE"):           # set by the IDE bridge; self-reported label
        record["ide"] = request.headers["X-SLATFF-IDE"][:40]
    claims, why = await verify(request)
    record.update(who(claims))
    try:
        body = await request.json()
    except Exception:
        return deny(400, "request body is not JSON", record)
    if not isinstance(body, dict):
        return deny(400, "request body is not a JSON object", record)
    model = body.get("model")
    record["model"] = model
    if not claims:
        return deny(401, f"a valid Keycloak token is required ({why})", record)
    shape = bad_shape(body)
    if shape:
        return deny(400, shape, record)
    roles = roles_of(claims)
    pol = policy()
    if not allows(pol.get("models", {}).get(model), roles):
        return deny(403, f"user '{record['user']}' may not use model '{model}'", record)
    refused = agent_check(claims, model)
    if refused:
        return deny(*refused, record)
    if pol["models"][model].get("passkey") and not passkey_signin(claims, pol):
        how = ", ".join(sorted(amr_of(claims))) or "not stated in the token"
        return deny(403, f"model '{model}' requires a passkey sign-in (this sign-in: {how})", record)
    ok, digest, reason = await model_fingerprint(model)
    if digest:
        record["model_sha256"] = digest
    if not ok:
        return deny(503, reason, record)
    text = prompt_text(body)
    labels = sorted(set(LABEL_RE.findall(text)))
    record.update(labels=labels, prompt_chars=len(text), messages=len(body.get("messages") or []))
    for label in labels:
        if not allows(pol.get("labels", {}).get(label), roles):
            return deny(403, f"the prompt contains {label} content, which user "
                             f"'{record['user']}' is not entitled to", record)
    bad = scanner_errors(pol)
    if bad:
        return deny(503, "the gateway's scanner settings are not valid (" + ", ".join(bad) + "); "
                         "nothing was sent to the model", record)
    blocked, findings = scan_prompt(body, pol)       # may redact the body
    if findings:
        record["findings"] = findings                # types and counts only, never the text
    if blocked:
        return deny(403, "the prompt contains a secret (" + ", ".join(blocked) + "); it was not "
                         "sent to the model", record)
    if LOG_PROMPTS:
        record["prompt"] = prompt_text(body)         # after redaction

    # Allowed: forward to the model runtime, streaming the answer back unchanged.
    headers = upstream_headers({"Content-Type": "application/json"})
    upstream = await request.app["http"].post(f"{UPSTREAM}{request.path[len('/v1'):]}",
                                              data=json.dumps(body), headers=headers)
    if upstream.status in (401, 403):
        # The model server refused the gateway itself (missing or wrong UPSTREAM_API_KEY).
        # Do not pass that on as if the user's token were the problem.
        upstream.release()
        return deny(502, "the model server refused the gateway's key", record)
    resp = web.StreamResponse(status=upstream.status, headers={
        "Content-Type": upstream.headers.get("Content-Type", "application/json")})
    await resp.prepare(request)
    try:
        async for chunk in upstream.content.iter_any():
            await resp.write(chunk)
    finally:
        upstream.release()
    record.update(decision="allow", status=upstream.status,
                  stream=bool(body.get("stream")), ms=int((time.monotonic() - started) * 1000))
    audit(record)
    await resp.write_eof()
    return resp


async def exchange(http, subject_token, tool):
    """RFC 8693 standard token exchange at Keycloak: user token in, tool-only token out.

    'scope' asks for the tool's optional client scope (it carries the tool's audience
    mapper); 'audience' then filters the new token down to that tool alone. Keycloak caps
    the new token's lifetime at the subject token's expiry.
    """
    form = {
        "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
        "client_id": AUDIENCE,
        "client_secret": CLIENT_SECRET,
        "subject_token": subject_token,
        "subject_token_type": "urn:ietf:params:oauth:token-type:access_token",
        "requested_token_type": "urn:ietf:params:oauth:token-type:access_token",
        "audience": tool["audience"],
        "scope": tool["scope"],
    }
    async with http.post(TOKEN_URL, data=form) as r:
        body = await r.json(content_type=None)
        if r.status != 200 or "access_token" not in body:
            return None, f"token exchange refused by Keycloak ({r.status} {body.get('error', '')})"
        return body["access_token"], None


async def tool_call(request):
    """Call a tool on the user's behalf with a narrowed, exchanged token."""
    started = time.monotonic()
    name = request.match_info["name"]
    corr = str(uuid.uuid4())
    record = {"path": request.path, "tool": name, "correlation_id": corr}
    claims, why = await verify(request)
    record.update(who(claims))
    if not claims:
        return deny(401, f"a valid Keycloak token is required ({why})", record)
    record["subject_jti"] = claims.get("jti")
    refused = agent_check(claims)
    if refused:
        return deny(*refused, record)
    if claims.get("act"):   # Keycloak's standard exchange refuses subject tokens with act
        return deny(403, "agents cannot call tools through the gateway yet (no second delegation hop)", record)
    tool = policy().get("tools", {}).get(name) if TOOL_RE.match(name) else None
    if not tool:
        return deny(403, f"tool '{name}' is not in the policy", record)
    if not allows(tool, roles_of(claims)):
        return deny(403, f"user '{record['user']}' may not use tool '{name}'", record)
    try:
        body = await request.json()
    except Exception:
        return deny(400, "request body is not JSON", record)
    if not CLIENT_SECRET:
        return deny(503, "gateway has no client secret, delegation is not configured", record)

    token, why = await exchange(request.app["http"], bearer(request)[1], tool)
    if not token:
        return deny(502, why, record)
    # Record what was actually delegated (read from the token Keycloak issued).
    d = jwt.decode(token, options={"verify_signature": False})
    record["delegated"] = {"jti": d.get("jti"), "aud": d.get("aud"), "scope": d.get("scope"),
                           "azp": d.get("azp"), "expires_in": int(d.get("exp", 0) - time.time())}
    async with request.app["http"].post(
            tool["url"], json=body,
            headers={"Authorization": f"Bearer {token}", "X-Correlation-Id": corr}) as r:
        result = await r.json(content_type=None)
        status = r.status
    record.update(decision="allow" if status < 400 else "tool_refused", status=status,
                  ms=int((time.monotonic() - started) * 1000))
    audit(record)
    return web.json_response(result, status=status, headers={"X-Correlation-Id": corr})


async def health(request):
    return web.json_response({"ok": True, "issuer": ISSUER, "audience": AUDIENCE,
                              "delegation": bool(CLIENT_SECRET), "token_check": TOKEN_CHECK})


async def startup(app):
    app["http"] = ClientSession(timeout=ClientTimeout(total=None, sock_read=600))
    policy()
    os.makedirs(os.path.dirname(AUDIT_FILE), exist_ok=True)


async def cleanup(app):
    await app["http"].close()


def main():
    app = web.Application(client_max_size=32 * 1024 * 1024)
    app.on_startup.append(startup)
    app.on_cleanup.append(cleanup)
    app.router.add_get("/healthz", health)
    app.router.add_get("/v1/models", list_models)
    for p in ("/v1/chat/completions", "/v1/completions", "/v1/embeddings"):
        app.router.add_post(p, inference)
    app.router.add_post("/v1/tools/{name}", tool_call)
    web.run_app(app, host="0.0.0.0", port=int(os.environ.get("GATEWAY_PORT", "8080")), access_log=None)


if __name__ == "__main__":
    main()
