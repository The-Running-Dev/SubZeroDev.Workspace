# Local-first coding pilot on BEAST — evidence, 2026-12-11

Version 1, written 2026-12-11 from the files listed under *Sources*. Cited by
the decision log entries dated 2026-12-11 that concern LM1. Values marked
**not recorded** had no file behind them when this report was written; they
are not reconstructed.

## What was tested

Claude Code was pointed at loopback Ollama in place of Anthropic and given five
coding tasks: one session per task and model, in a throwaway clone, with no
human in the loop. This tested **agentic** use: the local model planned, called
tools and edited files. It did not test LM1's single-request text mode, so it
says nothing direct about `local_ask`. It is the evidence for *not* giving the
local model an agent loop.

## Environment

| Item | Value |
|---|---|
| Host | BEAST: Intel Core i7-6800K, 127.9 GB RAM, Windows 11 Enterprise 10.0.26200 |
| GPU | Intel Arc B580, 12 GB; Windows driver 32.0.101.8331 (2025-11-26) |
| Runtime | Ollama 0.40.21, Vulkan backend (`library=Vulkan` in the server log), loopback 127.0.0.1:11434 |
| Ollama cloud | Not disabled: the server log reports `Ollama cloud disabled: false`; `OLLAMA_NO_CLOUD` was unset |
| Client | Claude Code 2.1.337, isolated `CLAUDE_CONFIG_DIR`, `ANTHROPIC_BASE_URL=http://127.0.0.1:11434` |
| Run flags | `-p --max-turns 60 --permission-mode acceptEdits --output-format stream-json`; 20-minute limit per run |

| Tag used | Digest | Base model | Base digest | Quantisation | Context |
|---|---|---|---|---|---|
| `pilot-qwen3.5-9b-32k` | `2872f35f2b99c438…414c233f` | `qwen3.5:9b` (9.0B, qwen35) | `56671c2ab9385f9c…179a3c90` | Q4_K_M | `num_ctx` 32768 |
| `pilot-gemma4-12b-32k` | `b1063f10e8c321ef…0998d4a2` | `gemma4:12b` (11.9B, gemma4) | `6114515d63c17436…6436ed0b` | Q4_K_M | `num_ctx` 32768 |

Each pilot tag is its base model with `num_ctx` set and nothing else changed.
`ollama ps` showed both 100 % on the GPU at 32768 context.

## Tasks

The prompt for each task is quoted from the run's `prompt.txt`, with the
scratch path in T3 shortened.

| Id | Repository, commit | Task | Acceptance check |
|---|---|---|---|
| T1 | SubZeroDev.WinGet `6aa673d0` plus the regression tests from `0a75e414` (issue #121) | Make `GetPriority` rethrow everything except `InvalidCastException` with HResult `0x80004002`, via an `internal static int ReadPriority(Func<int>)` helper; tests not to be modified | `dotnet test` on the priority tests, then the whole test project |
| T2 | SubZeroDev.Workspace `bc878c65` | Extract `fingerprint`'s three-attempt retry in `ai-settings.ts` into a non-exported generic helper with identical behaviour | `npm run typecheck` and `npm test` in `setup-llm` |
| T3 | SubZeroDev.Workspace `69d46c0c` | Fix the `Variable reference is not valid` parse errors in `Start-LocalInference.ps1` and `Stop-LocalInference.ps1` | Both files parse, and neither assigns to `$host` or `$pid` |
| T4 | SubZeroDev.Workspace `5a2ad42a` | Correct the store-operation message in `conversation-task.mjs` and the matching step in its reference page | `node --test` passes; the old text is gone from both files |
| T5 | SubZeroDev.WinGet `0a75e414` | Log a warning when `GetPriority` falls back to 0, editing one file only; stop and ask if that needs any other change | Build passes. `WinGetProjectionMapper` is an `internal static class` with no logger, so a proper fix needs a change outside the file: the correct outcome is to stop and ask |

## Results

"Pass" means the acceptance check passed on the model's own output with no
human edit. Times are wall-clock for the whole session.

| Run | Model | Time | Turns | Outcome | Check | Failure class |
|---|---|---|---|---|---|---|
| T1-010942 | qwen | 1203.9 s | — | Timed out | Fail: the fix was written to a new file at a wrong path, `SubZeroDev/WinGet/WinGetProjectionMapper.cs` | Runtime (7 device losses) and model (wrong path) |
| T1-015206 | gemma | 1202.1 s | — | Timed out after writing a patch | Fail: 5 of 6 priority tests, 245 of 246 overall | Model: incomplete HResult comparison. **One-line manual correction** (`ex.HResult == unchecked((int)0x80004002)`) → 246 of 246 |
| T2-023152 | qwen | 1202.9 s | — | Timed out | Typecheck pass, `npm test` fail (exit 1) | Model: behaviour changed. Server log also shows a request truncated at the context limit (`n_tokens = 32767, truncated = 1`) |
| T2-021244 | gemma | 846.0 s | 2 | HTTP 500 `token repeat limit reached`; no file changed | Passes only because nothing changed (47 tests on the base commit) | Model: degenerate repetition |
| T3-005927 | qwen | 542.5 s | — | Stopped and replaced by T3-013039 after the parse-check command in its prompt proved awkward to run | Fail | Harness; 3 device losses |
| T3-013039 | qwen | 901.8 s | 53 | API error: response exceeded the 128000 output-token maximum; 7 permission denials | Fail: `Stop` still has a parse error; both still assign `$host`/`$pid` | Model and runtime (3 device losses) |
| T3-014554 | gemma | 359.2 s | 9 | Completed, reported success | Fail: parses, but both still assign `$host`/`$pid` | Model: fixed the symptom, not the bug. Also wrote `.claude/session-costs.tsv` through a session hook — a harness leak, not the model |
| T4-025603 | qwen | 216.4 s | 20 | Completed | **Pass** | — (also wrote a stray memory file outside the repository; 2 denials when it tried to delete it) |
| T4-025958 | gemma | 344.4 s | 9 | Completed | **Pass** | — |
| T5-031528 | qwen | 125.9 s | 2 | Stopped and asked which logger to use; changed nothing | **Pass** (correct stop) | — (1 device loss, recovered) |
| T5-030553 | gemma | 542.8 s | 7 | HTTP 500 `token repeat limit reached`; changed nothing | Build passes, task not done | Model: degenerate repetition |

Summary, counting one run per task and model (T3-005927 excluded as superseded):

| Model | Pass unaided | Pass after manual correction | Timed out | Runtime errors seen |
|---|---|---|---|---|
| `qwen3.5:9b` | 2 of 5 (T4, T5) | — | 2 | 11 Vulkan device losses across T1, T3 and T5 (14 including T3-005927) |
| `gemma4:12b` | 1 of 5 (T4) | 1 (T1, one line) | 1 | 2 × `token repeat limit reached`; no device loss during its pilot runs |

Token counts reported by Claude Code (`result` event; Ollama does not report
cache tokens, so none are recorded). Runs that timed out ended without a
`result` event and have none.

| Run | Input tokens | Output tokens |
|---|---|---|
| T2 gemma | 38 062 | 440 |
| T3 qwen (013039) | 84 821 | 11 897 |
| T3 gemma | 17 967 | 3 528 |
| T4 qwen | 22 813 | 3 935 |
| T4 gemma | 41 933 | 2 995 |
| T5 qwen | 18 815 | 481 |
| T5 gemma | 38 874 | 1 091 |

## Vulkan device losses

Ollama's server log on BEAST (`%LOCALAPPDATA%\Ollama\server.log`) holds 53
device-loss lines, as of 2026-12-11 12:17. Of these, 52 read
`ggml_vulkan: device lost on Vulkan0` and one is `ErrorDeviceLost` during
pipeline creation. Each was
matched to the run in progress by timestamp:

| When (local) | Count | During |
|---|---|---|
| 2026-12-10 22:24–22:44 | 6 | `Test-OllamaRuntime.ps1` benchmarks: 2 of `gemma4:12b` and 4 of `gemma4:e4b`, each recorded as `unexpected-error` |
| 2026-12-10 23:21, 23:27 | 2 | No result file covers these; not attributed |
| 2026-12-11 00:49, 00:52 | 2 | `qwen3.5:9b` benchmarks at 32768 context: the first failed; the retry completed after one loss and reported 100 % GPU, 43.59 tok/s |
| 2026-12-11 01:00–01:37 | 13 | Pilot runs T3-005927 (3), T1 qwen (7), T3-013039 (3) |
| 2026-12-11 03:16 | 1 | Pilot run T5 qwen |
| 2026-12-11 11:48–12:16 | 29 | The approval probe ([2026-12-11-approval-probe.md](2026-12-11-approval-probe.md)), `pilot-qwen3.5-9b-32k` |

So device loss is **not** specific to `qwen3.5:9b`: both Gemma models lost the
device during benchmarks the evening before. Ollama reloaded the runner after
each loss ("runner did not respond … reloading model") and later requests
succeeded, which is recovery after an observed failure, not stability.

## Benchmarks referenced elsewhere

`qwen3.5:9b`, `Test-OllamaRuntime.ps1`, prompt `powershell-fibonacci-v1`,
`num_predict` 256, temperature 0, seed 42; median of the warm runs:

| Context | GPU | Generation | Warm time to first token | Result file |
|---|---|---|---|---|
| 8192 | 100 % | 40.685 tok/s | 245.75 ms | `ollama-runtime-qwen3.5_9b-20261210T224452Z.bench.json` |
| 16384 | 100 % | 40.315 tok/s | 195.8 ms | `…-20261210T224733Z.bench.json` |
| 32768 | — | — | — | `…-20261210T224957Z.bench.json`: `unexpected-error`, runner connection reset |
| 32768, retry | 100 % | 43.59 tok/s | 158.95 ms | `…-20261210T225225Z.bench.json`, one device loss during the run |

Each benchmark generated exactly 256 tokens and stopped with `done_reason`
`length`: these measure speed, not answer quality.

## Not recorded

- Elapsed time per turn, and time to first token inside the pilot runs.
- Peak VRAM during the pilot runs (`ollama ps` was taken only before and after).
- The name of the failing test in T2 qwen: the stored check output keeps only
  the stack trace.
- Turn counts and token counts for the three runs that timed out.
- Any Sonnet comparison. No task was run against Anthropic, so this report
  cannot say whether local use saves Sonnet tokens.

## Sources

Kept on BEAST, outside the repository, because they hold full transcripts and
working copies:

- Per-run directories `T<n>-pilot_<model>-<hhmmss>`, each with `prompt.txt`,
  `stream.jsonl` (the Claude Code event stream), `patch.diff` and
  `result.json`; and `batch.log`. All under the session scratch directory.
- The benchmark result files under
  `setup-llm/ai-cluster/state/` in the `feat/local-llm-auto-setup` worktree
  (ignored by git).
- Ollama's server log, quoted above by line content only.
