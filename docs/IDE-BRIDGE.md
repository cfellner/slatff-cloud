# IDE bridge (step 6)

Lets an integrated development environment (IDE) such as Xcode use the model gateway as the
signed-in user. Same policy and audit as the browser chat.

## Why a bridge

IDEs send a fixed API key or none. Keycloak access tokens last 5 minutes. The bridge runs on
the developer's computer, signs in once and adds a fresh user token to every request.

```
IDE -> 127.0.0.1:11435 (local key) -> ide-bridge -> https://<AI_HOST>/gateway/v1 -> gateway -> model
```

- Sign-in: device code (RFC 8628) with PKCE, Keycloak client `ide-bridge` (public).
- Refresh token storage: macOS Keychain, Windows DPAPI, Linux Secret Service (`secret-tool`); fallback a mode-600 file with a warning.
- APIs on one port:

| Style | Paths | Used by |
|---|---|---|
| OpenAI | `/v1/models`, `/v1/chat/completions` | Xcode, Visual Studio (OpenAI endpoint) |
| Ollama | `/api/tags`, `/api/chat`, `/api/generate`, `/api/version`, `/api/show` (translated) | Qt AI Assistant, Visual Studio (Ollama endpoint) |

- Local key: in the API key field, or in the URL: `http://127.0.0.1:11435/k/<key>`. Created once, kept in the same secret store, so the IDE setting survives restarts.
- One file, `ide-bridge/bridge.py`, Python 3.9+, standard library only. The optional hardware-bound key adds a small Swift helper (below).

## Server setup (once)

```sh
bash scripts/mac-step6-ide-bridge.sh
```

Creates the Keycloak client, publishes only `/gateway/v1/models` and
`/gateway/v1/chat/completions` on the AI host, runs checks.

## Developer setup

```sh
python3 bridge.py configure --issuer https://<ID_HOST>/realms/slatff \
    --gateway https://<AI_HOST>/gateway/v1 --ide xcode      # visualstudio | qtcreator
python3 bridge.py login     # confirm the code in the browser; 'login private' for another user
python3 bridge.py serve     # keep open; prints the settings for each IDE
```

Windows: `python` or `py`. On the server Mac: `bash scripts/ide-bridge.sh login|serve` (reads `.env`).

## Run in the background (macOS)

```sh
cd ~/SLATFF.Cloud/slatff-cloud
bash scripts/ide-bridge.sh agent install
bash scripts/ide-bridge.sh key
bash scripts/ide-bridge.sh agent status
```

- LaunchAgent `cloud.slatff.ide-bridge`: starts at login, restarted after a crash (not after a clean stop, for example when the port is in use).
- Copies `bridge.py` and the settings to `~/Library/Application Support/slatff/`.
- Log: `~/Library/Logs/slatff-ide-bridge.log`. The key is not written to the log, also not when it is part of the URL (`/k/***/`).
- Starts even when signed out and refuses requests with a reason. The user still runs `login`; the running agent picks it up on the next request.
- `key new` replaces the key; then `agent install` again to restart, and update the IDE.
- Remove the agent only: `agent uninstall` (sign-in and key stay in the Keychain; `logout` ends the session).
- Remove everything: `python3 ide-bridge/bridge.py uninstall --all` ends the session, deletes the bridge's Keychain items (service `slatff-ide-bridge`), the agent, the settings folder (with the Secure Enclave helper, if built) and the log.
- Needs `/usr/bin/python3` (Xcode or Command Line Tools). `agent install` refuses without them: the placeholder `python3` would open an install dialog at every start.

Windows (Task Scheduler) and Linux (systemd user unit): not built; testers wanted.

| IDE | Setting |
|---|---|
| Xcode | Intelligence > Add a Chat Provider > **Internet Hosted**, URL `http://127.0.0.1:11435`, API Key `<key>`, header `x-api-key`. (Locally Hosted has no key field.) |
| Visual Studio 2026 | Copilot Chat > Manage Models > OpenAI endpoint `http://127.0.0.1:11435/v1` + key, or Ollama endpoint `http://127.0.0.1:11435/k/<key>` |
| Qt Creator | Qt AI Assistant > Ollama / custom LLM, URL `http://127.0.0.1:11435/k/<key>`. Qt AI Assistant is retired, see [IDES.md](IDES.md) |

## Check

```sh
docker compose exec -T model-gateway sh -c 'tail -3 /audit/audit.jsonl'
```

Expect your user, `client: ide-bridge`, `ide: <label>`. The bridge reports the IDE
label; the gateway does not verify it.

Offline tests: `bash ide-bridge/tests/run.sh` (59 checks: both API styles, key in header and URL, policy refusals, refresh, revocation, audit fields, stable key, start without sign-in, secret store, hardware-bound key with a stand-in helper). CI also runs `bridge.py selftest-store` on Windows, Linux and macOS, checks on macOS that no secret shows in the process list, and builds the Secure Enclave helper.

## Xcode result, 25 Nov 2026

| Check | Result |
|---|---|
| Provider (Internet Hosted, `http://127.0.0.1:11435`, `x-api-key`) | accepted, models listed |
| Chat with llama3.2:1b | allowed; audit: user carol, client `ide-bridge`, ide `xcode` |
| Prompt with `CLASSIFICATION: TOP-SECRET` | refused; Xcode shows "SLATFF model gateway: the prompt contains TOP-SECRET content, which user 'carol' is not entitled to" |
| Prompt with `CLASSIFICATION: BOARD-ONLY` as alice (ai-user) | refused: "... BOARD-ONLY content, which user 'alice' is not entitled to" |
| `logout` | revokes the session at Keycloak (RFC 7009) |
| bob (no role) | Keycloak device sign-in succeeds (Keycloak does not check roles there); gateway returns an empty model list; Xcode: "Unable to load models" |
| alice signed out in the Keycloak admin console | bridge logs "Keycloak session ended" within 4 min; next Xcode request refused |

Observed:
- Xcode sends the whole conversation and project context: about 15,000 characters for a one-line question. The gateway sees all of it.
- Once a labelled message is in a conversation, every later request in it is refused, because the history is resent. Start a new conversation.
- Xcode runs its own documentation search before calling the model.
- llama3.2:1b answers Xcode's search tool with tool calls and returns no text; Xcode shows nothing. llama3.2:3b answers. Use 3b or larger, or turn off search (binoculars) in the chat box.
- Custom providers work only in Chat. Xcode's built-in agents (Claude Agent, Codex, Gemini) use their own accounts and bypass the gateway.

## Notes from the first Xcode run (25 Nov 2026)

- Locally Hosted offers only port and description; Internet Hosted has URL, API Key, API Key Header.
- Keycloak ends an idle session after 30 min (SSO Session Idle). The bridge refreshes every 4 min to keep it alive; the maximum session length still applies.
- Keycloak shows a consent screen on the first device sign-in.
- Each `serve` created a new local key, so Xcode had to be updated after a restart. Fixed: the key is now kept in the secret store.
- The secret store decides: a newer `login` takes over a running bridge; `logout` stops it.
- zsh does not treat `#` as a comment in pasted commands.
- Xcode shows the error text for 403 but not for 401; the bridge answers 403 when the session has ended.
- `login private` opens Chrome, Edge, Brave or Firefox in private mode; with Safari (`SLATFF_BROWSER=safari`) the link is copied for a new private window. Reusing an old private tab gives Keycloak's "Restart login cookie not found".

## Secret store and local protection (11 Dec 2026)

- The bridge reads each Keychain item once and keeps it in memory. It reads the refresh token again when another bridge command changed the store (marker file `store.changed`, no secret in it), when a token refresh is due (about every 4 minutes) and when a refresh fails. Before: several reads per IDE request, which looks like credential theft to XProtect and endpoint security tools.
- Secrets go to `security` on standard input (`security -i`), not on the command line. If that fails on a Mac, the bridge says so and falls back to the old way.
- Requests with another `Host` header than `127.0.0.1:<port>` or `localhost:<port>` are refused (DNS rebinding). `/healthz` names the user only for a caller with the local key.
- `SLATFF_STORE_TRACE=1` logs every read of the secret store (`bridge: store read (...)`), to count them.
- Checked 12 Dec 2026: the `security -i` path works on a Mac (`selftest-store` without the fallback warning, and the macOS job in CI). Not yet checked: the XProtect result after a restart ([TESTING.md](TESTING.md)).

## Hardware-bound key (macOS, 12 Dec 2026)

Optional. The DPoP key moves from the Keychain into the Secure Enclave. It can sign, but it cannot be read or copied.

```
python3 ide-bridge/bridge.py hardware-key enable     # builds the helper, creates the key, ends the session
python3 ide-bridge/bridge.py login
python3 ide-bridge/bridge.py hardware-key status
python3 ide-bridge/bridge.py hardware-key disable    # back to the software key
```

- What it adds: a copied token, and a copy of everything the bridge stores, are useless on another computer. Tokens are bound to a P-256 key (ES256) that exists only in this Mac's Secure Enclave.
- What it does not add: software running as the user on this Mac can still ask for signatures while it runs there. That is the job of endpoint security, and ending the session at Keycloak stops it.
- How: a small Swift helper (`ide-bridge/se-helper/slatff-se.swift`, CryptoKit) is built on the Mac with the Command Line Tools and kept in `~/Library/Application Support/slatff`. The bridge starts it once and sends it the data to sign. The bridge stores only an encrypted key reference.
- If the setting says `secure-enclave` and the helper or the key is missing, the bridge stops with a reason. It does not go back to the software key by itself.
- Setting: `dpop_key` in the config file, `SLATFF_DPOP_KEY`, or the managed preference `DPoPKey` (`software` or `secure-enclave`).
- Run on one Mac on 12 Dec 2026: the helper builds, the key is created, a signed proof verifies, Keycloak accepts the sign-in without a change, and Xcode works through the background bridge with `"dpop": true` in the gateway audit. Not yet run: a restart, and the key reference on another Mac ([TESTING.md](TESTING.md)).
- After `hardware-key enable`, run `agent install` again, so the background bridge is the version that knows the hardware key.
- Open: the helper is not signed; the Jamf install script does not ship it; Windows with a TPM key is not built.

## Limits

- Chat only where the IDE uses this provider. Vendor agents and inline completions (Xcode Claude Agent and Codex, Copilot's own models) bypass it.
- Tested with Xcode only ([IDES.md](IDES.md)).
- Not a signed app. On macOS it runs as a LaunchAgent or in a terminal. An unsigned script that reads the Keychain can be flagged by XProtect or an endpoint security tool.
- Any process running as the user can read the bridge's Keychain items without a prompt: the refresh token, the local key, and the DPoP key unless it is hardware-bound ([THREATS.md](THREATS.md) 9).
- The developer's computer must resolve and reach the SLATFF host names.

## Possible next steps

- Token from the platform sign-in (Platform SSO on Mac, Windows Hello / Entra) instead of a device code.
- Windows and Linux deployment (Intune, systemd). macOS with Jamf: [MDM.md](MDM.md).
- Tool calls from IDEs through [delegation](DELEGATION.md).
- Windows: the DPoP key in the TPM, as with the Secure Enclave on the Mac.
