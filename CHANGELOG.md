# Changes

Proof of concept, no releases yet. Newest first. Each line is one pull request on `main`.

## December 2026

- 22 Dec: Test status: gateway rebuilt in the running lab with the fixes of 22 Dec and checked with a fresh sign-in ([docs/TESTING.md](docs/TESTING.md)).
- 22 Dec: `scripts/mac-upgrade-keycloak.sh`: upgrade a running Keycloak with a backup first, the extension rebuilt, and checks after. Keycloak 26.8.3 also set as compose fallback and in the extension build.
- 22 Dec: First fixes from an independent second review. Keycloak 26.8.3 set (fixes a passwordless WebAuthn bypass; live steps not yet re-run). Gateway: refuses requests while a scanner setting is not valid, reads `input` and lists of prompts, stops on an unknown `TOKEN_CHECK`, keeps no signing key without expiry. `mac-step3.sh` and the app-to-app demo now fail when a check fails or cannot run. Wording corrected in README, NOTICE, LOCAL, MODEL-GATEWAY and THREATS.
- 12 Dec: Docs review after the merges: unclear sentences, stale statements, the hardware-bound key on every page that mentions the bridge's key. Endpoint test in CI.
- 12 Dec: Hardware-bound key run live on a Mac: sign-in at Keycloak and Xcode, `"dpop": true` in the gateway audit.
- 12 Dec: Experimental parts added, each with its test status in [docs/TESTING.md](docs/TESTING.md): AI security controls ([docs/AI-SECURITY.md](docs/AI-SECURITY.md)), endpoint checks, agent in its own container, token check by introspection, optional DPoP key in the Secure Enclave.
- 12 Dec: README opening: a place to learn, in line with the talk.
- 12 Dec: Image versions set for Open WebUI (v0.14.0), Ollama (0.40.21) and cloudflared (2026.12.0). Dependabot file. CI checks that every image tag exists.
- 12 Dec: IDE bridge review: fewer Keychain reads, no secrets on the command line (one Keychain fallback with a warning still uses an argument), `bridge.py uninstall --all`, macOS job in CI (#19). Findings: [docs/THREATS.md](docs/THREATS.md).
- 5 Dec: Glossary (#18). Docs review (#17).
- 4 Dec: Sign-in test for the files part (#16). Audiences page (#15).

## November 2026

- 28 Nov: Local mode: one machine, no domain, own certificate (#14). Related projects (#13).
- 27 Nov: Xcode key for on-device models (#12).
- 26 Nov: Apple end to end, untested (#10). Agents acting for a user and hardening (#7). DPoP-bound tokens and passkeys (#6). MDM settings (#4). Standards, links and credits (#8, #9). Proof of concept framing and security policy (#5). Role in AI governance (#11).
- 25 Nov: First commit. App-to-app access with ID-JAG (#3). Goal, standards page and contributing guide (#1). CI fixes (#2).

## Updating image versions

Set the versions in `.env.example` and the defaults in `docker-compose.yml` together, then let the `local-mode` check run. It starts the core with the new versions.
