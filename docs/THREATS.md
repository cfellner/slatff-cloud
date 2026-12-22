# Threats and open issues

Security review of the whole setup, 26 Nov 2026 (repo, scripts, live realm settings, git
history). SLATFF.Cloud is a proof of concept. This page lists what is open, not only what works.

## Fixed by `scripts/harden.sh`

| # | Issue | Fix |
|---|---|---|
| 1 | Realm master: brute-force protection off; only the temporary bootstrap admin, password only | Brute-force protection on (10 failures). Personal admin with authenticator app (TOTP) required |
| 2 | Realm slatff: `admin-cli` allows the password grant, so a password can be tried at the token endpoint without the login page, passkey or MFA | Password grant off on `admin-cli` in slatff |
| 3 | Realm slatff: no password policy; brute-force threshold 30 | Policy: 12+ characters, not user name or email, not one of the last 3. Threshold 10 |
| 4 | Through the Cloudflare tunnel only `/admin` was blocked; the master realm sign-in and token endpoint were reachable | Caddy blocks `/realms/master` for tunnel requests too |
| 6 | Test client `rogue-agent` (secret, token exchange, full scope) always enabled | Disabled; step 10 enables it for its run only |

## Open: before production or wider use

| # | Issue | Next step |
|---|---|---|
| 1b | Scripts still sign in as the temporary bootstrap `admin` (password in the Keycloak container environment) | Service-account client in master for the scripts, then delete the bootstrap admin |
| 5 | Floating image tags (`curlimages/curl:latest`, `python:3.12-slim`, `caddy:2`); GitHub Actions on tags; pip version ranges | Pin by digest or exact version; Dependabot after going public. 12 Dec 2026: Open WebUI, Ollama and cloudflared set to exact versions, Dependabot file added, CI checks that every image tag exists. Open: digests, the Jitsi adapter, the curl helper image, Actions by commit |
| 7 | Keycloak runs with `start-dev` (development mode) | Switch to `start` (production mode) and test all steps again |
| 8 | Bearer tokens remain: Open WebUI to gateway, agent tokens (120 s). DPoP only for the IDE bridge | DPoP for the agent; Open WebUI cannot send DPoP |
| 9 | Keys are Keychain items, not in the Secure Enclave: bridge local key, bridge DPoP key, agent key. Created with `/usr/bin/security`, so any process running as the user can read them without a prompt (`security find-generic-password -w`). DPoP therefore protects a token that leaves the computer, not against malware on it | Non-extractable keys through the Security framework, ideally in the Secure Enclave (needs a small native helper); MDM-deployed agent keys. 12 Dec 2026: optional Secure Enclave key for the bridge's DPoP key (`bridge.py hardware-key enable`, [IDE-BRIDGE.md](IDE-BRIDGE.md)), run live on one Mac on 12 Dec 2026 with Keycloak and Xcode ([TESTING.md](TESTING.md)). Local key and agent key unchanged |
| 10 | Database dumps in `backups/` are unencrypted and contain realm signing keys, client secrets, password hashes (file mode 600, not in git) | Keep one, encrypted; delete the rest |
| 11 | Cloudflare API token in `.env` | Scope it to DNS edit on the one zone |
| 12 | Ollama can be called directly by any process or container on the Mac, bypassing the gateway | Test "port 11434 not reachable from a second device"; run the model where only the gateway reaches it. Experimental (28 Nov 2026): model server with a key in a container without a port, [MODEL-GATEWAY.md](MODEL-GATEWAY.md#locked-model-experimental); run live, closed once Ollama is stopped |
| 13 | One Docker network: every container reaches Keycloak's internal port, kb-tool and notes-api | Separate networks per tier |
| 14 | Preview and experimental Keycloak features and an own Java extension in the same realm | Separate realm or instance for experiments |
| 15 | Audit log is local JSON lines, not tamper-evident, no retention | Ship to append-only storage; hash chain |
| 16 | Labels fail open: only exact uppercase `CLASSIFICATION:` markers are checked | Enforce access at retrieval; treat labels as a second line |
| 17 | No rate limit at the gateway; model list answered without a token | Rate limit per user; token for the model list from the IDE path |
| 18 | Issued tokens cannot be revoked early (bridge 5 min, agent 120 s); no Shared Signals / CAEP | Shorter lifetimes where possible; SSF when Keycloak's transmitter is usable |
| 19 | Step 11: the id host must be public for Apple (sign-in page and token endpoint on the internet) | Tunnel for the id host only; admin console and realm master stay blocked; passkeys or OTP for users |
| 20 | Step 11: Keycloak SSF is experimental; Apple uses the older SSE CAEP profile | Watch Keycloak releases; re-test after upgrades |
| 21 | Step 11: the University of Oslo Keycloak extension (GPL, third party) runs inside Keycloak; Weblogin SSO is built locally | Verified download (checksum, signature, signer key); review release notes before upgrading |
| 22 | Step 11: Platform SSO registration without a registration token; device identifiers in attestation | Registration token or serial check for production |
| 23 | Open WebUI keeps its own sign-in for 4 weeks by default. Seen 5 Dec 2026: the workspace opened a week after sign-in without asking Keycloak, old chats visible; the gateway refused the model request (no Keycloak token) | `JWT_EXPIRES_IN` set to 10 h in docker-compose.yml for new installations; existing ones change it in the admin panel (Admin, System, Authentication; done on the test stack 5 Dec 2026). That the workspace asks Keycloak again after 10 h is not verified yet. Chats stored in Open WebUI stay readable for as long as its own sign-in lasts |

### IDE bridge review (11 Dec 2026)

Found in a review of `ide-bridge/bridge.py`. Fixed in code. Confirmed so far: the `security -i` path (macOS job in CI and one Mac, 12 Dec 2026). The other Mac checks are open in [TESTING.md](TESTING.md):

| Finding | Change |
|---|---|
| Keychain read on every IDE request, health check and keep-alive tick (pattern of credential theft; XProtect logged behavioural detections on the test Mac, link to the bridge likely but not proven) | Secrets kept in memory; the store is read at start, after a change by another bridge command, when a refresh is due and when it fails |
| Secrets on the `security` command line (readable with `ps`): refresh token, local key, DPoP private key, agent key | Passed on standard input (`security -i`); fallback with a warning |
| Local key in the log when the IDE uses the `/k/<key>/` address | Redacted to `/k/***/` |
| Jamf install script carried an older `bridge.py` | `make-mdm-files.py --check` compares the embedded copy |
| `/healthz` named the signed-in user without the key; any `Host` header accepted (DNS rebinding) | User name only with the key; other `Host` headers refused |
| `agent install` without the Command Line Tools: install dialog at every start | Refused; the agent restarts after a crash only |
| Uninstall left settings, log and three Keychain items | `bridge.py uninstall --all` |

Since 12 Dec 2026 the DPoP key can live in the Secure Enclave (optional, row 9). Still open from the same review: the software key stays the default; hand-written RSA for that default key (not production cryptography, [PASSKEYS-DPOP.md](PASSKEYS-DPOP.md)); port 443 published on all addresses during a demo (`PUBLISH_IP`, [NETWORK.md](NETWORK.md)).

## Cryptography (added 3 Dec 2026)

The wider picture (standards, identity and SaaS scenarios, AI governance, sovereignty, privacy):
[POST-QUANTUM.md](POST-QUANTUM.md).

On 2 Dec 2026 NSA, CISA and ONCD said that AI companies had disclosed discoveries affecting some
cryptography in use, called it no immediate and widespread threat and advised moving to
post-quantum cryptography (joint statement of 2 Dec 2026, published on cisa.gov). No break of
RSA or elliptic curves has been published. What this PoC uses:

| Where | Algorithm | Kind | What can be done here |
|---|---|---|---|
| TLS key exchange at Caddy | Hybrid X25519MLKEM768 if Caddy and the client both offer it | Post-quantum hybrid | Negotiated in the live check of 5 Dec 2026 (`scripts/mac-crypto-check.sh`, Caddy 2.11.9). Clients that do not offer it still get a classical exchange |
| TLS certificate | Let's Encrypt; key type by `TLS_KEY_TYPE` (Caddy's default P-256; P-384 on the test stack since 5 Dec 2026). RSA 2048 in local mode | Classical | `scripts/mac-cert-key.sh p384` (or `rsa4096`) sets `TLS_KEY_TYPE` and requests new certificates. Run live 5 Dec 2026 (P-384); the rollback path has not been exercised. Post-quantum certificates wait on public CAs and browsers |
| Keycloak tokens | RS256, RSA 2048 | Classical | Three steps that need no new algorithm: see "Tokens without waiting for new signatures" below. Keycloak 26.8 cannot sign with ML-DSA |
| Agent key | RSA 2048, RS256 | Classical | New key: delete the stored key, run step 10 again |
| Passkeys | P-256, ES256 | Classical, and a 256-bit curve | Set by devices and browsers (WebAuthn) |
| DPoP key of the IDE bridge | Default: RSA 2048, RS256 (software key). Optional: P-256, ES256 in the Secure Enclave | Classical | P-256 is the key type the helper uses in the Secure Enclave; other key types were not looked at. The hardware-bound key therefore sits on a 256-bit curve |
| Model fingerprint | SHA-256 | Hash | Not part of this warning |

- Recorded traffic that is decrypted later is the part a deployment can address today: the key
  exchange. Signatures can only be forged once an attack exists, and then every OpenID Connect
  deployment has the same problem.
- The gateway and the tools accept RS256, PS256, ES256, ES384 and ES512 (`TOKEN_ALGS`), so the
  realm can change algorithm without a code change.
- 256-bit curves (P-256, Ed25519) are the weakest point by the published reading of the US
  guidance, which names RSA 3072 and P-384 as stopgaps. So the realm key stays RSA and is not
  moved to ES256 or EdDSA. Passkeys here use P-256, and so does the optional Secure Enclave key of the IDE bridge.
- An ML-DSA signature is 2,420, 3,309 or 4,627 bytes depending on the parameter set (FIPS 204). In a token that is about 3.2 KB to 6.2 KB for the signature alone. Header size limits at Caddy,
  Open WebUI and the gateway are untested with tokens of that size.
- Changing to another classical algorithm is not a fix. It is practice for the day a
  post-quantum signature is available in Keycloak and in the token libraries.

### Tokens without waiting for new signatures (added 4 Dec 2026)

A recorded connection can be decrypted later. A token cannot be forged later: it has expired.
Forging needs the realm's private key while that key is still in use. So for signatures the
question is how long a key lives and who has to trust the signature at all.

| Token | How it arrives | What protects it without a new algorithm |
|---|---|---|
| ID token at sign-in (Open WebUI, Nextcloud, agent console) | Straight from Keycloak's token endpoint | The TLS connection. OpenID Connect Core [3.1.3.7](https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation), item 6, lets a client use TLS server validation in place of the signature check for a token fetched this way. Whether each client here does so is not checked |
| Access token at the gateway and the tools | Handed on by the app or the agent | Signature (default), or introspection: the gateway asks Keycloak ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#token-check-by-introspection-experimental)) |
| Agent's client assertion, DPoP proof | Signed by the client | Signature only. Short-lived (50 s, 60 s) |

Chosen:

1. Hybrid key exchange at Caddy, so every connection to Keycloak and the gateway is covered
   (`scripts/mac-crypto-check.sh`).
2. Short key life: `bash scripts/kc-rotate-keys.sh RS256 3072` on a schedule. A key that signs
   for a day is a smaller target than one that signs for years. Reduces exposure; no guarantee,
   since the speed of an unpublished attack is unknown. Old key providers stay in the realm and
   have to be removed by hand. Not run yet.
3. `TOKEN_CHECK=introspect` at the gateway. No trust rests on the token's signature, and an
   ended session is noticed within the cache time (closes item 18 for the gateway). Costs one
   call to Keycloak per token every 30 s, and the gateway refuses everything (503) while
   Keycloak is unreachable. The tools (kb-tool, notes-api) still check signatures.

Not chosen:

- Reference tokens (the app holds a random value, the gateway fetches the real token): the
  gateway would then also be covered by the TLS rule above, but every client changes. Too large
  for this PoC.
- Symmetric signatures (HMAC): not affected by the warning, but every service that verifies
  would hold the secret that also signs.
- Moving to ES256 or EdDSA: 256-bit curves are the weaker side of the guidance.

A gateway with a protected connection is a boundary, not end-to-end protection: internal hops,
libraries and stored data need their own check (the same point is made for commercial identity
gateways, for example [Ping Identity, 15 Sep 2026](https://www.pingidentity.com/en-us/docs/blogs/identity-gateway-post-quantum-cryptography)).
Here: containers reach Keycloak through Caddy; whether their TLS libraries offer the hybrid key
exchange is not checked.

Keycloak upstream (checked 3 Dec 2026):

| Topic | Where | State |
|---|---|---|
| Overall plan | [keycloak#43690](https://github.com/keycloak/keycloak/issues/43690) | Open |
| ML-DSA for tokens | [RFC 9964](https://www.rfc-editor.org/info/rfc9964) names the algorithms | Not in 26.8.2. Reported as partly merged on the development branch ([Phase Two, 3 Dec 2026](https://phasetwo.io/blog/keycloak-post-quantum-nsa-advisory/)); not verified here |
| Passkeys with ML-DSA | [keycloak#50084](https://github.com/keycloak/keycloak/issues/50084) | Open. Waits on browsers and authenticators |
| Hybrid key exchange in Keycloak's own TLS | [JEP 527](https://openjdk.org/jeps/527), [RFC 10024](https://www.rfc-editor.org/info/rfc10024) | Comes from the JDK. Here Caddy ends TLS; Keycloak speaks plain HTTP inside the Docker network |

Possible experiment: a Keycloak nightly with the ML-DSA key provider in a separate test realm,
once token signing is merged. The gateway's token library (PyJWT) would need ML-DSA too; not checked.

## Checked and fine

- Git history: no private keys, tokens, secrets, LAN addresses or real host names.
- 12 Dec 2026: GitHub secret scanning reports no secrets. CodeQL (default setup) runs on every change; its two findings so far are closed (one in a test stand-in, dismissed; one missing TLS minimum version, fixed). A clean scan is one layer, not proof.
- `.env` and `backups/` are mode 600 and ignored by git; secrets are generated randomly.
- Keycloak 26.8.3 is the version set in `.env.example` ([release notes](https://www.keycloak.org/2026/12/keycloak-2683-released), 15 Dec 2026).
  It fixes, among others, a bypass in passwordless WebAuthn sign-in and an account takeover specific to 26.8.2.
  The live steps in [TESTING.md](TESTING.md) ran on 26.8.2 and have not been re-run on 26.8.3.
  Keycloak lists most CVEs in release notes, not in GitHub advisories: watch the release notes.
- [CVE-2026-97846](https://access.redhat.com/security/cve/CVE-2026-97846) (standard token exchange drops mTLS binding) needs mTLS-bound clients; none here.
- Only port 443 (Caddy) and, with the meet profile, 10000/udp (Jitsi) are published.
