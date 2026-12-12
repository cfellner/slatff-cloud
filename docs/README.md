# Docs

Read in this order.

## Start

| Page | What it covers |
|---|---|
| [../README.md](../README.md) | What SLATFF.Cloud is, status, requirements |
| [AUDIENCES.md](AUDIENCES.md) | Who this is for: what each kind of reader can take from it, and what it does not answer |
| [GLOSSARY.md](GLOSSARY.md) | Short forms explained |
| [GUIDE.md](GUIDE.md) | Setup steps 1 to 10, troubleshooting |
| [STANDARDS.md](STANDARDS.md) | Goal, standards and their status |
| [HOW-IT-WORKS.md](HOW-IT-WORKS.md) | Parts and how a request flows |
| [AI-ACCESS.md](AI-ACCESS.md) | Why Keycloak decides AI access |
| [ENDPOINT.md](ENDPOINT.md) | Experimental: find AI tools on a Mac with osquery, limit them with Santa |
| [POST-QUANTUM.md](POST-QUANTUM.md) | Experimental: post-quantum status of standards, of identity and AI access scenarios, and of this PoC |
| [NETWORK-CHECK.md](NETWORK-CHECK.md) | Experimental: which program on the Mac talked to the model (Wireshark with process names) |
| [AGENT-SANDBOX.md](AGENT-SANDBOX.md) | Experimental: the demo agent in its own container on a closed network |
| [AI-SECURITY.md](AI-SECURITY.md) | Experimental: the seven layers of AI security, what is covered here, open-source projects for the rest |
| [NETWORK.md](NETWORK.md) | Host names, DNS, certificates |
| [LOCAL.md](LOCAL.md) | Local mode: one machine, no domain, own certificate |

## Parts

| Page | What it covers |
|---|---|
| [MODEL-GATEWAY.md](MODEL-GATEWAY.md) | Token check, model and label policy, audit (step 3) |
| [DELEGATION.md](DELEGATION.md) | Tool calls with token exchange, RFC 8693 (step 5) |
| [IDE-BRIDGE.md](IDE-BRIDGE.md) | Xcode and other IDEs as the signed-in user (step 6) |
| [APP-TO-APP.md](APP-TO-APP.md) | App-to-app access with ID-JAG (step 8) |
| [PASSKEYS-DPOP.md](PASSKEYS-DPOP.md) | Passkeys for people, DPoP-bound tokens for the IDE bridge (step 9) |
| [AGENTS.md](AGENTS.md) | An agent acting for a user: act claim, consent, kill switch (step 10) |
| [MDM.md](MDM.md) | IDE bridge settings and install with Jamf; Xcode controls |
| [IDES.md](IDES.md) | IDE support matrix, testers wanted |
| [KNOWLEDGE-DEMO.md](KNOWLEDGE-DEMO.md) | Same assistant, different answers by group |
| [APPLE.md](APPLE.md) | Apple end to end: Apple Business / School Manager federation, Shared Signals, Platform SSO (step 11) |
| [PLATFORM-SSO.md](PLATFORM-SSO.md) | Mac sign-in through Keycloak |
| [FILES.md](FILES.md) | Nextcloud: files, calendars, contacts |
| [MEET.md](MEET.md) | Jitsi meetings (experimental) |
| [REMOTE-ACCESS.md](REMOTE-ACCESS.md) | Cloudflare tunnel |

## Contributing

| Page | What it covers |
|---|---|
| [../CONTRIBUTING.md](../CONTRIBUTING.md) | How to help, tests, rules |
| [TESTING.md](TESTING.md) | What is tested and when. Only ticked items count as working. |
| [THREATS.md](THREATS.md) | Security review: fixed, open, checked |
| [PROVENANCE.md](PROVENANCE.md) | Sources and how this repo was built |
| [../CHANGELOG.md](../CHANGELOG.md) | What changed, newest first |
