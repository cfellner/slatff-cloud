# Testing checklist

Ticked = run, with date. Unticked = not verified.

Versions: Keycloak 26.5.7, PostgreSQL 17, Open WebUI v0.13.4, Ollama 0.40.16, Caddy 2.11.9,
Docker 29.9.3 / Compose v5.7.0, macOS 27.3, Apple M5 Max.

## Static

- [x] Realm file parses; scripts pass `bash -n`; `docker compose config` valid with all profiles (20 Nov 2026)

## Network

- [x] Certificates for `id` and `ai` from Let's Encrypt (23 Nov 2026)
- [ ] Names resolve from a second device
- [ ] Trusted certificate on a phone or tablet

## Local mode

Built 28 Nov 2026 ([LOCAL.md](LOCAL.md)). CI checks the certificates, the Compose files and
that Keycloak, the gateway, kb-tool and Open WebUI start and trust the local CA.

- [ ] `bootstrap.sh --local`, hosts line, CA trusted in the macOS keychain
- [ ] Safari and Chrome open `https://ai.slatff.test` without a certificate warning
- [ ] carol and alice sign in and chat; bob is refused; audit shows both by name
- [ ] Removal steps leave no CA in the keychain and no hosts line

## Core

- [x] `bootstrap.sh` writes `.env` (20 Nov 2026)
- [x] `docker compose up -d --build` starts postgres, keycloak, caddy, open-webui (23 Nov 2026)
- [x] Realm imported, placeholders substituted (23 Nov 2026)
- [x] Container reaches native Ollama at `host.docker.internal:11434` (20 Nov 2026)
- [x] User without a role refused at sign-in, no account created (23 Nov 2026)
- [x] Password form and sign-up off (23 Nov 2026)
- [ ] `create-demo-user.sh` sets a working password
- [ ] First sign-in as ai-admin gets admin functions
- [ ] Removing a group refuses the user at next sign-in
- [ ] Sign-out returns to the AI workspace (post-logout URIs added 23 Nov 2026)
- [ ] Sign-in and chat from a second device
- [ ] Port 11434 not reachable from a second device

## Model gateway

- [x] Live token: permitted request answered (23 Nov 2026, 849 ms)
- [x] Live: BOARD-ONLY for ai-user, model outside policy, no token: all refused (23 Nov 2026)
- [x] Open WebUI through the gateway; carol and alice in the audit by name (23 Nov 2026)
- [x] Known gap confirmed: Ollama reachable directly from a container (23 Nov 2026)
- [x] Offline gateway: 7 locked-model checks (model refuses calls without the key and with a user's token; the model never sees a user's token; wrong gateway key gives 502) (28 Nov 2026, branch `experimental/ai-security`)
- [x] Locked model live, container mode (`mac-locked-model.sh`): model server refuses calls without the key and with a wrong key, has no port on the Mac; real chat through the gateway answered (158 ms, CPU); policy and missing-token refusals unchanged (28 Nov 2026, llama.cpp `server` image, Llama 3.2 1B Q4_K_M, branch `experimental/ai-security`)
- [ ] Locked model: Ollama stopped, so no unlocked model server is left on the Mac
- [x] Offline gateway: 23 AI security checks (passkey-only model with no, password and passkey sign-in; scanner blocks an access key and a private key, redacts email, card and IBAN, leaves an invalid card number, multi-part messages, audit without the secret; model fingerprint match, changed, restored, missing, unpinned) (28 Nov 2026, branch `experimental/ai-security`)
- [x] Offline endpoint: 8 checks of `endpoint/compare.py` and the osquery query syntax (28 Nov 2026)
- [x] Model fingerprint live: locked model run repeated with the model as a named file; the gateway hashed the file, it matched the pinned SHA-256 and the audit line carries `model_sha256`; direct calls, policy and missing-token refusals as before (28 Nov 2026 21:20, `mac-locked-model.sh`, branch `experimental/ai-security`)
- [x] Prompt scanner live, by script: plain prompt answered, prompt with a test access key refused (403, names the type only), prompt with an email address answered after redaction; audit has the findings and neither value (28 Nov 2026, `mac-scanner-check.sh`, branch `experimental/ai-security`)
- [ ] Prompt scanner in Open WebUI: a prompt with a test key refused in the chat window
- [ ] Passkey requirement live: `kc-apply-passkey-amr.sh`; audit shows different `amr` for passkey and password; passkey-only model refused after a password sign-in
- [ ] osquery query on a Mac; `compare.py` on its output
- [ ] Santa: block rule and file-access policy on a Mac
- [ ] `mac-garak.sh`: image builds, garak runs through the gateway, report saved
- [ ] Locked model, native mode (`LOCKED_MODEL_MODE=native`, GPU)
- [x] Offline agent network: 24 checks of the Caddy rules (`agents/tests/caddy-rules.sh`: discovery, token endpoint and gateway let through for the agent range; sign-in page, signing keys, admin console, other realm, chat workspace, other gateway paths, meetings, files refused; all let through for other addresses) (28 Nov 2026, Caddy 2.10.2 without the Cloudflare module, branch `experimental/ai-security`)
- [x] Offline agent hand-over: sign-in outside writes the access token only; the agent runs the 20 demo checks with it; no token or kill-switch mode stops it (28 Nov 2026, `agents/tests/run.sh`)
- [x] Offline gateway: 15 checks of the token check by introspection (answer remembered: three requests, one call; no token, expired, other audience and a token signed with another key refused; policy still applies; ended session refused after the cache time while the signature check still accepts it; Keycloak unreachable gives 503 and an audit line) (4 Dec 2026, branch `experimental/ai-security`)
- [x] Offline gateway: 12 checks after the review of 22 Dec 2026 (label and secret in `input` and in a list of prompts refused; input that is not text, a body that is not an object and messages that are not objects refused; a misspelt scanner name refuses the request with 503 and is in the audit log; a misspelt `TOKEN_CHECK` stops the gateway) (22 Dec 2026, `model-gateway/tests/run.sh`, 107 PASS lines)
- [x] Running lab upgraded to Keycloak 26.8.3 with `scripts/mac-upgrade-keycloak.sh`: backup taken, extension rebuilt, restart, seven checks passed (version in the start line, image, both realms answer, signing keys served, extension in the start log, gateway refuses a request without a token) (22 Dec 2026, 21:29)
- [x] Passkey sign-in in a private window and one chat message answered by llama3.2:3b after the upgrade (22 Dec 2026, 21:38). Before that the front door did not answer on port 443 after Docker Desktop had been restarted; `docker compose restart caddy` fixed it
- [x] Gateway rebuilt in the running lab from `main` after the fixes of 22 Dec 2026: refuses a request without a token (401, deny line in the audit), fresh passkey sign-in in a new private window, one chat message answered by llama3.2:3b with an allow line in the audit (user, client, role, model, status 200) (22 Dec 2026, 21:53 to 21:57). The same command also rebuilt the front door (Caddy 2.11.9); both addresses answered after it
- [ ] A request the new gateway code refuses (wrong body shape, scanner setting that is not valid) sent to the running lab; so far offline only
- [ ] Live steps re-run on Keycloak 26.8.3
- [ ] Signing key retired at Keycloak is refused by the gateway within the key-set cache time (300 s)
- [x] Introspection live (`mac-introspect-check.sh`): gateway switched to `TOKEN_CHECK=introspect`; no token refused; a valid token answered, twice (second answer remembered); the token revoked at Keycloak (RFC 7009) still worked right after and was refused after the 30 s cache time with "token not active at the identity provider"; audit shows each decision. One check failed because its made-up token was shorter than the gateway reads as a token; corrected afterwards (5 Dec 2026 13:11, Keycloak 26.8.2, client token of `gateway-selftest`, branch `experimental/ai-security`)
- [x] Introspection live with the agent: gateway confirmed on `introspect`, agent demo run in the container, all 20 checks passed; Keycloak's answer carries `act` (audit: carol, `act` research-agent, allow for llama3.2:3b, deny for llama3.2:1b); the agent alone refused by policy; the user's own token and a tampered token refused as "not active at the identity provider" (5 Dec 2026 13:43, Keycloak 26.8.2)
- [ ] Introspection live, still open: a user's session ended in Keycloak, next chat message refused within 30 s; IDE bridge token still shows `cnf`; the corrected made-up token check
- [ ] Key rotation on a schedule (`kc-rotate-keys.sh RS256 3072` daily for a week): sign-in, IDE bridge, agent unaffected; old key providers removed
- [ ] Network check ([NETWORK-CHECK.md](NETWORK-CHECK.md)): Wireshark 5.0 capture with process names; only Docker on port 11434; browser, IDE bridge and agent on the AI host
- [x] Cryptography check (`mac-crypto-check.sh`): hybrid key exchange X25519MLKEM768 negotiated at Caddy for the id and ai hosts, also as the default offer; certificate key P-256 (Let's Encrypt, signed ecdsa-with-SHA384); realm signs with RS256 (5 Dec 2026, Caddy 2.11.9, OpenSSL 3.5.10 as client, branch `experimental/ai-security`)
- [x] Certificate key at Caddy changed from P-256 to P-384: `mac-cert-key.sh p384` moved the old certificates aside, Let's Encrypt issued new ones for the id and ai hosts within about two minutes (5 Dec 2026, Caddy 2.11.9, branch `experimental/ai-security`)
- [x] Workspace opened a week after sign-in (Open WebUI's own 4-week session, no Keycloak prompt): model request refused by the gateway, "a valid Keycloak token is required (no user token)"; browser accepted the new P-384 certificate (5 Dec 2026, carol, Safari)
- [ ] Open WebUI session limited to 10 h (`JWT_EXPIRES_IN`, or admin panel on an existing installation): after that the workspace sends the user to Keycloak
- [x] After the change to P-384: fresh sign-in through Keycloak as carol and as alice (private window), chat answered by llama3.2:3b through the gateway (5 Dec 2026, Safari)
- [x] Stale workspace session: model refused until the user signed out and in again through Keycloak, then answered (5 Dec 2026, carol)
- [x] Fingerprint control fails closed: a gateway still running with `MODEL_LOCK_REQUIRED=true` and no usable lock file refused with "model 'llama3.2:1b' has no pinned fingerprint" (5 Dec 2026, alice; found by accident after a branch switch, fixed by restarting the gateway)
- [ ] After the change to P-384: IDE bridge and Platform SSO still work; rollback path of `mac-cert-key.sh` (not exercised)
- [ ] Key rotation (`kc-rotate-keys.sh ES384`, then `back RS256`): chat, IDE bridge and agent still work after each
- [x] Agent container live, checks only (`mac-agent-sandbox.sh check`): not root, no capabilities, no new privileges, read-only; no internet; no other container by name; discovery and token endpoint allowed; nine paths refused with 403; chat workspace and Keycloak still answer from the Mac. 24 of 25 passed; the one failure was a wrong expectation in the check (the model list needs no token), corrected afterwards (5 Dec 2026 12:10, Docker Desktop, branch `experimental/ai-security`)
- [x] Agent container: check run again with the corrected script, all 28 lines passed, including "asks for a token before it answers a prompt" (401) (5 Dec 2026 13:04, branch `experimental/ai-security`)
- [ ] Agent container: Ollama's port on the Mac tried by address, not only by name
- [x] Agent container live, full run (`mac-agent-sandbox.sh`): key made in the container and registered next to the Keychain key; sign-in on the Mac as carol, access token handed over through a pipe; all 20 demo checks passed in the container (agent alone refused, user token alone refused, exchange without actor refused, delegated token 120 s with `act`, llama3.2:3b answered, llama3.2:1b refused for the agent, tampered token refused); audit names carol and research-agent (5 Dec 2026 13:05, Keycloak 26.8.2, branch `experimental/ai-security`)
- [ ] Agent container: kill switch while the agent runs in the container (hand-over mode skips it)

## Knowledge demo

- [ ] Same question, different answers for alice and carol
- [ ] Board papers shared with ai-users by mistake: gateway refuses alice

## Delegation (step 5)

- [x] Live: token exchange, tool call 200 with BOARD-ONLY withheld, user token refused at tool, exchanged token refused at gateway, other audience refused, audit chain (25 Nov 2026)
- [ ] As carol: BOARD-ONLY documents returned

## IDE bridge (step 6)

- [x] `mac-step6-ide-bridge.sh`: gateway model list, chat without token 401, tool path not published, device sign-in offered (25 Nov 2026)
- [ ] CI secret store on Windows and Linux
- [x] `bridge.py login` on macOS: device code, consent screen, token in Keychain (25 Nov 2026)
- [x] Xcode 27 (Internet Hosted provider): models listed, requests allowed, audit shows carol, `ide-bridge`, `xcode` (25 Nov 2026)
- [x] Xcode: unknown label (TOP-SECRET) refused by the gateway, message shown in Xcode with the user name (25 Nov 2026)
- [x] Xcode as alice: BOARD-ONLY refused (25 Nov 2026)
- [x] `logout` revokes the session at Keycloak (25 Nov 2026)
- [ ] Visual Studio 2026 (parked: no Windows machine; testers wanted, see IDES.md)
- [ ] Qt Creator (parked: testers wanted, see IDES.md)
- [x] bob (no role): Keycloak device sign-in succeeds, gateway returns an empty model list, Xcode shows "Unable to load models" (25 Nov 2026)
- [x] Session ended in Keycloak (admin console sign-out): bridge detects it within 4 min, Xcode requests refused (25 Nov 2026)
- [x] Offline: `bash ide-bridge/tests/run.sh` passes 40 checks incl. stable key, start without sign-in, managed settings (25 Nov 2026)
- [x] Offline after the review of 11 Dec 2026: 53 checks pass on Linux, new: secret store read 1 to 3 times for about 25 requests, sign-in by another command picked up through the marker file, refused token removed, other `Host` header refused, `/healthz` without the key does not name the user, key in the path not in the request log, `uninstall --all` (11 Dec 2026)
- [x] Keychain path with a stand-in for `security` on Linux: secrets on standard input only, base64 wrapping, old raw values still read (11 Dec 2026)
- [x] On the Mac, `security -i` path: `bridge.py selftest-store` passes without the fallback warning (12 Dec 2026, MacBook Pro; also the macOS job in CI)
- [ ] On the Mac: after `login`, `security find-generic-password -s slatff-ide-bridge -a ide-bridge` shows the item
- [ ] On the Mac: `ps -axww -o command` in a loop during `login` and `key new` shows no secret
- [ ] On the Mac: with `SLATFF_STORE_TRACE=1`, 10 minutes idle plus 20 Xcode requests give about one `store read` per 4 minutes
- [ ] On the Mac: agent installed again, sign-in, restart; no new `XPBehavioralDetection` at login (`log show --last 10m --predicate 'process == "syspolicyd"' | grep XPBehavioralDetection`)
- [ ] On the Mac: `grep -c '/k/' ~/Library/Logs/slatff-ide-bridge.log` for the old log; new requests show `/k/***/`
- [ ] On the Mac: `bridge.py uninstall --all` removes the bridge's Keychain items, the agent, the settings folder and the log
- [ ] `PUBLISH_IP=127.0.0.1`: port 443 on 127.0.0.1 only; sign-in and chat still work through the chosen route
- [ ] `make-mdm-files.py --check` passes after the files were made again; Jamf install with the new script
- [x] Local key unchanged after an agent restart; Xcode kept working without a new key (25 Nov 2026)
- [x] `agent install`: agent running, signed in as carol, Xcode chat answered with llama3.2:3b (25 Nov 2026)
- [ ] Agent still running after logout/login of the Mac user
- [x] After `logout`, Xcode shows "SLATFF bridge: not signed in, or your Keycloak session has ended" (25 Nov 2026)
- [x] After `login`, Xcode works again without restarting the agent (25 Nov 2026)
- [ ] `agent uninstall` removes it; port 11435 free afterwards

## App-to-app access, ID-JAG (step 8)

- [x] Offline: `bash app-to-app/tests/run.sh` (fake IdP and app B, real notes API) (25 Nov 2026)
- [x] CI builds the extension against Keycloak 26.8.2 (PR #3, 25 Nov 2026)
- [x] Keycloak upgrade 26.5 to 26.8.2, database backup taken (25 Nov 2026)
- [x] Steps 5, 6 and 8 re-run on 26.8.2: all PASS (25 Nov 2026, 12:06)
- [x] Extension loaded (Keycloak log names `slatff-id-jag`) (25 Nov 2026)
- [x] Live as alice: ID-JAG issued (typ, aud, client_id, scope narrowed), app B token, notes returned (25 Nov 2026)
- [x] Live refusals: reuse, other client, tampered, untrusted audience, two audiences, access token as subject, resource not allowed, IdP token at notes-api (25 Nov 2026)
- [x] Live as bob: `access_denied` (user does not have role ai-user) (25 Nov 2026)
- [x] Known gap confirmed: Keycloak as app B granted notes.write although the ID-JAG carried only notes.read (25 Nov 2026)

## IDE bridge with MDM

- [ ] `make-mdm-files.py` output: profiles upload to Jamf without errors
- [ ] Settings profile installed: `bridge.py config` shows issuer, gateway, IDE as `managed`
- [ ] `configure --issuer ...` does not change a managed setting
- [ ] Jamf install script: bridge in `/Library/Application Support/SLATFF`, agent running for the console user, user agent replaced
- [ ] User signs in once, Xcode works through the managed bridge
- [ ] `agent install` as user refused while the organisation's agent is installed
- [ ] Uninstall script removes both
- [ ] `CodingAssistantAllowExternalIntegrations` false: what Xcode shows, provider, agents
- [ ] `IDEProhibitOnDeviceModelInteraction` true: Predictive Code Completion off (Apple's restrictions page)
- [ ] Can MDM preset the chat provider or "Allow external agents"? (no documented key yet)

## Passkeys and DPoP (step 9)

- [x] Offline gateway: 11 DPoP checks (stolen token as Bearer, no proof, replay, other key, other URL, other method, old proof, other token, unbound token from ide-bridge refused; valid proof and Open WebUI Bearer allowed) (26 Nov 2026)
- [x] Offline bridge: all requests DPoP-bound, incl. refresh (26 Nov 2026)
- [x] Keycloak offers RS256 for DPoP; ide-bridge requires bound tokens (26 Nov 2026)
- [x] Live: bridge signs in again, Xcode works, audit shows "dpop": true (carol, llama3.2:3b, 26 Nov 2026 09:02)
- [ ] Live: copied access token from the bridge refused at the gateway
- [x] Offline bridge, hardware-bound key with a stand-in helper: enable, ES256 proof accepted, token bound to the P-256 key, no software key created, helper missing stops the bridge, disable (12 Dec 2026)
- [x] On the Mac: `bridge.py hardware-key enable` builds the helper and creates a key; `hardware-key status` shows the Secure Enclave as available (MacBook Pro, 12 Dec 2026; helper built locally, not signed with a Developer ID)
- [x] On the Mac: a DPoP proof signed by the Secure Enclave key verifies with its public key (ES256), and a changed signature is refused (checked with PyJWT, 12 Dec 2026)
- [x] On the Mac: after `login`, Xcode works and the audit shows `"dpop": true`; Keycloak accepts the ES256 proof (12 Dec 2026: sign-in as carol 11:45 with no change at Keycloak; chat by curl through the background bridge, audit 11:48:12Z; chat from Xcode with llama3.2:1b, audit 11:49:41Z, `"ide": "xcode"`, `"client": "ide-bridge"`, `"dpop": true`, allow, 200)
- [ ] On the Mac: the bridge started by the LaunchAgent can use the key after a restart
- [ ] On the Mac: the stored key reference copied to another Mac is refused by the helper there
- [x] Passkey set up for alice in Safari (Touch ID, Apple Passwords); sign-in with passkey, no password (26 Nov 2026)
- [ ] Passkey from another device (iPhone, hybrid)

## Agents acting for a user (step 10)

- [x] Offline gateway: 10 agent checks (allowed model, model not allowed for the agent, user without role, agent not in policy, agent alone, act/azp mismatch, may_act token, no tool calls, model list, audit with user and agent) (26 Nov 2026)
- [x] Offline agent: fake Keycloak with the 26.8 delegation rules, real gateway; demo, kill switch, bob refused (26 Nov 2026; also on the Mac in Docker, python:3.12-slim)
- [x] Live: features on, delegation scopes copied into the realm, clients and permission created, agent key in the Keychain (26 Nov 2026)
- [x] Live: consent screen, user token with may_act, private_key_jwt sign-in (alice, 26 Nov 2026 09:36)
- [x] Live: delegated token with act, gateway allows the agent's model and refuses the other, audit shows user and agent (26 Nov 2026)
- [x] Live: refusals (agent alone, user token, no actor_token, rogue-agent, other key) (26 Nov 2026)
- [x] Live: kill switch A (permission off, then refresh) and B (session ended) (26 Nov 2026)
- [x] Live: bob refused, agent gets no roles for him (26 Nov 2026 09:39)

## Apple end to end (step 11, docs/APPLE.md)

- [ ] `get-psso-extension.sh` 0.58b passes all checks; Keycloak loads `psso-authenticator`
- [ ] `kc-apply-psso.sh`: client psso, scope, required action, flow `browser-psso`, realm tab, psso-oidc
- [ ] apple-app-site-association served with the right app ID
- [ ] Weblogin SSO built and signed with own team; profiles installed by Jamf
- [ ] Mac registers with Keycloak; registration visible in the account console
- [ ] Unlock and (macOS 27) login window with the Keycloak account
- [ ] `kc-apply-apple-business.sh`: SSF transmitter on, ssf-configuration reachable from the internet
- [ ] Apple Business connection test signs in through Keycloak; SSF stream created
- [ ] Managed Apple Account signs in through Keycloak
- [ ] Session end in Keycloak delivered to Apple (stream status, Keycloak log)

## Hardening (scripts/harden.sh, docs/THREATS.md)

- [x] Master realm brute-force protection on (10 failures); personal admin signs in with authenticator app (26 Nov 2026 09:51)
- [x] Settings applied: slatff brute force 10, password policy, admin-cli password grant off, rogue-agent disabled (26 Nov 2026, read back by the script)
- [ ] Password grant refused for admin-cli in slatff (curl returns unauthorized_client)
- [ ] Password policy rejects a short password
- [ ] Step 10 still passes with rogue-agent off between runs
- [ ] Through the tunnel: /realms/master returns 403

## Files


- [ ] Profile starts (check `NEXTCLOUD_TAG` exists)
- [ ] `setup-files.sh` configures `user_oidc`
- [ ] files-users admitted, others refused; group mirrored
- [ ] Break-glass `ncadmin`
- [ ] App password in Apple clients; Keycloak token on WebDAV
- [ ] [Cirruscope](https://cirruscope.app) (third-party Mac app around the Nextcloud web interface) against the files host: Keycloak sign-in with password and with passkey, sign-out, server address pre-set by a configuration profile

## Meetings

- [ ] Profile starts; `https://meet.<domain>` loads
- [ ] Host signs in via Keycloak; guest waits in lobby
- [ ] Audio and video between two devices

## Remote access

- [ ] Tunnel healthy; sites and sign-in work on mobile data
- [ ] `/admin` 403 through the tunnel, works locally

## Platform SSO

- [x] Release asset names and checksum verified (21 Nov 2026, Linux; signature step not run)
- [ ] `get-psso-extension.sh` passes all checks on a Mac
- [ ] Keycloak starts with `declarative-ui` and the extension
- [ ] Association file served
- [ ] Managed Mac with direct downloads accepts the domain
- [ ] Mac registers and signs in

## Mac AI governance (lab)

- [ ] Claude "Install as app": signing of the installed app (`codesign -dvvv`)
- [ ] Its permission levels vs macOS 27.3 privacy prompts
- [ ] `app.settings` DeniedBinaries / AllowedBinaries with Claude's team ID (supervised Mac)
- [ ] `CodingAssistantAllowExternalIntegrations` = false turns the Xcode assistant off
- [ ] Xcode 27 agent filesystem layer: what is blocked and logged
- [ ] Admin-deployed skills in `/Library/Application Support/ClaudeCode/.claude/skills`
- [ ] New PPPC keys once the 27.3 schema is published
