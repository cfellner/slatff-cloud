# Who this is for

SLATFF.Cloud is a proof of concept on one Mac. This page says what each kind of reader can take
from it, where to start, and what it does not answer. Only ticked items in
[TESTING.md](TESTING.md) count as working.

| Reader | Question | Start here |
|---|---|---|
| Security lead | Can we say who used which AI, and stop it? | [Audit and kill switch](#security-lead) |
| Identity architect | Does our identity provider extend to AI and agents? | [Standards](#identity-architect) |
| Detection engineer, SOC | Which events exist, and what is in them? | [Events](#detection-engineer-soc) |
| Mac admin, endpoint team | What changes on the device? | [Device](#mac-admin-endpoint-team) |
| Consultant, trainer | Can I use this as a lab? | [Lab](#consultant-trainer) |
| Auditor, governance | Where is the evidence? | [Evidence](#auditor-governance) |

## Security lead

- Shows: every model request is tied to a signed-in person, checked against their roles and
  logged. An agent acts only with the person's consent, never with more than the person may,
  and can be stopped.
- Look at: one audit line (`bash scripts/show-audit.sh`), the agent demo and its kill switch
  ([AGENTS.md](AGENTS.md)), the open issues ([THREATS.md](THREATS.md)).
- Does not answer: what the model says, data loss through answers, anything at scale.

## Identity architect

- Shows: OpenID Connect and OAuth are enough for this. Roles per model, token exchange for
  tools (RFC 8693), an agent with an `act` claim, app-to-app access, passkeys, DPoP.
- Look at: [STANDARDS.md](STANDARDS.md) for what is covered and tested,
  [MODEL-GATEWAY.md](MODEL-GATEWAY.md), [DELEGATION.md](DELEGATION.md), [AGENTS.md](AGENTS.md),
  [APP-TO-APP.md](APP-TO-APP.md).
- Does not answer: other identity providers (only Keycloak is tested), production operation,
  Keycloak preview features becoming stable.

## Detection engineer, SOC

- Shows: which decisions produce an event and what each holds: user, client, acting agent,
  model, decision, reason, time, correlation ID across gateway and tool.
- Look at: the audit section of [MODEL-GATEWAY.md](MODEL-GATEWAY.md), denied requests in the
  log after the refusal checks in [AGENTS.md](AGENTS.md).
- Does not answer: detections. There are none here, and the log is a local file, not shipped
  to a SIEM and not tamper-evident ([THREATS.md](THREATS.md), item 15).

## Mac admin, endpoint team

- Shows: Mac sign-in through Keycloak with Platform SSO, passkeys, Xcode and other IDEs using
  the model as the signed-in user, settings deployed by MDM.
- Look at: [PLATFORM-SSO.md](PLATFORM-SSO.md), [APPLE.md](APPLE.md), [IDE-BRIDGE.md](IDE-BRIDGE.md),
  [MDM.md](MDM.md), [IDES.md](IDES.md).
- Does not answer: a fleet. Tested on single devices; see TESTING.md for which ones.

## Consultant, trainer

- Shows: a lab that runs on one machine without a domain, with a test list that works as an
  agenda.
- Look at: [LOCAL.md](LOCAL.md) to start it, [GUIDE.md](GUIDE.md) for the steps,
  [KNOWLEDGE-DEMO.md](KNOWLEDGE-DEMO.md) for a demo without technical vocabulary.
- Does not answer: sizing, cost, migration from an existing setup.

## Auditor, governance

- Shows: controls and the evidence that they are applied, with dates, and a list of what is
  open.
- Look at: [TESTING.md](TESTING.md), [THREATS.md](THREATS.md), the scope table in the
  [README](../README.md#role-in-ai-governance), [PROVENANCE.md](PROVENANCE.md).
- Does not answer: compliance with any framework. This is the technical layer only.
