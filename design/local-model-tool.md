# Local model tool for Claude Code — proposed

Status: proposed on 2026-12-10, then revised on 2026-12-11, first after the
local-first pilot and again after checking how Claude Code approves tool calls
and what the MCP lifecycle requires. Ben has not accepted it, and nothing below
is implemented. How the model is chosen and how savings are measured are in
[local-model-evaluation.md](local-model-evaluation.md). The evidence behind
this revision is under [evidence/](evidence/).

## Problem

Ben's stated goal for the local cluster was to "route some request to local qwen,
instead of Sonnet", mixing both "within one session". Today nothing sends any
Claude Code work to a local model, and this repository configures no Qwen model.

Claude Code sends every model request in a session to one base URL, so a
single session cannot be split between Anthropic and a local model at the
transport level (see the decision log, 2026-12-10). This design keeps Sonnet as
the session model and gives it a tool that hands a piece of text, supplied in
the call, to a local model. Ben decides when it is used: Sonnet calls it only
when Ben asks for the local model in the current request ("use local for
this"), and Claude Code asks Ben to approve every call.

Whether this saves any Sonnet use is not known. The tool is proposed as a way
to choose local generation deliberately, not as a saving. The savings question
is answered by measurement (LM3), task by task.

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
- A non-loopback Ollama, or any cloud model.
- Retrying a failed call, or falling back to another model, the gateway or
  Anthropic.
- Unattended use. A session with nobody to approve the call gets a refusal.
- Claiming mandatory approval for any client not verified under *Approval*.
- A built-in default model before LM2 recommends one.
- Codex registration, SkyNetHR integration, embeddings or retrieval.
- A standalone command outside Claude Code. It is a separate proposal in
  [local-ai-proposals.md](local-ai-proposals.md).
- Changing the gateway's aliases or the `ai-cluster` compose stack.
- Changing Ollama's own configuration, or pulling a model without an explicit
  operator switch.

## Contract

### Server

A stdio MCP server, one TypeScript file under `setup-llm/scripts/`, run by the
Node.js that `setup-llm/package.json` already requires. It is built on
`@modelcontextprotocol/server`, pinned exactly (decision log, 2026-12-11). The
behaviour under *Protocol* is what the tests check, whichever code provides it.

Node starts it under its permission model, with read access to its own script
and `setup-llm/node_modules` only: no file writes, child processes or worker
threads. So the "reads and
writes no file" rule is enforced by the runtime, not only by the code.

Configuration comes only from its own environment variables, set at
registration: the Ollama base URL (default `http://127.0.0.1:11434`), the model,
the context size, the output reserve, the input limits and the call deadline.
The model has no default: registration requires one. The server reads no `.env`
file and no other environment variable. It runs with Claude Code's environment,
whatever that holds, and reads, logs and forwards none of it.

### Protocol

MCP revision `2025-11-25`, the version Claude Code 2.1.337 requested in the
approval probe. Over stdio:

- **Framing.** One JSON-RPC message per line, UTF-8. Nothing else is written
  to stdout. stderr carries only the lines listed under *MCP server logging*.
- **`initialize`.** If the client requests a revision the server supports, the
  server answers with that revision; otherwise it answers with its latest
  supported revision, and the client decides whether to continue. It declares
  the `tools` capability only (`listChanged: false`). The client's `clientInfo`
  is kept for *Approval*.
- **Order.** Before `initialize` is answered, any request other than `ping`
  gets a JSON-RPC error. `notifications/initialized` is accepted and needs no
  reply.
- **`ping`** returns `{}` at any time, including while a call is in progress.
- **`tools/list`** returns exactly one tool, `local_ask`.
- **`tools/call`.** An unknown tool name is a JSON-RPC error (`-32602`). Bad
  arguments, refusals and every failure under *Failures* are tool results with
  `isError: true`, so the caller can read them.
- **Errors.** Unparseable input gives `-32700` with a null id. A message that
  is not a JSON-RPC 2.0 request, including a JSON array (the revision has no
  batches), gives `-32600`. An unknown method gives `-32601`. An unknown
  notification is ignored.
- **Ids.** Every response carries its request's id unchanged, string or
  number. Requests are answered as they complete, not in arrival order.
- **Cancellation.** `notifications/cancelled` for a call in progress or in the
  queue stops it, closes its connection to Ollama, and sends no response.
  Cancelling an unknown or finished id does nothing.
- **Shutdown.** When stdin closes, the server cancels any call in progress and
  exits within 2 seconds. A forced kill leaves nothing behind to clean up,
  because the server holds no file or child process.

### Tool: `local_ask`

Inputs: `task` (the instruction) and `excerpt` (the text to work on, supplied in
full by the caller), with `additionalProperties: false`. Limits are under
*Budget*. Output: one text block, headed by a label naming the model and the
first 12 characters of its digest, and a line saying the content is unverified
output from a local model.

The `tools/list` entry carries
`"_meta": {"anthropic/requiresUserInteraction": true}` (see *Approval*).

The tool description says to call it only when the user explicitly asks for
the local model in the current request, never on the caller's own judgement. It
says the tool suits self-contained, low-stakes text work such as summaries, a
first-pass review or a draft, and that anything it states must be checked
before it is acted on.

### Approval

The tool runs only when Ben asks for the local model in the current request,
and only after he approves that call. Three layers hold this:

1. **The description** tells Sonnet when to call the tool. This is guidance,
   not enforcement.
2. **Claude Code's mandatory user interaction.** The `_meta` flag above makes
   Claude Code ask before every call, in every permission mode, including
   `bypassPermissions` and `auto`. An allow rule does not skip the prompt, and
   the prompt has no "don't ask again" choice. Where nobody can answer, the
   call is denied.
3. **The client check.** On each call, before contacting Ollama, the server
   compares the `clientInfo` from `initialize` with the clients verified below.
   For any other client, or a lower version, it returns an
   `unverified-client` error. The check is not a defence against a client
   that lies about itself. It stops the server running unapproved under a
   client that never promised to honour the flag.

Verified so far, on Claude Code 2.1.337 (`clientInfo.name` `claude-code`),
against a probe server whose flagged tool counted every call it received
([evidence](evidence/2026-12-11-approval-probe.md)):

| Mode | Documented behaviour | Observed |
|---|---|---|
| Interactive, every permission mode | Asks before every call | **Not yet observed.** LM1.5 checks it |
| `-p`, `bypassPermissions`, allow rule for the tool | Denied | Denied; 0 calls reached the server |
| `-p`, `dontAsk`, allow rule | Denied | Denied; 0 calls reached the server |
| `-p`, `default`, allow rule | Denied | Denied; 0 calls reached the server |
| `-p`, `acceptEdits`, allow rule | Denied | **Inconclusive**: Ollama returned HTTP 500 after device loss, and no tool was called |
| `-p`, `auto`, allow rule | Denied | **Inconclusive**, as above |
| `-p`, `--permission-prompt-tool` that answers allow | The allow becomes a deny | Denied ("MCP tool requires user interaction; not supported via --permission-prompt-tool"); 0 calls reached the server |
| Agent SDK, `canUseTool` | The callback **can** approve | Not tested |
| Plan mode; `PreToolUse` hooks | Not documented | Not tested |

What this does and does not claim:

- **Claude Code CLI, interactive.** Approval is mandatory and human, at a
  version the LM1 acceptance tests pass on. The server's minimum version is
  that version. Raising it, or adding a client, needs that client's own
  probe result.
- **Unattended (`-p`, `dontAsk`, a permission-prompt tool).** The call fails
  closed and Ollama receives nothing.
- **Agent SDK.** The host's `canUseTool` callback decides, and it can approve
  without a person. The SDK reports the same client name as the CLI (needs
  evidence), so the server cannot tell the two apart. For the SDK the design
  claims only that the host was asked: not that a person approved.
- **Any other or older client.** Refused by layer 3. No approval is claimed.

### Text only

The tool reads nothing. It has no path argument, opens no file, and expands
nothing in `task` or `excerpt` — a path, URL or glob in them is sent to the
model as written. Claude Code's own permission rules, including `Read` deny
rules, therefore stay the only file boundary: the excerpt is text the session
already holds.

### Budget

Let *C* be the context size, *R* the output reserve (the most tokens the
model may generate) and *T* the template reserve (the chat template plus the
server's fixed instruction text, measured per model in LM2). Proposed
defaults: *C* 16384, *R* 2048 and *T* 1024, with *C* at a size where LM2 showed
the model fully on the GPU.

- **Input fits by construction.** `task` is at most 2048 UTF-8 bytes. `task`
  and `excerpt` together are at most *C* − *R* − *T* bytes (13312 with the
  defaults). The check counts bytes, not tokens, because the candidate
  tokenizers emit at most one token per input byte: Qwen uses byte-level BPE,
  and Gemma uses SentencePiece with byte fallback. Bytes plus *T* is therefore
  an upper bound on prompt tokens. This needs no tokenizer and is checked
  before any request. LM2 checks the bound per model with a multibyte
  adversarial fixture. Usable input is about a third of what a token count
  would allow.
- **Refusals are whole.** An input over a limit is refused with the limit and
  the byte counts, never truncated, and Ollama receives nothing.
- **Output never ends early unnoticed.** The request sets `num_predict` to *R*
  and `num_ctx` to *C*. A result is a success only when Ollama returns
  `done: true` and `done_reason: "stop"`. The output is also treated as
  truncated when `done_reason` is `"length"`, or when `prompt_eval_count` +
  `eval_count` reaches *C*. A truncated answer is an error, never a success.
- **Thinking.** The request sets `think: false`. Any thinking text the model
  still returns is dropped, not passed on.
- **Deadline.** Each call has one deadline, 300 seconds by default, counted
  from when the server receives it. Queueing and model load count towards it.
- **One at a time.** One call is in progress at a time, and up to two more wait
  in arrival order. A call beyond that gets `busy`. Ollama's own queue is
  shared with other clients, such as the gateway and Open WebUI, and counts
  against the same deadline.

### Failures

Every failure is a tool error with a plain message and its category. **There
is no retry and no fallback** — never another model, never the gateway, never
Anthropic, and never a second request within one call. After a failure the
server keeps no state except its queue, so the next call is independent. A
later success does not erase the failure: each call reports only its own
outcome. The gateway's no-silent-fallback rule is restated here because this
path bypasses the gateway.

| Category | When | Requests to Ollama |
|---|---|---|
| `invalid-arguments` | Missing, wrong-typed or extra argument | 0 |
| `input-too-large` | `task`, combined, or excerpt over the budget | 0 |
| `unverified-client` | Client not verified under *Approval* | 0 |
| `busy` | Queue full | 0 |
| `runtime-unavailable` | Ollama not listening | 0 |
| `model-missing` | Model not listed locally; the message gives the `ollama pull` command and pulls nothing | 1 (the model list) |
| `model-not-local` | Model listed as remote or without a digest | 1 |
| `output-truncated` | `done_reason` `length`, or the token sum reaches *C* | 2 |
| `degenerate-output` | Ollama aborts with "token repeat limit reached" | 2 |
| `runtime-error` | Any other HTTP error, a redirect, or a connection reset mid-request, such as a Vulkan device loss | 1–2 |
| `malformed-response` | Not JSON, missing `message.content`, empty content, or `done` not true | 2 |
| `timeout` | Deadline passed; the request is closed | 1–2 |
| `cancelled` | `notifications/cancelled`; no response is sent | 0–2 |

The server cannot tell a Vulkan device loss from other resets, because it reads
no log. `doctor-ai-cluster.ps1` and the evaluation harness find device losses
in Ollama's server log.

### Local only

- **Address.** The Ollama URL must use `http`, the literal host `127.0.0.1` or
  `[::1]`, and an explicit port. Anything else is refused at start-up.
  `localhost` is refused too: it is resolved through the hosts file and DNS.
- **Transport.** Requests use `node:http`, which follows no redirect and
  ignores proxy environment variables. A 3xx response is a `runtime-error`.
- **Model.** A name ending in `:cloud` or `-cloud` is refused at start-up.
  On each call, the server reads Ollama's local model list and accepts the
  configured model only when it is listed with a digest and without the
  remote fields Ollama sets for cloud models. That catches a local alias of a
  cloud model, which the name check misses. The exact field names need
  checking on the pinned Ollama version. The digest goes in the result
  label.
- **Ollama's own cloud access** is Ollama's setting (`OLLAMA_NO_CLOUD=1`, or
  `disable_ollama_cloud` in its `server.json`), not the server's. On BEAST it is
  currently on: the server log reports `Ollama cloud disabled: false`. The
  installer reports that state and changes nothing; turning it off is Ben's
  workstation change.
- **Offline.** The tool needs no network beyond loopback. LM1.9 runs the live
  smoke with the network disconnected, if Ben agrees.

### Where the text goes

**Local inference.** `task` and `excerpt` go over loopback to the Ollama
process on the same machine. At Ollama's default log level, its server log
held no prompt or response text: searching it for words from every pilot
prompt and every probe tool name found nothing. With `OLLAMA_DEBUG` set, the
contents are not known, so the installer reports that setting too. Model files
and the KV cache stay on the machine.

**Anthropic context.** The local model never sees Sonnet's context, but Sonnet
sees everything. Sonnet writes `task` and `excerpt` as output tokens. The
result enters Sonnet's context as a tool result and is sent to Anthropic with
every later request in the session until compaction drops it. It counts
against the context window and against usage (as cache reads after the first
request). So the tool keeps nothing private from Anthropic. What it moves to
the local model is the *generation* of the result, not the reading of the
excerpt.

**Transcript.** Claude Code stores the call's input and its result in the
session transcript on disk, in the user's Claude Code configuration directory,
for as long as its transcript retention setting keeps them.

**MCP server logging.** The server writes no file. Its stderr carries only a
start-up refusal reason, or a call's category and duration, never task,
excerpt or response text. Claude Code may keep MCP stderr in its own debug
logs, so those lines are written to be safe anywhere.

### What the server never does

Read a file other than its own code, write any file, start a process, contact any address other than the
configured loopback Ollama, follow a redirect, use a proxy, retry, or log a
task, excerpt, response or environment value.

### Installer

`setup-llm/scripts/workstation/install-local-model-mcp.ps1`, following the
existing MCP installer pattern (`ShouldProcess`, `Test-McpServerRegistered`,
`claude mcp add --scope user`). It is opt-in: no default setup path calls it.

- It requires `-Model` and refuses a cloud name.
- It refuses when `claude --version` is below the server's verified minimum.
- It adds no permission allow rule. Approval no longer depends on that, but an
  allow rule would only mislead a reader.
- It checks for Node and Ollama, and reports Ollama's cloud and debug-log
  settings without changing them.
- It warns when the model is missing, and pulls it only with `-PullModel`.
- `-WhatIf` changes nothing.
- Re-running on an existing registration warns and leaves it alone.

### Model output

Untrusted, as
[the local inference plan](../setup-llm/docs/architecture/local-inference-ollama-gemma4.md)
already states. Returning it to Claude as a tool result does not authorise any
action; the label on every result exists so that a reader of the transcript can
tell local output from Claude's own.

## Needs evidence

Each item below is checked by the slice that names it. It is not assumed.

- The interactive prompt appears in every permission mode, an allow rule does
  not suppress it, and a rejection sends nothing to Ollama (LM1.5).
- What plan mode and a `PreToolUse` hook that answers `allow` do to the flagged
  tool (LM1.5).
- Whether the Agent SDK reports `claude-code` as its client name (LM1.5).
- Where `@modelcontextprotocol/server` departs from the protocol behaviour
  above, such as whether invalid arguments come back as a tool error or as
  `-32602` (LM1.1).
- That Node 22.18's permission model runs a type-stripped `.ts` entry point
  with read access to that file and `setup-llm/node_modules` alone (LM1.2).
- The field names Ollama 0.40.21 uses to mark a remote model in its model list
  (LM1.2).
- That Ollama stops generating when the server closes the connection on
  timeout or cancellation (LM1.9, from Ollama's log).
- The tokens-per-byte bound and *T* for each candidate model, the context size
  that stays fully on the GPU, and whether `think: false` is honoured (LM2).
- Whether a delegated task uses fewer Sonnet tokens than doing it directly
  (LM3).
