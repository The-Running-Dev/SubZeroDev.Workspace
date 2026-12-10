# Local model tool for Claude Code — proposed

Status: proposed on 2026-12-10, not yet accepted by Ben. Nothing below is
implemented.

## Problem

Ben's stated goal for the local cluster was to "route some request to local qwen,
instead of Sonnet", mixing both "within one session". Today nothing sends any
Claude Code work to a local model, and no Qwen model is configured.

Claude Code sends every model request in a session to one base URL, so a
single session cannot be split between Anthropic and a local model at the
transport level (see the decision log, 2026-12-10). This design keeps Sonnet as
the session model and gives it a tool that hands self-contained text work to a
local model. Sonnet, or Ben in a prompt ("use local for this"), decides when to
call it.

This is phase 5, *Sample consumer*, of
[`local-inference-ollama-gemma4.md`](../setup-llm/docs/architecture/local-inference-ollama-gemma4.md),
built in this repository instead of a downstream one.

## Non-goals

- Routing Claude Code's own model requests (main loop, subagents, background
  tasks) to a local model. `ANTHROPIC_BASE_URL` is not changed.
- Letting the local model write files, run commands, call tools or reach any
  network address. It returns text only.
- Reaching the model through the LiteLLM gateway, or holding any gateway,
  provider or cloud credential.
- A non-loopback Ollama, or any `:cloud` model.
- Codex registration, SkyNetHR integration, embeddings or retrieval.
- Changing the gateway's Gemma aliases or the `ai-cluster` compose stack.
- Pulling a model without an explicit operator switch.

## Contract

### Server

A stdio MCP server, one TypeScript file under `setup-llm/scripts/`, run by the
Node.js that `setup-llm/package.json` already requires. It adds no package
dependency: it implements the three MCP methods it needs (`initialize`,
`tools/list`, `tools/call`) over newline-delimited JSON-RPC.

Configuration comes only from its own environment variables, set at
registration: the Ollama base URL (default `http://127.0.0.1:11434`), the model
(default `qwen2.5-coder:14b`), the context size, the input limits and the
request timeout. It reads no `.env` file and no other environment variable.

Refused at start-up, before any request:

- an Ollama URL whose host is not `127.0.0.1`, `localhost` or `[::1]`, or whose
  scheme is not `http`;
- a model name that ends in `:cloud` or `-cloud`.

### Tool: `local_ask`

Inputs: `task` (the instruction, bounded length) and `files` (zero or more paths,
bounded count). Output: one text block, headed with the model name and a line
saying the content is unverified output from a local model.

The tool description tells the caller it suits self-contained, low-stakes text
work — summaries, a first-pass review, a draft — and that anything it states must
be checked before it is acted on.

### File reading

Claude Code's own permission rules, including `Read` deny rules, do not govern
what an MCP server reads. The tool therefore applies its own rules, and refuses
the whole call (never a partial or truncated read) when any file:

- resolves, after following links and junctions, outside the server's start-up
  working directory (the project Claude Code was started in);
- is inside a `.git` directory, or is named `.env` or `.env.*` (except
  `.env.example`), or ends in `.pem`, `.key`, `.pfx` or `.p12`;
- is not a regular file, is not valid UTF-8, or exceeds the per-file limit;
- would take the combined input past the total limit.

The refusal names the file and the rule, never the file's content.

### Calling the model

One request per call to Ollama's native chat endpoint, non-streaming, with an
explicit context size. Calls are serialised: one GPU serves one request at a time.

Failures return an MCP tool error with a plain message and nothing else:
Ollama unreachable, model not pulled (with the `ollama pull` command to run),
timeout, or a malformed response. **There is no fallback** — never another model,
never the gateway, never Anthropic. The gateway's no-silent-fallback rule is
re-implemented here because this path bypasses the gateway.

### What the server never does

Write a file, start a process, contact any address other than the configured
loopback Ollama, or log a prompt, file content or response to disk or to stderr.
Stderr carries only start-up refusals and error categories.

### Installer

`setup-llm/scripts/workstation/install-local-model-mcp.ps1`, following the
existing MCP installer pattern (`ShouldProcess`, `Test-McpServerRegistered`,
`claude mcp add --scope user`). Opt-in: no default setup path calls it. It checks
Node and Ollama, warns when the model is missing, and pulls it only with
`-PullModel`. `-WhatIf` changes nothing. Re-running on an existing registration
warns and leaves it alone.

### Model output

Untrusted, as
[the local inference plan](../setup-llm/docs/architecture/local-inference-ollama-gemma4.md)
already states. Returning it to Claude as a tool result does not authorise any
action; the label on every result exists so that a reader of the transcript can
tell local output from Claude's own.

## Unmeasured

The model's VRAM use with the chosen context on the Arc B580, its speed, and
whether the default limits fit inside that context are not measured. The slice
measures them and records the numbers. If `qwen2.5-coder:14b` with an 8192-token
context does not fit in 12 GB without CPU offload, the slice stops and reports
rather than picking another model.
