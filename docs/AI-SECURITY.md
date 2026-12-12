# AI security map (experimental)

Experimental. SLATFF.Cloud is the identity layer of AI security. This page
places it among the other layers, names an open-source project for each and says what this
repository does and does not do. One small, enforced and tested control per layer is the aim;
nothing here is a product.

Layer names follow common industry usage (data, models, prompts, agents, identities,
infrastructure, interactions). Threat list to map against:
[OWASP Top 10 for LLM Applications](https://genai.owasp.org/llm-top-10/).

| Layer | Question | In this repository | Status | Open-source projects for more |
|---|---|---|---|---|
| Identities | Who is asking, for whom, and may they? | Keycloak roles per model, passkeys, DPoP (optional Secure Enclave key for the IDE bridge), agent with `act` claim, kill switch, audit | Live, see [TESTING.md](TESTING.md) | [SPIFFE/SPIRE](https://spiffe.io) for workload identity |
| Identities | Did the person sign in with a passkey? | Per-model passkey requirement at the gateway ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#passkey-required-for-a-model-experimental)) | Offline tests. Keycloak side not run | |
| Infrastructure | Can the model be reached around the controls? | Locked model: the model server only accepts the gateway's key ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#locked-model-experimental)) | Run live 28 Nov 2026 (container mode) | [Trivy](https://trivy.dev), [Falco](https://falco.org) |
| Models | Is this the model we approved, unmodified? | Pinned SHA-256, checked by the gateway before serving ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#model-fingerprint-experimental)) | Run live 28 Nov 2026 (container mode) | [OpenSSF Model Signing](https://github.com/sigstore/model-transparency) for signatures |
| Prompts | Is the input a leak? | Scanner: block secrets, redact personal data ([MODEL-GATEWAY.md](MODEL-GATEWAY.md#prompt-scanner-experimental)) | Run live 28 Nov 2026 by script. Patterns only, no injection detection | [LlamaFirewall](https://github.com/meta-llama/PurpleLlama/tree/main/LlamaFirewall), [NeMo Guardrails](https://github.com/NVIDIA/NeMo-Guardrails), [LLM Guard](https://github.com/protectai/llm-guard) |
| Agents | Which agents exist on the device, and which may run? | osquery query, comparison with agents registered in Keycloak, Santa examples ([ENDPOINT.md](ENDPOINT.md)) | Offline test of the comparison. Not run on a Mac | [osquery](https://osquery.io), [Santa](https://github.com/northpolesec/santa), [agentgateway](https://agentgateway.dev) |
| Agents | What can an agent reach besides the gateway? | Agent in its own container on a closed network; front door lets it use the token endpoint and the gateway only ([AGENT-SANDBOX.md](AGENT-SANDBOX.md)) | Run live 5 Dec 2026 | [gVisor](https://gvisor.dev), [Kata Containers](https://katacontainers.io) for a stronger boundary |
| Infrastructure | Did a program reach the model around the gateway? | Packet capture with process names ([NETWORK-CHECK.md](NETWORK-CHECK.md)) | Written, not run | [Wireshark](https://www.wireshark.org), [LuLu](https://objective-see.org/products/lulu.html) to block |
| Identities | Does the token check depend on one signature algorithm? | Gateway can ask Keycloak instead (introspection), keys can rotate ([THREATS.md](THREATS.md), cryptography) | Introspection run live 5 Dec 2026 (client token). Key rotation not run | |
| Assurance | Has anyone attacked it on purpose? | `scripts/mac-garak.sh`: garak through the gateway with a real token | Written, not run | [garak](https://github.com/NVIDIA/garak), [PyRIT](https://github.com/Azure/PyRIT), [promptfoo](https://github.com/promptfoo/promptfoo) |
| Data and retrieval | Does the AI only see what this user may see? | Knowledge bases by Keycloak group; tool token exchanged per call; text labels ([KNOWLEDGE-DEMO.md](KNOWLEDGE-DEMO.md), [DELEGATION.md](DELEGATION.md)) | Delegation live; knowledge demo not run | [OpenFGA](https://openfga.dev) for per-document permissions, [Presidio](https://github.com/microsoft/presidio) for personal data |
| Interactions | Is there a record of each decision? | Gateway and tool audit lines joined by correlation ID; now with sign-in method, model fingerprint and scanner findings | Live; model fingerprint and scanner findings seen live 28 Nov 2026, sign-in method offline only | [OpenTelemetry](https://opentelemetry.io) |

"Offline tests" means the control is proven against stand-ins in `model-gateway/tests/run.sh`,
not on the running stack. Only ticked boxes in [TESTING.md](TESTING.md) count as working.

## Still open

1. Run each new control live (boxes in TESTING.md).
2. Passkey: find out what Keycloak puts in `amr` for a passkey sign-in, and whether an agent's
   exchanged token keeps it.
3. Prompt injection detection, which the scanner does not do.
4. A signed model in place of a pinned hash.

## Teams and runtime separation

- Runtime separation: [AGENT-SANDBOX.md](AGENT-SANDBOX.md) puts the demo agent in its own
  container, on a network that reaches Keycloak's token endpoint and the gateway and nothing
  else. Run live 5 Dec 2026. Without it the demo agent is a script with the
  user's rights, and every control here is a check at the gateway, not containment.
- Teams (workspaces) are out of scope. This PoC is one organisation with one identity provider;
  its subject is who asked and which agent acted for them. If a team dimension is ever needed,
  Keycloak groups are the hook: the token carries them and the gateway already reads them.
  Platforms built for many teams isolate each one at runtime, for example with Kubernetes
  namespaces and network policies; this PoC does not try to copy that with Docker on one Mac.

## Not in scope

Training data and training pipelines, model evaluation, cloud posture, managed detection and
response. Commercial platforms cover these; this PoC does not.
