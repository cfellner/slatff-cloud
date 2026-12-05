# Agent in its own container (experimental)

Branch `experimental/ai-security`. Checks run live 5 Dec 2026; the full run with the demo is
open, see [TESTING.md](TESTING.md).

In step 10 ([AGENTS.md](AGENTS.md)) the demo agent is a script on the Mac with the user's
rights: the gateway checks what it asks for, and nothing limits what else it can do. Here the
same agent runs in a container that can reach two things.

## What is limited

| Limit | How |
|---|---|
| Network | The container is on one Docker network, `agent`, marked `internal` (no route out). The only other container on it is Caddy |
| Front door | Caddy lets that network use Keycloak's discovery and token endpoint and the gateway's `/gateway/v1/models` and `/gateway/v1/chat/completions`. Everything else is refused with 403: chat workspace, admin console, sign-in page, other realms, files, meetings (`caddy/Caddyfile`, `AGENT_SUBNET`) |
| Process | Not root, all Linux capabilities dropped, no new privileges, read-only file system, 64 processes, 256 MB |
| Key | Made inside the container, kept in a volume only this container mounts. Keycloak gets the public key |
| User's sign-in | Happens on the Mac in the browser (`agent.py sign-in`). The agent gets the access token through a pipe: no refresh token, no password, no browser session |

The agent still does what step 10 shows: signs in with its key, exchanges the user's token with
itself as actor, calls the gateway. The gateway's checks are unchanged.

## Run

```sh
cd ~/SLATFF.Cloud/slatff-cloud
bash scripts/mac-agent-sandbox.sh
```

Needs step 10 to have run once, and the gateway in its normal setup with `llama3.2:3b`
(`bash scripts/mac-locked-model.sh revert` first if the locked model is on).

1. Builds the agent image, attaches Caddy to the `agent` network (Caddy restarts once).
2. Checks that the chat workspace and Keycloak still answer from the Mac.
3. Runs `agents/sandbox_check.py` in the container: process limits, no internet, no other
   container by name, allowed and refused paths at the front door.
4. Registers the container's public key for `research-agent`, next to the Keychain key from
   step 10.
5. You sign in on the Mac and approve the agent; the agent in the container runs the demo.

`check` runs steps 1 to 3 only. `revert` takes Caddy off the network and removes it.

Offline: `bash agents/tests/caddy-rules.sh` (the Caddy rules, needs `caddy`) and the hand-over
section of `bash agents/tests/run.sh`.

## Limits

- Live check of 5 Dec 2026: Caddy sees the agent's address unchanged (the rules applied). The
  name `host.docker.internal` does not resolve inside the container. Whether the Mac's ports
  can be reached by address from an internal network under Docker Desktop is not tested.
- The gateway answers the model list without a token (by design, [THREATS.md](THREATS.md),
  item 17), so the agent can list model names before it has a token.
- The token endpoint is open to the agent, so it can try any grant there. Keycloak's client
  settings decide what works, as before.
- A container is not a strong boundary against a kernel exploit. No seccomp profile beyond
  Docker's default, no gVisor or VM.
- The access token the agent receives is valid for 5 minutes and can be exchanged again and
  again in that time. The agent cannot renew it.
- One agent, one network. A second agent would share this network and could reach the first.
- Local mode ([LOCAL.md](LOCAL.md)) is not supported: the container has no copy of the local CA.
- The Caddy rules match on the source address range. A wrong `AGENT_SUBNET` means no rule applies.
- Teams or workspaces are out of scope ([AI-SECURITY.md](AI-SECURITY.md)).
