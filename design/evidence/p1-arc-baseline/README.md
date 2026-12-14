# P1 Arc runtime baseline: procedure

This is the harness for slices [S2 and S3](../../30-slices.md). The slices
state the criteria and the qualification rule; this file states only how to
run the harness. It uses Node built-ins only and talks to loopback servers alone.

## Run

Ollama, already running on `127.0.0.1:11434`:

```powershell
$corpus = 'design/10-design.md','design/20-contract.md','design/local-model-tool.md' | ForEach-Object { '--corpus'; $_ }
node design/evidence/p1-arc-baseline/bench.mjs --ctx 8192 --out <scratch>/p1-8k.jsonl @corpus
node design/evidence/p1-arc-baseline/summarize.mjs <scratch>/p1-8k.jsonl
```

A llama.cpp `llama-server` build, which the harness starts and supervises on
`127.0.0.1:18091`. It loads the same GGUF blob and projector that Ollama uses,
named by their digests under the Ollama blob store:

```powershell
node design/evidence/p1-arc-baseline/bench.mjs --api llama-server --label llamacpp-vulkan `
  --server <build>/llama-server.exe --gguf <blobs>/sha256-<model> --mmproj <blobs>/sha256-<projector> `
  --log <scratch>/server.log --ctx 8192 --out <scratch>/lc-vk-8k.jsonl @corpus
```

The SYCL build needs `--env SYCL_UR_USE_LEVEL_ZERO_V2=0`. With the default
Level Zero V2 adapter it crashes on start with an access violation
(`0xC0000005`), even for `--list-devices`. `--env` sets the variable for the
server process only.

The server is started with the arguments Ollama 0.40.21 gives its own
`llama-server`: `-np 1`, `--flash-attn auto`, `-b 1024 -ub 1024`, the
`chatml` template without Jinja, the projector, and `--log-verbosity 4`.
`-ngl 999` asks for every layer on the GPU.

With `--params <Ollama params blob>`, each `llama-server` request also
carries the sampling Ollama 0.40.21 sends its own `llama-server`: Ollama's
defaults overlaid with the model's params, then temperature 0 and seed 1.
Without it, requests carry only temperature 0 and seed 1, as in S2 (S6.6).

Each run has four phases in order:

1. **cold**: Ollama unloads every loaded model with `keep_alive: 0` and waits
   up to `--unload-wait` seconds (default 60) for a successful `/api/ps`
   response that lists no model; `llama-server` is stopped and started fresh.
   Then one request. The cold request records `unloadConfirmed`; a failed or
   malformed `/api/ps` response never counts as an unload.
2. **warm**: one request.
3. **consecutive**: `--consecutive` requests (default 20). They are identical
   unless `--fresh` gives each a unique prefix, as sustained requests have.
4. **sustained**: back-to-back requests for `--minutes` (default 30), or for
   `--sustained-requests` requests when that is given. Each one has a unique
   prefix so the prompt cache cannot shorten it.

For Ollama, `--num-gpu N` sends `num_gpu` N in every request's options; S5
uses 0 to keep the model off the GPU. Each placement record then also says
whether the model is CPU only (`size_vram` 0), and `summarize.mjs` lists the
"token repeat limit reached" aborts by position in run order.

llama.cpp has no such abort, so for `llama-server` the harness runs Ollama
0.40.21's counter (`llm/llama_server.go`) over the stream: each event's text,
whitespace trimmed, against the previous event's. Each request records the
longest count as `maxTokenRepeat`; past 100 it sets `repeatReached`, the point
where Ollama would have aborted, and `summarize.mjs` counts that request with
the aborts. Only events that carry text are counted, so the role, finish and
timings chunks of the OpenAI-style stream are skipped (S6).

Each prompt is committed design text, cut to about 60% of the context
(`--fill 0.8` at an assumed 3 characters per token; about 4 were measured).
Each response is capped at 256 tokens with temperature 0 and seed 1. Ollama
also gets `think` false and `truncate` false. A client timeout of 240 s counts
as `timeout`.

## Outcome per request

Every request is sent once. **No request is retried**, so a failure stays
counted even when the next request succeeds.

| Outcome | Meaning |
|---|---|
| `success` | HTTP 200 and the stream finished (`done: true`, or a `finish_reason`) |
| `http_<code>` | Any other HTTP status, for example `http_500` |
| `stream_error` | HTTP 200 but the stream carried an `error` |
| `incomplete` | HTTP 200 but the stream ended without finishing |
| `timeout` | The client gave up at `--timeout` |
| `reset` | The connection was reset or aborted |
| `refused` | Nothing was listening |
| `not_ready` | `llama-server` did not become ready, so the request was not sent |
| `error` | Any other transport error |

`deviceLost` counts lines matching `device[ _]?lost` (case-insensitive) in the
server log written between the request's start and end offsets. That covers
`device lost on Vulkan0`, `ErrorDeviceLost` and `DEVICE_LOST`. One loss can
write several such lines, so the count is lines, not events. A log position
names the file as well as the offset; when the log is missing, or was replaced
or truncated during the request, `deviceLost` is `null` with a `logProblem`
of `missing` or `rotated`, and the summary reports it as unknown. `runnerExit`
counts runner-exit lines in the same span.

Ollama reloads its runner after a device loss or a hang. The harness does the
same for `llama-server`: it restarts the server after any request that logged
a device loss or timed out, and it starts a server that exited before the next
request. A server whose `/health` has not answered 200 within about five
minutes is a failed start: the harness stops it and records the request as
`not_ready`. Each start is recorded with its reason and whether it was ready.

GPU placement for Ollama comes from `/api/ps` after each phase and every tenth
sustained request; `fullyOnGpu` means `size_vram == size`. For `llama-server`
it comes from the `offloaded N/M layers to GPU` line of every server start.

Raw JSONL and server logs stay in scratch space. Only the summary tables are
committed, and `summarize.mjs` produces them. Error text is sanitised:
addresses and local paths are replaced with placeholders.

`summarize.mjs` ends with a qualification table per runtime and context,
computed by `qualify()` in `checks.mjs`. A context fails it for a missing
phase, any failed request, any device-lost line, unknown device loss, a cold
phase without a confirmed unload, or any placement not fully on GPU.

## Tests

```powershell
node --test design/evidence/p1-arc-baseline/
```

The tests cover the S3 checks, partly end to end against a fake loopback
Ollama, and the S6 repeat counter. They are not part of CI.
