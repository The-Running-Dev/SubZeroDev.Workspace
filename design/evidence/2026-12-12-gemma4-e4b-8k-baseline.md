# gemma4:e4b 8K qualification on the Arc B580

Version 1, 2026-12-12, on BEAST. This is the evidence for
[slice S3](../30-slices.md#s3--gemma4e4b-8k-qualification-on-the-arc-b580). The
harness and how to run it are in [`p1-arc-baseline/`](p1-arc-baseline/README.md).
All traffic was loopback. No driver, model or permanent setting was changed.

## Result

**`gemma4:e4b` at 8K does not qualify.** The short check (S3.4) failed on its
first request, so the full baseline (S3.5) did not run.

The cold request lost the Vulkan device during prompt processing, after 3072 of
5201 prompt tokens, and Ollama answered HTTP 500 after 41.0 s. This is the same
failure S2 recorded for `qwen3.5:9b` on the same driver and Ollama build: the
Vulkan device is lost while the model runs fully on the GPU. Changing the model
did not avoid it.

The run was stopped after that request; warm, consecutive and sustained never
ran.

## Environment

| | |
|---|---|
| Host | BEAST, Windows 11 Enterprise 10.0.26200, Node v26.12.1 |
| GPU | Intel Arc B580, 12 GB (12172 MiB reported) |
| Driver | 32.0.101.8331, unchanged since S2 |
| Ollama | 0.40.21; bundled llama.cpp 59b716523, Vulkan backend, unchanged since S2 |
| Ollama environment | no `OLLAMA_*` variable set |
| Model | `gemma4:e4b`, digest `dc35e8d9c606…c9c`, Q4_K_M, 7.52B, trained context 131072 |
| GGUF blob | `sha256-370c2879f176…d39c`, 5493439296 bytes |
| Projector | `sha256-4cb21b935cd7…8ba`, 991552256 bytes |
| Model parameters | `temperature 1`, `top_k 64`, `top_p 0.95`, `draft_num_predict 3`; the harness sends `think: false` |

**GPU placement.** The server log for the cold start reports 43 of 43 layers
offloaded to the GPU, a 3018.86 MiB Vulkan model buffer, and two
CPU-mapped buffers of 2205.00 MiB and 525.00 MiB, with `n_ctx = 8192`. The
harness's `/api/ps` placement record was taken at 11:52:39, after the failure,
while Ollama was reloading the runner; it reports 574441388 bytes, all in VRAM,
so it describes the reloading runner, not the model that served the request.

**Cold-phase validity (S3.2).** Before the cold request the harness unloaded
every model, and `/api/ps` answered 200 with no model loaded. The cold phase is
valid.

**Log window (S3.1).** The Ollama log was present and was neither replaced nor
truncated during the request, so the device-loss count is a real count, not
unknown.

## Requests

Made by `summarize.mjs` from the raw JSONL. No request was retried.

| runtime | ctx | phase | requests | ok | failed (outcome × n) | device-lost lines | latency p50 / p95 / max s | TTFT p50 s | prompt tok | gen tok/s p50 | fully on GPU |
|---|---|---|---|---|---|---|---|---|---|---|---|
| ollama | 8192 | cold | 1 | 0 | http_500 × 1 | 1 | 41.1 / 41.1 / 41.1 | – | – | – | yes (1/1) |

| runtime | ctx | qualifies | reasons |
|---|---|---|---|
| ollama | 8192 | no | warm phase missing; consecutive phase missing; sustained phase missing; 1 failed request(s); 1 device-lost line(s) |

Completions 0 of 1. Timeouts 0, resets 0, HTTP failures 1 (500), device-lost
lines 1. No latency to first token or throughput exists, because no token was
produced.

## The failure

The harness recorded the Ollama error as: "an error was encountered while
running the model: read tcp … wsarecv: An existing connection was forcibly
closed by the remote host."

The Ollama server log for the same request, with paths removed:

```text
slot   operator(): id  0 | task 0 | new prompt, n_ctx_slot = 8192, n_keep = 4, task.n_tokens = 5201
slot   operator(): id  0 | task 0 | cached n_tokens = 1024, memory_seq_rm [1024, end)
slot   operator(): id  0 | task 0 | cached n_tokens = 2048, memory_seq_rm [2048, end)
slot   operator(): id  0 | task 0 | cached n_tokens = 3072, memory_seq_rm [3072, end)
ggml_vulkan: device lost on Vulkan0
ggml_vulkan: getFenceStatus at …/ggml/src/ggml-vulkan/ggml-vulkan.cpp:367
[GIN] 2026/12/12 - 11:52:39 | 500 |   41.04s |       127.0.0.1 | POST     "/api/chat"
msg="reloading model" reason="runner did not respond: health resp: … connectex: No connection could be made …"
```

The run used the S2 corpus (`design/10-design.md`, `design/20-contract.md`,
`design/local-model-tool.md`) with `--fresh`, so each request had a unique
prefix.

## Not established

- Whether the fault is in the driver or in the llama.cpp Vulkan backend. Both
  S2 and S3 ran one driver and one Ollama build.
- Whether a shorter prompt or a smaller context would avoid it. S3 tests 8K
  with the S2 corpus only.
- Anything about `qwen3.5:9b` or `gemma4:12b` beyond S2.
