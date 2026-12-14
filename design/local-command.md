# Standalone local command — proposed

Status: proposed on 2026-12-14 from Ben's answers to the P2 interview. Not
accepted, and nothing below is implemented. Scope came from
[local-ai-proposals.md § P2](local-ai-proposals.md#p2--standalone-local-command);
slices are S10 to S13 in [30-slices.md](30-slices.md#s10--shared-local-inference-client).
Where this file says "as `local_ask`", the rule is the one in
[local-model-tool.md](local-model-tool.md), and it lives there only.

## Brief

**Problem.** Ben pastes diffs and files into a Claude Code session to have
them summarised or reviewed. Sonnet then spends tokens reading the text and
writing the answer, even for work a local model could do. Nothing in this
repository runs that work locally without Claude Code.

**Who and where.** Ben alone, on any workstation this repository sets up
(Windows, macOS, Ubuntu/Debian), each with its own loopback Ollama.

**Lifespan.** Maintained. The first usable version takes both standard input
and a named file.

**Done when:**
- `git diff | Invoke-LocalAI -Task Review -Model <m> -Device <d>` and the same
  with `-Path <file>` print a labelled local answer to stdout, and write no
  file.
- The byte budgets, truncation rule, failure categories and local-only checks
  are `local_ask`'s, from one shared client module tested once.
- One live run on BEAST, with a model already installed, is recorded.
- An opt-in installer makes the command available; no default setup path
  calls it.

**No qualified model.** LM2 named no default
([evidence](evidence/2026-12-13-lm2-cpu.md)), so the command has none. It
runs whatever model Ben names, on the device he names, and its label says the
output is unverified.

## Non-goals

- An agent loop, tool calls, or more than one generation request per run.
- Editing, creating or deleting any file. Output goes to stdout only.
- Calling Sonnet, the LiteLLM gateway, any cloud model or a non-loopback
  Ollama. No retry and no fallback, as `local_ask`.
- A default model or device, in any parameter, variable or file.
- Reading more than one file, a directory, a glob or a URL.
- Preventing an agent from running it. Ben chose to allow that (decision log,
  2026-12-14).
- Pulling a model, or changing Ollama's own configuration.

## Contract

### Shape

Three pieces, so that the inference rules exist once:

- **Shared client.** One TypeScript module under `setup-llm/scripts/` that
  builds the request, checks the budget, talks to Ollama and classifies the
  outcome, using only Node built-ins. LM1's server uses the same module when
  it is built ([local-model-tool.md § Server](local-model-tool.md#server)).
- **Command entry.** A Node script that reads its input, calls the shared
  client once and writes the result. Node starts it under its permission
  model, with read access to its own code and the one named file only, and no
  file writes, child processes or worker threads.
- **PowerShell function.** `Invoke-LocalAI`, in a module under
  `setup-llm/scripts/modules/`. It validates parameters, collects pipeline
  input and starts the entry with the Node this repository already requires.
  It holds no inference logic.

### Parameters

| Parameter | Rule |
|---|---|
| `-Task` | Required. A preset name, or the instruction itself (see *Task*). |
| `-Model` | Required, every run. Refused when it ends in `:cloud` or `-cloud`. |
| `-Device` | Required, `GPU` or `CPU`. `CPU` sets `num_gpu` 0, as `local_ask`. |
| `-Path` | Optional. One file to use as the excerpt (see *Files*). |
| `-OllamaUrl` | Optional, default `http://127.0.0.1:11434`, under `local_ask`'s address rule. |
| `-ContextSize`, `-OutputReserve`, `-TimeoutSeconds` | Optional, with `local_ask`'s defaults and limits for *C*, *R* and the deadline. |

The excerpt comes from pipeline input or from `-Path`, never both. Both, or
neither, is `invalid-arguments`; the command never waits on an interactive
console for input. The command reads no environment variable and no
configuration file for any of these.

### Task

A `-Task` that equals a preset name, compared case-insensitively over the
whole value, is replaced by the preset's text. Anything else is sent as
written, under `local_ask`'s 2048-byte limit.

| Preset | Text sent | Evaluated |
|---|---|---|
| `Summarize` | Summarise the change in this git diff for a reviewer in at most 8 bullet points. State only what the diff shows. | Yes: LM2's W1 instruction, word for word |
| `Review` | Review this code or diff. Report each real defect as one line saying where it is, what is wrong and its effect. Report nothing else. If there is none, reply `No defects found`. | No. LM2's W2 instruction assumed one seeded defect and line numbers, so it could not be reused |

A preset's text changes only by amending this table. The request is otherwise
`local_ask`'s: the same system message, then the task, a blank line and the
excerpt.

### Input

- **Pipeline.** PowerShell delivers lines as strings. The function joins them
  with LF and passes them to the entry as UTF-8 on its standard input. Line
  endings and the original byte encoding of a native command's output are not
  kept. The budget counts the UTF-8 bytes the entry receives.
- **Empty input** is `invalid-arguments`, from either source.
- **Budget.** `local_ask`'s byte limits, checked before any request to
  Ollama. Over a limit is refused whole, never truncated.

### Files

`-Path` names exactly one file, taken literally:

- No wildcard expansion, and no directory, device, named pipe or Windows
  alternate data stream (a `:` after the drive letter).
- A link is followed to its target, which must be a regular file. The Node
  permission grant names that resolved path, so the runtime refuses any other
  read.
- No location limit. The text goes only to loopback Ollama and stdout. Ben
  chose this over limiting reads to the current repository (decision log,
  2026-12-14).
- The size is checked before reading. A file over the budget is
  `input-too-large`, and none of it is read.
- The content must be valid UTF-8, with a leading byte-order mark dropped,
  and contain no NUL byte. Otherwise it is `not-text`.

### Output

- **stdout, on success only:** `local_ask`'s label (model, first 12
  characters of the digest, and the line saying it is unverified output from
  a local model), the preset name if one was used, a blank line, then the
  answer. Thinking text is dropped, as `local_ask`.
- **stderr, on failure only:** one line, `Invoke-LocalAI: <category>:
  <message>`. It never holds task, excerpt, file content, response or
  environment text.
- **Exit code:** 0 on success, 1 on any failure.
- **Nowhere else.** No file, clipboard, log, history entry or network address
  other than loopback Ollama. Piping the output onward is the caller's act.

### Failures

`local_ask`'s categories and request counts, with these differences:

| Category | Change |
|---|---|
| `unverified-client`, `busy` | Not used. There is no MCP client, and each run is one request with no queue of its own. Ollama's own queue counts against the deadline |
| `cancelled` | Ctrl+C or the function's pipeline being stopped. The connection to Ollama is closed and the exit code is 1 |
| `file-not-found` | `-Path` does not exist. 0 requests |
| `not-a-file` | `-Path` is a directory, device, pipe, stream or wildcard. 0 requests |
| `not-text` | Not UTF-8, or contains a NUL byte. 0 requests |

No retry and no fallback, as `local_ask`.

### Agents

The command has no approval step. An agent with a shell, such as Claude Code
or Codex, can run it without `local_ask`'s per-call prompt; the agent's own
shell permission is then the only gate. The command does not detect or refuse
that. Ben chose to allow it (decision log, 2026-12-14).

### Installer

`setup-llm/scripts/workstation/install-local-ai-command.ps1`, opt-in, on every
platform the setup scripts support:

- Adds one `Import-Module` line for the module to the current user's
  PowerShell profile, and nothing else. Re-running finds the line and changes
  nothing.
- Checks for Node and Ollama, and reports Ollama's cloud setting,
  `OLLAMA_DEBUG` and `OLLAMA_DEBUG_LOG_REQUESTS` without changing them, as
  `local_ask`'s installer.
- Stores no model or device, and pulls nothing.
- `-WhatIf` changes nothing.

## Needs evidence

- That Node's permission model, on Node 22.18, 24 and BEAST's, refuses a read
  of a file other than the granted one when the entry is type-stripped
  TypeScript (S11, before the entry is written).
- How PowerShell 7 delivers a native command's non-ASCII output down the
  pipeline on each platform (S11).
- That a live run on BEAST completes, with the model and device recorded
  (S13).
