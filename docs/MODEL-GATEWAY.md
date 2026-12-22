# Model gateway (step 3)

Sits between Open WebUI (or the IDE bridge) and the model. Checks the user's own Keycloak token
on every request, applies policy, writes an audit line. The decision no longer depends on the
chat application being configured correctly.

```
Open WebUI --(user token)--> model gateway --> Ollama
                              token: signature, issuer, audience model-gateway, expiry
                              policy: model by role, document label by role
                              audit: one JSON line per decision
```

## Configuration

| Setting | Value |
|---|---|
| Open WebUI connection | `OPENAI_API_BASE_URLS=http://model-gateway:8080/v1`, auth type `system_oauth` (forwards the user token), `ENABLE_OLLAMA_API=false` |
| Keycloak | audience mapper `model-gateway` on client `open-webui` |
| Policy | `model-gateway/policy.json`: `models`, `labels`, `tools` by realm role, `agents`; reloaded on change; unknown labels refused |
| Labels | text markers `CLASSIFICATION: <LABEL>` in the prompt (for example from retrieved documents) |
| Audit | volume `gateway-audit`, `/audit/audit.jsonl`; prompt text only if `GATEWAY_AUDIT_LOG_PROMPTS=true`. Known gap: no line is written if the file cannot be written or the connection drops mid-answer |
| Model list | `GET /v1/models` without token returns the catalogue; with a token, filtered by role |

Show recent decisions: `bash scripts/show-audit.sh`.

## Run and test

```sh
bash scripts/mac-step3.sh     # Keycloak settings, gateway, live tests, fresh Open WebUI
bash model-gateway/tests/run.sh   # offline, fake Keycloak and model, in CI
```

Live result, 23 Nov 2026: permitted request 200; BOARD-ONLY for ai-user 403; model outside
policy 403; no token 401. Audit shows real users (carol, alice).

## Locked model (experimental)

Status: experimental. Container mode run live 28 Nov 2026, all checks
passed, also with the model as a named file that a separate step downloads
([TESTING.md](TESTING.md#model-gateway)). Native mode not run. Ollama must be stopped separately, or its open port remains.

Ollama answers any process on the machine, so the gateway can be bypassed. A model server that
requires a key closes that: the gateway holds the key, nobody else does.

Run `bash scripts/mac-locked-model.sh`. It creates the key, starts the model server,
points the gateway at it and tests both paths. `revert` as argument undoes it.

| Mode | Model server | Reachable from |
|---|---|---|
| container (default) | llama.cpp in Docker (`--profile llama-container`), CPU only | The Docker network only; no port on the Mac |
| native (`LOCKED_MODEL_MODE=native`) | `llama-server` on the Mac, with GPU | The Mac itself, port 11436 (11435 is the IDE bridge) |

In both modes the model server refuses requests without the key. The script uses one model,
`llama3.2:1b`; the 3b model of the agent demo is not available while the lock is on.

| Case | Result |
|---|---|
| Call to the model without the key, or with a user's token | 401 from the model server |
| Call through the gateway | Gateway adds the key after its own checks; the user's token is never sent to the model |
| Gateway holds a wrong key | 502 "the model server refused the gateway's key", audited |

The `--alias` must match a model name in `policy.json`. The key is a shared secret in `.env`
and in the model server's start command: it stops other processes, not an administrator of
the machine.

## Model fingerprint (experimental)

With `MODEL_LOCK_REQUIRED=true` the gateway serves a model only if its file matches the SHA-256
pinned in `model-gateway/models.lock.json`. The fingerprint goes into the audit line.

| Case | Result |
|---|---|
| File matches | Served; audit has `model_sha256` |
| File changed or missing | 503, "does not match its pinned fingerprint" or "is missing" |
| Model has no pinned fingerprint | 503 |

Works in the container mode of the locked model, where the gateway can read the model file
(`scripts/mac-locked-model.sh` turns it on). Not with Ollama or native mode. The pinned value
for Llama 3.2 1B was read from the model's Hugging Face page on 28 Nov 2026 and matched in the live
run of the same day. A fingerprint proves the file is the one that was pinned, not that
the model is safe.

## Prompt scanner (experimental)

Off unless `policy.json` has a `scanners` entry:

```json
"scanners": {"secrets": "block", "personal_data": "redact"}
```

| Group | Finds | Actions |
|---|---|---|
| `secrets` | Private key blocks, AWS access keys, GitHub and Slack tokens, JWTs | `block`: 403, nothing sent to the model |
| `personal_data` | Email addresses, payment card numbers (Luhn check), IBANs (checksum) | `redact`: replaced by `[REDACTED:type]` before the model sees it |

`report` only records. The audit line gets `findings` with types and counts, never the text.
Pattern matching only: it misses secrets without a known shape and does not detect prompt
injection. Input only; model output is not scanned. Tool calls are not scanned.

Text is read from `messages`, `prompt` and `input` (text or a list of texts). A request with
these fields in another form, for example token numbers, is refused with 400. A scanner name
or action that is not in the table refuses every request with 503 until it is fixed.

## Passkey required for a model (experimental)

```json
"models": {"llama3.2:3b": {"roles": ["ai-user"], "passkey": true}},
"authentication": {"passkey_amr": ["passkey"]}
```

The gateway reads the token's `amr` claim (and `acr` if `passkey_acr` is set) and refuses the
model with 403 unless the sign-in counts as a passkey. Every audit line now shows `amr` and
`acr` when the token has them. Keycloak side: `scripts/kc-apply-passkey-amr.sh` adds the `amr`
mapper. Open: whether Keycloak tells a passkey from a password when both sit in the same
sign-in step, and whether the claim survives the token exchange for an agent. Not run live.

## Limits

- Ollama on the host accepts any request from the same machine, including containers via
  `host.docker.internal:11434`. The gateway protects the path users take, not the host.
  To close it, use a model server with a key: see Locked model above (experimental).
- Labels are text markers. Unlabelled content is not checked.
- Role changes apply with the next token (5 min default), not instantly.
- Trusts Keycloak signing keys fetched over HTTPS.
- A minimal gateway written for this PoC, about 700 lines of Python. Maintained gateways cover
  the same checks and more: [agentgateway](https://agentgateway.dev) (open source) and
  [LiteLLM](https://docs.litellm.ai) (SSO and audit logs in its paid Enterprise edition). See
  [README, Related projects](../README.md#related-projects).

## Planned: auto-routing (not built)

An `auto` model that picks the cheapest sufficient model:

1. Only models the user's roles allow.
2. Labels that must stay local (for example BOARD-ONLY) allow only local models.
3. Cheapest model expected to handle the request (rules first: prompt length, documents, task type).
4. Choice, candidates and reason in the audit line.

Cost per model in policy.json; optional monthly budget per group. Identity and labels always
come before cost.

Prediction, in stages: log metadata per request (task type, tokens, latency, model; no prompt
text) → rule-based tiers → outcome signals (ratings, regenerations, shadow evaluation) → small
classifier per task type with a confidence threshold. Pays off once a paid cloud model sits
next to the local ones.

## Token check by introspection (experimental)

Experimental. Run live 5 Dec 2026 with a client token and
with the agent (`scripts/mac-introspect-check.sh`); DPoP tokens are open, see [TESTING.md](TESTING.md).

Default: the gateway verifies a token's signature with Keycloak's public key. With
`TOKEN_CHECK=introspect` in `.env` it asks Keycloak instead (RFC 7662, the realm's
`/protocol/openid-connect/token/introspect`), as client `model-gateway` with
`GATEWAY_CLIENT_SECRET`. Why: [THREATS.md](THREATS.md), cryptography.

| | Signature | Introspection |
|---|---|---|
| Trust rests on | The token's signature algorithm | The TLS connection to Keycloak and the client secret |
| Session ended at Keycloak | Token works until it expires | Refused within `INTROSPECT_CACHE_S` (default 30 s) |
| Keycloak unreachable | Tokens still verify (cached keys) | Everything refused, 503 |
| Cost | None | One call per token per cache period |

Issuer, audience, subject and expiry are still checked here, from Keycloak's answer. Policy,
DPoP, agent checks and audit are unchanged. `/healthz` shows `token_check`. A token signed with
another key is refused because Keycloak says it is not active.

Keycloak's answer for an exchanged agent token carries `act` (seen live 5 Dec 2026). Open: its
answer for a DPoP-bound token (is `cnf` in it), which the DPoP check needs.

Next: [DELEGATION.md](DELEGATION.md).
