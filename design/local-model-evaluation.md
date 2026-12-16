# Local model evaluation — proposed

Status: proposed on 2026-12-11; not yet accepted by Ben. Two methods are defined
here: LM2 chooses the model for the [local model tool](local-model-tool.md),
and LM3 measures whether using that tool saves any Sonnet use. LM2 was run on
the CPU by S9 and named no default model
([decision](90-decisions.md), 2026-12-14; [evidence](evidence/2026-12-13-lm2-cpu.md));
`qwen2.5-coder:14b`, about 9 GB, was not measured, and adding it needs Ben's
authorisation. LM3 has not been run. LM3 needs a disposable
prototype of the tool or LM1 itself; either needs Ben's authorisation. The
method, the fixtures, the rubrics and the eligibility thresholds are fixed
before any run, so that results cannot shape them. The order in which this
work runs is in [30-slices.md](30-slices.md#execution-order).

## Workloads

Both methods use the same seven workloads. Each workload has **at least three
independent fixtures**. A fixture is a public repository at a pinned commit, a
`task` text, an `excerpt` taken from that commit, and an acceptance check that
runs without a person, where the workload allows one. Fixtures of one workload
are independent when they come from different repositories, or at least from
different files and commits, so that one unusual excerpt cannot decide the
workload. Results are reported per fixture and then per workload; a workload
result is never a single fixture's result.

| Id | Workload | Excerpt | Acceptance check |
|---|---|---|---|
| W1 | Diff summary | A real `git diff` of 100–300 lines | A rubric of facts the summary must state and must not invent |
| W2 | Small function review | One function, 30–80 lines, with one known seeded defect | The defect is named; false findings are counted |
| W3 | Unit-test drafts | One function and its test file's conventions | The drafted tests compile and pass on the function, and fail on a seeded mutant |
| W4 | Compiler diagnostic explanation | A compiler or parser error with the lines it names | The cause and the line named match the known answer |
| W5 | Documentation | A function or script with no documentation | Every parameter is documented and the description is correct (rubric) |
| W6 | Structured text transform | Text to turn into JSON against a given schema | The output validates against the schema and matches the expected values |
| W7 | Small precise refactor | 20–60 lines and an exact instruction | The instructed change is made, the project's tests pass, and the diff touches only the named lines |

Fixtures are stored in the repository without private code, credentials,
prompts from Ben's own sessions, or transcripts. A rubric is written before the
first run and is not changed after it. A rubric scored by a person is marked
as such in the results.

## LM2 — model comparison

**Question:** which model, at which context size, should the tool recommend?

**Candidates:** the models already installed on BEAST: `qwen3.5:9b` and
`gemma4:12b`, and optionally `gemma4:e4b` as a small-model baseline. Each is
recorded by tag, digest, parameter count, quantisation and Ollama version.
`qwen2.5-coder:14b` is not installed. It joins the comparison only if Ben
authorises the download; LM2 is complete without it, and its result then says
that the 14B model was not compared.

**Requests:** path C under LM3: a single `/api/chat` request per fixture,
built exactly as `local_ask` would build it, with no tools and no agent loop.

**Measured per model:**

- **Correctness and adherence:** the acceptance check per workload, and
  whether the answer kept to the task (no extra changes, no refusal to
  answer).
- **Structured output:** the share of valid W6 outputs, both with and without
  Ollama's `format` schema.
- **Placement and context:** `ollama ps` processor split at contexts 8192,
  16384 and 32768. A size counts only if the model is wholly on one device,
  100 % on the GPU or 100 % on the CPU; a split never counts. The device is
  recorded with the result.
- **Latency:**
  - Cold: the first request after an explicit unload (`keep_alive: 0`).
  - Warm: the median of later requests.
  - Both recorded as time to first token and total time.
- **Throughput:** generated tokens per second, taken from Ollama's counters.
- **Repeatability:** each fixture is run 5 times at temperature 0 with a fixed
  seed, and identical outputs are counted. Then 5 times at the temperature
  `local_ask` will use.
- **Stability:**
  - Every request's outcome is classified as success, model failure (wrong,
    degenerate or truncated) or runtime failure (HTTP 500, reset, timeout).
  - Device losses are read from Ollama's server log by timestamp.
  - The harness never retries a request, as `local_ask` never does. A failed
    request is recorded as failed, and the next scheduled request runs as its
    own request.
- **Budget checks:**
  - *T*, measured as `prompt_eval_count` for an empty excerpt on a cold
    cache.
  - The tokens-per-byte bound, checked on a multibyte adversarial fixture.
  - Whether `think: false` is honoured.

**Two reports, kept separate.** The results are reported as two tables that
are never merged into one score:

- **Model correctness:** acceptance passes, adherence, structured-output
  validity and repeatability, counted only over requests that returned a
  complete answer.
- **Operational reliability:** for every request sent, whether it returned a
  complete answer, failed as a model (degenerate or truncated output), or
  failed at runtime (HTTP 500, reset, timeout, device loss); plus
  placement at each context size and cold and warm latency.

A model that answers well when it answers, but often does not answer, is
shown as exactly that, and not averaged into a middling score.

**Eligibility thresholds, fixed before the first run.** The values below are
the proposal; Ben may change them before LM2 runs, and not after. They are
recorded with the result.

| Report | Threshold for a default recommendation |
|---|---|
| Correctness | Acceptance passes on at least 70 % of all fixtures; a workload where it passes fewer than half its fixtures is named in the result as not suited to that model |
| Correctness | At least 90 % of W6 outputs valid against the schema with `format`, and the byte bound honoured by every result |
| Reliability | At least 98 % of requests sent return a complete answer |
| Reliability | Wholly on one recorded device, 100 % GPU or 100 % CPU, at the recommended *C* |
| Reliability | No device loss during the model's own runs, at the Ollama version under test |

**Which answers count, fixed before the first run.** A model passes a fixture
when at least 3 of its 5 answers at the temperature `local_ask` uses pass the
acceptance check, sent without `format`. The temperature 0 runs measure
repeatability only. The W6 validity threshold counts the answers at that
temperature sent with `format`.

**Request timeout, fixed before the first run.** Every LM2 request has a
1200-second client timeout, the value that fitted every CPU request in
[S5](evidence/2026-12-13-qwen-cpu-control.md). A request that passes it is a
runtime failure. If LM2 names a CPU default, this value becomes the tool's
default deadline; Ben may change it before LM2 runs, and not after.

The placement threshold and the timeout were amended on 2026-12-13, before
any LM2 run, because P1 found no GPU runtime on the Arc B580 with driver
32.0.101.9261 (decision log).

**Decision rule:**

- A model can be the default only if it meets **every** threshold in **both**
  reports. Correctness alone, or reliability alone, is not enough.
- Among models that meet both, the default is the one with the most
  acceptance passes. A tie goes to the lower warm latency.
- If no model meets both, LM2 recommends **no default**. It says which
  threshold each model missed. The tool then keeps requiring an explicit model
  setting, and the shortfall is reported, not hidden by relaxing a threshold
  after the run.
- Device losses count against reliability, whatever their cause, because a
  user meets them either way. Where a device loss is the runtime's fault
  rather than the model's, the result says so, and the runtime problem is
  investigated separately ([local-ai-proposals.md](local-ai-proposals.md),
  *P1 — Arc runtime stability*). A model that fails reliability only because
  of the runtime may be re-run after P1 changes the runtime; it is not
  re-scored on the old runs.
- The decision log records both reports, the thresholds used, and the
  result.

## LM3 — does delegation reduce Sonnet use?

**Question:** for each workload, does asking Sonnet to use `local_ask` use
fewer Sonnet tokens than Sonnet doing the task itself, at equal or better
quality?

**Paths:**

- **A — Sonnet direct:**
  - a fresh Claude Code session;
  - the prompt gives the task and names the files;
  - `local_ask` is not registered.
- **B — Sonnet via `local_ask`:**
  - the same session setup, with the tool registered;
  - the prompt is the same, plus "use the local model for this";
  - Ben approves each call (approval is mandatory and cannot be scripted).
  - The tool may be a **disposable prototype** rather than production LM1. A
    prototype must present the same tool name, description and input schema
    as [local-model-tool.md](local-model-tool.md) *Tool: `local_ask`*, send the
    same single Ollama request, and return the same result text, because
    those are what Sonnet's token use depends on. It need not implement the
    installer, the doctor, the full failure taxonomy or the tests. It lives
    outside `setup-llm/`, is not installed into any user configuration, and is
    deleted after LM3. The results name which was used.
- **C — local only:** the same task and excerpt sent straight to Ollama, as
  in LM2. It is the lower bound for path B's local part, and costs no Sonnet.

**Held constant:**

- **Claude Code:** the same version on every path.
- **Model:** the same Sonnet model id, as reported in the transcript.
- **Instructions:** the same `CLAUDE.md` and settings.
- **Fixture commit:** the same commit on every path.
- **Local model:** the same model and *C*.

Every run starts in a fresh session. Every fixture of a workload (at least
three, see *Workloads*) is run on every path, 3 times, and the order of paths
is rotated, so that prompt caching from one path does not favour the next.

**Recorded per run:**

- **Sonnet usage:** input, output, cache-creation and cache-read tokens, as
  separate numbers, with cache creation split into its 5-minute and 1-hour
  parts where the transcript records the split. They are summed over the
  whole session, not one request, because the tool's result is re-read on
  every later request. The source is the session transcript's per-request
  usage, read with AgentKit's `tools/measure-session.ts`. No usage figure is
  estimated by a model.
- **Local usage:** Ollama's `prompt_eval_count`, `eval_count` and durations.
- **Time and calls:** elapsed wall-clock time, and the number of Sonnet
  requests and `local_ask` calls.
- **Quality:** the acceptance check result and rubric score.
- **Manual corrections:** how many changes Ben had to make, and how large they
  were.
- **Repeated calls and failures:** every failed `local_ask` call, with its
  category under [local-model-tool.md](local-model-tool.md) *Failures*, and
  every further `local_ask` call Sonnet chose to make in the same run. The
  tool itself never retries; a further call is a new call that needed its own
  approval.

**The cache-weighted comparison figure.** Raw token counts cannot be added
together, because a cached token and an uncached one do not cost the same. For
each run, with the session-summed usage of the Sonnet model *m*:

```
I   = uncached input tokens
W5  = cache-creation tokens, 5-minute duration
W1  = cache-creation tokens, 1-hour duration
R   = cache-read tokens
O   = output tokens

p_in, p_w5, p_w1, p_r, p_out = the published per-token prices of model m
                               for each kind, on the run date

E   = I + (p_w5 / p_in)·W5 + (p_w1 / p_in)·W1 + (p_r / p_in)·R + (p_out / p_in)·O
```

*E* is the run's Sonnet use in **uncached-input-token equivalents**. It is the
one figure paths A and B are compared on. Every price ratio is read from
Anthropic's published price page for model *m* on the run date, and recorded
with the result; none is fixed in this document, because the rates differ by
model and change over time. Where the transcript does not split cache
creation by duration, all of it is weighted at the 5-minute rate and the
result says so. *O* is also reported on its own, because output is the part
delegation is meant to save (see the hypothesis below).

**Three kinds of cost, never mixed:**

- **Subscription consumption:** the raw token counts above, and any usage
  figure Anthropic reports for the plan. It is not converted to money, and *E*
  is not presented as subscription use.
- **API-equivalent price:** *p_in*·*E*, which is the same as pricing each
  token kind at its own published rate. Labelled *equivalent*; a comparison
  aid, not spend.
- **Measured spend:** only from a billing record of an API key the runs used.
  None is planned: paid inference needs Ben's authorisation, so this stays
  "not measured" unless he gives it.

Each of the three is reported in its own column, with its own unit, and none is
derived from another in the results table.

**Decision rule, per workload:**

- For each fixture and path, take the median *E* and the median *O* over the
  three repetitions.
- **Delegate** when, on **every** fixture of the workload, B's median *E* is
  lower than A's, and B's acceptance passes and corrections are no worse than
  A's.
- **Do not delegate** when, on any fixture, B's median *E* is higher than A's,
  or B does worse in quality.
- **Inconclusive** otherwise, with the spread of *E* across repetitions and
  fixtures shown.

The result is a table of recommendations, one per workload, with the per-fixture
figures beneath it, recorded in the decision log.

**What is expected, stated so it can be proved wrong:**

- In path B, Sonnet copies the excerpt as output tokens and reads the result
  back as input tokens on every later request. It saves only the output it
  would have written itself.
- So B can only win where Sonnet's own output would be long compared with the
  excerpt, as is likely for W3 and W5. It is likely to lose on W1, W2 and W4.

This is a hypothesis. The measurement decides, and no saving is assumed before
it.
