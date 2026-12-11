# Local model tool for Claude Code — proposed

Status: proposed on 2026-12-10 and revised on 2026-12-11 after the local-first
pilot; not yet accepted by Ben. Nothing below is implemented.

## Problem

Ben's stated goal for the local cluster was to "route some request to local qwen,
instead of Sonnet", mixing both "within one session". Today nothing sends any
Claude Code work to a local model, and no Qwen model is configured.

Claude Code sends every model request in a session to one base URL, so a
single session cannot be split between Anthropic and a local model at the
transport level (see the decision log, 2026-12-10). This design keeps Sonnet as
the session model and gives it a tool that hands a piece of text, supplied in
the call, to a local model. Ben decides when it is used: Sonnet calls it only
when Ben asks for the local model in the current request ("use local for
this").

This is phase 5, *Sample consumer*, of
[`local-inference-ollama-gemma4.md`](../setup-llm/docs/architecture/local-inference-ollama-gemma4.md),
built in this repository instead of a downstream one.

## Non-goals

- Routing Claude Code's own model requests (main loop, subagents, background
  tasks) to a local model. `ANTHROPIC_BASE_URL` is not changed.
- Letting the local model write files, run commands, call tools or reach any
  network address. It returns text only.
- Sonnet calling the tool on its own judgement, to save cost or time, or for
  any reason other than Ben's request.
- Reading files or any other source. The tool sees only the text in its call.
- Keeping text away from Anthropic. Everything sent to the tool and everything
  it returns passes through Sonnet's context (see *Where the text goes*).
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

Inputs: `task` (the instruction) and `excerpt` (the text to work on, supplied in
full by the caller), each with its own length limit. No other argument is
accepted. A call over either limit, or whose request would not fit the
configured context, is refused whole: never truncated. Output: one text block,
headed with the model name and a line saying the content is unverified output
from a local model.

The tool description tells the caller it suits self-contained, low-stakes text
work — summaries, a first-pass review, a draft — and that anything it states must
be checked before it is acted on.

### Explicit invocation

The tool runs only when Ben asks for the local model in the current request.
Two layers hold that:

- **The tool description** says to call it only when the user explicitly asks
  for the local model in the current request, and never on the caller's own
  judgement.
- **Per-call approval.** The installer adds no permission allow rule for the
  tool, so Claude Code asks Ben before each call.

The server cannot tell who decided to call it, and does not try: an argument
saying "the user asked" would be set by the caller and prove nothing. Under a
permission mode that skips prompts, or once Ben adds an allow rule for it, the
description is the only layer left. That is a known limit, not prevented.

### Text only

The tool reads nothing. It has no path argument, opens no file, and expands
nothing in `task` or `excerpt` — a path, URL or glob in them is sent to the
model as written. Claude Code's own permission rules, including `Read` deny
rules, therefore stay the only file boundary: the excerpt is text the session
already holds.

### Where the text goes

- `task` and `excerpt` are already in Sonnet's context, because Sonnet writes
  them, and the session transcript stores them as the tool call's input.
- The result comes back as a tool result. It enters Sonnet's context, is sent
  to Anthropic with every later request in the session until compaction drops
  it, counts against the context window, and is stored in the session
  transcript on disk like any other tool result.
- So the tool keeps nothing private from Anthropic. What it moves to the local
  model is the generation of the result, not the reading of the excerpt —
  Sonnet spends output tokens copying the excerpt into the call.

### Calling the model

One request per call to Ollama's native chat endpoint, non-streaming, with an
explicit context size. Calls are serialised: one GPU serves one request at a time.

Failures return an MCP tool error with a plain message and nothing else:
Ollama unreachable, model not pulled (with the `ollama pull` command to run),
timeout, or a malformed response. **There is no fallback** — never another model,
never the gateway, never Anthropic. The gateway's no-silent-fallback rule is
re-implemented here because this path bypasses the gateway.

### What the server never does

Read or write a file, start a process, contact any address other than the
configured loopback Ollama, or log a task, excerpt or response to disk or to
stderr.
Stderr carries only start-up refusals and error categories.

### Installer

`setup-llm/scripts/workstation/install-local-model-mcp.ps1`, following the
existing MCP installer pattern (`ShouldProcess`, `Test-McpServerRegistered`,
`claude mcp add --scope user`). Opt-in: no default setup path calls it. It adds
no permission allow rule for the tool (see *Explicit invocation*). It checks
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
