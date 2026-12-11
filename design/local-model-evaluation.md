# Local model evaluation — proposed

Status: proposed on 2026-12-11; not yet accepted by Ben. Two methods are defined
here: LM2 chooses the model for the [local model tool](local-model-tool.md),
and LM3 measures whether using that tool saves any Sonnet use. Neither has been
run. LM2 needs Ben's authorisation to download `qwen2.5-coder:14b`, about 9 GB.
LM3 needs LM1 implemented, or a prototype Ben authorises. The method is fixed
before any run, so that results cannot shape it.

## Workloads

Both methods use the same seven workloads. Each is a fixture: a public
repository at a pinned commit, a `task` text, an `excerpt` taken from that
commit, and an acceptance check that runs without a person, where the
workload allows one.

| Id | Workload | Excerpt | Acceptance check |
|---|---|---|---|
| W1 | Diff summary | A real `git diff` of 100–300 lines | A rubric of facts the summary must state and must not invent |
| W2 | Small function review | One function, 30–80 lines, with one known seeded defect | The defect is named; false findings are counted |
| W3 | Unit-test drafts | One function and its test file's conventions | The drafted tests compile and pass on the function, and fail on a seeded mutant |
| W4 | Compiler diagnostic explanation | A compiler or parser error with the lines it names | The cause and the line named match the known answer |
| W5 | Documentation | A function or script with no documentation | Every parameter is documented and the description is correct (rubric) |
| W6 | Structured text transform | Text to turn into JSON against a given schema | The output validates against the schema and matches the expected values |
| W7 | Small precise refactor | 20–60 lines and an exact instruction | The project's tests pass, and the diff touches only the named lines |

Fixtures are stored in the repository without private code, credentials,
prompts from Ben's own sessions, or transcripts. A rubric is written before the
first run and is not changed after it. A rubric scored by a person is marked
as such in the results.

## LM2 — model comparison

**Question:** which model, at which context size, should the tool recommend?

**Candidates:** `qwen3.5:9b`, `gemma4:12b` and `qwen2.5-coder:14b`. Each is
recorded by tag, digest, parameter count, quantisation and Ollama version.
`qwen2.5-coder:14b` is not installed, and is pulled only once Ben authorises
it.

**Requests:** path C under LM3: a single `/api/chat` request per fixture,
built exactly as `local_ask` would build it, with no tools and no agent loop.

**Measured per model:**

- **Correctness and adherence:** the acceptance check per workload, and
  whether the answer kept to the task (no extra changes, no refusal to
  answer).
- **Structured output:** the share of valid W6 outputs, both with and without
  Ollama's `format` schema.
- **GPU placement and context:** `ollama ps` processor split at contexts 8192,
  16384 and 32768. A size counts only if it is 100 % on the GPU.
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
  - A retry that succeeds is counted as a failure followed by a recovery,
    never as a success.
- **Budget checks:**
  - *T*, measured as `prompt_eval_count` for an empty excerpt on a cold
    cache.
  - The tokens-per-byte bound, checked on a multibyte adversarial fixture.
  - Whether `think: false` is honoured.

**Decision rule:**

- A model is eligible only if it meets all of these:
  - it stays 100 % on the GPU at the recommended *C*;
  - it has no runtime failure that it, rather than the runtime, caused;
  - every result honours the byte bound.
- Among eligible models, the recommendation is the one with the most
  acceptance passes. A tie goes to the lower warm latency.
- The decision log records the result. Device losses are reported beside each
  model but decide nothing here: they are the runtime's problem, investigated
  separately ([local-ai-proposals.md](local-ai-proposals.md), *Arc runtime
  stability*).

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
- **C — local only:** the same task and excerpt sent straight to Ollama, as
  in LM2. It is the lower bound for path B's local part, and costs no Sonnet.

**Held constant:**

- **Claude Code:** the same version on every path.
- **Model:** the same Sonnet model id, as reported in the transcript.
- **Instructions:** the same `CLAUDE.md` and settings.
- **Fixture commit:** the same commit on every path.
- **Local model:** the same model and *C*.

Every run starts in a fresh session. Each fixture and path is run 3 times, and
the order of paths is rotated, so that prompt caching from one path does not
favour the next.

**Recorded per run:**

- **Sonnet usage:** input, output, cache-creation and cache-read tokens, as
  four separate numbers. They are summed over the whole session, not one
  request, because the tool's result is re-read on every later request. The
  source is the session transcript's per-request usage, read with AgentKit's
  `tools/measure-session.ts`. No usage figure is estimated by a model.
- **Local usage:** Ollama's `prompt_eval_count`, `eval_count` and durations.
- **Time and calls:** elapsed wall-clock time, and the number of Sonnet
  requests and `local_ask` calls.
- **Quality:** the acceptance check result and rubric score.
- **Manual corrections:** how many changes Ben had to make, and how large they
  were.
- **Retries and failures:** retries and failures, each with its category under
  [local-model-tool.md](local-model-tool.md) *Failures*.

**Three kinds of cost, never mixed:**

- **Subscription consumption:** the token counts above, and any usage figure
  Anthropic reports for the plan. It is not converted to money.
- **API-equivalent price:** tokens × Anthropic's published per-token prices on
  the run date, labelled *equivalent*. It is a comparison aid, not spend.
- **Measured spend:** only from a billing record of an API key the runs used.
  None is planned: paid inference needs Ben's authorisation, so this stays
  "not measured" unless he gives it.

**Decision rule, per workload:**

- **Delegate** when B uses fewer Sonnet output tokens *and* fewer
  API-equivalent Sonnet input tokens than A in every repetition, and B's
  acceptance passes and corrections are no worse than A's.
- **Do not delegate** when B uses more Sonnet tokens or does worse in quality.
- **Inconclusive** otherwise, with the spread shown.

The result is a table of recommendations, one per workload, recorded in the
decision log.

**What is expected, stated so it can be proved wrong:**

- In path B, Sonnet copies the excerpt as output tokens and reads the result
  back as input tokens on every later request. It saves only the output it
  would have written itself.
- So B can only win where Sonnet's own output would be long compared with the
  excerpt, as is likely for W3 and W5. It is likely to lose on W1, W2 and W4.

This is a hypothesis. The measurement decides, and no saving is assumed before
it.
