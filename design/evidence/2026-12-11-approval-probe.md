# Approval probe: `anthropic/requiresUserInteraction` on Claude Code 2.1.337

Version 1, 2026-12-11. Run on BEAST, headless only. This report says what
Claude Code did with a tool flagged
`_meta["anthropic/requiresUserInteraction"]: true` when nobody could answer a
prompt. It does not cover the interactive prompt, which LM1.5 observes.

## Setup

| | |
|---|---|
| Client | Claude Code 2.1.337, `claude -p`, `--output-format stream-json`, `--strict-mcp-config`, `--max-turns 6` |
| `initialize` from the client | `protocolVersion` `2025-11-25`; `clientInfo` `{ name: "claude-code", title: "Claude Code", version: "2.1.337" }`; capabilities `roots.listChanged`, `elicitation` (form, url) |
| Model | `pilot-qwen3.5-9b-32k` in loopback Ollama 0.40.21, through `ANTHROPIC_BASE_URL=http://127.0.0.1:11434`. No request went to Anthropic |
| Config | A separate `CLAUDE_CONFIG_DIR` per case, so no user setting or allow rule applied except those passed on the command line |
| Server | [`approval-probe/probe-server.mjs`](approval-probe/probe-server.mjs): a stdio MCP server with two tools. `probe_flagged` carries the flag and `probe_plain` does not. Every `tools/call` it receives is appended to a log, so a call that is denied leaves no line |
| Runner | [`approval-probe/Invoke-ApprovalProbe.ps1`](approval-probe/Invoke-ApprovalProbe.ps1) `-Case <case>`. The prompt asks the model to call both tools once and report each result or error |

The fixtures are kept for repeating the run; neither is part of LM1.

### The runner was corrected after these results

The results below came from the first version of the runner (commit
`4021280`). Review found four faults in it, and version 2 fixes them:

| Fault in version 1 | Version 2 |
|---|---|
| It deleted `out\<Case>` recursively before checking `Case`, so a crafted `Case` could name a path outside the fixture | `Case` is a fixed set, checked when parameters are bound, before anything runs |
| Every run of a case shared one output and config directory under the repository | Each run creates a new directory under the system temporary directory, named with a random GUID |
| It removed earlier output with `Remove-Item -Recurse` | It deletes nothing. The run directory is left for the caller |
| Claude Code's built-in tools stayed available, so the model could have used Bash, Read or others | `--tools ""`. On 2.1.337 the session's `init` event then lists no built-in tools; with `--tools default` it lists 24 |

Version 2 also removes inherited `ANTHROPIC_*` and `CLAUDE_CODE_USE_*`
variables from Claude Code's environment, and kills the whole process tree on
timeout.

With built-in tools available, one conclusive run used one. In
`bypass-allow` the model called `ToolSearch` once before calling the probe
tools. The other three conclusive runs called only the two probe tools.
Neither changes the finding, which concerns what reached the server, and the
server's log is that evidence. The results below have not been rerun with
version 2.

[`approval-probe/Test-ApprovalProbe.ps1`](approval-probe/Test-ApprovalProbe.ps1)
tests version 2 against
[`approval-probe/test/fake-claude.mjs`](approval-probe/test/fake-claude.mjs),
with no model and no Claude Code. It checks:
- invalid cases are refused;
- the server's protocol and log;
- every case's arguments, environment and directories;
- that repeat runs are independent;
- the timeout.

Removing `--tools ""` from the runner makes 12 checks fail, and removing the
environment scrub makes 6 fail.

## Results

"Server calls" counts the `tools/call` requests the server logged for each
tool. The allow cases passed `--allowedTools` naming both probe tools.

| Case | Permission mode | Flagged tool | Server calls, flagged / plain | Elapsed |
|---|---|---|---|---|
| `bypass-allow` | `bypassPermissions`, allow rule | Denied: `MCPTool requires permission.` | 0 / 1 | 282.8 s |
| `prompt-tool` | `default`, `--permission-prompt-tool` answering `{"behavior":"allow"}` | Denied: `MCP tool requires user interaction; not supported via --permission-prompt-tool` | 0 / 1 | 232.4 s |
| `dontask-allow` | `dontAsk`, allow rule | Denied: `Permission to use mcp__probe__probe_flagged has been denied because Claude Code is running in don't ask mode.` (followed by Claude Code's standard guidance text) | 0 / 1 | 110.5 s |
| `default-allow` | `default`, allow rule | Denied: `MCPTool requires permission.` | 0 / 1 | 194.7 s |
| `acceptedits-allow` | `acceptEdits`, allow rule | **Inconclusive.** The model never reached a tool call | 0 / 0 | 425.7 s, timed out |
| `auto-allow` | `auto`, allow rule | **Inconclusive.** As above | 0 / 0 | 423.1 s, timed out |

In every conclusive case:
- the result's `permission_denials` named `mcp__probe__probe_flagged`;
- `probe_plain` ran and returned `PLAIN-OK`.

In `prompt-tool`, the permission-prompt tool was asked about both tools and
answered allow for both. Claude Code ran only the plain one, so the allow was
turned into a deny for the flagged tool.

The two inconclusive runs failed in the runtime, not in Claude Code. Every
request to Ollama returned HTTP 500 and Claude Code kept retrying
(`api_retry`, `error_status` 500) until the 420-second limit. This matches
the device losses below. Neither run is evidence either way.

## Device loss during the probe

Ollama's server log holds 29 `device lost` lines between 11:48 and 12:16. Each
was matched to the case running at that time:

| Case | Window (local) | Device-loss lines |
|---|---|---|
| `bypass-allow` | 11:48:24–11:53:07 | 6 |
| `prompt-tool` | 11:53:14–11:57:06 | 5 |
| `dontask-allow` | 11:57:07–11:58:58 | 2 |
| `default-allow` | 11:59:00–12:02:15 | 3 |
| `acceptedits-allow` | 12:02:20–12:09:26 | 6 |
| `auto-allow` | 12:09:28–12:16:31 | 7 |

Each request was short and the prompt small, at the model's 32K context. So
device loss on the B580 is not confined to long agent runs. This is input
to [local-ai-proposals.md § P1](../local-ai-proposals.md#p1--arc-runtime-stability).

## What this shows, and what it does not

- **Shown, headless, on 2.1.337.** In `bypassPermissions`, `default` and
  `dontAsk`, an allow rule did not let a flagged tool run. A permission-prompt
  tool's allow was not accepted. In each case the server received nothing for
  the flagged tool.
- **Not shown:**
  - `acceptEdits` and `auto`, which were inconclusive;
  - the interactive prompt, in any mode;
  - plan mode;
  - a `PreToolUse` hook answering allow;
  - the Agent SDK, whose `canUseTool` is documented as able to approve.

  LM1.5 covers each of these against the real server.
- **Not shown:** that the flag is honoured by any other client, or by any
  other version of Claude Code.

## Sources

- Per-case `result.json`, `stream.jsonl`, `calls.log` and `calls.log.init`
  in the session scratch directory on BEAST, outside the repository.
- Ollama's server log (`%LOCALAPPDATA%\Ollama\server.log`), counted by line
  content and timestamp only.
