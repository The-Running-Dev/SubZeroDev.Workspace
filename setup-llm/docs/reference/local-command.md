---
title: Invoke-LocalAI
sidebar_position: 7
description: Run one summary or review on a local Ollama model from PowerShell.
---

# Invoke-LocalAI

`Invoke-LocalAI` sends one task and one excerpt to a model on this machine's
Ollama and prints the answer. It works without Claude Code.

:::caution
No model has qualified for this work. The command has no default model or
device, and its output is unverified. Check it before you act on it.
:::

## Install

Needs PowerShell 7, Node 22.18 or later, and Ollama with a model already
installed. From the repository root:

```powershell
./setup-llm/scripts/workstation/install-local-ai-command.ps1
```

The installer adds one `Import-Module` line to your PowerShell profile, pulls
nothing and stores no model or device. It reports `OLLAMA_NO_CLOUD`,
`disable_ollama_cloud`, `OLLAMA_DEBUG` and `OLLAMA_DEBUG_LOG_REQUESTS` without
changing them. It sees only your own session and `~/.ollama/server.json`, so an
Ollama service running as another user can have other settings. Either debug
setting can put your text in Ollama's log.
`-WhatIf` shows the change without making it. The profile line points at this
checkout, so keep it where it is. No default setup script runs the installer.

## Use

```powershell
git diff | Invoke-LocalAI -Task Review -Model <model> -Device GPU
```

```powershell
Invoke-LocalAI -Task Summarize -Path ./change.diff -Model <model> -Device CPU
```

| Parameter | Meaning |
|---|---|
| `-Task` | Required. `Summarize`, `Review`, or your own instruction, up to 2048 bytes. |
| `-Model` | Required. A model installed locally. Cloud names are refused. |
| `-Device` | Required. `GPU` or `CPU`. |
| `-Path` | One UTF-8 text file. Give this or pipeline input, not both. |
| `-OllamaUrl` | `http://127.0.0.1:<port>` or `http://[::1]:<port>`, by default port 11434. `localhost` is refused. |
| `-ContextSize`, `-OutputReserve`, `-TimeoutSeconds` | Context tokens, the part kept for the answer, and the deadline. |

Input that does not fit the context budget is refused whole, never cut.

## Output

The answer goes to stdout only, under a label naming the model and saying it is
unverified. The command writes no file. A failure prints one line,
`Invoke-LocalAI: <category>: <message>`, and sets `$LASTEXITCODE` to 1. In a
`pwsh -Command` call, add `exit $LASTEXITCODE` to pass that code on.

Importing the module sets the console's output encoding to UTF-8, so that
non-ASCII text from a command such as `git diff` arrives unchanged.

## Agents

An agent with a shell, such as Claude Code or Codex, can run this command
without the per-call approval prompt that the planned `local_ask` tool
requires. The agent's own shell permission is then the only gate.
