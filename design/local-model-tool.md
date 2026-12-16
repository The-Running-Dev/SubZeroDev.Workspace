# Local model tool for Claude Code — proposed

Status: proposed on 2026-12-10, then revised on 2026-12-11, first after the
local-first pilot and again after checking how Claude Code approves tool calls
and what the MCP lifecycle requires. Corrected the same day after Ben's review
of PR 73: transport, Ollama enforcement and approval criteria. Ben has accepted
the direction in principle but not this contract, and nothing below is
implemented. Production LM1 waits for the evaluation results (see
[30-slices.md § Execution order](30-slices.md#execution-order)). How the model is chosen and how savings are measured are in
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
the device (GPU or CPU, as LM2 qualified it), the context size, the output
reserve, the input limits and the call deadline.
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
  number. Requests are answered as they complete, not in arrival order. A
  `tools/call` whose id matches a call still queued or in progress gets
  `-32600` and starts nothing, so a resent request cannot cause a second
  generation.
- **Cancellation.** `notifications/cancelled` for a call in progress or in the
  queue stops it, closes its connection to Ollama, and sends no response.
  Cancelling an unknown or finished id does nothing.
- **Shutdown.** When stdin closes, the server cancels any call in progress and
  exits within 2 seconds. A forced kill leaves nothing behind to clean up,
  because the server holds no file or child process.

### Tool: `local_ask`

Inputs: `task` (the instruction) and `excerpt` (the text to work on, supplied in
full by the caller), with `additionalProperties: false`. Limits are under
*Budget*. The request to Ollama is a system message, "Do the task using only the excerpt.
Reply with the result only, with no preamble.", then one user message holding
`task`, a blank line and `excerpt`. It sets no temperature, seed or `format`.
Output: one text block, headed by a label naming the model and the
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
2. **Claude Code's mandatory user interaction.** The `_meta` flag above
   requires consent before every call. What counts as passing depends on who
   can give it:
   - **Interactive session in a prompting mode** (`default`, `acceptEdits`,
     `auto`, `bypassPermissions`): Claude Code shows a prompt before every
     call. An allow rule does not skip it, and it has no "don't ask again"
     choice. A call that runs without a prompt fails LM1.5.
   - **Plan mode:** a prompt or a denial. Plan mode may withhold the tool
     altogether, and that also passes. A call that runs without a prompt
     fails LM1.5.
   - **`dontAsk`, interactive or not:** the call is denied without a prompt.
     A prompt or a run fails LM1.5.
   - **`-p` with nobody to ask**, including a `--permission-prompt-tool`: the
     call is denied.
   - **Agent SDK:** the host's answer is the consent (see below).

   In every case a denied call sends nothing to Ollama.
3. **The client check.** On each call, before contacting Ollama, the server
   compares the `clientInfo` from `initialize` with the clients listed below.
   For any other client, or a version below the minimum supported version, it
   returns an
   `unverified-client` error. The check is not a defence against a client
   that lies about itself. It stops the server running unapproved under a
   client that never promised to honour the flag.

Verified so far, on Claude Code 2.1.337 (`clientInfo.name` `claude-code`),
against a probe server whose flagged tool counted every call it received
([evidence](evidence/2026-12-11-approval-probe.md)):

| Mode | Documented behaviour | Observed |
|---|---|---|
| Interactive, `default`, `acceptEdits`, `auto`, `bypassPermissions` | Asks before every call | **Not yet observed.** LM1.5 checks it |
| Interactive, plan | Not documented | **Not yet observed.** LM1.5 checks it |
| Interactive, `dontAsk` | Denied, no prompt | **Not yet observed.** LM1.5 checks it |
| `-p`, `bypassPermissions`, allow rule for the tool | Denied | Denied; 0 calls reached the server |
| `-p`, `dontAsk`, allow rule | Denied | Denied; 0 calls reached the server |
| `-p`, `default`, allow rule | Denied | Denied; 0 calls reached the server |
| `-p`, `acceptEdits`, allow rule | Denied | **Inconclusive**: Ollama returned HTTP 500 after device loss, and no tool was called |
| `-p`, `auto`, allow rule | Denied | **Inconclusive**, as above |
| `-p`, `--permission-prompt-tool` that answers allow | The allow becomes a deny | Denied ("MCP tool requires user interaction; not supported via --permission-prompt-tool"); 0 calls reached the server |
| Agent SDK, `canUseTool` | The callback **can** approve | Not tested |
| `PreToolUse` hooks | Not documented | Not tested |

Two client versions are kept apart:

- **Verified versions** are those on which LM1.5 passed in full, interactive
  and headless. They are listed in the evidence with the date. None is yet:
  2.1.337 has the headless denials above only.
- **The minimum supported version** is the lowest version the server accepts
  (layer 3). It is set to the lowest verified version, and never below one.
  A newer, unverified version is accepted. The documented behaviour of the
  flag is all that stands behind it until the probe and LM1.5 are rerun on
  it. The installer and `doctor-ai-cluster.ps1` say whether the installed
  version is verified.

What this does and does not claim:

- **Claude Code CLI, interactive, verified version.** Every call is preceded
  by a prompt a person answers, or is denied in `dontAsk`.
- **Newer unverified version.** The same, on the strength of the
  documentation only, until the probe is rerun.
- **Unattended (`-p`, `dontAsk`, a permission-prompt tool).** The call fails
  closed and Ollama receives nothing.
- **Agent SDK.** SDK consent is host consent. The host's `canUseTool` callback
  answers, and its allow is the consent this design accepts: the same
  standing as a person's answer at the prompt. Whether a person saw the
  request is the host's business, and the design claims nothing about it. The
  SDK reports the same client name as the CLI (needs evidence), so the server
  cannot tell the two apart. It does not need to.
- **Any other client, or a version below the minimum.** Refused by layer 3.
  No approval is claimed.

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
the model wholly on its configured device, the GPU or the CPU. *C* is at
least 2048: Ollama 0.40.21 raises a smaller `num_ctx` to 2048, so a smaller
*C* would make the budget below describe a context Ollama does not use.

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
- **Ollama may not trim either.** Every generation request sets
  `truncate: false` and `shift: false`. Without them Ollama may drop the start
  of an over-long prompt, or drop the oldest tokens to keep generating once the
  context fills, and still report success. With `truncate: false`, 0.40.21
  refuses an over-long prompt with HTTP 400 before generating anything (seen,
  [runtime checks](evidence/2026-12-11-runtime-checks.md)). That 400 means
  the byte bound failed, so it is reported as `input-too-large`. With
  `shift: false`, 0.40.21 stops at the context limit with HTTP 200 and
  `done_reason: "length"` (seen, LM1.9 in the runtime checks). It stopped
  the same way with `shift` omitted or `true`, so the field guards against a
  runtime that shifts rather than causing the stop. The byte preflight stays
  even so: it refuses before any request, and does not depend on either flag.
- **Output never ends early unnoticed.** The request sets `num_predict` to *R*
  and `num_ctx` to *C*, and `num_gpu` to 0 when the configured device is the
  CPU. A result is a success only when Ollama returns
  `done: true` and `done_reason: "stop"`. The output is also treated as
  truncated when `done_reason` is `"length"`, or when `prompt_eval_count` +
  `eval_count` reaches *C*. A truncated answer is an error, never a success.
- **Thinking.** The request sets `think: false`. Any thinking text the model
  still returns is dropped, not passed on.
- **Deadline.** Each call has one deadline, counted from when the server
  receives it: 300 seconds by default on the GPU, and on the CPU the LM2
  request timeout, 1200 seconds unless Ben changes it before LM2 runs.
  Queueing and model load count towards it.
- **One at a time.** One call is in progress at a time, and up to two more wait
  in arrival order. A call beyond that gets `busy`. Ollama's own queue is
  shared with other clients, such as the gateway and Open WebUI, and counts
  against the same deadline.

### Failures

**An approved call that succeeds makes exactly two requests to Ollama:** one
model-list lookup, then one generation request. No call makes more than one
generation request, and none repeats a request, whatever the outcome.

Every failure is a tool error with a plain message and its category. **There
is no retry and no fallback** — never another model, never the gateway, never
Anthropic, and never a second generation request within one call. A failure
after the generation request was sent is reported, never retried, because
Ollama may already have generated. After a failure the
server keeps no state except its queue, so the next call is independent. A
later success does not erase the failure: each call reports only its own
outcome. The gateway's no-silent-fallback rule is restated here because this
path bypasses the gateway.

| Category | When | Requests to Ollama |
|---|---|---|
| Success | Approved, and the generation passed every check | 2: lookup, generation |
| `invalid-arguments` | Missing, wrong-typed or extra argument | 0 |
| `input-too-large` | `task`, combined, or excerpt over the budget | 0 |
| `input-too-large` | Ollama refused the prompt as larger than the context (HTTP 400). The byte bound failed for this model | 2 |
| `unverified-client` | Client not verified under *Approval* | 0 |
| `busy` | Queue full | 0 |
| `runtime-unavailable` | Ollama not listening | 0 |
| `model-missing` | Model not listed locally; the message gives the `ollama pull` command and pulls nothing | 1 (the model list) |
| `model-not-local` | Model listed with `remote_model` or `remote_host`, or without a digest | 1 |
| `output-truncated` | `done_reason` `length`, or the token sum reaches *C* | 2 |
| `degenerate-output` | Ollama aborts with "token repeat limit reached" | 2 |
| `runtime-error` | Any other HTTP error, a redirect, or a connection reset mid-request. A Vulkan device loss arrives as HTTP 500 on 0.40.21 | 1–2 |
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
- **Transport.** Requests use `node:http` through one agent the server
  creates for itself, `new http.Agent({ proxyEnv: {} })`: no proxy, whatever
  the environment says. Never the global agent, `fetch` or undici. With
  `NODE_USE_ENV_PROXY=1` or `--use-env-proxy`, Node 26 sends the global
  agent's and `fetch`'s requests to the proxy in `HTTP_PROXY`, even for
  127.0.0.1. A dedicated agent went direct, with or without `proxyEnv: {}`
  ([runtime checks](evidence/2026-12-11-runtime-checks.md)). The empty
  `proxyEnv` makes that explicit rather than leaving it to a default.
  `node:http` follows no redirect. A 3xx response is a `runtime-error`.
- **Model.** A name ending in `:cloud` or `-cloud` is refused at start-up.
  On each call, the server reads Ollama's local model list (`/api/tags`) and
  accepts the configured model only when it is listed with a digest and
  without `remote_model` or `remote_host`. Ollama 0.40.21 sets those for a
  remote model and omits them for a local one. That catches a local alias of
  a cloud model, which the name check misses. The generation request then
  names the model with Ollama's explicit `:local` selector, as
  `<name>:<tag>:local`, so Ollama itself refuses to run it remotely: 0.40.21
  answers a cloud alias named that way with 404 `not found` (seen, LM1.9). The
  digest goes in the result label.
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
prompt and every probe tool name found nothing. `OLLAMA_DEBUG` and
`OLLAMA_DEBUG_LOG_REQUESTS` change that. The second, by its name, logs
requests, which would put `task` and `excerpt` in the log. What either writes
is not checked. Both were unset on BEAST at user and machine level on
2026-12-11. The server cannot read Ollama's environment, so the installer and
`doctor-ai-cluster.ps1` report both. Model files and the KV cache stay on the
machine.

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
configured loopback Ollama, use the global HTTP agent or `fetch`, follow a
redirect, use a proxy, send a second generation request, retry, or log a
task, excerpt, response or environment value.

### Installer

`setup-llm/scripts/workstation/install-local-model-mcp.ps1`, following the
existing MCP installer pattern (`ShouldProcess`, `Test-McpServerRegistered`,
`claude mcp add --scope user`). It is opt-in: no default setup path calls it.

- It requires `-Model` and refuses a cloud name.
- It refuses when `claude --version` is below the minimum supported version,
  and says when the version is supported but not verified.
- It adds no permission allow rule. Approval no longer depends on that, but an
  allow rule would only mislead a reader.
- It checks for Node and Ollama, and reports Ollama's cloud setting,
  `OLLAMA_DEBUG` and `OLLAMA_DEBUG_LOG_REQUESTS` without changing them.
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

- The interactive prompt appears in every prompting mode, `dontAsk` denies
  without one, an allow rule does not suppress it, and a rejection sends
  nothing to Ollama (LM1.5).
- What plan mode and a `PreToolUse` hook that answers `allow` do to the flagged
  tool (LM1.5).
- Whether the Agent SDK reports `claude-code` as its client name (LM1.5).
- Where `@modelcontextprotocol/server` departs from the protocol behaviour
  above, such as whether invalid arguments come back as a tool error or as
  `-32602` (LM1.1).
- That Node 22.18's permission model runs a type-stripped `.ts` entry point
  with read access to that file and `setup-llm/node_modules` alone (LM1.2).
- That a dedicated agent with `proxyEnv: {}` sends nothing to a proxy under
  `NODE_USE_ENV_PROXY=1` on Node 22.18 and 24, as it does on 26, and under
  `--use-env-proxy` on the versions that know that flag, which 22.18 does not
  (LM1.2, in CI).
- That `:local` works for a model configured without a tag, once the server
  adds `:latest` (LM1.2). Only `qwen3.5:9b:local` was tried.
- That Ollama stops generating when the server closes the connection on
  timeout or cancellation (LM1.9, from Ollama's log).
- The tokens-per-byte bound and *T* for each candidate model, the context size
  that stays wholly on one device, and whether `think: false` is honoured (LM2).
- Whether a delegated task uses fewer Sonnet tokens than doing it directly
  (LM3).
