# AI tools on the Mac (experimental)

Branch `experimental/ai-security`. The gateway only sees agents that come through it. This page
is about the rest: finding AI tools on a Mac with [osquery](https://osquery.io) and limiting
them with [Santa](https://github.com/northpolesec/santa). Both are open source and deployed by MDM.

Status: the comparison script has an offline test (`bash endpoint/tests/run.sh`). The osquery
query is checked for syntax against osquery's column names only. Nothing here has run on a
Mac with osquery or Santa installed.

## Find: osquery

```sh
osqueryi --json < endpoint/osquery/ai-inventory.sql | python3 endpoint/compare.py
```

The query lists running AI tools and agents, model servers listening on a port, installed AI
apps, MCP configuration files and editor extensions. `compare.py` sorts each finding using
`endpoint/agents.json`:

| Result | Meaning |
|---|---|
| registered | An agent with a Keycloak client and an entry under `agents` in `model-gateway/policy.json` |
| allowed | Known and accepted, not governed by the gateway |
| blocked | Known and must not be there, for example a model server that answers without a key |
| unknown | Not listed: shadow AI until someone decides |

Exit code 1 if anything is blocked or unknown. The name lists in the query and in
`agents.json` are a starting point, not a complete catalogue. Ready-made alternatives: Fleet's
`ai_tools` table and Elastic's AI asset discovery packs.

## Limit: Santa

Which agents may run (binary authorization), by signing ID:

```sh
santactl rule --block --signingid --identifier TEAMID0000:com.example.agent
```

What an agent may read (file access authorization): `endpoint/santa/faa-ai-agents.plist`
keeps a named agent away from `~/.ssh`, `~/.aws` and this repository's `.env`. It ships with
`AuditOnly` true, so it logs and blocks nothing until you change that. Point Santa's
`FileAccessPolicyPlist` setting at the file, or put its content in `FileAccessPolicy`.

## Limits

- Neither tool sees prompts. An approved agent that was tricked looks approved.
- Matching is by name, path and signing ID. A renamed or self-built tool is "unknown" at best.
- The demo agent is a Python script, so its process is `python3`: Santa cannot tell it from any
  other Python program by signing ID. A real agent should be a signed binary.
- osquery reports, it does not block. Santa blocks on the Mac only.
- Fleet-wide rule sync and some newer Santa features are part of North Pole Security's paid
  products. The files here use only the open-source agent.
