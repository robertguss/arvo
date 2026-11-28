# Arvo MCP Setup (`arvo mcp`)

`arvo mcp` exposes structured framework tools over stdio JSON-RPC 2.0 (`MCP 2025-03-26`) so coding agents inspect contracts, run verification tiers, scaffold handlers, check production readiness, and run AI eval suites without guessing:

- `arvo.status` — inspect `arvo.toml`, latest `verify.jsonl`, and `eval-report.json`
- `arvo.contracts` — regenerate or verify `frontend/src/arvo.gen.ts`
- `arvo.verify` — run `arvo verify --tier <fast|feature|full> --json`
- `arvo.gen` — scaffold `resource`, `page`, `job`, `auth`, `mcp-tool`, `ai-agent`, or `approval-action`
- `arvo.doctor` — run readiness, secret hygiene, and `mo check` checks
- `arvo.eval` — execute `Arvo.Testing.Eval` suites

## Prerequisites

Install the Arvo toolchain (`v0.4.0+`) via Homebrew or `./scripts/install.sh`:

```sh
curl -fsSL https://raw.githubusercontent.com/robertguss/arvo/main/scripts/install.sh | sh
```

## Claude Code (`~/.claude.json`)

Add `arvo` under `mcpServers`:

```json
{
  "mcpServers": {
    "arvo": {
      "command": "/home/exedev/.local/bin/arvo",
      "args": ["mcp"]
    }
  }
}
```

## OpenAI Codex CLI (`~/.codex/config.toml`)

Add `[mcp_servers.arvo]`:

```toml
[mcp_servers.arvo]
command = "/home/exedev/.local/bin/arvo"
args = ["mcp"]
```

## Smoke-Test Manually

```sh
printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}\n' | arvo mcp
```
