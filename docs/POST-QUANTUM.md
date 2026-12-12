# Post-quantum: where this PoC stands (experimental)

Experimental. Written 4 Dec 2026 after the joint statement by NSA, CISA and
ONCD of 2 Dec 2026. Analysis, offline tests and two live checks (5 Dec 2026); the rest is open
in [TESTING.md](TESTING.md).
What this repository uses, algorithm by algorithm: [THREATS.md](THREATS.md), cryptography.

## Two different risks

| Risk | Needs | Affects | Lever today |
|---|---|---|---|
| Recorded now, decrypted later | A recording today, a break at any later time | Everything sent over a connection: prompts, answers, tokens, directory data | Hybrid key exchange (ML-KEM with a classical curve) on every hop |
| Forged signature | A break while the key is still trusted | Tokens, certificates, passkeys, signed logs | Short key life, fewer parties that rely on the signature, readiness to change algorithm |

## Standards and products (checked 4 Dec 2026)

| Area | State | Source |
|---|---|---|
| Key exchange | ML-KEM, FIPS 203. Hybrid group in TLS 1.3 available in current Go (Caddy) and JDK 27 | [NIST](https://csrc.nist.gov/projects/post-quantum-cryptography/post-quantum-cryptography-standardization), [JEP 527](https://openjdk.org/jeps/527) |
| Signatures | ML-DSA, FIPS 204. Names for JWT and for passkeys in RFC 9964 (2026) | [RFC 9964](https://www.rfc-editor.org/info/rfc9964) |
| Token encryption (JWE) | No post-quantum standard | |
| OpenID Connect guidance | TLS first; shorter rotation for classical keys; move clients one by one to ML-DSA; libraries must skip unknown key types; mind token size | [OpenID Foundation, Sep 2026](https://openid.net/post-quantum-openid-connect/) |
| ID token from the token endpoint | TLS server validation may replace the signature check | [OpenID Connect Core 3.1.3.7](https://openid.net/specs/openid-connect-core-1_0.html#IDTokenValidation), item 6 |
| Keycloak | No ML-DSA signing in 26.8.2. Tracked in [keycloak#43690](https://github.com/keycloak/keycloak/issues/43690); passkeys in [keycloak#50084](https://github.com/keycloak/keycloak/issues/50084) | |
| Passkeys | ML-DSA recommended for servers in FIDO CTAP 2.3 server requirements. No platform passkey from Apple, Google or Microsoft uses it; hardware keys need new hardware | Vendor and community reports, not verified here |
| SAML | Research only ([Müller, Oupický 2024](https://eprint.iacr.org/2024/828)). No product support found | |

## Europe first

The PoC is aimed at European organisations. The algorithms are the same everywhere (NIST's);
the rules around them are not. Checked 4 Dec 2026; read the originals before relying on this.

| | Hybrid (classical plus post-quantum) | Algorithms named | Dates |
|---|---|---|---|
| EU, coordinated roadmap (NIS Cooperation Group, June 2025) | Left to national guidance | Not specified | Start and national plans by end of 2026; high-risk use cases by end of 2030; the rest as far as possible by 2035 |
| Germany, BSI TR-02102-1 (2026-01) | Recommended for key agreement and for signatures | ML-KEM-768/1024, FrodoKEM; ML-DSA-65/87, SLH-DSA. A separate BSI note (Sep 2026) advises against Classic McEliece in new projects | Classical key agreement alone until 2031, classical signatures alone until end of 2035 (as reported) |
| France, ANSSI | Required for products with a long-term security claim (as reported) | ML-KEM, FrodoKEM; ML-DSA | From 2027 no certification of security products without post-quantum cryptography (as reported) |
| UK, NCSC (March 2025) | Prefers one move to post-quantum only (as reported) | ML-KEM, ML-DSA | Discovery by 2028, priority systems by 2031, all by 2035 |
| US, CNSA 2.0 (national security systems) | Not used | ML-KEM-1024, ML-DSA-87 | New acquisitions from 2027 |

Sources: [EU roadmap](https://digital-strategy.ec.europa.eu/en/library/coordinated-implementation-roadmap-transition-post-quantum-cryptography),
[BSI TR-02102-1](https://www.bsi.bund.de/SharedDocs/Downloads/EN/BSI/Publications/TechGuidelines/TG02102/BSI-TR-02102-1.pdf),
[NCSC timelines](https://www.ncsc.gov.uk/guidance/pqc-migration-timelines). "As reported": taken from
secondary sources, not read in the original.

What follows for this PoC:

| Topic | European reading | Here |
|---|---|---|
| Key exchange | Hybrid, ML-KEM-768 or higher | X25519MLKEM768 at Caddy is a hybrid with ML-KEM-768, negotiated in the live check of 5 Dec 2026. Fits. Whether BSI's TLS guideline (TR-02102-2) names this group is not checked |
| Token signatures, later | ML-DSA-65 or -87, combined with a classical signature | Guidance written for OpenID Connect uses ML-DSA-44 as its example. For Europe plan for ML-DSA-65. A combined (composite) signature for JWT is an IETF draft, not a standard |
| Until then | Classical signatures alone are acceptable for now, with end dates | RSA stays; rotation and introspection as described in THREATS.md |
| Passkeys | Same end dates apply to P-256 | Set by devices and browsers; no date announced |
| Who is bound | Public administration and critical infrastructure first; NIS2 entities through risk management | An organisation outside those groups is not addressed directly. Its customers and auditors may ask |
| Evidence | The EU roadmap starts with an inventory of cryptography | The algorithm table in THREATS.md is that inventory for this stack |

## Identity and SaaS access scenarios

| Scenario | Trust rests on | Risk | In this PoC |
|---|---|---|---|
| Sign-in to apps with OpenID Connect | Signed tokens over TLS | Forgery | Yes. Hybrid key exchange at Caddy confirmed 5 Dec 2026; ID tokens come from the token endpoint |
| Sign-in to apps with SAML | Signed XML passed through the browser, so the TLS rule above does not help | Forgery | Not used. Prefer OpenID Connect where an app offers both |
| Provisioning (SCIM) | TLS and a long-lived bearer token | Recording: directory data and the token | Not covered |
| Access token at an API or gateway | Signature, or introspection | Forgery | Yes. `TOKEN_CHECK=introspect` ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#token-check-by-introspection-experimental)) |
| Agent acting for a user | Exchanged token, agent's key | Forgery | Yes. Agent key RSA 2048; tokens 120 s |
| App-to-app | Signed grant and tokens | Forgery | Yes (step 8), classical |
| Session signals (Shared Signals) | Signed event tokens | Forgery | Step 11, classical |
| Device: Platform SSO, passkeys, MDM certificates | P-256 keys in hardware, certificates | Forgery | Set by Apple and the CA. The IDE bridge's optional Secure Enclave key is P-256 as well |

## AI access governance

- Prompts and answers are the content worth recording. The path browser to Caddy can use the
  hybrid key exchange. Inside the Docker network the gateway speaks plain HTTP to Ollama and to
  the tools: nothing to record from outside the machine, and no protection inside it.
- The audit log is the evidence. It is a local file without signature or hash chain
  ([THREATS.md](THREATS.md), item 15). A hash chain would rest on SHA-256, which the warning does
  not concern; a signed log would need a signature that lasts as long as the evidence must.
- A token carries who asked and which agent acted. With introspection that statement
  comes from Keycloak over TLS for every request, not from a signature the gateway trusts.
- The model fingerprint is a SHA-256 hash. A signed model (Sigstore) would add a classical
  signature again.

## Sovereignty

- Self-hosted means the timetable is yours: key lengths, rotation, the switch to introspection
  and later to ML-DSA do not wait for a provider. It also means the work is yours.
- Dependencies remain: Keycloak, Caddy and Go, the JDK, the token library and, for certificates,
  a public CA. In the default mode DNS and the optional tunnel run through Cloudflare, which then
  sees connection metadata; local mode ([LOCAL.md](LOCAL.md)) has neither.
- The algorithms are US standards (NIST). European guidance adds its own rules: hybrid use,
  more conservative alternatives, its own dates. See "Europe first" above.
- Realm keys, passkey public keys and the audit log stay on your server. A copy of the Keycloak
  database gives an attacker the passkey public keys, which are otherwise not published: protect
  the backups ([THREATS.md](THREATS.md), item 10).

## Privacy

- Recording now and decrypting later is a privacy problem first: what is exposed is personal
  data with a long life (names, groups, prompts about people).
- Less sent is less to record. Prompt text is not written to the audit log by default; the
  prompt scanner can redact personal data before it reaches the model
  ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#prompt-scanner-experimental)).
- Tokens carry personal data too (name, email, groups). They pass through the browser only as
  a code in the flows used here; ID and access tokens are fetched from the token endpoint.
- Introspection tells Keycloak about every request (which token, when). On one server that is
  no new party; with a hosted identity provider it would be.
- Not legal advice. Whether a given retention period or law requires post-quantum protection
  is not assessed here.

## Tested here

- Live, 5 Dec 2026: Caddy 2.11.9 negotiates X25519MLKEM768 for the id and ai hosts, also when the
  client offers its default list (`scripts/mac-crypto-check.sh`, OpenSSL 3.5.10 as client).
- Live, 5 Dec 2026: certificate key at Caddy changed from P-256 to P-384
  (`scripts/mac-cert-key.sh p384`); sign-in and chat worked afterwards.

Offline, 4 Dec 2026:

- The gateway's token library (PyJWT 2.15.1) skips a key of the new type `AKP` in Keycloak's key
  list and keeps working with the RSA key. It cannot verify ML-DSA signatures.
- Introspection mode: 15 checks in `model-gateway/tests/run.sh`.

## Open

- After the change to P-384: Platform SSO, and the rollback path of `mac-cert-key.sh`. The IDE bridge signed in and Xcode worked on that stack on 12 Dec 2026; the certificate type was not checked again that day.
- Refuse clients that do not offer the hybrid key exchange (opt-in), and see which devices that locks out.
- Containers calling Keycloak through Caddy: do their TLS libraries offer it.
- Key rotation on a schedule, and removal of old keys.
- Introspection: the DPoP claim in Keycloak's answer (client and agent tokens were run live 5 Dec 2026).
- Token size with ML-DSA against header limits at Caddy, Open WebUI and the gateway.
