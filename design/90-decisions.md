# Decision log

Append-only. Newest at the top. The rejected alternatives are the point — without them, every future session relitigates the same choice.

## Open
<A staging area, not a home. Things noticed mid-slice that were deliberately not acted on. Each becomes a GitHub issue and is removed from here. An item that is a *decision* rather than a *todo* belongs below as an entry, not in an issue.>

None. The last five items are issues #97 to #101.

### 2026-12-16 — #101: scoped authentication without IP or firewall filtering
Context: the original LAN contract required per-key source-address limits and
a BSTYLE-only Private-profile firewall rule. The isolated qualification in
[the evidence report](evidence/2026-12-16-gateway-lan-qualification.md) found
that the pinned gateway did not implement the per-key IP field. Ben explicitly
instructed: drop IP and firewall filtering because all use is internal to the
same LAN.
Chosen: amend [gateway-lan-access.md](gateway-lan-access.md), including L3 and
L5, to retain scoped authentication without source-address or firewall gates.
The security review records the broader reach of a stolen key. Existing host
firewall policy remains unmanaged. This supersedes the filtering requirements
and firewall ordering in the 2026-12-15 entries; their other decisions stand.
Without a firewall gate, preparation and authenticated readiness happen on
loopback before LAN publication, and disable removes LAN bindings first.
Rejected: retaining per-key IP filtering (Ben removed the requirement; the
qualified image does not implement it); replacing it with Windows Firewall
plus scoped keys (Ben explicitly declined firewall filtering too); binding all
interfaces (unnecessary for same-LAN use and contrary to L2).
Reversibility: cheap before LAN implementation. Restoring filtering later needs
an explicit contract amendment and verified enforcement; this change modifies
no existing host firewall rule or profile.

### 2026-12-15 — Gateway access from BSTYLE: scoped keys need Postgres (#101)
Context: #101 wants a scoped key per client for BSTYLE. The 2026-12-10 entry on
the MCP tool called LiteLLM's scoped keys "expected to need a database the
compose stack does not run — not verified". Checked on 2026-12-15: LiteLLM's
documentation requires Postgres for virtual keys and documents no file-defined
key mode, and the running gateway (LiteLLM 1.113.1, tag `main-stable`) has no
`DATABASE_URL`. Ben approved the approach in the design session.
Chosen: LiteLLM virtual keys, with a Postgres container added by the LAN layer
only. A default install keeps no database. Design in
[gateway-lan-access.md](gateway-lan-access.md).
Rejected: giving BSTYLE the master key (it mints and deletes keys; the brief
forbids it); an authenticating reverse proxy with static tokens and no database
(hand-written security code that holds the master key, revocation by file edit,
paths filtered by hand); virtual keys plus TLS (reopens Ben's no-encryption
answer, adds certificate upkeep); SQLite or a file store (not documented for
virtual keys).
Reversibility: expensive once built. The database adds a stateful container and
makes a gateway upgrade one-way. Not built, and no change to BEAST is approved.

### 2026-12-15 — Open WebUI uses its own scoped key on the LAN (#101)
Context: Open WebUI reaches the gateway with the master key
(`OPENAI_API_KEY` in `compose.yaml`). A browser chat page from BSTYLE would
reach every alias through that key, and anyone who became an Open WebUI admin
could read a key that mints and deletes keys.
Chosen: while the LAN layer is on, Open WebUI gets a scoped key of its own,
limited like a client key, and the master key leaves its environment. Ben chose
this over the alternatives.
Rejected: keeping the master key (an accepted risk Ben declined); leaving Open
WebUI off the LAN (reverses his earlier answer that the browser page is in scope).
Reversibility: cheap before it is built; afterwards the layer is disabled and
Open WebUI is recreated with the master key as today.

### 2026-12-15 — Shape of the LAN layer (#101)
Context: the design needed the form of the exposure, and what to do with the
database and the image.
Chosen: one gateway, with the LAN layer adding the database to it as an additive
overlay; both listeners bind to BEAST's own LAN address from `.env` and fail
closed if it is absent; Open WebUI sign-up off; the gateway's browser admin UI
and interactive docs off; the key database kept disposable, with no backup (loss
revokes every key and Ben reissues them); the gateway image pinned to an exact
version when the layer lands, because a persistent schema makes upgrades one-way;
firewall rule created last on enable and removed first on disable; enable and
disable plan only unless an explicit apply flag is given.
Rejected: a second gateway for the LAN (doubles configuration, health checks and
tests; the cost accepted instead is that Postgres down means the gateway down
while the layer is on); binding all interfaces (the firewall becomes the only
layer, and any other network BEAST joins is listened on); backing up the volume
(the keys are reissuable); staying on `main-stable` (an unrecoverable schema
migration on a floating tag).
Reversibility: cheap before it is built.

### 2026-12-14 — S9: an agent scored W1 and W5
Context: the W1 and W5 rubrics say a person scores them, and Ben asked the agent
to do it.
Chosen: Claude scored the 90 distinct answers, without model names, against the
unchanged rubrics. The evidence file says so. No candidate qualifies: 7, 7 and
8 of 21 fixtures against a threshold of 15.
Rejected: leaving them pending (W1 and W5 stay unjudged); recording the marks as
a person's (false).
Reversibility: cheap. A person can rescore the same sheet.

### 2026-12-14 — S13: the agent ran the installer on Ben's profile
Context: S13 has Ben run the installer. The two commands given to him did not take effect on BEAST, and he asked the agent to run them.
Chosen: the agent created a detached checkout of `main` and ran the installer there; the evidence file says so.
Rejected: waiting for Ben to run it (he asked otherwise); importing the module without the installer (S13 is the live run of the installed command).
Reversibility: cheap

### 2026-12-14 — S12: the installer writes `$PROFILE`, and only adds

Context: the contract says one import line in "the current user's PowerShell
profile", and PowerShell has several. The installer can also find a line for
another checkout, or a machine without Node or Ollama.
Chosen: `$PROFILE` (current user, current host). An import of `LocalAI.psm1`
from another path is left alone with a warning. A missing `node` or `ollama`
is a warning, and the line is still added.
Rejected: the all-hosts profile (every host would get the module's console
encoding change); replacing the other line (the installer only adds); failing on
a missing tool (the line is harmless without it).
Reversibility: cheap

### 2026-12-14 — S11: the module sets the console output encoding to UTF-8
Context: PowerShell decodes a native command's output, such as `git diff`, with the console encoding before any function sees it. On Windows that is often an OEM code page, which garbles non-ASCII text that S11.4 requires to arrive intact.
Chosen: Importing `LocalAI.psm1` sets `[Console]::OutputEncoding` to UTF-8 for the session. Ben chose this.
Rejected: Leaving the shell alone and documenting the setting: `git diff | Invoke-LocalAI` would send garbled text without saying so.

### 2026-12-14 — S11: the exit code is `$LASTEXITCODE`
Context: The contract gives exit code 1 for a failure, and `Invoke-LocalAI` is a PowerShell function, not a process.
Chosen: The function sets `$LASTEXITCODE` to 0 or 1 and writes its one failure line to the process's stderr. A `pwsh -Command` caller that needs a process exit code ends with `exit $LASTEXITCODE`.
Rejected: An advanced function with `WriteError`, which also sets `$?`: its line takes PowerShell's error format, `$ErrorActionPreference` can turn it into an exception, and a mistyped parameter is refused by the binder in another format.

### 2026-12-14 — S11: what Node is started with
Context: Node 25 and later also deny network access under `--permission`, and `NODE_OPTIONS` can widen the permissions or stop Node from starting.
Chosen: The function passes `--allow-net` when the installed Node has it, and removes every `NODE_*` variable from the environment of the Node processes it starts.
Rejected: Passing `--allow-net` always, which Node 22 and 24 refuse to start with.

### 2026-12-14 — P2 planned: `Invoke-LocalAI` under its own contract, slices S10 to S13
Context: LM2 named no default model, and Ben chose to plan P2 anyway. § P2 asked for a brief before slicing; Ben answered the brief interview, and four forks, on 2026-12-14. The contract is `design/local-command.md`.
Chosen: A shared TypeScript inference client first (S10), because LM1 is not built and P2 is next in the execution order; then the command (S11), an opt-in installer and operator page (S12), and one live run on BEAST (S13). Each slice needs Ben's authorisation. Input from the pipeline or one `-Path`, never both. Output to stdout only, exit code 0 or 1, one category line on stderr. No new dependency: the client uses Node built-ins only.
Rejected: Waiting for LM1 to build the client (P2 would block on work that may never run, since production LM1 needs a qualified model); a client per consumer (two copies of the budget and local-only rules); per-category exit codes (the stderr line already names the category, and a numeric map is a second public surface to keep in step); a default device (P1 found no GPU runtime on BEAST's card, so any default would be wrong somewhere).
Reversibility: cheap. Nothing is implemented.

### 2026-12-14 — P2: `-Model` and `-Device` on every run, no default anywhere
Context: LM2 found no qualifying model, so the command has nothing to default to.
Chosen: Both parameters are required on every run. No environment variable, configuration file or installer setting supplies either. Ben's choice for `-Model`; `-Device` follows from it.
Rejected: An environment variable or a file written by the installer (an unqualified model would become the silent default, and would stay after a later evaluation named a different one); defaulting to the first installed model (picks by accident).
Reversibility: cheap. A default can be added by a contract amendment once a model qualifies.

### 2026-12-14 — P2: the command runs in agent sessions
Context: Unlike `local_ask`, the command has no approval step. An agent with a shell can run it without Ben being asked.
Chosen: Allow it. The command does not read `CLAUDECODE`, `AI_AGENT` or any other marker, and the agent's own shell permission is the only gate. Ben's choice.
Rejected: Refusing when an agent marker is set, which was recommended (known and retained: an agent can send any readable file to a local model with no prompt beyond its shell permission; the markers are also easy to unset, so a refusal would only ever be advisory). Refusing unless a `-AllowAgent` switch is passed (the same weakness, with an extra parameter).
Reversibility: cheap before S11 lands; a refusal added later breaks any script that relies on it.

### 2026-12-14 — P2: one named regular file, no location limit
Context: The command reads files, which `local_ask` does not.
Chosen: `-Path` takes exactly one path, literally: no wildcard, directory, device, pipe or alternate data stream; a link is followed to a regular file; over the budget is refused before reading; content must be UTF-8 with no NUL. No limit on where the file is. Node's permission model grants read access to that one resolved path. Ben's choice.
Rejected: Limiting reads to the current repository (Ben wants it for any file; the text goes only to loopback Ollama and stdout); several files or a glob (a second budget rule for concatenation, and P2's scope is one excerpt).
Reversibility: cheap before S11 lands.

### 2026-12-14 — P2: `-Task` takes a preset name or free text
Context: § P2's example is `-Task Review`, but `local_ask`'s `task` is free text.
Chosen: Both. A whole-value, case-insensitive match on `Summarize` or `Review` sends the preset's fixed text from the contract; anything else is sent as written. `Summarize` is LM2's W1 instruction word for word. `Review` is new text, because W2's instruction assumed a seeded defect and line numbers. Ben's choice.
Rejected: Free text only, which was recommended (every instruction would be one LM2 measured or one Ben wrote; presets add text no evaluation covered); presets only (no way to ask anything else).
Reversibility: cheap. A preset's text changes only by amending the contract's table.

### 2026-12-13 — S8: a W7 pass also requires the instructed change

Context: the method passes W7 when the project's tests pass and the diff touches
only the named lines. An unchanged answer meets both.

Chosen: a W7 pass also requires the instructed change, checked against patterns
each fixture states for the changed lines. The W7 row in
`design/local-model-evaluation.md` is amended, before any LM2 run. Ben chose this
on 2026-12-13.

Rejected: the method's two conditions only, because a model that changes nothing
would pass W7.

Cost: a correct but unusual rewrite can fail.

Reversibility: cheap until S9 runs; expensive after, since results would have to
be scored again.

### 2026-12-13 — S8: how the automated checks read an answer

Context: the method names what W2, W3, W4, W6 and W7 must show, not how a check
reads it.

Chosen: W2 and W4 ask for a fixed line format and match the description with
patterns; W2 counts other findings without failing on them. W6 accepts only a
response that is wholly JSON. W3 and W7 run the answer with `node --test` under
Node's permission model. W7 tests are written for the fixtures.

Rejected: a model as judge, which is a model run inside the check; the source
projects' own test runners, which are dependencies this repository does not
require; a container for generated code, for the same reason. Node 22 cannot deny
network access, so that stays open.

Reversibility: cheap before S9 runs; expensive after.

### 2026-12-13 — LM2 runs on the CPU, and a model wholly on the CPU may be the default

Context: P1 found no GPU runtime on the Arc B580 with driver 32.0.101.9261
(S7 entry below), so LM2, step 2 of the execution order, has no GPU to run
on. LM2's method required a default to be 100 % on the GPU, so a CPU run could
never name one, and LM3 and production LM1 would stay blocked. S5 showed
`qwen3.5:9b` serving every request on the CPU, at 203–372 s per request at 8K
and 367–431 s at 16K, against LM1's 300-second deadline. The method lets Ben
change thresholds before LM2 runs, and not after; no LM2 run has happened.

Chosen: Ben's call. LM2's placement threshold becomes "wholly on one recorded
device, 100 % GPU or 100 % CPU, at the recommended *C*"; a split never
counts. Every LM2 request has a 1200-second timeout, the S5 value, which
becomes LM1's default deadline for a CPU model. LM1 gains a device setting and
sends `num_gpu` 0 for a CPU model. LM2 is planned as S8, the fixtures and
checks, and S9, the CPU run.

Rejected:
- Keeping the GPU threshold and running LM2 on the CPU for correctness only:
  it would name no default by construction, leaving LM3 and LM1 blocked until
  a GPU runtime qualifies.
- Keeping LM1's 300-second deadline for a CPU model: S5's requests took up to
  431 s, so the deadline would turn most 16K calls into timeouts.
- One slice for all of LM2: twenty-one or more fixtures with their checks, and
  a run of about a day, do not fit one session.
- Another driver or a GPU model first: 9261 is newer than any dated Intel
  release found, and the device loss followed the card across two models and
  two runtimes.

Reversibility: cheap. No run has used the thresholds; a GPU runtime that
qualifies later can rerun LM2 under the same rule.

### 2026-12-13 — S7.6 gains a fifth reading, added after the run, for repeats in runs that end on their own

Context: S7's repeats fitted none of the four S7.6 readings set before the
run: they came in runs of 3 to 26 requests, not in isolation, but the runs
ended without a server restart and most requests succeeded, unlike S4's runs,
which lasted until the runner reloaded. The S7 entry below recorded that they
fitted neither the third nor the fourth reading. Ben chose to amend S7.6.

Chosen: a fifth S7.6 reading, marked in `design/30-slices.md` as added after
the run: repeats in runs that end without a restart, while most requests
succeed, occur on the Vulkan path on this driver without Ollama but not in
S4's pattern, and what starts and ends a run is not established. It applies
to S7, and the evidence file, now version 2, names it. The S7 result is
unchanged: no context qualifies, on device loss, and P1 found no runtime on
this card and driver.

Rejected:
- Leaving the result as "fits neither": it was accurate, but it left the
  run's one firm finding, that the repeats do not need Ollama, outside the
  slice's own readings.
- Widening the third reading to cover runs that end on their own: that would
  rewrite a reading set before the run, so it would no longer show what was
  predicted.
- Reading the runs as isolated repeats (fourth reading): they are runs.

Reversibility: cheap. The amendment is a marked bullet in one slice.

### 2026-12-13 — S7: standalone llama.cpp Vulkan does not qualify on driver 32.0.101.9261; P1 found no runtime on this card and driver

Context: S4 ran `qwen3.5:9b` on driver 32.0.101.9261 only through Ollama's
Vulkan builds, and S6's SYCL build never served. S7 ran the same model blob
and projector on standalone llama.cpp Vulkan, release b13171 (the build S2
used, digest checked), with the S6 harness unchanged: Ollama's sampling and a
repeat counter matching Ollama 0.40.21's abort limit.
[Evidence](evidence/2026-12-13-qwen-vulkan-9261.md).

Chosen: the second S7.6 reading. The short check passed and every context
ran the full S4 phases fully on the GPU, but the Vulkan device was lost four
times at 8K, once at 16K and once at 32K, failing the request each time. 8K
and 16K do not qualify; the driver change did not fix Vulkan device loss for
llama.cpp either. The repeats fit neither the third nor the fourth reading as
written: 21, 42 and 43 requests passed Ollama's limit at 8K, 16K and 32K, in
runs of 3 to 26 requests that, unlike S4's, ended without a restart. They
establish that the repeats occur on the Vulkan path without Ollama, at 9%,
22% and 31% of requests against S4 run B's 74%, 96% and 97%. By S7.7, no
context qualifies, so P1 found no runtime on this card and driver: Ollama's
Vulkan builds (S4), llama.cpp SYCL (S6) and standalone llama.cpp Vulkan (S7)
all fail on 32.0.101.9261. Nothing is qualified for LM2.

Rejected:
- Qualifying 8K on its success rate (227 of 231): S2.5 requires no failures
  and no device loss, and S7.6 a run with no repeats.
- Reading the repeat runs as S4's pattern (third reading): S4's ran until the
  runner reloaded; these end on their own, and most requests succeed.
- Reading them as inconclusive (fourth reading): they are runs, not isolated
  requests, and they show the repeats do not depend on Ollama.
- Tuning Vulkan or backend variables, or trying another build, to stop the
  device loss: out of S7's scope, and b13171 is the newest ggml-org release.

Reversibility: cheap. Rerun the committed harness against a later driver or
build.

### 2026-12-13 — S6: llama.cpp SYCL does not serve on driver 32.0.101.9261

Context: S5 placed the S4 `qwen3.5:9b` repeat-limit aborts on the Arc GPU
path, Intel's driver or llama.cpp's Vulkan backend. S6 moved the same model
blob and projector to llama.cpp's SYCL backend, release b13171 (the build S2
used, digest checked), which reaches the B580 through Level Zero instead of
Vulkan. The harness gained a repeat counter matching Ollama 0.40.21's abort
limit and sends the sampling Ollama sends.
[Evidence](evidence/2026-12-13-qwen-sycl-9261.md).

Chosen: the third reading S6.7 set before the run. In the S6.3 short check at
8K, three server starts loaded 33 of 33 layers on the GPU and none became
ready: two stopped at warm-up and logged nothing for 5 minutes, and the third
lost the device in warm-up and exited. No request was sent. SYCL does not
qualify at 8K; S6.3 gates the run, so 16K and 32K were not run, and the repeat
question stays open. b13171 is still the newest ggml-org SYCL release, so
S6.4's fallback had nothing to try and the slice stopped. S2 saw the same
warm-up hangs on driver 32.0.101.8331. Nothing is qualified for LM2.

Rejected:
- Raising the harness's 5-minute readiness wait to get past warm-up: S6.3 is
  the readiness test as planned, S2's hung starts logged nothing for 35
  minutes, and the third start here lost the device inside 4 minutes. The
  limit is recorded under "Not established" in the evidence instead.
- Trying an older SYCL build than b13171: S6.4 names the current release, and
  an older build is outside the slice.
- Reading the hangs as evidence about the S4 repeats: no request ran, so they
  say nothing about whether repeats follow the GPU across backends.

Reversibility: cheap. Rerun the committed harness against a later SYCL build
or driver.

### 2026-12-13 — S5: the S4 repeat-limit aborts belong to the Arc GPU path, not to the model

Context: S4 left open whether the "token repeat limit reached" aborts came
from the Arc B580 path or from `qwen3.5:9b` itself under greedy decoding with
`think: false`. S5 repeated S4 run B's requests on BEAST with no layers on the
GPU (`num_gpu` 0): same model digest, Ollama 0.40.21 with llama.cpp 59b716523,
corpus and sampler settings. Only the client timeout rose, to 1200 s.
[Evidence](evidence/2026-12-13-qwen-cpu-control.md).

Chosen: the first reading S5.7 set before the run. On CPU, 62 of 62 requests
at 8K and 22 of 22 at 16K succeeded, with no repeat-limit abort and no
timeout; every placement showed no VRAM use. In the same request positions,
run B on the GPU aborted 9 at 8K and 19 at 16K. The aborts belong to the GPU
path, Intel's driver or llama.cpp's Vulkan backend; S5 cannot tell which. S4
therefore stands as evidence against that path, not against the model.
Nothing is qualified for LM2.

Rejected:
- Reading the result as the model's own failure: nothing on CPU aborted,
  including at positions where the GPU did.
- Calling it inconclusive because the CPU run was shorter than S4's sustained
  phase: S5.5 sized the run to cover both S4 onsets inside 8 hours, and the
  reading was fixed before the run. The length limit is recorded under "Not
  established" in the evidence instead.
- Proposing CPU inference for LM2 on the strength of this run: S5 excludes
  it, and at about 5 tokens a second it would need its own case.

Reversibility: cheap. Rerun the committed harness with `--num-gpu 0`.

### 2026-12-12 — S4: `qwen3.5:9b` does not qualify on driver 32.0.101.9261 either

Context: S2 and S3 lost the Vulkan device on driver 32.0.101.8331 with two
models. S4 changed only the driver, to 32.0.101.9261, and repeated the S2
Ollama test. Ollama updated itself to 0.40.22 at the reboot, so the first full
run changed two variables. Ben approved reinstalling 0.40.21, and the second
full run, served by a plain `ollama serve`, is the driver-only result.
[Evidence](evidence/2026-12-12-qwen-driver-9261.md).

Chosen: no context qualifies. On 0.40.21, 8K had 255 failed requests and one
device loss, 16K had 247 failed requests, and 32K had 119 failed requests and
one device loss. Almost every failure was Ollama aborting a response for
repeating tokens. The 0.40.22 run failed the same way. The new driver removed
the immediate device loss but not the instability, so nothing on this GPU
qualifies for LM2. The driver stays on 9261; the 8331 package is exported to
`E:\Drivers\intel-arc-32.0.101.8331-rollback` because the installer removed
it from the driver store.

Rejected:
- Recording the 0.40.22 run as the result: S4 holds Ollama fixed, and that run
  changed the bundled llama.cpp build as well as the driver.
- Rolling the driver back: S4 allows it only if the display breaks, and it
  did not.
- A CPU-only control run to separate model behaviour from a GPU fault: S4
  excludes other backends, and it needs its own approval.

Reversibility: cheap. Rerun the committed harness after any driver, runtime or
model change; the rollback command is in the evidence.

### 2026-12-12 — S3: `gemma4:e4b` at 8K does not qualify; the device loss is not specific to the model

Context: S2 qualified nothing on BEAST's Arc B580. S3 kept S2's driver
(32.0.101.8331) and Ollama build (0.40.21, Vulkan) and changed only the model,
to the installed `gemma4:e4b` (Q4_K_M) at 8K. The harness first gained two
checks: device loss is unknown, not zero, when the log is missing or rotated,
and the cold phase needs a successful empty `/api/ps`.
[Evidence](evidence/2026-12-12-gemma4-e4b-8k-baseline.md).

Chosen: `gemma4:e4b` at 8K does not qualify. Its first request, the cold
request of the short check, lost the Vulkan device after 3072 of 5201 prompt
tokens and returned HTTP 500. The full baseline did not run. Nothing on this
GPU qualifies for LM2. The device loss now occurs with two models on one
driver and one runtime, so a different model alone does not get past it.

Rejected:
- Running the rest of the short check or the full baseline: one device loss
  already fails the rule, and S3 makes the full run conditional on a clean
  short check.
- Retrying the cold request: the harness never retries, and S2 already showed
  that a pass after a device loss does not hold.
- Trying a shorter prompt, another context or another driver here: S3 excludes
  each, and each needs Ben's approval.

Reversibility: cheap. Rerun the committed harness after any driver, runtime or
model change.

### 2026-12-11 — P1: no runtime and context qualify for LM2; Arc B580 device loss is the blocker

Context: S2 measured `qwen3.5:9b` (Q4_K_M), fully on the GPU, on BEAST's Arc
B580 with driver 32.0.101.8331. It ran on Ollama 0.40.21 at 8K, 16K and 32K.
Since neither 8K nor 16K passed, it then ran on llama.cpp b13171 Vulkan and
SYCL at 8K and 16K, using the same GGUF blob.
[Evidence](evidence/2026-12-11-arc-runtime-baseline.md).

Chosen: No runtime and context qualify for LM2. Every context on every runtime
failed in its first two phases. The exact blocker:
- **Vulkan device loss.** Ollama and standalone llama.cpp Vulkan both lose the
  device within minutes on this driver.
- **SYCL hangs.** Its first start hung on the second request. Its other two
  starts hung in warm-up and never served a request.

LM2's correctness runs on the installed models cannot use this GPU until a
driver, runtime or model change passes the S2 baseline. Choosing that change
is a new decision, outside S2.

Rejected:
- Qualifying the Ollama 8K context on its 20 of 20 consecutive phase: that
  phase hit the prompt cache, the cold and warm requests had already failed,
  and sustained load failed in under a minute.
- Recommending llama.cpp Vulkan for its higher pass rate: it still lost the
  device 35 times at 8K, and the qualification rule allows none.
- Rerunning SYCL with the fixed harness: all three of its starts had already
  failed to serve a second request, so another 70 minutes would only add counts.
- Trying another driver or model here: S2 excludes both, and each needs Ben's
  approval.

Reversibility: cheap. Rerun the committed harness after any driver, runtime or
model change.

### 2026-12-11 — P1 authorised as slice S2, Ollama first, llama.cpp only as fallback

Context: Ben authorised step 1 of the execution order. The kit's slice picker
reads only `## S<n>` headings with a `Status:` line, so the plan needed one in
that form. P1 as proposed compares three runtimes on equal terms.

Chosen: P1 becomes S2 in [30-slices.md](30-slices.md#s2--p1-arc-b580-runtime-stability-baseline),
numbered after AI settings S1. The installed `qwen3.5:9b` on Ollama (Vulkan) is
measured at 8K and 16K first, 32K is a datapoint only, and llama.cpp SYCL and
Vulkan run only if neither 8K nor 16K qualifies. The existing LM sections keep
their own format; the picker does not read them, and none is authorised.

Rejected:
- Converting every section to `## S<n>`: it would make LM1 to LM3 look
  buildable to the picker while they remain unauthorised.
- All three runtimes regardless of the Ollama result: Ben ordered the fallback
  explicitly, and a passing Ollama context already answers what LM2 needs.

Reversibility: cheap — a plan entry.

### 2026-12-11 — Execution order: stability, installed models, standalone command, prototype, then LM1

Context: Ben's review of PR #73 kept LM1 proposed and accepted its direction
only in principle. Several pieces compete for the same GPU and the same
evidence, and device losses make any measurement taken before P1 suspect.

Chosen: the order in [30-slices.md](30-slices.md#execution-order): P1, then
LM2 on the installed models, then P2, then a disposable LM1 prototype with LM3,
and production LM1 only if LM2 names a default and LM3 recommends delegating at
least one workload. The split MCP SDK decision, explicit approval, text-only
input and no fallback all stand. P3 to P6 stay separately scoped. The order
authorises no step.

Rejected:
- LM1 first, as the PR originally implied: it builds the production tool
  before anything shows it saves Sonnet use.
- LM2 before P1: device losses would be scored against models that may not
  have caused them.

Reversibility: cheap — an order, not code.

### 2026-12-11 — LM3 uses several fixtures per workload, a cache-weighted figure, and may use a prototype

Context: the review found that LM3 measured one fixture per workload, compared
input and output tokens without saying how cached tokens count, and needed
production LM1 before it could run.

Chosen
([local-model-evaluation.md](local-model-evaluation.md), *LM3*):
- **Fixtures:** at least three independent fixtures per workload; results per
  fixture, then per workload.
- **Comparison figure:** *E*, each token kind weighted by its published price
  relative to uncached input for that model on the run date, output included.
  The price ratios are read at run time and recorded, never fixed in the
  document, because the cache-read rate differs by model.
- **Decision:** delegate only when B's median *E* is lower than A's on every
  fixture, with no loss of quality.
- **Prototype:** path B may use a disposable prototype that presents the same
  tool surface and makes the same single request; it is deleted after LM3.
- **Costs:** subscription consumption, API-equivalent price and measured spend
  stay in separate columns; none is derived from another.

This supersedes the method details of the entry *Prove delegation saves Sonnet
use before claiming it*, below; its decision not to claim a saving stands.

Rejected:
- Comparing output tokens and input tokens separately, as before: a run can win
  one and lose the other, and the rule then says nothing.
- Fixed cache multipliers in the document: they differ by model and change.
- Waiting for production LM1: it spends the implementation before the
  measurement that justifies it.

Reversibility: cheap — a method, not code.

### 2026-12-11 — LM2 reports correctness and reliability separately, against thresholds set first, on installed models

Context: the review found that LM2's single ranking mixed a model's answers
with whether it answered at all, set no minimum, and required a ~9 GB download.

Chosen ([local-model-evaluation.md](local-model-evaluation.md), *LM2*):
- **Two reports:** model correctness, and operational reliability (complete
  answers among requests sent, GPU placement, latency, device losses).
- **Default:** only a model meeting every threshold in both. Otherwise no
  default, and which threshold each model missed.
- **Thresholds:** proposed in the method, changeable by Ben before LM2 runs and
  not after.
- **Candidates:** the installed `qwen3.5:9b` and `gemma4:12b`, and `gemma4:e4b`
  as a baseline. `qwen2.5-coder:14b` only if Ben authorises the download.
- **Retries:** the harness never retries, as the tool never does.

This supersedes the candidate list in *No default model until LM2 recommends
one*, below; its decision that there is no default until LM2 stands.

Rejected:
- One combined score: a model that answers well but often fails at runtime
  would rank as middling, hiding both facts.
- Thresholds chosen after the results: they would be fitted to them.
- Device losses deciding nothing: a user meets them whatever their cause.

Reversibility: cheap — a method, not code.

### 2026-12-11 — Approval: prompting modes prompt, dontAsk denies, SDK consent is host consent; two client versions

Context: the review found the contract said the flag "prompts on every call in
every permission mode". Claude Code's `dontAsk` denies instead, and plan mode
may withhold the tool. The contract also used one "minimum version" both for
what the server accepts and for what was verified.

Chosen ([local-model-tool.md](local-model-tool.md), *Approval*):
- **Prompting modes** (`default`, `acceptEdits`, `auto`,
  `bypassPermissions`): a prompt before every call.
- **Plan mode:** a prompt, a denial, or the tool withheld.
- **`dontAsk`, `-p`, a permission-prompt tool:** denied, nothing sent.
- **Agent SDK:** the host's `canUseTool` answer is the consent.
- **Versions:** a *verified* version passed LM1.5 in full; the *minimum
  supported* version is the lowest verified one. A newer version is accepted
  as unverified, and the installer and doctor say which.
- **Requests:** an approved successful call makes exactly two requests to
  Ollama, the model list and one generation; never a second generation, never
  a retry.

This corrects the claim in *Claude Code's mandatory user interaction gates
every call*, below; its choice of the flag and the client check stands.

Rejected:
- Treating `dontAsk` as a prompting mode: Claude Code denies there, and a test
  expecting a prompt would fail for the right behaviour.
- Requiring a person behind every SDK approval: the server cannot see one, so
  the claim could not be checked.
- One version number for both meanings: it either refuses newer clients or
  claims verification nobody did.

Reversibility: cheap — contract text and unimplemented checks.

### 2026-12-11 — Ollama enforcement checked against 0.40.21: remote fields, `:local`, no truncation or shift

Context: the review asked for the local-only and budget checks to name what
Ollama 0.40.21 actually does. Found in the runtime
([runtime checks](evidence/2026-12-11-runtime-checks.md)): `/api/tags` marks a
remote model with `remote_model` and `remote_host`; a `:local` selector runs
the local model and `:local:cloud` is refused; `truncate: false` turns an
over-long prompt into HTTP 400 with nothing generated; `num_ctx` below 2048 is
raised to 2048; `OLLAMA_DEBUG_LOG_REQUESTS` exists.

Chosen:
- **Model check:** refuse a model listed with either remote field or without a
  digest; generate with `<name>:<tag>:local`.
- **Budget:** every generation request sets `truncate: false` and
  `shift: false`; the HTTP 400 maps to `input-too-large`; the byte preflight
  and the output-truncation checks stay; *C* is at least 2048.
- **Privacy:** the installer and doctor report `OLLAMA_DEBUG` and
  `OLLAMA_DEBUG_LOG_REQUESTS` and change neither.
- **Not yet seen:** `shift: false` ending with `done_reason` `length`, and
  `:local` refusing a cloud alias. LM1.9 checks both against the installed
  runtime, and the contract is amended if either fails.

Rejected:
- Relying on `truncate: false` alone and dropping the byte preflight: the
  preflight refuses before any request and does not depend on Ollama.
- Relying on the remote-field check alone: `:local` makes Ollama itself refuse
  remote execution, which holds even if a field name changes.

Reversibility: cheap — contract text and unimplemented checks.

### 2026-12-11 — A dedicated proxy-independent HTTP agent (corrects "node:http ignores proxy variables")

Context: the entry *The tool enforces local-only itself*, below, chose
`node:http` because it "ignores proxy variables". The review pointed out that
Node can honour them. On Node 26.12.1, with `HTTP_PROXY` set and
`NODE_USE_ENV_PROXY=1` or `--use-env-proxy`, the global agent and `fetch` sent
requests for 127.0.0.1 to the proxy; a dedicated `new http.Agent()` went
direct, with or without `proxyEnv: {}`
([runtime checks](evidence/2026-12-11-runtime-checks.md)).

Chosen: one agent the server creates, `new http.Agent({ proxyEnv: {} })`; never
the global agent, `fetch` or undici. LM1.2 tests it under both switches with a
counting proxy, requires 0 requests to reach it, and runs in CI on Node 22.18
and 24, with a control proving the test detects proxying.

Rejected:
- The global agent with `NO_PROXY=127.0.0.1`: it depends on an environment
  the server does not own.
- `fetch`: it is proxied under the same switches, and follows redirects.

Reversibility: cheap — one line in an unimplemented server.

### 2026-12-11 — The approval probe runner was rewritten, and its tests run on a fake Claude Code

Context: the review found the first probe runner derived paths from its
`Case` argument before validating it, reused a fixed temporary directory,
deleted it recursively, and left Claude Code's built-in tools enabled. One
headless run did call a built-in tool (`ToolSearch`).

Chosen: the runner validates `Case` against a fixed set before touching the
file system, creates a new uniquely named directory per run, deletes nothing,
and passes `--tools ""` and `--strict-mcp-config`. A test script runs it
against a fake `claude` that records its arguments and environment. The
headless finding is unchanged and was not rerun; the evidence file says so.

Rejected:
- Rerunning the real probe now: it needs a Claude Code session against the
  local model, which this review did not authorise.
- Pester: only 3.4.0 is installed, so the tests are a plain PowerShell script.

Reversibility: cheap — evidence tooling only.

### 2026-12-11 — Prove delegation saves Sonnet use before claiming it

Context: the tool was proposed to "route some request to local qwen, instead
of Sonnet". In delegation, Sonnet writes the excerpt into the call as output
and reads the result on every later request, so the tool can cost more Sonnet
tokens than it saves. Nothing has measured which.

Chosen: no saving is claimed. LM3 measures Sonnet direct, Sonnet via
`local_ask`, and a local-only request, across seven fixed workloads
([local-model-evaluation.md](local-model-evaluation.md)). Token counts come
from session transcripts through AgentKit's `measure-session.ts`.
Subscription consumption, API-equivalent price and measured spend are kept
apart. The output is a recommendation per workload.

Rejected:
- Estimating savings from token arithmetic: the cache behaviour across later
  requests decides the result, and only a transcript shows it.
- Using an API key to measure spend directly: paid inference is not
  authorised, and subscription use is what Ben actually consumes.
- Measuring inside the pilot's agentic mode: LM1 is a single request, so the
  pilot's numbers do not describe it.

Reversibility: cheap — a method, not code.

### 2026-12-11 — No default model until LM2 recommends one

Context: the 2026-12-10 entry made `qwen2.5-coder:14b` the default. It is not
installed, its fit on 12 GB is unmeasured, and the pilot compared only
`qwen3.5:9b` and `gemma4:12b`, in a different mode from LM1.

Chosen: this supersedes the 2026-12-10 default. The installer requires
`-Model`, and the server has no built-in model. LM2 compares the three
candidates on single requests, and its recommendation is recorded here. The
~9 GB download waits for Ben's authorisation.

Rejected:
- Keeping `qwen2.5-coder:14b` as the default: it is chosen before any
  measurement.
- Defaulting to `qwen3.5:9b` because it is installed: the pilot measured it
  in an agent loop, with 14 device losses, which says little about single
  requests.

Reversibility: cheap — one environment variable.

### 2026-12-11 — The tool enforces local-only itself, and reports Ollama's cloud setting

Context: the 2026-12-10 entry refused non-loopback hosts and `:cloud` names.
That misses three things:
- `localhost` resolves through the hosts file and DNS;
- Ollama can expose a cloud model under a local-looking name;
- a proxy variable inherited from Claude Code's environment could redirect
  requests.

On BEAST, Ollama reports `Ollama cloud disabled: false`.

Chosen:
- **Address:** literal `127.0.0.1` or `[::1]` only.
- **Transport:** `node:http`, which ignores proxy variables and follows no
  redirect.
- **Model:** a per-call check of Ollama's model list that accepts only a model
  with a digest and no remote fields, and puts the digest in the label.
- **Runtime:** Node's permission model, so the process cannot write files or
  start processes.
- **Ollama's setting:** the installer reports `OLLAMA_NO_CLOUD` and
  `OLLAMA_DEBUG` and changes neither.

Rejected:
- Setting `OLLAMA_NO_CLOUD=1` from the installer: a permanent workstation
  change, which is Ben's decision, and it affects the gateway too.
- `fetch`: it honours no proxy variable today, but it follows redirects by
  default.
- Trusting the name check alone: it does not catch an alias.

Reversibility: cheap — all inside the unimplemented server and installer.

### 2026-12-11 — Input is bounded by bytes, truncation is a failure, and nothing retries

Context: the 2026-12-10 design checked the excerpt against "the configured
context" without saying how tokens were counted, and treated any answer as a
success. The pilot showed answers cut off at the limit, "token repeat limit
reached" aborts, and Vulkan device losses mid-request.

Chosen:
- **Budget:** `task` ≤ 2048 bytes, and `task` + `excerpt` ≤ *C* − *R* − *T*
  bytes. This holds because the candidate tokenizers emit at most one token
  per byte. It is checked before any request, and an input over it is refused
  whole.
- **Success:** only `done_reason` `stop`; `length`, or the token sum reaching
  *C*, is `output-truncated`.
- **Failures:** each has a category. There is no retry and no fallback.
- **Execution:** one deadline counted from receipt; one call in flight and two
  queued.
- **Cancellation:** closes the Ollama request and sends no response.

Rejected:
- Counting tokens with a bundled tokenizer: it adds a dependency per model
  family, and it is still wrong by the template overhead.
- Ollama's `/api/tokenize`: not available on every version, and it costs a
  request per call.
- Truncating input to fit: the model would answer about text it never saw.
- Retrying once on a device loss: a retry that succeeds hides a runtime
  failure, which the Arc investigation needs to see.

Accepted cost: only about a third of the context is usable for input.

Reversibility: cheap — the bound can be relaxed per model once LM2 measures
its tokens per byte.

### 2026-12-11 — Use the split MCP server SDK, pinned, instead of a handwritten server (supersedes 2026-12-10)

Context: the 2026-12-10 entry justified a handwritten server by "three MCP
methods". That understated it. A correct server also handles:
- version negotiation and request ordering;
- `ping` and cancellation;
- the JSON-RPC error codes;
- id correlation across concurrent requests;
- stdio shutdown.

The entry also judged the SDK by `@modelcontextprotocol/sdk`. Its 1.32.2
release has 17 direct dependencies (`express`, `hono`, `cors`, `jose` and
more) for HTTP transports and OAuth that a stdio server never uses. The SDK
now also ships split packages. `@modelcontextprotocol/server` 2.5.0 has a
`./stdio` export and supports `_meta` on a registered tool. Its latest
protocol revision is `2025-11-25`. Installed with `--ignore-scripts`, it
brings four packages in total, about 15.8 MB:
- `@modelcontextprotocol/server`;
- `@modelcontextprotocol/core`;
- `zod`;
- `@opentelemetry/api` (the API only, which does nothing without an SDK
  registered).

Chosen: `@modelcontextprotocol/server`, pinned exactly in
`setup-llm/package.json` and locked. LM1.1 still tests every protocol
behaviour by spawning the server, because the acceptance criteria are about
this server, not the library. Where the SDK departs from the revision, the
test records it, and the departure is either worked around in the server or
accepted here by name.

Rejected:
- Handwritten: it reimplements cancellation, id correlation and version
  negotiation. Each of those is an edge case that the protocol's maintainers
  already track, and getting one wrong is a silent bug.
- `@modelcontextprotocol/sdk` 1.x: the HTTP and OAuth dependency tree, as
  above.
- A third-party Ollama MCP server: rejected on 2026-12-10, still for the same
  reasons.

Accepted cost:
- A runtime dependency, with version churn: seven 2.x minors since April 2026.
- `zod` comes with it.
- Node's permission model must also allow reads of `setup-llm/node_modules`.

Reversibility: cheap — LM1.1's tests stay valid if the protocol code is
replaced either way.

### 2026-12-11 — Claude Code's mandatory user interaction gates every call (corrects the entry below)

Context: the entry below accepted that, "under a permission mode that skips
prompts, or with an allow rule added for the tool, the description is the
only guard". That was wrong. Claude Code supports
`_meta["anthropic/requiresUserInteraction"]: true` on an MCP tool. Its
documentation says this prompts on every call in every permission mode, ignores
allow rules, offers no "don't ask again", and denies the call where nobody can
answer. On BEAST's Claude Code 2.1.337, a probe server confirmed the deny side
headless:
- `bypassPermissions`, `default` and `dontAsk` with allow rules, and a
  `--permission-prompt-tool` that answered allow, each denied the flagged tool;
- the server received 0 calls for it;
- an unflagged tool ran.

See [evidence](evidence/2026-12-11-approval-probe.md). `acceptEdits` and
`auto` were inconclusive, because Ollama failed with device loss before any
tool was called. The interactive prompt itself is not yet observed. The Agent SDK's `canUseTool` callback can approve
these calls without a person.

Chosen:
- **Flag:** `local_ask` carries the flag, and the description keeps the
  explicit-request rule.
- **Client check:** the server refuses calls from any client other than
  `claude-code` at or above the version LM1.5 verifies, with
  `unverified-client` and no Ollama request.
- **Claims:** under the Agent SDK, the design claims only that the host was
  asked. It claims nothing for an unverified client.
- **Unattended use:** fails closed.

Rejected:
- Relying on the description alone: the earlier error.
- Hiding the tool from unverified clients in `tools/list`: a hidden tool fails
  silently, while a listed one returns an error that says why.
- An elicitation request from the server to confirm: it is shown by the same
  client, adds nothing the flag does not, and fails where elicitation is
  unsupported.
- A confirmation argument: set by the caller, so it proves nothing (as before).

Accepted cost: the client check trusts `clientInfo`, which a client can fake.
It guards against a client that does not support the flag, not one that lies.

Reversibility: cheap — nothing is implemented.

### 2026-12-11 — Pilot evidence is kept as a sanitised report; the device-loss count is corrected

Context: the entry below cites "13 times across 4 `qwen3.5:9b` runs" from
memory of the run. Recounting Ollama's server log by timestamp gave
different figures:
- 14 losses across those 4 runs (11 in the 3 runs that were scored);
- 6 losses during `gemma4` benchmarks the evening before, so device loss is
  not specific to one model.

Chosen: [evidence/2026-12-11-local-first-pilot.md](evidence/2026-12-11-local-first-pilot.md)
records, per task:
- repository and commit, model tag and digest, quantisation, runtime and
  driver versions, and context;
- timings, outcome, and failure class;
- what was not recorded, stated as missing.

Raw logs, prompts and transcripts stay on BEAST, outside the repository. The
entry below is left as written; this entry corrects its count.

Rejected:
- Editing the entry below: the log is append-only.
- Committing raw transcripts: they hold session content that is not the
  repository's.
- Re-running to fill gaps: the pilot answered its question, and a new run
  would be a different experiment.

Reversibility: cheap.

### 2026-12-11 — `local_ask` is called only on Ben's request and takes a supplied excerpt

Context: the local-first pilot on BEAST (2026-12-11) ran Claude Code directly
against Ollama on five tasks. Without manual correction, `qwen3.5:9b` passed 2
of 5 and `gemma4:12b` 1 of 5, plus 1 more after a one-line correction. Runs
timed out at the 20-minute limit, aborted with Ollama's "token repeat limit
reached", or lost the Vulkan device (13 times across 4 `qwen3.5:9b` runs).
Local models handled short, clearly specified text edits; they did not handle
test-gated fixes, behaviour-preserving refactors or runtime-correct PowerShell.
The proposed tool let Sonnet decide when to call it and let it read files
itself.

Chosen: the tool runs only when Ben asks for the local model in the current
request. Its description states that, and the installer adds no permission allow
rule, so Claude Code asks before each call. It takes `task` and `excerpt` text
only and reads nothing. The contract states that both the call and its result
enter Sonnet's context, later requests to Anthropic and the session transcript.

Rejected:
- Sonnet calling the tool on its own judgement: the pilot gives no basis for
  trusting local output without Ben choosing the task, and a wrong result costs
  more Sonnet turns to find and undo than the call saved.
- The tool reading `files` itself: it needed its own path, link, secret-name and
  size rules because Claude Code's `Read` deny rules do not govern an MCP server —
  a second file boundary to keep in step with the first. A supplied excerpt is
  text the session already holds under Claude Code's own rules.
- Giving the local model tools or an agent loop: the pilot's failures came from
  exactly that mode.
- Describing the tool as keeping text away from Anthropic: false, because the
  excerpt is written by Sonnet and the result is read by Sonnet.
- A server-side check that the user asked: any such argument is set by the
  caller and proves nothing.

Accepted cost: Sonnet spends output tokens copying the excerpt into the call.
Under a permission mode that skips prompts, or with an allow rule added for
the tool, the description is the only guard.

Reversibility: cheap — nothing is implemented; a `files` input can be added
later with the rules this removes.

### 2026-12-10 — Write the local model tool's MCP server without the MCP SDK

Context: the tool needs three MCP methods over stdio. The repository adds no
dependency without a recorded reason, and its MCP dependency audit already
treats mutable `npx` launch selectors as a risk.

Chosen: one TypeScript file, run by the existing Node 22.18 requirement,
implementing `initialize`, `tools/list` and `tools/call` over newline-delimited
JSON-RPC. No package added.

Rejected: `@modelcontextprotocol/sdk` (pulls a dependency tree for three methods);
a third-party Ollama MCP server (unaudited, launched through a mutable selector,
and typically exposes model pull/delete and arbitrary hosts); a Python server
(the repository moved its last Python engine to Node on 2026-10-30).

Reversibility: cheap — swapping in the SDK later changes one file.

### 2026-12-10 — `qwen2.5-coder:14b` as the local tool's default model

Context: Ben asked for Qwen. The Arc B580 has 12 GB of VRAM.

Chosen: `qwen2.5-coder:14b` (about 9 GB), set by the tool's own environment
variable, so the gateway's Gemma aliases stay unchanged. Its fit with an
8192-token context is unmeasured; slice LM1 measures it and stops if it offloads
to the CPU.

Rejected: `qwen3-coder:30b` (about 19 GB, needs CPU offload on 12 GB); reusing
`gemma4:12b` as the default (not what Ben asked for, though the variable allows
it); a 7B Qwen (weaker; kept as the fallback to propose if the measurement fails).

Reversibility: cheap — one environment variable at registration.

### 2026-12-10 — The local model tool calls loopback Ollama directly

Context: an MCP tool that calls the local model must break the MCP tool-plane
rule (`setup-specification.md`: MCP tools get no "model routing credentials or
private provider endpoints") one way or another. Ben chose direct Ollama.
This narrows the 2026-10-08 rejection of "clients calling Ollama directly" for
this tool only.

Chosen: the tool calls Ollama on a loopback address, holds no key, refuses any
other host and any `:cloud` model, and re-implements the gateway's
no-silent-fallback rule itself. The MCP rule is narrowed to: an MCP tool may call
loopback Ollama, and never receives a gateway, provider or cloud credential.

Rejected: calling the gateway with its master key (opens every model route to a
tool, which is what the rule forbids); a restricted gateway key for the tool alone
(LiteLLM's scoped keys are expected to need a database the compose stack does not
run — not verified, and it would grow the stack for one consumer).

Accepted cost: the tool's requests miss the gateway's alias names and request
logging, and Ollama has no authentication of its own — any local process can
already call it, so the tool adds no new exposure.

Reversibility: cheap — the tool is opt-in, and the narrowed rule reverts with it.

### 2026-12-10 — Local model as a tool, not as a model router

Context: Ben wants some requests in a Claude Code session to go to a local Qwen
model, mixed with Sonnet in the same session.

Chosen: Sonnet stays the session model and calls an opt-in MCP tool that sends
self-contained text work to the local model and returns labelled, untrusted text.
Contract: `design/local-model-tool.md`.

Rejected:
- Pointing `ANTHROPIC_BASE_URL` at the LiteLLM gateway and mapping some model
  aliases to Qwen: one base URL carries every request in the session; Anthropic
  does not support routing Claude Code to non-Claude models through a gateway;
  it disables Remote Control; the subscription token passes through the proxy;
  and Docker becomes a single point of failure for every session.
- A per-subagent local model: Claude Code has no per-subagent base URL, so this
  reduces to the router above.
- A "Claude (local)" provider in SkyNetHR: possible per session, but cannot mix
  within one session, and hosting or routing models is a SkyNetHR non-goal.

Reversibility: cheap — nothing in the default setup changes.

### 2026-12-10 — `setup-ai-cluster.ps1 -Ollama` installs Ollama and downloads models
Context: Ben asked for the local LLM setup to run end to end without manual steps. This supersedes two points of the 2026-10-08 entry *Serve Gemma 4 through Ollama behind the existing gateway*: that Ollama is a host install the operator performs, and that downloads stay explicit operator actions. The rest of that entry stands.
Chosen:
- An opt-in `-Ollama` switch installs Ollama (winget, brew), pulls `gemma4:12b`, `gemma4:e4b` and `embeddinggemma`, writes `.env`, verifies, starts the `ui` profile and probes the gateway. The switch is the explicit action; nothing downloads without it.
- Embeddings go to Ollama too, so every alias works with one runtime.
- `.env` secrets are generated, and operator values are never overwritten.
- Health checks use `/health/liveliness`: `/health` calls every backend model.
- No package dependency is added to this repository.
Rejected:
- Making this the default behaviour of `setup-ai-cluster.ps1`: a plain run, or default workstation setup, would download many gigabytes unasked.
- Leaving embeddings on the llama.cpp port: `embeddings` would fail on an Ollama-only machine.
- Installing Ollama on Linux: container access to a loopback-bound Ollama is not solved there, and binding wider exposes an unauthenticated service.
- Running Ollama in compose: it would give up the host GPU path.
Reversibility: cheap. Remove the switch; installed software and pulled models stay on the host.

### 2026-10-30 — Node/TypeScript AI settings engine

Context: Ben explicitly requested removal of the AI settings Python dependency
and implementation in Node/TypeScript, following the repository's Node tooling.
This supersedes the runtime choice in the earlier S1 decision below.

Chosen: Node 22.18 or later runs erasable TypeScript directly, with `node:test`
acceptance tests and a separate TypeScript typecheck. Pin `@ltd/j-toml` for full
TOML 1.0 validation and `lossless-json` for duplicate rejection and unowned number
precision. Keep the PowerShell entry point, lexical TOML edits, before/after
semantic verification, bounded retries, sandbox and rollback semantics. Use a
small PowerShell/.NET Windows ACL adapter before writing staging contents.
Install the lockfile with npm ci; no package lifecycle scripts are needed.

Rejected: retaining the Python engine or tests; a PowerShell engine rewrite
(superseded by Ben's Node/TypeScript instruction); a bounded TOML subset or whole
file TOML serialization; ordinary JSON.parse for unowned numbers (can round them).

Reversibility: cheap — the optional engine and its dependencies remain isolated
under setup-llm; no app profile or machine installation is changed.

### 2026-10-30 — Fixture-only AI preferences and full TOML validation

Context: Ben accepted S1 after reviewing preference ownership, removal semantics,
concurrent writes and recovery limitations, and restricted implementation to
temporary profiles. The original design files contain no AI settings contract.

Chosen: add the accepted S1 contract linked from 20-contract.md. Require an
explicit sandbox for both the PowerShell wrapper and Python engine. Use Python
3.11–3.14 standard-library json and tomllib, with a lexical span scanner for
TOML edits and full before/after semantic verification. Python 3.15 expands
tomllib to TOML 1.1 and is refused until that contract is reconsidered.
Python JSON object parsing replaces the proposed ConvertFrom-Json implementation
detail while retaining case-sensitive unowned values and rejecting duplicates.
No third-party package installation. Existing Python sidecars provide a repo
precedent. The small skill stays in this repository, uninstalled.

Rejected: reusing the MCP auditor's bounded TOML subset for writes (not a full
validator); first-bracket-line scanning (strings can contain fake headers);
rewriting whole TOML files (destroys unrelated formatting); adding TOMLKit
(unneeded third-party dependency); live root defaults or silently enabling a
schedule (outside current authorization); claiming fingerprint checks are a
transaction (rename has no compare-and-swap precondition).

Reversibility: remove this optional command, fixtures, skill and workflow.
No existing setup path, app profile or chezmoi configuration changes.

### 2026-10-28 — Explicit, read-only hook registration audit

Context: the ECC reassessment identified value in spotting repeated registrations
without importing its hook runtime or duplicating AgentKit and SkyNetHR ownership.

Chosen: an opt-in local data reader with an explicit host and a conservative command
subset. Compare exact supported registrations, including optional-field presence;
never infer shell equivalence or effective host loading. Unknown fields remain
unverified. Redact commands, matchers, paths and descriptive strings without
publishing reversible fingerprints. See the linked contract in `20-contract.md`.

Rejected: installing ECC; executing candidate hooks; scanning user profiles;
automatically rewriting registrations; claiming identical presence proves double
execution; adding runtime monitoring or permission-policy enforcement here.

Reversibility: cheap — remove the optional auditor and its CI; no host configuration
or existing setup/doctor path is changed.

### 2026-10-28 — Validate Codex metadata without filtering disabled dependencies

Context: ordinary enablement and timeout metadata currently obscures otherwise recognizable direct dependency selectors in the optional MCP audit.

Chosen: validate a bounded set of metadata in the shared classifier, independently of enablement. Reject malformed metadata and conflicting startup aliases without copying their values into reports. Keep unknown launch options unverified and preserve the report schema and read-only boundary.

Rejected: skipping disabled entries, which hides mutable dependencies that can later be enabled; ignoring every extra field, which could promote an unsupported launch shape to exact; inferring precedence between startup aliases, which would bind the static auditor to a client-specific resolution rule.

Reversibility: cheap — remove the metadata allowance; launch parsing and host configuration remain independent.

### 2026-10-28 — Bounded native Codex TOML input for the read-only MCP auditor

Context: the existing MCP dependency audit accepts JSON/JSONC, leaving native Codex configuration unverified even when it describes the same direct launch selectors.

Chosen: parse an explicit, bounded TOML 1.0 subset locally in PowerShell and normalize `mcp_servers` into the existing classifier. Unsupported syntax anywhere rejects the whole input. Keep the existing report schema, exit codes, redaction and no-execution/no-network boundary; no parser or runtime dependency is installed.

Rejected: regex extraction of MCP sections, which can overlook later conflicting definitions or malformed unrelated content; invoking Codex exports, which crosses the read-only data boundary; requiring Python or downloading a general TOML library, which adds a runtime or supply-chain dependency to the optional standalone audit. Full TOML coverage can be considered separately if real configurations require it.

Reversibility: cheap — the adapter is isolated from the existing JSON parser and selector classification.

### 2026-10-27 — Thin opt-in VS Code conversation entry points (#58)

Context: merged AgentKit branching, reviewed memory and native outbox helpers own
conversation semantics; Workspace capability evidence does not establish an editor API.

Chosen: manual process tasks with explicit private selections in the task environment,
installed helper argv dispatch, and private result/packet files beside each request.
Review, selected candidate storage and acceptance stay separate. Native selection uses
AgentKit's existing capability contract and outbox; Workspace adds no host transport.
Node is already required by the installed helpers; no package dependency is added.

Rejected: shell interpolation or private paths in editor command lines/terminal output;
copying source, revision or memory rules into Workspace; inferred extension commands;
automatic configuration, graph ingestion or another memory store.

Reversibility: remove the additive tasks/wrapper/tests; existing provisioning and the
canonical private archive remain independent.

---
### 2026-10-27 — Selected Graphify projection, with persistent exclusions (#57)

Context: AgentKit #495–#497 own portable branch capture, reviewed memory extraction
and host dispatch. Workspace #56 verified Graphify 0.9.91, but tracked files bypass
gitignore discovery filtering and a live context-graph owner remains unknown.

Decision: use the installed Graphify Python validator/build/export APIs through an
opt-in PowerShell entry point. Read only an explicit strict selection, never a branch
archive. Carry stable IDs, source revisions, attribution and corpus/schema provenance.
Persist selected state, revision high-water hashes and exclusion tombstones separately
from disposable graph output. Invalidate owned derivatives on correction/removal or
failed rebuild; intentional restoration needs a higher selection revision and explicit
restore IDs. Use synthetic fixtures and an actual installed Graphify path smoke.

Rejected: broad Notes ingestion protected only by gitignore; automatic extraction of
branch manifests containing prompt material; a new graph database; using historical
design state as a live graph API; automatic memory synchronization or enabling an
unconfigured store. MemoryKit remains AgentKit #496's configured reviewed authority.
No live context-graph adapter is claimed until its owner/schema is verified.

### 2026-10-27 — Opt-in conversation capability evidence (#56)

Context: AgentKit #495–#497 provide portable branching, reviewed MemoryKit extraction
and native host dispatch. Installers and registration do not establish runtime access.

Chosen: an opt-in read-only report alongside the workstation doctor, preserving default
JSON and required-profile exits. Execute only fixed version/registration probes; inspect
supplied Graphify source and extension declarations with hashes. Record host exposure
and smoke results as dated operator evidence. Keep live graph ownership and MemoryKit
namespace access unknown without evidence. Project host names into the existing #497
contract. Keep personal material in private Notes and graph adaptation in #57.

Rejected: opening MemoryKit merely to inspect status (can initialize history/sidecars),
assuming installer settings prove functional support, reviving historical AgentKit design
state as a graph API, or adding a database, dependency, installer or automatic capture.

Reversibility: remove the opt-in entry point/switch; default doctor behavior is unchanged.

---

### 2026-10-27 — Bound the MCP dependency audit to static direct selectors
Context: issue #54 needs visibility into mutable launch dependencies without changing registration, executing a server or claiming vulnerability coverage. Workspace's Windows memory launcher uses a tokenized cmd wrapper, so blanket shell rejection would obscure the known mutable selector.
Chosen: recognize that wrapper and a bounded argv grammar, parse explicit local JSON/JSONC as data, project only dependency identity, and leave ambiguity unverified. Keep the audit opt-in and separate from doctor/provisioning; the security guide owns invocation and interpretation.
Rejected: execute client exports or package resolution, because the review must not run untrusted configuration or contact a registry; accept arbitrary shell syntax, because static token guesses could create a false exact result; install an external scanner or ECC, because this pilot needs no runtime dependency; silently pin memory, because choosing a dependency version is a separate operator decision. Unsupported formats remain unverified rather than being inferred from another client's contract.
Reversibility: remove the optional entry point and its dedicated tests/workflow; no existing host or retention configuration is changed.

### 2026-10-08 — Serve Gemma 4 through Ollama behind the existing gateway
Context: the Local Inference Infrastructure plan targets Gemma 4 on Ollama, starting on an Intel Arc B580 workstation. ADR 0001 (`setup-llm/docs/decisions/0001-ai-cluster-mvp-architecture.md`) chose host-native llama.cpp SYCL behind a loopback LiteLLM gateway. Ollama's OpenAI-compatible endpoint routes on the model id, which llama-server ignores, and the versioned routes hard-coded llama.cpp ids.
Chosen:
- Ollama is an additional host-native backend, not a replacement. llama.cpp SYCL stays supported.
- Every local route reads its model id from `LOCAL_*_MODEL`. The defaults keep the llama.cpp ids, so existing `.env` files behave exactly as before.
- One new alias, `fast`, with its own base URL. The existing alias names are unchanged.
- No `reasoning` or `large` alias yet: `gemma4:31b` would need CPU offload on 12 GB and has not been measured.
- The Phase 1 proof is `Test-OllamaRuntime.ps1`. `Test-HardwareSmoke.ps1` delegates to it. It never pulls a model, refuses non-loopback URLs and cloud models, and stores no prompt or response text.
- Ollama itself is a host install the operator performs. No package dependency is added to this repository.
Rejected:
- Replacing llama.cpp with Ollama outright: it would discard the SYCL path ADR 0001 chose, while Ollama on Arc is still unmeasured here.
- A separate set of Ollama-specific aliases (`ollama-coding`, …): clients would have to name a runtime, which breaks the alias contract.
- Clients calling Ollama directly: Ollama has no authentication, and the gateway's no-silent-fallback and redaction controls would be bypassed.
- Pulling models from the check script: downloads stay explicit operator actions, as for llama.cpp models.
Reversibility: cheap. Unsetting the `LOCAL_*_MODEL` overrides restores the llama.cpp routes, and `fast` is additive.

### 2026-10-06 — Remove the per-repository SessionEnd cost hook
Context: `.claude/settings.json` ran `pwsh … tools/Measure-Session.ps1` on `SessionEnd`, but that script no longer exists — it left this repository when the kit moved to a single home install, and the kit later ported it to Node as `measure-session.ts` — so the hook failed at the end of every session. The kit's setup installs one global `SessionEnd` hook in `~/.claude/settings.json` that logs every project.
Chosen: remove this repository's `hooks.SessionEnd` entry, in the AgentKit sync to `v2026.10.06.1`. Nothing else in `settings.json` changes.
Rejected: point it at `measure-session.ts` — the global hook already runs that script, so every session would be logged twice; leave it — it keeps failing at every session end.

### 2026-08-23 — Re-install: sync cores/tools to kit HEAD `9911712`, catch `AGENTS.md` up
Context: a re-install from `SubZeroDev.AgentKit` (kit HEAD `9911712619cd3e6522d015158edf702371a5971c`), reconciling this repository, which was last synced at `syncedCommit` `80a19bdd25d715248ba40fdad93eddd2e2538984` (2026-08-20, PR #36, already merged to `main`). `.claude/kit.json`'s `commit` field was still `6bdd8dcc` — the 2026-08-13 install's own record — never advanced to `80a19bd`, evidently missed by that pass.
Chosen:
- `.claude/commands/{done,install-all,kit-help,kit-sync}.md`, `install-code-review-agent.md` (new) — taken outright via `tools/Sync-Kit.ps1`, no reconciliation; cores are the kit's.
- `tools/{Read-DesignState,Test-CIWorkflow,Test-DesignState,Update-DesignProjection}.Tests.ps1`, `tools/Invoke-CodexCommand.ps1` (new) — same, taken outright.
- `AGENTS.md` — hand-reconciled four spots stale since the 2026-08-13 merge: added the `/install-code-review-agent` routing row; widened the *External writes* carve-out to name `/install`/`/kit-sync` opening PRs (and `/install-all`'s deliberate exclusion); added the new *Marked regions* section; updated the agent-block bullet to reference it instead of restating the marker form inline. None competed with the target's own `Project identity` section or any target-authored rule — this was the kit's rule content advancing past what the target had merged, not a value conflict.
- `.github/ISSUE_TEMPLATE/bug.md` — left untouched. The kit's wording changed, but the target already has its own template; `INSTALL.md` phase 1 stops on divergence here rather than reconciling.
- `.claude/kit.json` — `commit` advances to `9911712619cd3e6522d015158edf702371a5971c`, `installed` to `2026-08-23`, `syncedCommit` left as `Sync-Kit.ps1` wrote it.
Rejected:
- Leaving `AGENTS.md`'s four gaps unmerged — the alternative was to defer them to a later install, which is exactly the drift the 2026-08-13 entry's own missed `commit` bump shows compounds silently.
- Overwriting `.github/ISSUE_TEMPLATE/bug.md` with the kit's newer wording — rejected per `INSTALL.md`'s explicit rule: a target with its own template has its own triage process, and silent replacement changes how every future issue is filed.
Reversibility: cheap — each file change here is independently revertible; the `AGENTS.md` edits are additive except the one routing-row relocation, which is cosmetic (table order only).

### 2026-08-13 — Install `design/`, the `codex/PROFILES.md` seed, and the `Measure-Session.ps1` hooks
Context: an interactive `/install` from SubZeroDev.AgentKit (kit commit `6bdd8dcc347bb3c09a746bb27a204e7fbb205d49`) reconciling this repository, which already carried the kit's command cores, `agent.md`, and `AGENTS.md`/`CLAUDE.md` from an earlier unattended `/install-all` run (kit commit `9b8313cd67cbfbf38c95d105b7f35fffe341532d`, 2026-08-04) that left several named forks unresolved because an unattended pass cannot decide them.
Chosen:
- `design/` — install the `templates/design/` seed at the repository root. Neither occupied nor shadowed by an existing `plans/`/`adr/`/`decisions/`/`rfc/` directory, and `AGENTS.md`'s precedence list was already referencing files that did not exist.
- `codex/PROFILES.md` — install it now, ahead of direct evidence (no `.codex/` directory or profile reference in this repository), on explicit request.
- `.claude/settings.json` — create it containing only `hooks.SessionEnd` and `hooks.UserPromptSubmit`, both calling `tools/Measure-Session.ps1` (`-Hook` / `-Watch`). `pwsh` confirmed on `PATH`; no prior hook on either event to collide with; no other `settings.json` key touched.
- `AGENTS.md` — reconcile the stale 2026-08-04 content up to kit HEAD (Vendor model aliases, Third-party text, The design freeze, work-start/session-boundary banners, and the rewritten `Tracking work`/`Git and delivery` delegation language), preserving the target's `Project identity` section verbatim. Its `Why it is installed this way` section is superseded by this entry and removed, since `design/` is now this repository's canonical decision log.
Rejected:
- Leaving `design/` out again — the alternative was to keep the precedence list aspirational indefinitely, which is what the 2026-08-04 run's own unresolved-fork note flagged as needing a decision.
- Skipping `codex/PROFILES.md` pending evidence — the alternative was to wait for a `.codex/` directory or profile reference to appear before installing, deferring a cheap, reversible file for no operational reason once explicitly requested.
- Leaving the hooks unwritten — the alternative was to keep deferring `Measure-Session.ps1`'s SessionEnd/UserPromptSubmit wiring indefinitely; nothing blocked it once `pwsh` was confirmed present and both hook slots were confirmed empty.
- Keeping `AGENTS.md`'s decision history inline under `Why it is installed this way` — the alternative duplicates this file once `design/` exists, which `AGENTS.md`'s own *Single ownership* rule forbids.
Reversibility: cheap — `design/`, `codex/PROFILES.md`, and the hooks in `.claude/settings.json` are each independently deletable without touching the rest of the install.

### 2026-08-04 — First install via unattended `/install-all`, three forks left unresolved
Context: `SubZeroDev.AgentKit` installed unattended (`/install-all`) at kit commit `9b8313cd67cbfbf38c95d105b7f35fffe341532d`, into a repository with neither `AGENTS.md` nor `CLAUDE.md` and no prior kit install.
Chosen:
- `AGENTS.md`/`CLAUDE.md` direction — the kit's default arrangement: `AGENTS.md` holds the contract, `CLAUDE.md` becomes a pointer. Install-time additions limited to a `Project identity` section sourced from `README.md`; the rest of `AGENTS.md` is the kit's contract verbatim.
- `agent.md` — install the kit's full seed unpruned; pruning requires proposing deletions and waiting for sign-off, which an unattended run cannot do.
- `.claude/commands/`, `.github/ISSUE_TEMPLATE/`, `tools/Measure-Session.ps1` — install as-is; no name collisions, no path rewrite needed since `design/` was not relocated.
Rejected (left open, not decided):
- `design/` — not created; an unattended run cannot resolve this named fork on its own authority. Resolved above, 2026-08-13.
- `codex/PROFILES.md` — skipped per `INSTALL.md`'s default (no `.codex/` evidence in this repository's own agent workflow, as distinct from the projects it scaffolds *for* Codex). Reversed above, 2026-08-13.
- `SessionEnd`/`UserPromptSubmit` hooks — not written; `INSTALL.md` requires proposing the exact JSON and waiting, unconditionally, which an unattended run does not do regardless of `pwsh` availability. Resolved above, 2026-08-13.
Reversibility: cheap.

---

### 2026-12-10 — `setup-ai-cluster.ps1 -Ollama` retries a failed runtime check once
Context: on an Intel Arc B580 with Ollama 0.40.21, the model runner intermittently died on a model's first request (`ggml_vulkan: device lost on Vulkan0`), for both chat models, and stopped the setup. A later load of the same model usually worked.
Chosen: retry each failed runtime check once, with a `[WARN]` line; a second failure stops the setup.
Rejected: no retry, which leaves an unattended setup to be rerun by hand; unloading models before each check, which was tried and did not prevent the crash; several retries, which would hide a model that cannot run here.
Reversibility: cheap

### 2026-12-13 — LM2 prompt text and which answers decide a fixture
Context: S9 needs a request built as `local_ask` would build it, and no
instruction text had been written. The method also gave each fixture 10 answers
and did not say which of them decide a pass. Ben chose both before any run.
Chosen: the short system instruction in local-model-tool.md, then `task`, a
blank line and `excerpt` in one user message. A fixture passes on at least 3 of
the 5 default-temperature answers. W6 validity is counted on the
default-temperature answers sent with `format`.
Rejected: no instruction (more prose around answers, which fails W6 checks);
a majority of all 10 answers (temperature 0 is not how `local_ask` runs);
every answer (stricter than the method asks).
Reversibility: cheap before the first run, not after it

### 2026-12-13 — W3 and W7 model code is screened before it runs
Context: scoring W3 and W7 executes model-written code. Node's permission model
blocks writes, child processes and workers, and leaves the network open.
Chosen (Ben): screen each distinct answer first, and execute only those that use
no network, dynamic import or other way out of the fixture's directory. An
answer that fails screening is reported and not executed.
Rejected: leave W3 and W7 unscored (6 of 21 fixtures, so no default could be
named); run everything as is (unreviewed network access); a firewall rule (a
setup change, out of S9's scope).
Reversibility: cheap.

### 2026-12-14 — LM2 names no CPU default
Context: S9 measured `qwen3.5:9b`, `gemma4:12b` and `gemma4:e4b` on the CPU
([evidence](evidence/2026-12-13-lm2-cpu.md)). Each misses the 70 % correctness
threshold even if every fixture still waiting for a person's score passes.
Chosen: no candidate qualifies. No default model, *C*, *R*, *T* or deadline is
named, and production LM1 stays gated. `qwen2.5-coder:14b` is not measured.
Rejected: deciding W6 on the `format` answers (changes the rule after the run);
waiting for the person scores (they cannot change this result).
Reversibility: cheap.

### 2026-12-14 — S10: a refused URL or cloud model name is `invalid-arguments`
Context: local_ask's Local only rules refuse a non-loopback URL and a cloud
model name "at start-up", which names no failure category, and the shared
client of S10 receives both as arguments of a call.
Chosen: `invalid-arguments`, with no request sent.
Rejected: `model-not-local` for a cloud name, which the Failures table counts
as one request, the model list; a thrown error, which every caller would have
to turn into a category.
Reversibility: cheap.

### 2026-12-14 — S10: the proxy control is skipped where Node cannot proxy
Context: LM1.2's proxy test runs on every Node version CI uses. Node 22.18 has
no environment proxy support, so `--use-env-proxy` stops it at start-up and the
control cannot be proxied.
Chosen: the check that no request reaches the proxy runs on every version; the
`--use-env-proxy` case and the control run only where Node knows that flag.
Rejected: requiring the control everywhere, which fails on 22.18; raising the
minimum Node version for a test.
Reversibility: cheap.

### 2026-12-14 — Model tiers and session length follow the kit
Context: `AGENTS.md` stopped work on a model-tier mismatch and required one slice
per session. The kit's shared rules never gate a session on the model, and `/next`
continues through the plan in one session.
Chosen: drop both rules. The tier table and the work banner stay as guidance.
Rejected: keeping them as repository overrides, which stops the unattended plan
runs the kit is built for.
Reversibility: cheap.

### 2026-12-15 — Alias settings follow coding until set (#98)
Context: #98 gives `general`, `vision` and `multimodal` their own model and base
URL, "defaulting to the current shared value". That value is whatever `coding` is
set to, which differs between installs.
Chosen: an unset or empty alias setting reads the `coding` one, so an existing
`.env` behaves as before. The Ollama profile block does not set them. Image input
is checked from what Ollama's `/api/show` reports.
Rejected: literal defaults per alias, which would move the image aliases off a
custom coding model on upgrade; adding them to the Ollama profile, for the same
reason; a LiteLLM pre-call hook with declared image support, a new component that
trusts a declaration instead of the model.
Reversibility: cheap.
