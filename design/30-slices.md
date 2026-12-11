# Slices

## AI settings S1 — implemented, live activation excluded

Accepted by Ben on 2026-10-30. Contract: [AI settings S1](ai-settings-s1.md).

- Capture/status/restore and a repo-local skill wrapper, guarded by an explicit
  temporary sandbox. No live defaults or installed skill.
- Complete owned preference snapshots, redacted classification, JSON merge and
  lexical TOML edits validated by the full parser.
- Fingerprint retries, private backups, conditional rollback and known race
  limitations tested using synthetic profiles.
- Acceptance map and commands: [operator guide](../setup-llm/docs/ai-settings-s1.md).
- Local Python and Pester verification completed; consult the PR for remote CI results.
  Real running-Codex/profile experiment remains excluded by the user's scope.

Later slices remain proposed: encryption/secrets and independent key recovery,
Desktop/ChatGPT, authored text, skills inventory, live setup and schedules.

## Local model tool LM1 — proposed

Contract: [local model tool](local-model-tool.md). Not accepted yet.
Implementation is not authorised. Every count of requests below is measured by a
fake loopback Ollama that records each request it receives.

- LM1.1 **Protocol.** `@modelcontextprotocol/server` is pinned exactly and
  locked. Spawned over stdio, the server:
  - negotiates the protocol revision both ways (one supported, one not);
  - refuses requests before `initialize`;
  - accepts `notifications/initialized`, and answers `ping` during a call;
  - lists exactly one tool;
  - returns `-32700`, `-32600` (including for a JSON array), `-32601` and
    `-32602` as specified;
  - echoes string and number ids, and answers concurrent requests by id;
  - writes only JSON-RPC lines to stdout;
  - exits within 2 seconds of stdin closing, with a call in progress.
- LM1.2 **Start-up and local only.** Start-up refuses each of:
  - a non-`http` URL, a non-literal-loopback host (including `localhost`), a
    missing port;
  - a missing model, and a `:cloud` or `-cloud` model.

  Each has a negative test. Per call, a model the fake lists as remote, or
  without a digest, gives `model-not-local` and no generation request, and a
  3xx answer is followed nowhere. Proxy environment variables do not change
  where requests go. The server runs under Node's permission model with read
  access to its own file and `setup-llm/node_modules` only, and a test confirms a file write and a child
  process are both refused. Before this criterion is written as code, the
  field names Ollama 0.40.21 uses for remote models are checked, and so is
  the permission model running a type-stripped entry point.
- LM1.3 **Approval metadata and client check.**
  - `tools/list` carries `_meta["anthropic/requiresUserInteraction"]: true`,
    only the `task` and `excerpt` inputs, `additionalProperties: false`, and
    the explicit-invocation description.
  - A call from a client name other than `claude-code`, or below the minimum
    version, gets `unverified-client`, and 0 requests reach the fake.
  - So does a call with no `initialize`.
- LM1.4 **Budget.** Each of these is refused whole, with 0 requests to the
  fake:
  - an oversized `task`;
  - an excerpt over the combined limit;
  - a combined overflow made only of multibyte characters;
  - an unknown argument;
  - a wrong type.

  At exactly the limit the call goes ahead. A path in `excerpt` is sent as
  written: a canary file it names is never opened, and its content never
  reaches the fake.
- LM1.5 **Live approval, on BEAST's Claude Code, interactively.** In each
  permission mode the installed version offers, with an allow rule for the
  tool present:
  - the prompt appears on every call;
  - rejecting it sends 0 requests to Ollama;
  - approving sends 1.

  Also recorded: what plan mode does, what a `PreToolUse` hook answering
  `allow` does, and the client name the Agent SDK reports. The headless
  results in
  [evidence/2026-12-11-approval-probe.md](evidence/2026-12-11-approval-probe.md)
  are repeated against the real server. The tested version becomes the
  server's minimum version. Any mode where a call runs unprompted stops the
  slice: it does not ship with a weaker claim.
- LM1.6 **Inference outcomes against the fake.** Each case returns its
  category, makes no further request, and the next call succeeds:
  - `done_reason` `length`;
  - token sum reaching *C*;
  - token-repeat HTTP 500;
  - another HTTP 500;
  - a connection reset mid-stream;
  - non-JSON; missing content; empty content;
  - model missing;
  - runtime unavailable;
  - timeout, where the fake sees its connection closed;
  - cancellation, where no response is sent and the fake sees its connection
    closed;
  - queue full (`busy`).

  A success carries the label and digest, and drops any thinking text.
- LM1.7 **Logging and files.** No test run writes a file outside its temporary
  directory. stderr carries no task, excerpt or response text, and no
  environment value, checked with canary strings in all four.
- LM1.8 **Installer.** It:
  - requires `-Model` and refuses a cloud name;
  - refuses a Claude Code below the minimum version;
  - registers with `claude mcp add --scope user`, adding no allow rule;
  - reports Ollama's cloud and debug-log settings without changing them;
  - warns on an existing registration;
  - changes nothing under `-WhatIf`;
  - pulls only with `-PullModel`.

  Pester tests cover each.
- LM1.9 **Live smoke**, run once by hand with a model already installed (no
  download unless Ben authorises one). Register the tool, ask through a real
  session, approve once and reject once. Record:
  - the `ollama ps` VRAM figure, context size and response time;
  - any Vulkan `device lost` line;
  - whether Ollama's log shows generation stopping after a timeout and after a
    cancellation;
  - if Ben agrees, the same call with the network disconnected.

  The record goes in the local inference plan's phase 5 row.
- LM1.10 **Documentation.**
  - `setup-specification.md` and `local-ai-compute-cluster.md` state the
    narrowed MCP rule.
  - The local inference plan's phase 5 row describes the tool: called only on
    Ben's request and only after his approval, text only, and its result
    entering Sonnet's context, later requests to Anthropic and the session
    transcript.

## Local model comparison LM2 — proposed

Method: [local model evaluation](local-model-evaluation.md), *LM2*. Not
accepted yet. Runs before LM1's default recommendation and needs no LM1 code.

- LM2.1 The seven workload fixtures and their rubrics are committed before any
  run, with no private code, and each acceptance check rejects a known-bad
  answer.
- LM2.2 `qwen3.5:9b` and `gemma4:12b` are measured as the method states, on
  the installed digests. `qwen2.5-coder:14b` is measured only after Ben
  authorises its download. Until then, its row reads "not measured", not a
  guess.
- LM2.3 Results are recorded, every request classified, and retries counted as
  failures followed by recovery. The results go in a dated evidence file, with
  the decision log naming the recommended model and *C*, *R* and *T*, or
  stating that no candidate is eligible.

## Delegation measurement LM3 — proposed

Method: [local model evaluation](local-model-evaluation.md), *LM3*. Not
accepted yet. Needs LM1 merged, or a prototype Ben authorises, and LM2's model.

- LM3.1 Paths A, B and C run for every workload, three times each, in rotated
  order. Sonnet usage comes from the session transcripts through AgentKit's
  `measure-session.ts`, with its four token counts kept apart.
- LM3.2 The evidence file keeps subscription consumption, API-equivalent price
  and measured spend in separate columns, with "not measured" where no billing
  record exists.
- LM3.3 The decision log records one recommendation per workload: delegate, do
  not delegate, or inconclusive. The tool's documentation is changed to name
  only the workloads that were recommended.
