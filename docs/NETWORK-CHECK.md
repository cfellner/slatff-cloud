# Which program talked to the model? (experimental)

Branch `experimental/ai-security`. Not run yet, see [TESTING.md](TESTING.md).

The gateway logs who asked. It cannot see a program that goes around it. On the Mac that runs
the stack, a packet capture with process names shows which program opened each connection.
[Wireshark 5.0](https://www.wireshark.org) records the local process per packet (Capture
Options, Output; "Basic" is enough).

## Check

1. Start a capture on the Mac on all interfaces, loopback included, with process information on.
2. Use the chat in the browser, the IDE bridge from Xcode, and the agent demo once each.
3. Stop. Add the columns PID and Proc Name (profile "Processes").

Expected:

| Filter | Expected |
|---|---|
| `tcp.port == 11434` | Only Docker (the gateway's container). No IDE, no script, no browser |
| `tcp.port == 443` to the AI host | Browser, IDE bridge, agent |
| Connections to AI services on the internet | None from the tools under test |

Anything else on port 11434 is a program using the model without the gateway
([THREATS.md](THREATS.md), item 12).

## Limits

- Shows programs on this Mac only. Traffic from inside containers appears as Docker, not as the
  container. Not tested which name appears.
- Observes, does not block. Blocking per program needs a content filter (Network Extension),
  for example the open-source firewall [LuLu](https://objective-see.org/products/lulu.html).
  Not part of this repository.
- A capture holds tokens and prompts in clear where traffic is not encrypted (loopback to
  Ollama). Do not share it. `editcap --discard-process-info` removes process records only.
