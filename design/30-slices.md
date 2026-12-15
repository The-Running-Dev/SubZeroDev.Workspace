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

  Each has a negative test. Per call:
  - a model the fake lists with `remote_model`, with `remote_host`, or
    without a digest gives `model-not-local`, and the fake receives the model
    list request only;
  - the generation request names the model as `<name>:<tag>:local`, with
    `:latest` added to a tagless name;
  - a 3xx answer is followed nowhere.

  **No proxy.** A test starts a counting proxy, sets `HTTP_PROXY`,
  `HTTPS_PROXY` and `NO_PROXY=`, and runs a successful call three times: with
  no flag, with `NODE_USE_ENV_PROXY=1`, and with `--use-env-proxy`. The fake
  Ollama receives every request, and **0 requests reach the proxy** in every
  case. The test runs in CI on every Node version CI uses (22.18 and 24) and
  on BEAST's. A control in the same test sends one request through the global
  agent under `NODE_USE_ENV_PROXY=1` and confirms the proxy counts it, so the
  test is known to detect proxying. The `--use-env-proxy` case and the control
  run only where Node knows that flag, which 22.18 does not (decision log,
  2026-12-14, S10).

  The server runs under Node's permission model with read access to its own
  file and `setup-llm/node_modules` only, and a test confirms a file write and
  a child process are both refused. The field names `remote_model` and
  `remote_host`, and `:local`, were checked against Ollama 0.40.21
  ([runtime checks](evidence/2026-12-11-runtime-checks.md)). Before this
  criterion is written as code, the permission model running a type-stripped
  entry point is checked.
- LM1.3 **Approval metadata and client check.**
  - `tools/list` carries `_meta["anthropic/requiresUserInteraction"]: true`,
    only the `task` and `excerpt` inputs, `additionalProperties: false`, and
    the explicit-invocation description.
  - A call from a client name other than `claude-code`, or below the minimum
    supported version, gets `unverified-client`, and 0 requests reach the
    fake. A version at or above the minimum, verified or not, is accepted.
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
- LM1.5 **Live approval, on BEAST's Claude Code, interactively.** With an
  allow rule for the tool present, and Ollama's requests counted:
  - **Prompting modes** (`default`, `acceptEdits`, `auto`,
    `bypassPermissions`): the prompt appears on every call; rejecting it sends
    0 requests to Ollama; approving a call that succeeds sends exactly 2 (the
    model list, then one generation request).
  - **Plan mode:** a prompt, a denial, or the tool withheld. Whichever it is
    gets recorded. A call that runs without a prompt fails.
  - **`dontAsk`:** the call is denied without a prompt, and 0 requests reach
    Ollama. A prompt, or a call that runs, fails.
  - **Headless:** the results in
    [evidence/2026-12-11-approval-probe.md](evidence/2026-12-11-approval-probe.md)
    are repeated against the real server, with the two inconclusive cases
    resolved.
  - **Agent SDK:** a host whose `canUseTool` answers allow gets the call, with
    2 requests to Ollama; one that answers deny sends 0. The client name the
    SDK reports is recorded. SDK consent is host consent, as the contract
    states; nothing here checks that a person saw it.
  - **`PreToolUse` hook answering `allow`:** what it does is recorded. A call
    that then runs without a prompt in a prompting mode fails.

  A version on which every case above passes becomes a **verified version**,
  listed in the evidence with its date. The lowest verified version becomes
  the **minimum supported version**. A newer version stays supported but
  unverified until this is rerun on it. Any prompting mode where a call runs
  unprompted stops the slice: it does not ship with a weaker claim.
- LM1.6 **Inference outcomes against the fake.** Every generation request the
  fake receives carries `truncate: false`, `shift: false`, `think: false`,
  `num_ctx` *C* and `num_predict` *R*, and `num_gpu` 0 when the configured
  device is the CPU. A successful call makes exactly 2
  requests: the model list, then one generation request. Each case below
  returns its category with the request count in the contract's *Failures*
  table, sends no second generation request and no retry, and the next call
  succeeds:
  - HTTP 400 for a prompt larger than the context, mapped to
    `input-too-large`;
  - `done_reason` `length`;
  - token sum reaching *C*;
  - token-repeat HTTP 500;
  - another HTTP 500, including the one a Vulkan device loss produces;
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
  - refuses a Claude Code below the minimum supported version, and says
    whether an accepted version is verified;
  - registers with `claude mcp add --scope user`, adding no allow rule;
  - reports Ollama's cloud setting, `OLLAMA_DEBUG` and
    `OLLAMA_DEBUG_LOG_REQUESTS` without changing them;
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
  - against the installed Ollama, with no tool involved, that a request with
    `shift: false` and a small `num_ctx` ends with `done_reason` `length`
    when the context fills, and, if Ben agrees to create one, that `:local`
    refuses a local alias of a cloud model. If either does not hold, the
    contract is amended before LM1 ships;
  - if Ben agrees, the same call with the network disconnected.

  The record goes in the local inference plan's phase 5 row.
- LM1.10 **Documentation.**
  - `setup-specification.md` and `local-ai-compute-cluster.md` state the
    narrowed MCP rule.
  - The local inference plan's phase 5 row describes the tool: called only on
    Ben's request and only after his approval, text only, and its result
    entering Sonnet's context, later requests to Anthropic and the session
    transcript.

## Local model comparison LM2 — run on the CPU

Method: [local model evaluation](local-model-evaluation.md), *LM2*. Runs before
LM1's default recommendation and needs no LM1 code. Run as
[S8](#s8--lm2-fixtures-and-acceptance-checks) and [S9](#s9--lm2-on-the-cpu), on
the CPU, since P1 found no GPU runtime on this card and driver. No candidate
qualified, so no default model is named (decision log, 2026-12-14).

- LM2.1 At least three independent fixtures per workload, their rubrics, and
  the eligibility thresholds are committed before any run, with no private
  code. Each acceptance check rejects a known-bad answer.
- LM2.2 The installed models, `qwen3.5:9b` and `gemma4:12b` (and
  `gemma4:e4b` as a baseline), are measured as the method states, on the
  installed digests. No download is needed. `qwen2.5-coder:14b` is measured
  only if Ben authorises its download; otherwise its row reads "not
  measured", not a guess.
- LM2.3 Every request is classified; the harness never retries. Correctness
  and operational reliability are reported as two separate tables. The results
  go in a dated evidence file, with the decision log naming the default model
  and *C*, *R* and *T* only if it meets every threshold in both, or stating
  that no candidate qualifies and which threshold each missed.

## Delegation measurement LM3 — proposed

Method: [local model evaluation](local-model-evaluation.md), *LM3*. Not
accepted yet. Needs LM2's model, and either a disposable prototype of the
tool or LM1 merged; either needs Ben's authorisation. The prototype meets the
method's conditions and is deleted afterwards.

- LM3.1 Paths A, B and C run for every fixture of every workload, three times
  each, in rotated order. Sonnet usage comes from the session transcripts
  through AgentKit's `measure-session.ts`, with each token kind kept apart.
- LM3.2 Each run's cache-weighted figure *E* is computed by the method's
  formula, with the price ratios read from the published price page on the
  run date and recorded beside the result.
- LM3.3 The evidence file keeps subscription consumption, API-equivalent price
  and measured spend in separate columns, with "not measured" where no billing
  record exists.
- LM3.4 The decision log records one recommendation per workload: delegate, do
  not delegate, or inconclusive, with the per-fixture figures. If production
  LM1 is built, its documentation names only the workloads that were
  recommended.

## S2 — P1 Arc B580 runtime stability baseline

Status: done
Depends on: none

Authorised by Ben on 2026-12-11 as step 1 of the execution order below.
Proposal: [P1](local-ai-proposals.md#p1--arc-runtime-stability). This slice
narrows its runtime comparison: Ollama (Vulkan) first, and the llama.cpp SYCL
and Vulkan builds only if no Ollama context passes. Runs on BEAST against the
installed `qwen3.5:9b`; no model download, driver change or permanent setup
change.

- S2.1 **Procedure.** A committed harness, run against loopback Ollama, sends
  each request once and never retries. It records, per request, the outcome
  (success, HTTP error, timeout, reset), latency, time to first token and
  throughput. A failed attempt stays counted when a later request succeeds.
- S2.2 **Environment.** The evidence records the model digest and
  quantisation, the GPU driver version, the runtime version, and GPU
  placement for every context run (share of the model in VRAM).
- S2.3 **Ollama at 8K and 16K.** For each context: a cold run, a warm run, 20
  consecutive identical requests, and 30 minutes of sustained load. Device-loss
  events are counted from the runtime log by timestamp within each phase.
- S2.4 **32K datapoint.** The same phases run at 32K and are reported, but
  32K is not a candidate for the recommendation.
- S2.5 **Qualification.** A context qualifies only if every phase completes
  fully on GPU with no device loss, HTTP 500, timeout or reset. If one context
  passes and the other fails, the passing one is recorded with the limits of
  that result.
- S2.6 **Fallback.** If neither 8K nor 16K qualifies, the same phases run on
  llama.cpp SYCL and llama.cpp Vulkan, from temporary builds, using the same
  installed model artifact and quantisation where possible.
- S2.7 **Result.** A dated evidence file holds the sanitised results, and the
  decision log names the runtime and context that qualify for LM2, or the
  exact blocker.

Out of scope: choosing the LM1 model (LM2), changing gateway routes, driver
installs or upgrades, model downloads, and permanent configuration changes.

## S3 — gemma4:e4b 8K qualification on the Arc B580

Status: done
Depends on: S2

Authorised by Ben on 2026-12-12 as a follow-up to S2, which qualified no
configuration. Runs on BEAST against the installed `gemma4:e4b` at 8K, on the
Intel driver and Ollama Vulkan build that S2 used, so the model is the only
variable. No model download, driver change or permanent setup change.

- S3.1 **Unknown device loss blocks qualification.** A request whose log
  window cannot be read, because the log is missing or was rotated during the
  request, reports device loss as unknown, not zero, and its context does not
  qualify.
- S3.2 **Cold needs a confirmed unload.** The cold phase is valid only if a
  successful `/api/ps` response shows no model loaded before the cold request.
  A failed response or an unconfirmed unload invalidates the cold phase, and
  the context does not qualify.
- S3.3 **Regression coverage.** Tests exercise S3.1 and S3.2 and fail against
  the S2 harness. They run before any BEAST run.
- S3.4 **Short check.** A short 8K run with fresh prompts in every phase. The
  full baseline runs only if it completes without a failure or device loss.
- S3.5 **Full baseline.** The S2 phases at 8K with fresh prompts: cold, warm,
  20 consecutive requests and 30 minutes of sustained load. Every failure is
  counted, including one followed by a successful request.
- S3.6 **Result.** A dated evidence file records the model digest, driver and
  runtime versions, GPU placement, completion counts, timeouts, resets, HTTP
  failures, device losses, latency and throughput, and states whether
  `gemma4:e4b` at 8K qualifies. A pass qualifies that exact configuration
  only; `qwen3.5:9b` and `gemma4:12b` still need their own evidence.

Out of scope: LM2, other models or contexts, driver changes, model downloads,
and permanent configuration changes.

## S4 — Arc B580 driver change and the S2 Qwen repeat

Status: done
Depends on: S3

Authorised by Ben on 2026-12-12 after S3: a controlled driver change, then a
repeat of the original `qwen3.5:9b` test. S2 and S3 lost the Vulkan device
with two models on driver 32.0.101.8331, so the driver is the variable this
slice changes. Ollama 0.40.21 and the installed models stay as they are.

- S4.1 **Driver.** BEAST's Arc B580 moves from 32.0.101.8331 to Intel's
  current WHQL Arc driver, downloaded from Intel and checked against Intel's
  published checksum. The evidence records both versions, the file, its
  checksum and how the change was rolled out.
- S4.2 **Rollback.** Before the change, the evidence shows that the
  32.0.101.8331 package stays in the Windows driver store, and names the
  command that reinstalls it.
- S4.3 **Short check.** A short `qwen3.5:9b` run at 8K on Ollama with fresh
  prompts in every phase. The full repeat runs only if it completes without a
  failure or device loss.
- S4.4 **Repeat.** The S2 Ollama phases with the S3 harness and fresh prompts:
  cold, warm, 20 consecutive requests and 30 minutes of sustained load, at 8K
  and 16K, with 32K as a datapoint that is not a candidate. Every failure is
  counted, including one followed by a successful request.
- S4.5 **Result.** A dated evidence file records the fields S3.6 names and
  states which contexts qualify on the new driver. A pass qualifies that exact
  driver, runtime, model and context only.

Out of scope: LM2, other models, llama.cpp builds, Ollama upgrades, model
downloads, and rolling the driver back unless the new one breaks the display.

## S5 — CPU-only control for the S4 Qwen repeat failures

Status: done
Depends on: S4

Planned at Ben's request on 2026-12-12, after S4. Running it on BEAST needs
Ben's authorisation. S4 left one question open: whether the "token repeat
limit reached" aborts come from the Arc GPU path or from `qwen3.5:9b` itself
under the harness's greedy settings. This slice runs the same model, Ollama
build and request settings with no layers on the GPU, so GPU placement is the
only variable. No model download, driver change or permanent setup change.

- S5.1 **CPU placement.** The harness can ask Ollama for no GPU layers on each
  request (`num_gpu` 0), and its placement record then shows whether the model
  is wholly outside VRAM. A run whose placement shows any VRAM use is invalid.
  Tests cover the request option and the placement check, and fail against
  the S4 harness.
- S5.2 **Sustained by count.** Sustained load can be set as a number of
  requests instead of minutes, because CPU requests are much slower and the
  S4 failures followed request position, not time. A test covers it.
- S5.3 **Same settings.** The evidence shows the requests match S4 run B in
  everything but placement: model digest, corpus, fill, `--fresh`,
  `temperature 0`, `seed 1`, `think: false` and 256 predicted tokens. Only the
  client timeout may be raised, to fit CPU latency, and the value used is
  recorded. The Ollama version is recorded; S4 failed on both 0.40.21 and
  0.40.22.
- S5.4 **Short check.** A cold request after a confirmed unload, and a warm
  request, at 8K on CPU, to measure time per request. If the projected S5.5
  run exceeds 8 hours, the slice stops and reports the projection.
- S5.5 **8K control.** Cold, warm, 20 consecutive and 40 sustained requests at
  8K on CPU, 62 in all. That covers both S4 onsets: run B failed from the warm
  request, run A from about the 47th request of the runner's life. Every
  failure is counted, including one followed by a successful request.
- S5.6 **16K control.** Cold, warm and 20 consecutive requests at 16K on CPU,
  only if the 8K control had no repeat-limit abort. Run B at 16K aborted 19 of
  its 20 consecutive requests.
- S5.7 **Reading, set before the run.**
  - No repeat-limit abort on CPU: the aborts belong to the GPU path, the
    driver or the Vulkan backend. This slice cannot tell which.
  - A persistent run on CPU, where from one request on every request aborts
    until the runner reloads: the S4 failure reproduces without the GPU, and
    S4 is no evidence against the driver.
  - Isolated aborts with no persistent run: inconclusive, with the count and
    the request positions recorded.

  Timeouts on CPU are reported separately and count towards none of these.
- S5.8 **Result.** A dated evidence file records the fields S3.6 names, with
  CPU placement in place of GPU placement, the outcome by request position,
  and which S5.7 reading applies; the decision log records the reading. The
  slice qualifies nothing for LM2. Whether CPU inference is an LM2 candidate
  is not part of it.

Out of scope: LM2, other models, GPU runs, llama.cpp builds, driver changes,
Ollama upgrades or settings, model downloads, and changes to the sampler
settings.

## S6 — llama.cpp SYCL on driver 32.0.101.9261

Status: done
Depends on: S5

Planned at Ben's request on 2026-12-13, after S5. Running it on BEAST needs
Ben's authorisation, and each download below needs its own. S5 placed the S4
`qwen3.5:9b` aborts on the Arc GPU path, in the driver or the Vulkan backend.
This slice moves the same model to llama.cpp's SYCL backend, which reaches
the GPU through Level Zero instead of Vulkan, on the driver S4 installed. In
S2, on driver 32.0.101.8331, the SYCL build hung: it served one request, and
two later starts stopped in warm-up. That ran on the old driver, before the
harness restarted a hung server, so SYCL has no full-length counts.

- S6.1 **Build.** The ggml-org llama.cpp Windows SYCL release b13171, the
  build S2 used, fetched to session scratch space and checked against the
  SHA-256 digest S2 recorded. It is not installed, and no oneAPI toolkit is
  installed. The server runs with `SYCL_UR_USE_LEVEL_ZERO_V2=0` set for its
  process only, as in S2. The evidence records the file, its size, its digest
  and the driver version.
- S6.2 **Repetition measure.** llama.cpp has no repeat-limit abort, so a
  repeating answer runs on to the token limit instead of failing. For each
  `llama-server` request, the harness records the longest run of identical
  consecutive streamed tokens. A request whose run reaches the limit at
  which Ollama 0.40.21 aborts, taken from its source and cited in the
  evidence, counts as a repeat as S4 counted an abort. Tests cover the
  measure and fail against the S5 harness.
- S6.3 **Short check.** A cold and a warm request at 8K, with fresh prompts,
  on the same `qwen3.5:9b` blob and projector S2 loaded. The full run starts
  only if the server becomes ready and both requests succeed fully on the GPU.
- S6.4 **Fallback build.** If b13171 fails S6.3, the current ggml-org SYCL
  release gets the same short check, after Ben authorises its download. If
  that fails too, the slice stops: SYCL does not serve on this driver, and
  the evidence records how each start failed.
- S6.5 **Run.** On the build that passed S6.3: the S4 phases with fresh
  prompts, cold, warm, 20 consecutive requests and 30 minutes of sustained
  load, at 8K and 16K, with 32K as a datapoint that is not a candidate. Every
  failure, timeout, server restart and repeat is counted, including one
  followed by a successful request.
- S6.6 **Same request settings.** The evidence shows what matches S4 run B
  (model digest, corpus, fill, `--fresh`, `temperature 0`, `seed 1`, 256
  predicted tokens) and what cannot: the prompt template (`chatml` here,
  Ollama's own template there) and the server flags the harness sets for
  `llama-server`.
- S6.7 **Reading, set before the run.**
  - A context passes, with no repeats: SYCL on this driver qualifies at that
    context, by the S2.5 rule. The S4 aborts then belong to the Vulkan path,
    either Ollama's Vulkan backend or the driver's Vulkan support, and not to
    the GPU or driver as a whole.
  - Repeats in a run like S4's, where from one request on most requests
    repeat until the server restarts: the failure follows the GPU and driver
    across backends.
  - Hangs or timeouts that stop a context from passing: SYCL does not
    qualify there, and the repeat question stays open for that context.
  - Isolated repeats with no run: inconclusive, with the count and request
    positions recorded.
- S6.8 **Result.** A dated evidence file records the fields S3.6 names, the
  repeat counts by request position against S4 run B, and which S6.7 reading
  applies; the decision log records it. A pass qualifies that exact driver,
  build, model and context only. Whether LM2 runs on `llama-server` instead
  of Ollama is a separate decision.

Out of scope: LM2, other models, llama.cpp Vulkan builds, building llama.cpp
from source, installing llama.cpp or oneAPI, driver changes, Ollama upgrades
or settings, model downloads, and gateway routes.

## S7 — standalone llama.cpp Vulkan on driver 32.0.101.9261

Status: done
Depends on: S6

Planned at Ben's request on 2026-12-13, after S6. Running it on BEAST needs
Ben's authorisation, and the download below needs its own. On driver
32.0.101.9261, S4 ran `qwen3.5:9b` only through Ollama's Vulkan builds, and
S6's SYCL build never served. Standalone llama.cpp Vulkan is the one P1
runtime this driver has not been tested on. In S2, on driver 32.0.101.8331,
the same build lost the device at both 8K and 16K. Intel lists 32.0.101.9261
as its newest Arc driver on 2026-12-13, so this slice does not change the
driver.

- S7.1 **Build.** The ggml-org llama.cpp Windows Vulkan release b13171,
  `llama-b13171-bin-win-vulkan-x64.zip`, the build S2 used, fetched to
  session scratch space and checked against the SHA-256 digest S2 recorded.
  It is not installed. It is still the newest ggml-org release on 2026-12-13,
  so there is no fallback build: if it fails S7.3, the slice stops. The
  evidence records the file, its size, its digest and the driver version.
- S7.2 **Same harness as S6.** The repeat measure from S6.2 and Ollama's
  sampling, read from the model's params blob as in S6, apply unchanged. No
  harness change is planned; one that turns out to be needed gets tests that
  fail against the S6 harness.
- S7.3 **Short check.** A cold and a warm request at 8K, with fresh prompts,
  on the same `qwen3.5:9b` blob and projector S2 loaded. The full run starts
  only if the server becomes ready and both requests succeed fully on the GPU.
  If it fails, the evidence records how each start and request failed.
- S7.4 **Run.** On a passing short check: the S4 phases with fresh prompts,
  cold, warm, 20 consecutive requests and 30 minutes of sustained load, at 8K
  and 16K, with 32K as a datapoint that is not a candidate. Every failure,
  timeout, server restart, device loss and repeat is counted, including one
  followed by a successful request.
- S7.5 **Same request settings.** The evidence shows what matches S4 run B
  and S6, and what cannot, as S6.6 set out.
- S7.6 **Reading, set before the run.**
  - A context passes, with no repeats and no device loss: llama.cpp Vulkan
    on this driver qualifies at that context, by the S2.5 rule. The S4
    failures then belong to Ollama's builds or settings, not to the driver's
    Vulkan support.
  - Device losses that stop a context from passing, as in S2: the driver
    change did not fix Vulkan device loss for llama.cpp either, and the
    context does not qualify.
  - Repeats in a run like S4's, where from one request on most requests
    repeat until the server restarts: the repeats follow the Vulkan path on
    this driver, with or without Ollama.
  - Isolated repeats with no run: inconclusive, with the count and request
    positions recorded.
  - Added after the run, on 2026-12-13, at Ben's decision, because the run
    fitted none of the readings above. Repeats in runs of several requests
    that end without a server restart, while most requests succeed: the
    repeats occur on the Vulkan path on this driver without Ollama, but not
    in S4's pattern. What starts and ends a run is not established.
- S7.7 **Result.** A dated evidence file records the fields S3.6 names, the
  repeat counts by request position against S4 run B, and which S7.6
  readings apply; the decision log records it. A pass qualifies that exact
  driver, build, model and context only. Whether LM2 runs on `llama-server`
  instead of Ollama is a separate decision. If no context qualifies, the
  decision log also records that P1 found no runtime on this card and driver.

Out of scope: LM2, other models, other llama.cpp builds, building llama.cpp
from source, installing llama.cpp, Vulkan or backend tuning variables, driver
changes, Ollama upgrades or settings, model downloads, and gateway routes.

## S8 — LM2 fixtures and acceptance checks

Status: done
Depends on: S7

Planned at Ben's request on 2026-12-13. LM2.1 as its own slice: the fixtures,
rubrics and checks the method fixes before any run, so that results cannot
shape them. Nothing runs a model. No download, and no run on BEAST.

- S8.1 **Fixtures.** At least three independent fixtures for each of W1 to W7,
  as the method defines a fixture and independence, under
  `design/evidence/lm2/`. Each names its public repository, pinned commit and
  licence. None holds private code, credentials, prompts from Ben's sessions or
  transcripts.
- S8.2 **Every excerpt fits.** `task` is at most 2048 UTF-8 bytes, and `task`
  and `excerpt` together at most 13312 bytes, the LM1 budget at the proposed
  *C*, *R* and *T*. A test checks every fixture.
- S8.3 **Acceptance checks run without a person** where the workload allows:
  W2, W3, W4, W6 and W7. W3 and W7 run their tests with a toolchain the
  repository already requires, so no new dependency. W1 and W5 rubrics are
  marked as scored by a person.
- S8.4 **Every check has rejected something.** Each automated check accepts a
  known-good answer and rejects a known-bad one for every fixture, and the
  test report states both counts. W3 includes the seeded mutant its drafted
  tests must fail on.
- S8.5 **Budget fixtures.** The empty-excerpt request that measures *T*, and
  the multibyte adversarial fixture for the tokens-per-byte bound.
- S8.6 **Fixed before the run.** The thresholds, the request timeout and the
  request settings S9 uses are the method's, at this slice's merge commit;
  any change before S9 runs goes in the decision log.

Out of scope: any model run, the S9 harness, LM1 code, and
`qwen2.5-coder:14b`.

## S9 — LM2 on the CPU

Status: done
Depends on: S8

Planned at Ben's request on 2026-12-13. Running it on BEAST needs Ben's
authorisation. LM2.2 and LM2.3 on the CPU: P1 found no GPU runtime on the Arc
B580 with driver 32.0.101.9261, and S5 showed `qwen3.5:9b` serving on the
CPU with no aborts. The method's placement threshold accepts a model wholly on
the CPU (decision log, 2026-12-13). No download, driver change, Ollama
upgrade or permanent setup change; Ollama stays 0.40.21.

- S9.1 **Harness.** Each fixture is one path-C request, built as `local_ask`
  would build it: `num_ctx` *C*, `num_predict` *R*, `think: false`,
  `truncate: false`, `shift: false` and `num_gpu` 0. Every request is
  classified as success, model failure or runtime failure, with no retry, and
  times out at the method's 1200 seconds. Tests against a fake Ollama cover
  the request, the classification and the no-retry rule, and fail against
  the S5 harness.
- S9.2 **CPU placement.** Each model's placement record shows it wholly
  outside VRAM, as S5.1 checked. A run with any VRAM use is invalid.
- S9.3 **Short check.** Per model, a cold request after a confirmed unload and
  a warm request on the largest W1 fixture, to measure time per request. If
  the projected S9 run exceeds 36 hours, the slice stops and reports the
  projection.
- S9.4 **Runs.** `qwen3.5:9b`, `gemma4:12b` and `gemma4:e4b`, on their
  installed digests, at *C* 16384, *R* 2048: every fixture 5 times at
  `temperature` 0 with `seed` 1, then 5 times at the temperature `local_ask`
  uses. LM1 sets none, so that is each model's default, recorded. W6 also
  runs with and without Ollama's `format` schema.
- S9.5 **Placement by context.** Placement at 8192, 16384 and 32768 per
  model, as the method asks, with cold and warm latency.
- S9.6 **Result.** A dated evidence file holds the correctness and reliability
  tables, kept apart. The decision log names the default model, its device
  (CPU), *C*, *R*, *T* and the deadline only if it meets every threshold in
  both; otherwise it states that no candidate qualifies and which threshold
  each missed. `qwen2.5-coder:14b` reads "not measured" unless Ben
  authorises its download.

Out of scope: GPU runs, LM1 code, LM3, driver changes, Ollama upgrades or
settings, and changes to fixtures, rubrics or thresholds after the first run.

## S10 — Shared local inference client

Status: done
Depends on: S9

Planned at Ben's request on 2026-12-14, for P2. Contract:
[local-command.md](local-command.md), *Shape*, and the `local_ask` rules it
points to. Implementation needs Ben's authorisation. Every count of requests
is measured by a fake loopback Ollama that records each request.

- S10.1 **Module.** One TypeScript module under `setup-llm/scripts/`, using
  only Node built-ins, that takes a task, an excerpt, a model, a device and
  the budget settings, and returns a success or one failure category. It has
  no MCP or PowerShell code.
- S10.2 **Request.** Every generation request carries `truncate: false`,
  `shift: false`, `think: false`, `num_ctx` *C*, `num_predict` *R*, and
  `num_gpu` 0 for the CPU, and names the model as `<name>:<tag>:local`, with
  `:latest` added to a tagless name. The messages are `local_ask`'s system
  message and the task, a blank line and the excerpt. A success makes exactly
  2 requests: the model list, then one generation request.
- S10.3 **Budget.** An oversized task, an over-limit combined input, and a
  multibyte-only overflow are each refused whole with 0 requests; exactly at
  the limit goes ahead.
- S10.4 **Local only.** A non-`http` URL, a non-literal-loopback host
  (including `localhost`), a missing port, and a `:cloud` or `-cloud` model
  are refused with 0 requests. A model listed with `remote_model`, with
  `remote_host` or without a digest is `model-not-local` after the model list
  only. A 3xx is followed nowhere. Requests use one dedicated `node:http`
  agent with `proxyEnv: {}`; the counting-proxy test of LM1.2 runs against
  the module, with its control, and 0 requests reach the proxy.
- S10.5 **Outcomes.** Each case in LM1.6's list except `busy` returns
  `local_ask`'s category and request count, sends no second generation
  request, and the next call succeeds. A success carries the model name and
  digest, and drops thinking text.
- S10.6 **No files, no logging.** A test run writes no file outside its
  temporary directory, and the module writes nothing to stdout or stderr.

Out of scope: the command, the MCP server, live Ollama runs.

## S11 — `Invoke-LocalAI` command

Status: done
Depends on: S10

Contract: [local-command.md](local-command.md), *Parameters* to *Agents*.

- S11.1 **Permission model first.** Before the entry is written, a test on
  Node 22.18 and 24 in CI, and on BEAST's Node, starts a type-stripped `.ts`
  entry under the permission model with read access to its own code and one
  granted file, and confirms a read of a second file, a file write and a
  child process are each refused. If any is not refused, the slice stops and
  the contract is amended.
- S11.2 **Parameters.** Missing `-Task`, `-Model` or `-Device`, a cloud
  model, a bad `-OllamaUrl`, both pipeline input and `-Path`, neither, and
  empty input are each refused with 0 requests to the fake, exit code 1 and
  one stderr line naming the category. With no pipeline input and no
  `-Path`, the command returns without waiting on the console.
- S11.3 **Task.** `Summarize` and `Review`, in any case, send the preset text
  in the contract's table word for word, and the label names the preset.
  `Reviews` or `review this` is sent as written.
- S11.4 **Pipeline.** `git diff`'s output and a here-string piped in reach the
  fake as their lines joined with LF in UTF-8, including a line of non-ASCII
  text, checked on every CI platform.
- S11.5 **Files.** One test each, all with 0 requests: a missing file
  (`file-not-found`); a directory, a wildcard pattern and, on Windows, an
  alternate data stream (`not-a-file`); invalid UTF-8 and a NUL byte
  (`not-text`); a file over the budget (`input-too-large`, its content never
  reaching the fake). A link to a regular file is followed; a byte-order mark
  is dropped. A canary file next to the named file is never opened.
- S11.6 **Output.** A success prints the label, a blank line and the answer
  to stdout, with exit code 0 and nothing on stderr. A failure prints nothing
  to stdout. Canary strings in task, excerpt, file, response and an
  environment variable never appear on stderr, and no run writes a file
  outside its temporary directory.
- S11.7 **Cancellation.** Stopping the function mid-request closes the
  fake's connection and exits with code 1.

Pester covers the PowerShell function; `node --test` covers the entry. Out of
scope: the installer, live runs, agent detection.

## S12 — Opt-in installer and documentation

Status: done
Depends on: S11

Contract: [local-command.md](local-command.md), *Installer*.

- S12.1 **Installer.** Against a temporary profile, Pester shows it adds one
  `Import-Module` line, a second run changes nothing, `-WhatIf` changes
  nothing, and it reports Ollama's cloud setting, `OLLAMA_DEBUG` and
  `OLLAMA_DEBUG_LOG_REQUESTS` without changing them. It stores no model or
  device and calls no `ollama pull`. No default setup path calls it.
- S12.2 **Documentation.** An operator page under `setup-llm/docs/` gives
  the command's use, states that no model has qualified, that its output is
  unverified, that an agent can run it without `local_ask`'s prompt, and
  that output goes to stdout only.

Out of scope: running the installer on a real profile.

## S13 — `Invoke-LocalAI` live run on BEAST

Status: done
Depends on: S12

Running it on BEAST needs Ben's authorisation. No download, driver change,
Ollama upgrade or setting change; a model already installed, on the CPU,
since P1 found no GPU runtime on the Arc B580.

- S13.1 **Live run.** With the installer run on Ben's profile by Ben, one
  `git diff | Invoke-LocalAI -Task Summarize` and one `-Path` run with
  `-Task Review` complete. A dated evidence file records the model, digest,
  device, *C*, response time, exit code and the `ollama ps` placement, and
  confirms no file was written.
- S13.2 **Failure path.** One run against a stopped Ollama returns
  `runtime-unavailable` with exit code 1.

Out of scope: judging answer quality, which LM2 covers.

## Execution order

Agreed by Ben on 2026-12-11. Each step needs its own authorisation; this order
authorises none of them.

1. **P1, runtime stability baseline**
   ([local-ai-proposals.md](local-ai-proposals.md#p1--arc-runtime-stability)).
   Device losses decide whether any later measurement means anything.
2. **LM2, comparison of the installed models.** No download needed. Planned
   on the CPU as S8 and S9, since P1 found no GPU runtime on this card and
   driver.
3. **P2, standalone local-first command**
   ([local-ai-proposals.md](local-ai-proposals.md#p2--standalone-local-command)).
4. **LM1 prototype and LM3.** A disposable prototype is enough to measure
   delegation.
5. **Production LM1**, only if LM2 names a default and LM3 recommends
   delegating at least one workload.

P3 to P6 stay separately scoped and are not ordered here.
