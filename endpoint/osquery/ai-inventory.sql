-- AI tools on a Mac, one row per finding (experimental, docs/ENDPOINT.md).
-- Run:  osqueryi --json < endpoint/osquery/ai-inventory.sql > found.json
-- Columns: kind (process | listener | app | config | extension), name, path, detail, team_id, signing_id
-- The name lists are a starting point. Add the tools your organisation cares about.
SELECT 'process' AS kind, p.name AS name, p.path AS path, p.cmdline AS detail,
       COALESCE(s.team_identifier, '') AS team_id, COALESCE(s.identifier, '') AS signing_id
  FROM processes p LEFT JOIN signature s ON s.path = p.path
 WHERE lower(p.name) IN ('ollama', 'llama-server', 'lm studio', 'claude', 'codex', 'cursor', 'gemini',
                         'aider', 'goose', 'opencode', 'windsurf')
    OR p.cmdline LIKE '%mcp-server%' OR p.cmdline LIKE '%modelcontextprotocol%'
    OR p.cmdline LIKE '%agents/agent.py%'
UNION ALL
-- Model servers listening for requests: 11434 Ollama, 1234 LM Studio, 11436 llama-server (this repo, native mode)
SELECT 'listener', p.name, p.path, l.address || ':' || l.port, '', ''
  FROM listening_ports l JOIN processes p ON p.pid = l.pid
 WHERE l.port IN (11434, 1234, 11436)
UNION ALL
SELECT 'app', a.name, a.path, a.bundle_identifier, '', ''
  FROM apps a
 WHERE lower(a.name) IN ('ollama.app', 'lm studio.app', 'claude.app', 'chatgpt.app', 'cursor.app',
                         'windsurf.app', 'codex.app')
UNION ALL
-- Files where agents keep their MCP server lists
SELECT 'config', f.filename, f.path, '', '', ''
  FROM file f
 WHERE f.path LIKE '/Users/%/.cursor/mcp.json'
    OR f.path LIKE '/Users/%/.claude.json'
    OR f.path LIKE '/Users/%/Library/Application Support/Claude/claude_desktop_config.json'
    OR f.path LIKE '/Users/%/.codex/config.toml'
    OR f.path LIKE '/Users/%/.gemini/settings.json'
    OR f.path LIKE '/Users/%/Library/Application Support/Code/User/mcp.json'
UNION ALL
SELECT 'extension', e.name, e.path, e.publisher || ' ' || e.version, '', ''
  FROM users u JOIN vscode_extensions e USING (uid)
 WHERE lower(e.name) LIKE '%copilot%' OR lower(e.name) LIKE '%claude%' OR lower(e.name) LIKE '%continue%'
    OR lower(e.name) LIKE '%cline%' OR lower(e.name) LIKE '%codex%';
