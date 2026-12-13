# CPU-only control for the S4 Qwen repeat failures

Version 1, 2026-12-13, on BEAST. This is the evidence for
[slice S5](../30-slices.md#s5--cpu-only-control-for-the-s4-qwen-repeat-failures).
The harness and how to run it are in [`p1-arc-baseline/`](p1-arc-baseline/README.md);
the GPU runs it controls for are in
[2026-12-12-qwen-driver-9261.md](2026-12-12-qwen-driver-9261.md).
All benchmark traffic was loopback.

## Result

**On CPU, `qwen3.5:9b` completed every request: 62 of 62 at 8K and 22 of 22
at 16K, with no "token repeat limit reached" abort and no timeout.** Under the
same model, Ollama build, prompts and sampler settings, S4 run B on the Arc
B580 aborted 9 of its first 10 requests at 8K and 19 of 20 consecutive
requests at 16K.

The S5.7 reading that applies is the first: **the repeat-limit aborts belong
to the GPU path**, Intel's driver or llama.cpp's Vulkan backend. They are not
`qwen3.5:9b` degenerating under greedy decoding with `think: false`. This
slice cannot tell the driver from the backend.

The slice qualifies nothing for LM2. CPU throughput is reported below as a
measurement, not as a candidate.

## Same settings as S4 run B (S5.3)

| | S4 run B | S5 |
|---|---|---|
| Model | `qwen3.5:9b`, digest `56671c2ab938…3c90`, Q4_K_M | same |
| Ollama | 0.40.21, llama.cpp 59b716523 | same (from the runner's log) |
| Served by | `ollama serve` | the Ollama tray app; no `OLLAMA_*` variable changed from its defaults |
| Request | `temperature 0`, `seed 1`, `think: false`, 256 predicted tokens, `truncate: false` | same, plus `num_gpu 0` |
| Corpus, fill, `--fresh` | three `design/` files, fill 0.8, fresh | same; 19743 prompt characters at 8K, as in run B |
| Client timeout | 240 s | 1200 s, to fit CPU latency |
| Placement | fully on the GPU | CPU only (below) |

The run records in the raw JSONL carry `numGpu`, `sustainedRequests` and
`timeoutS`, so each run states its own settings.

## CPU placement (S5.1)

Every placement Ollama reported had `size_vram` 0, so every run is valid. The
runner log agrees: each of the three loads started `llama-server` with
`-ngl 0`, loaded only the CPU backend (`ggml-cpu-haswell.dll`), and printed
"no usable GPU found". The Arc B580 took no part, and the log has no
device-lost line.

## Short check (S5.4)

Two requests at 8K, after a confirmed unload: cold 276 s, warm 362 s, both
successful. At up to about 6 minutes a request, the 62-request 8K control
projected to about 6.2 hours, under the 8-hour limit, so it ran.

## Results (S5.5, S5.6)

Made by `summarize.mjs` from the raw JSONL. The 8K run ran 20:23–00:12 and the
16K run 00:12–02:30, local time, 2026-12-12 to 13. Each loaded the model once,
at its cold request, and never reloaded it.

| runtime | ctx | phase | requests | ok | failed (outcome × n) | device-lost lines | latency p50 / p95 / max s | TTFT p50 s | prompt tok | gen tok/s p50 | fully on GPU | CPU only |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| ollama | 8192 | cold | 1 | 1 | none | 0 | 371.8 / 371.8 / 371.8 | 291.0 | 5136 | 2.5 | no (0/1) | yes (1/1) |
| ollama | 8192 | warm | 1 | 1 | none | 0 | 322.8 / 322.8 / 322.8 | 279.7 | 5136 | 4.7 | no (0/1) | yes (1/1) |
| ollama | 8192 | consecutive | 20 | 20 | none | 0 | 219.5 / 271.0 / 296.5 | 186.5 | 5152 | 5.3 | no (0/1) | yes (1/1) |
| ollama | 8192 | sustained | 40 | 40 | none | 0 | 202.9 / 280.1 / 316.3 | 163.1 | 5153 | 5.6 | no (0/5) | yes (5/5) |
| ollama | 16384 | cold | 1 | 1 | none | 0 | 388.5 / 388.5 / 388.5 | 357.1 | 10197 | 4.5 | no (0/1) | yes (1/1) |
| ollama | 16384 | warm | 1 | 1 | none | 0 | 366.5 / 366.5 / 366.5 | 336.2 | 10197 | 4.7 | no (0/1) | yes (1/1) |
| ollama | 16384 | consecutive | 20 | 20 | none | 0 | 373.0 / 426.2 / 431.1 | 339.2 | 10213 | 4.6 | no (0/1) | yes (1/1) |

| runtime | ctx | repeat-limit aborts | positions in run order | timeouts | persists to end |
|---|---|---|---|---|---|
| ollama | 8192 | 0 | – | 0 | no |
| ollama | 16384 | 0 | – | 0 | no |

The summary's "qualifies: no" rows are left out: the qualification rule
requires full GPU placement, which this control removes on purpose.

Outcome by request position, against the same positions in S4 run B:

| ctx | position | S4 run B, GPU | S5, CPU |
|---|---|---|---|
| 8K | 1, cold | ok | ok |
| 8K | 2, warm | abort | ok |
| 8K | 3–10, consecutive | 8 abort | 8 ok |
| 8K | 11–22, consecutive | 12 ok | 12 ok |
| 8K | 23–62, sustained | 40 ok | 40 ok |
| 16K | 1–3, cold, warm, first consecutive | ok | ok |
| 16K | 4–22, consecutive | 19 abort | 19 ok |

Within the positions both runs covered, the GPU aborted 9 requests at 8K and
19 at 16K, and the CPU none. Run B at 8K then recovered for 66 requests and
failed again from position 77, with one later stretch of 22 successes; those
later aborts lie beyond what S5.5 covered. The CPU run also passes run A's
onset, at about the 47th request of the runner's life.

One 8K response, sustained request 18, stopped at the 256-token limit
(`done_reason` "length") instead of ending on its own. It completed normally;
every other response ended on its own. It is not a repeat-limit abort.

## Not established

- **Driver or Vulkan backend.** Both are on the GPU path this control removed.
  S4 run A, with a newer llama.cpp build, failed the same way, which does not
  separate them either.
- **Whether a longer CPU run would stay clean.** S4 run B's second run of
  aborts at 8K began at position 77; this run stopped at 62. The 8-hour bound
  set the size.
- **32K on CPU,** and any other model on CPU. S5 ran neither.
- **Whether CPU inference is usable for LM2.** At about 5 tokens a second and
  3–7 minutes a request, it is a measurement here, not a proposal.
