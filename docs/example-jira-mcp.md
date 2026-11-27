# Example: giving a team Jira with `omarig secret`

A worked example of the secrets feature: a rig whose seats read and write Jira tickets through
the Atlassian MCP server. The same pattern fits any tool a seat reaches with a token (another
MCP server, a registry, a monitoring service). Replace `<site>` with your Jira site, `<KEY>`
with the project key and `<team>` with your team's name.

The token goes into the VM over SSH stdin (`omarig secret set`), never into a rig spec, a repo or
a process environment. Every seat can read every secret, so the bot's rights are what protects
you: one project, no delete rights, a scoped token with a short expiry.

## 1. What to prepare in Atlassian

1. **A bot user.** A separate Atlassian account for the agents, invited to your Jira site.
2. **Project access.** Add it to the one project with the least role that works (create, edit,
   comment, transition). No admin role, no delete permission.
3. **A scoped API token.** Signed in as the bot: `id.atlassian.com` → Security → API tokens →
   *Create API token with scopes*, with the Jira scopes the agents need and a short expiry. A
   normal API token is refused with `invalid_token`.
4. **Allow API tokens on the MCP server.** An organization admin opens `admin.atlassian.com` →
   *Atlassian MCP server* → turns on *Allow API token authentication*. It is off by default;
   without it every Jira call answers "You don't have permission to connect via API token".

## 2. Store the token

```bash
omarig secret set JIRA_API_TOKEN     # hidden prompt, sent over SSH stdin
omarig secret list                   # optional: shows the names, never the values; use it to check the secret is stored
```

## 3. Declare it in the team rigs repo

`rigs.yaml` names the secret, so `omarig rigs up` can tell you when it is missing:

```yaml
secrets:
  - JIRA_API_TOKEN
```

## 4. Connect the MCP server to a seat

An MCP server is a tool server that Claude Code talks to; here it is Atlassian's. Claude Code
learns about it from a `.mcp.json` file in the seat's folder. You don't write that file by hand:
you put the entry into your team rigs repo once, and OpenRig adds it to every seat that asks for
it when the rig starts. Three small files do this, all in your team rigs repo:

| File | What it is | Who defines it |
|---|---|---|
| `agents/<role>/agent.yaml` | the seat says "I use the resource `jira-mcp`" | OpenRig: a *runtime resource* is a file an agent spec hands to the runtime when the seat starts (see the agent spec reference, "Runtime resources") |
| `agents/<role>/runtime/jira-mcp.json` | the MCP server entry that OpenRig merges into the seat's `.mcp.json` | Claude Code's `.mcp.json` format |
| `tools/jira-headers` | a helper that supplies the token (below) | you; it is where `omarig secret` comes in |

omarig itself only stores the secret and hands it out (`omarig-vm secret-get`); it knows nothing
about MCP.

**The seat** (`agents/<role>/agent.yaml`) names the resource and says where the file is:

```yaml
profiles:
  default:
    uses:
      runtime_resources: [jira-mcp]
resources:
  runtime_resources:
    - id: jira-mcp
      path: runtime/jira-mcp.json
      runtime: claude-code
      type: claude_mcp_fragment
```

**The server entry** (`agents/<role>/runtime/jira-mcp.json`) says where the server is. There is
no token in it, only a pointer to the helper:

```json
{
  "mcpServers": {
    "atlassian": {
      "type": "http",
      "url": "https://mcp.atlassian.com/v2/mcp",
      "headersHelper": "python3 \"$HOME/rigs/tools/jira-headers\""
    }
  }
}
```

**The helper.** The server wants the token in an HTTP header (`Authorization: Bearer <token>`).
Writing it into the JSON would put the secret into a file, so Claude Code offers `headersHelper`
instead: a command it runs each time it connects to the server
([MCP docs](https://code.claude.com/docs/en/mcp)); whatever JSON the command prints is sent as
the headers. Our helper fetches the token from the secret store and prints the header, so the
token only ever exists in memory:

```python
#!/usr/bin/env python3
import json, subprocess, sys

token = subprocess.run(["omarig-vm", "secret-get", "JIRA_API_TOKEN"], capture_output=True,
                       text=True).stdout.strip()
if not token:
    sys.exit("secret JIRA_API_TOKEN is missing: omarig secret set JIRA_API_TOKEN")
print(json.dumps({"Authorization": f"Bearer {token}"}))
```

Save it as `tools/jira-headers` in your team rigs repo (in the VM it appears as
`~/rigs/tools/jira-headers`, which is the path the entry above points to). Then
`omarig rigs push` or `omarig rigs pull`, and `omarig rigs up`. Nothing else to edit in the seat.

## 5. Approve the server on first start

Claude Code asks once per project folder to use the new MCP server. The seat waits until it is
answered:

```bash
omarig attach <seat>@<team>          # choose "Use this MCP server", leave with Ctrl-b d
omarig rig seat continue <seat>@<team>
```

## 6. Check it

Sign in with a plain request from the VM; `200` means the token is accepted, `401` means it is
not a scoped token:

```bash
omarig shell 'curl -s -o /dev/null -w "%{http_code}\n" -X POST https://mcp.atlassian.com/v2/mcp \
  -H "Authorization: Bearer $(omarig-vm secret-get JIRA_API_TOKEN)" \
  -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
  -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"check\",\"version\":\"1\"}}}"'
```

A `200` doesn't prove Jira access: the admin switch in step 1.4 only shows when a Jira tool is
called. Rotate the token by running `omarig secret set JIRA_API_TOKEN` again; the helper picks
it up at the next connect.
