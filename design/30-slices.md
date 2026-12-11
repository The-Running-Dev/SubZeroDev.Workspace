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

- LM1.1 The server answers `initialize`, `tools/list` and `tools/call` over stdio
  and lists exactly one tool, `local_ask`; tested by spawning it.
- LM1.2 Start-up refuses a non-loopback or non-`http` Ollama URL and a `:cloud` or
  `-cloud` model, each with a negative test.
- LM1.3 `tools/list` shows only the `task` and `excerpt` inputs, and the
  description states the explicit-invocation rule. A call with any other
  argument, over either length limit, or too large for the configured context
  is refused whole, each with a negative test. A path in `excerpt` is sent as
  written: a canary file it names is never opened, and its content never
  reaches the fake Ollama.
- LM1.4 Against a fake loopback Ollama: the request carries the configured model
  and context size; the result carries the label; unreachable, missing model,
  timeout and malformed responses each return a tool error with no fallback
  request made.
- LM1.5 No test run writes a file outside its temporary directory, and stderr
  carries no task, excerpt or response.
- LM1.6 The installer registers with `claude mcp add --scope user`, adds no
  permission allow rule for the tool, warns on an existing registration,
  changes nothing under `-WhatIf`, and pulls only with `-PullModel`; Pester
  tests cover each.
- LM1.7 A live smoke, run once by hand: pull the model, register, ask through a
  real Claude Code session, confirm Claude Code asks before the call, and record
  the `ollama ps` VRAM figure, context size, response time and any Vulkan
  `device lost` line in Ollama's server log in the local inference plan's
  phase 5 row.
- LM1.8 `setup-specification.md` and `local-ai-compute-cluster.md` state the
  narrowed MCP rule, and the local inference plan's phase 5 row describes the
  tool: called only on Ben's request, text only, and its result entering
  Sonnet's context, later requests to Anthropic and the session transcript.
