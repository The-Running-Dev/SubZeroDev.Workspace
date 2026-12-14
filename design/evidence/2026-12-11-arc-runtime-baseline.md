# P1 Arc B580 runtime stability baseline

Version 1, 2026-12-11, on BEAST. This is the evidence for
[slice S2](../30-slices.md#s2--p1-arc-b580-runtime-stability-baseline). The
harness and how to run it are in [`p1-arc-baseline/`](p1-arc-baseline/README.md).
All traffic was loopback. No driver, model or permanent setting was changed.

## Result

**No runtime and context qualify for LM2.** No context, on any of the three
runtimes, completed even its first two phases without a failure.

The blocker: on this Arc B580 with driver 32.0.101.8331, `qwen3.5:9b` (Q4_K_M)
fully on the GPU loses the Vulkan device within minutes, under both Ollama
0.40.21 and standalone llama.cpp b13171 Vulkan. The llama.cpp b13171 SYCL build
does not lose the device; it stops making progress instead. Its first start
answered one request and then hung on the second; the next two starts hung in
warm-up and never served a request.

Because Ollama and standalone llama.cpp fail the same way on the same blob, the
fault sits below Ollama: in the driver, or in the Vulkan backend on this GPU.
This run cannot separate those two, and it did not try another driver.

## Environment

| | |
|---|---|
| Host | BEAST, Windows 11 Enterprise 10.0.26200, Node v26.12.1 |
| GPU | Intel Arc B580, 12 GB (12172 MiB reported) |
| Driver | 32.0.101.8331 (2025-11-26); Level Zero loader 1.24.3 |
| Model | `qwen3.5:9b`, digest `56671c2ab938…3c90`, Q4_K_M, 9.0B |
| GGUF blob | `sha256-02d45dc1cf45…278d`, 5629109120 bytes, the same file for every runtime |
| Projector | `sha256-f836f08f9211…76ca`, 921704832 bytes, loaded by every runtime |
| Ollama | 0.40.21; bundled llama.cpp 59b716523, Vulkan backend |
| llama.cpp | b13171, commit 88405c1af, Clang 22.1.8; Vulkan and SYCL release builds |

Every server start, on every runtime, placed all 33 of 33 layers on the GPU.

The two llama.cpp builds are temporary. They were fetched with `gh release
download` from `ggml-org/llama.cpp` release b13171, checked against the
release's SHA-256 digests, and unpacked in session scratch space only:

| File | Bytes | SHA-256 |
|---|---|---|
| `llama-b13171-bin-win-vulkan-x64.zip` | 39010051 | `71436f810fce3195ce5f90603184cc14da31f5401c60d1624ef8c723ff74a0cd` |
| `llama-b13171-bin-win-sycl-x64.zip` | 176428225 | `0592e5d64b9bf92fe12afe1e3c556bcbd67b3c79643aafe689176068b4f31a07` |

The SYCL build needs `SYCL_UR_USE_LEVEL_ZERO_V2=0`, set for its process only.
Without it, the build crashes on start with an access violation.

## Requests

Made by `summarize.mjs` from the raw JSONL. No request was retried. A failed
request stays counted, however the next one fared.

| runtime | ctx | phase | requests | ok | failed (outcome × n) | device-lost lines | latency p50 / p95 / max s | TTFT p50 s | prompt tok | gen tok/s p50 | fully on GPU |
|---|---|---|---|---|---|---|---|---|---|---|---|
| ollama | 8192 | cold | 1 | 0 | http_500 × 1 | 1 | 31.9 / 31.9 / 31.9 | – | – | – | yes (1/1) |
| ollama | 8192 | warm | 1 | 0 | http_500 × 1 | 1 | 34.2 / 34.2 / 34.2 | – | – | – | yes (1/1) |
| ollama | 8192 | consecutive | 20 | 20 | none | 0 | 5.7 / 5.8 / 33.4 | 0.2 | 5136 | 37.7 | yes (1/1) |
| ollama | 8192 | sustained | 90 | 49 | http_500 × 41 | 41 | 11.4 / 34.1 / 35.0 | 27.2 | 5153 | 38 | yes (10/10) |
| ollama | 16384 | cold | 1 | 0 | http_500 × 1 | 1 | 31.5 / 31.5 / 31.5 | – | – | – | yes (1/1) |
| ollama | 16384 | warm | 1 | 0 | http_500 × 1 | 1 | 32.2 / 32.2 / 32.2 | – | – | – | yes (1/1) |
| ollama | 16384 | consecutive | 20 | 15 | http_500 × 5 | 5 | 4.4 / 38.6 / 38.9 | 0.2 | 10197 | 34 | yes (1/1) |
| ollama | 16384 | sustained | 64 | 20 | http_500 × 44 | 44 | 31.7 / 38.7 / 39.5 | 34.0 | 10214 | 33.7 | yes (7/7) |
| ollama | 32768 | cold | 1 | 0 | http_500 × 1 | 1 | 28.9 / 28.9 / 28.9 | – | – | – | yes (1/1) |
| ollama | 32768 | warm | 1 | 0 | http_500 × 1 | 1 | 53.0 / 53.0 / 53.0 | – | – | – | yes (1/1) |
| ollama | 32768 | consecutive | 20 | 0 | http_500 × 20 | 20 | 34.0 / 49.6 / 52.6 | – | – | – | yes (1/1) |
| ollama | 32768 | sustained | 52 | 0 | http_500 × 52 | 52 | 33.6 / 44.4 / 51.5 | – | – | – | yes (6/6) |
| llamacpp-vulkan | 8192 | cold | 1 | 0 | stream_error × 1 | 4 | 6.0 / 6.0 / 6.0 | – | – | – | yes (36/36) |
| llamacpp-vulkan | 8192 | warm | 1 | 0 | stream_error × 1 | 4 | 5.9 / 5.9 / 5.9 | – | – | – | yes (36/36) |
| llamacpp-vulkan | 8192 | consecutive | 20 | 19 | stream_error × 1 | 4 | 6.2 / 6.9 / 14.2 | 0.1 | 4 | 41.7 | yes (36/36) |
| llamacpp-vulkan | 8192 | sustained | 89 | 57 | stream_error × 27, reset × 5 | 114 | 10.9 / 12.0 / 12.1 | 5.4 | 5149 | 42 | yes (36/36) |
| llamacpp-vulkan | 16384 | cold | 1 | 1 | none | 0 | 20.9 / 20.9 / 20.9 | 13.9 | 10193 | 36.7 | yes (40/40) |
| llamacpp-vulkan | 16384 | warm | 1 | 0 | stream_error × 1 | 4 | 7.1 / 7.1 / 7.1 | – | – | – | yes (40/40) |
| llamacpp-vulkan | 16384 | consecutive | 20 | 18 | stream_error × 2 | 6 | 6.7 / 7.1 / 19.3 | 0.1 | 4 | 39 | yes (40/40) |
| llamacpp-vulkan | 16384 | sustained | 60 | 24 | stream_error × 30, reset × 6 | 122 | 13.0 / 20.9 / 20.9 | 13.6 | 10210 | 36.3 | yes (40/40) |
| llamacpp-sycl | 8192 | cold | 1 | 1 | none | 0 | 38.1 / 38.1 / 38.1 | 15.0 | 5132 | 11 | yes (1/1) |
| llamacpp-sycl | 8192 | warm | 1 | 0 | timeout × 1 | 0 | 240.0 / 240.0 / 240.0 | – | – | – | yes (1/1) |
| llamacpp-sycl | 8192 | consecutive | 1 | 0 | timeout × 1 | 0 | 240.0 / 240.0 / 240.0 | – | – | – | yes (1/1) |

Most Ollama failures are HTTP 500s, each with one device-lost line in the
server log at the same time. The Vulkan failures under llama.cpp are stream
errors and resets; one device loss writes four device-lost lines there. In the
Ollama 8K consecutive phase, the cached prompt made every request short, and
all 20 succeeded. Sustained load, with a fresh prompt each time, failed in
under a minute.

The SYCL run was stopped after its second timeout. The harness at that point
restarted the server only after a device loss or an exit, so a server that hung
without exiting would have timed out on every remaining request.

## Server starts (llama.cpp)

| runtime | ctx | server starts | not ready | after device loss | after timeout | after exit | offloaded | device |
|---|---|---|---|---|---|---|---|---|
| llamacpp-vulkan | 8192 | 36 | 0 | 35 | 0 | 0 | 33/33 | Vulkan0 (Intel(R) |
| llamacpp-vulkan | 16384 | 40 | 0 | 39 | 0 | 0 | 33/33 | Vulkan0 (Intel(R) Arc(TM) B580 Graphics) |
| llamacpp-sycl | 8192 | 1 | 0 | 0 | 0 | 0 | 33/33 | SYCL0 (Intel(R) Arc(TM) B580 Graphics) |

The device name in the Vulkan 8K row is cut off. That run started before the
fix to how the harness parses device names; the device itself is the same
`Vulkan0`.

After the first SYCL run, the harness was changed to restart a server that
times out. SYCL then ran again at 8K and 16K. At both contexts, the server
loaded the model, placed 33 of 33 layers, and stopped at the first log line of
its warm-up, `warming up the model with an empty run`. It wrote nothing more
for the 35 minutes of each run, and answered HTTP 503 to every request. In the
first SYCL run, the same warm-up step took about 3.5 minutes and then
completed.

That rerun also exposed a harness bug: it recorded the server as started even
though `/health` never answered 200. Its 503 counts are therefore not
comparable with the tables above and are left out. The harness now treats a
server that is not ready within about five minutes as a failed start: it stops
it, records the request as `not_ready` without sending it, and tries to start
it again before the next request. A test against a server that cannot start
produced `not_ready` for every phase and four failed starts.

## Limits of this result

- One host, one GPU, one driver, one model and quantisation. Nothing here
  says whether another driver, or a smaller model, would pass.
- Generation speed is reported only for successful requests. The figures look
  usable: about 38 tok/s at 8K on Ollama and 42 tok/s on llama.cpp Vulkan.
  Their stability is not.
- The device-lost column counts log lines, not events.
- 32K ran only on Ollama. It failed every request, and it was never a
  candidate. llama.cpp ran no 32K, because neither of its runtimes passed at
  8K or 16K.
- SYCL was not run with the fixed harness, so it has no full-length counts. The
  conclusion rests on all three of its starts failing to serve a second request.
- Each runtime runs the projector as Ollama does. The runs did not test
  whether dropping the projector changes stability.
