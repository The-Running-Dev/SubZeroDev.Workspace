# `Invoke-LocalAI` live run on BEAST (S13)

Date: 2026-12-14. Machine: BEAST. Commit run: `1a4faa6`. Ollama 0.40.21.
Ben authorised the run and chose the model. No download, driver change, Ollama
upgrade or setting change was made.

## Installation

Ben asked the agent to run the two commands, so the agent ran the installer on
Ben's profile (decision log, S13).

- Checkout: a detached worktree at
  `D:\Dropbox\Projects\SubZeroDev.Workspace-local-ai`.
- The installer added one `Import-Module` line to
  `D:\Dropbox\Documents\PowerShell\Microsoft.PowerShell_profile.ps1`, which did
  not exist before. A second run changed nothing.
- It reported `OLLAMA_NO_CLOUD`, `OLLAMA_DEBUG`, `OLLAMA_DEBUG_LOG_REQUESTS`
  and `disable_ollama_cloud` as not set.
- A new `pwsh` session resolved `Invoke-LocalAI` to that checkout.

The profile is inside Dropbox. Another machine that shares it and has no such
path gets an import error when PowerShell starts.

## Live runs

Model `qwen3.5:9b`, digest `56671c2ab938`, `-Device CPU`, *C* 16384 (the
default). Input: `setup-llm/scripts/workstation/install-local-ai-command.ps1`.

| Run | Input | Seconds | Exit code | `ollama ps` afterwards |
|---|---|---|---|---|
| `git diff 1a4faa6~1 1a4faa6 -- <file> \| Invoke-LocalAI -Task Summarize` | 3352 bytes | 187.1 | 0 | 6.7 GB, 100% CPU, context 16384 |
| `Invoke-LocalAI -Task Review -Path <file>` | 3009 bytes | 59.9 | 0 | the same |

The first time includes loading the model; the second ran with it loaded.

Both printed the label with the model, digest and unverified-output line, then
the preset name. `Summarize` returned eight bullet points. `Review` returned
`No defects found`. Neither answer was judged (out of scope for S13).

**Files.** A list of every file, with size and write time, and `git status
--ignored`, were taken for the working tree and the installed checkout before
and after the two runs: 2203 lines, no difference. Nothing outside those two
trees was watched. Outside them, the guarantee rests on the permission grant,
which gives the Node entry no write access (S11).

## Stopped Ollama

The `ollama app` and `ollama` processes were stopped; nothing listened on port
11434. The `Summarize` run then printed

```text
Invoke-LocalAI: runtime-unavailable: Ollama is not listening.
```

with exit code 1 after 1.5 seconds. The Ollama app was then started again and
answered `ollama ps`.
