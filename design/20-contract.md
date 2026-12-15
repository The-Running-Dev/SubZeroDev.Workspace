# Workspace contracts

## AI settings preservation S1

The [accepted S1 contract](ai-settings-s1.md) defines the temporary-profile-only
capture, status and restore commands. Ben accepted the S1 defaults on 2026-10-30
and explicitly excluded live settings from this implementation and its tests.

## Optional hook configuration audit

The [operator contract](../setup-llm/docs/security/hook-configuration-audit.md)
defines the bounded, read-only audit and its interpretation. Configuration presence
must never be promoted to evidence of host loading, trust, execution or latency.
AgentKit retains installer validation; SkyNetHR retains runtime observability and policy.

## Local model tool (proposed)

The [proposed contract](local-model-tool.md) defines an opt-in stdio MCP tool that
lets a Claude Code session hand text it supplies to a loopback Ollama model, only
when Ben asks for it. No call runs without consent: Claude Code asks before every
call in a prompting mode and denies it where it cannot ask, and under the Agent
SDK the host's answer is the consent. The tool refuses any other client, and any
Claude Code below the minimum supported version. It reads no file, and
refuses input that would not fit rather than truncating it. It never reports a
truncated answer as a success, and never retries or falls back. Its result
enters Sonnet's context and the session transcript like any tool result. It
narrows the MCP tool-plane rule for this tool only: it may call loopback Ollama,
and it never holds a gateway, provider or cloud credential. It has no default
model until the [model comparison](local-model-evaluation.md) recommends one.
Not accepted yet.

## Standalone local command

The [contract](local-command.md) defines `Invoke-LocalAI`, an opt-in
PowerShell command that sends standard input, or one named file, with a task
to a loopback Ollama model and prints the labelled answer to stdout. It shares
one inference client with the local model tool, so the budgets, failure
categories and local-only rules exist once. It needs a model and a device on
every run, writes no file, and sends output nowhere else. It has no approval
step: an agent with a shell can run it, and that agent's own permission is the
only gate. Implemented on 2026-12-14 by S10 to S13.

## Gateway LAN access (designed)

The [designed contract](gateway-lan-access.md#contract) defines an opt-in LAN
layer that lets BSTYLE and its Open WebUI session use BEAST's six local aliases
through the gateway, each client with its own non-expiring key issued and
revoked by Ben on BEAST. The master key never leaves BEAST and Open WebUI stops
using it while the layer is on. A Postgres container is added by the layer only,
and a default install keeps no database. The firewall rule admits BSTYLE's
address on the Private profile only, and Ollama stays on loopback. Enabling is a
plan by default and applies only with an explicit flag. Not red-teamed, not
sliced, and no change to BEAST is approved.
