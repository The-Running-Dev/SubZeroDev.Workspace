# Runtime checks for LM1: Node proxies and Ollama 0.40.21

Version 1, 2026-12-11, on BEAST. These checks answer the PR 73 review's
questions about the transport and Ollama's enforcement. They used loopback
only. Nothing was downloaded and no workstation setting was changed, except for
the LM1.9 alias check below, which pulled a 306-byte cloud manifest and removed
it again.

## Node: do proxy variables reach a loopback request?

[`proxy-check/check-proxy.mjs`](proxy-check/check-proxy.mjs) starts a target
and a counting proxy on 127.0.0.1. It then runs a client in a child process
whose environment names that proxy in `HTTP_PROXY`, `http_proxy` and
`HTTPS_PROXY`, with `NO_PROXY` empty. The client requests the target four
ways.

Node v26.12.1:

| Case | Global agent | `new http.Agent()` | `new http.Agent({ proxyEnv: {} })` | `fetch` | Requests at the proxy |
|---|---|---|---|---|---|
| Proxy variables only | direct | direct | direct | direct | 0 |
| `NODE_USE_ENV_PROXY=1` | **proxied** | direct | direct | **proxied** | 2 |
| `--use-env-proxy` | **proxied** | direct | direct | **proxied** | 2 |
| `NODE_USE_ENV_PROXY=1`, `NO_PROXY=*` | direct | direct | direct | direct | 0 |

So a request to the literal address 127.0.0.1 is sent to the proxy when the
switch is on, through `node:http`'s global agent and through `fetch`. An agent
the code creates itself goes direct, with or without `proxyEnv: {}`.
Claude Code passes its environment to MCP servers, so a workstation with
proxy variables set for Claude Code would hand them to LM1 as well.

Not checked: Node 22.18 and 24, which CI uses. Neither is installed on BEAST,
and installing one was not authorised. LM1.2 runs this check in CI.

## Ollama 0.40.21

### From the binary

`ollama.exe` contains these strings:

| String | Meaning for LM1 |
|---|---|
| `json:"remote_model,omitempty"`, `json:"remote_host,omitempty"` | The fields that mark a model as remote. `omitempty`: a local model's entry leaves them out |
| `truncate`, `shift,omitempty` | Request fields |
| `OLLAMA_DEBUG_LOG_REQUESTS` | An environment setting, next to `OLLAMA_DEBUG` |
| `OLLAMA_NO_CLOUD`, `disable_ollama_cloud` | Ollama's own cloud switch |
| `use either :local or :cloud, not both` | The selector error |

### Against the running server

| Check | Result |
|---|---|
| `GET /api/tags` | 6 local models. No entry has `remote_model` or `remote_host` |
| `POST /api/show`, `qwen3.5:9b:local` | 200. The `:local` selector is accepted |
| `POST /api/chat`, `qwen3.5:9b:local`, short prompt, `truncate: false`, `shift: false`, `think: false` | 200, `done_reason` `stop`, 0.3 s |
| `POST /api/chat`, `qwen3.5:9b:local:cloud` | 400, `use either :local or :cloud, not both` |
| `num_ctx` 512 | The runner started with `n_ctx = 2048`. 0.40.21 raised the request to 2048. A 1216-token prompt then ran without truncation (log `truncated = 0`) |
| 3016-token prompt, `num_ctx` 2048, `truncate: false` | 400 after 20.2 s, most of it model load: `request (3016 tokens) exceeds the available context size (2048 tokens), try increasing it`. Log: `stop processing: n_tokens = 0`. Nothing was generated |
| `shift: false`, `num_ctx` 2048, `num_predict` 4000, "count upward" prompt | 500 after 29 s: `prediction aborted, token repeat limit reached`. The context never filled |
| `shift: false`, as above, essay prompt | 500 after 26.6 s, a Vulkan device loss (below). The context never filled |
| `OLLAMA_DEBUG`, `OLLAMA_DEBUG_LOG_REQUESTS` | Unset at user and machine level |

Shown on 0.40.21:
- `:local` is accepted for lookup and generation, and is checked against `:cloud`;
- with `truncate: false`, an over-long prompt is refused with HTTP 400 before any generation;
- `num_ctx` below 2048 is raised to 2048;
- a repetition abort arrives as HTTP 500 with its own message.

Not shown in this first pass: `shift: false` ending at the context limit,
and `:local` refusing a cloud alias. Both were checked afterwards, in the
LM1.9 section below.

### LM1.9: `shift: false` and `:local` against a cloud alias

Run on request after the review, on the same server, with no tool involved.

**Context limit.** To leave the repetition abort no room, the prompt was cut
to nearly fill the context. It was the first 7300 characters of
[local-model-tool.md](../local-model-tool.md), followed by a request for a
long commentary. Each request used `num_ctx` 2048, `num_predict` 600,
`temperature` 0.7, `think: false` and `truncate: false`, and named the
model with `:local`. `shift` was set as the first column of the table
shows.

| Model | `shift` | HTTP | `done_reason` | `prompt_eval_count` | `eval_count` | Sum | Time |
|---|---|---|---|---|---|---|---|
| `qwen3.5:9b` | `false` | 200 | `length` | 1893 | 155 | 2048 | 4.4 s |
| `qwen3.5:9b` | `false` (repeat) | 200 | `length` | 1893 | 155 | 2048 | 4.6 s |
| `qwen3.5:9b` | omitted | 200 | `length` | 1893 | 155 | 2048 | 4.5 s |
| `qwen3.5:9b` | `true` | 200 | `length` | 1893 | 155 | 2048 | 4.4 s |
| `qwen3.5:9b` | omitted, `truncate` omitted too | 200 | `length` | 1893 | 155 | 2048 | 4.4 s |
| `qwen3.5:9b` | `true`, `truncate` omitted | 200 | `length` | 1893 | 155 | 2048 | 4.4 s |
| `gemma4:12b` | `false` | 200 | `length` | 1926 | 121 | 2047 | 5.4 s |
| `gemma4:12b` | `true` | 200 | `length` | 1926 | 121 | 2047 | 5.0 s |
| `gemma4:12b` | omitted | 200 | `length` | 1926 | 122 | 2048 | 5.7 s |

Shown on 0.40.21:
- `shift: false` ends generation at the context limit with HTTP 200 and
  `done_reason` `length`, well before `num_predict`;
- so does every control, `shift: true` included. On this version, at this
  size, the field changes nothing that can be observed: Ollama did not shift
  the context in any run. `shift: false` therefore guards against a version
  or runner that does shift. It is not what produced the stop here;
- `gemma4:12b` stopped one token short of the context, at 2047, still with
  `done_reason` `length`. A check that only compared the sum with *C* would
  have missed two of the nine runs. `done_reason` caught all nine.

**Cloud alias.** `ollama pull gpt-oss:20b-cloud` fetched a 306-byte manifest
and no weights. `ollama cp` refused it as a source (`source
"gpt-oss:20b-cloud" is invalid`). A Modelfile holding only
`FROM gpt-oss:20b-cloud` created `lm19-alias-mf:latest`, 159 bytes. Only
`/api/show` and a `/api/chat` with `num_predict` 1 were sent.

| Check | Result |
|---|---|
| `GET /api/tags`, the alias | Listed with digest `ea251bf6…`, `remote_model` `gpt-oss:20b`, `remote_host` `https://ollama.com:443`, empty `details` |
| `POST /api/show`, `lm19-alias-mf:latest` (control, no selector) | 200, `remote_model` `gpt-oss:20b`, `remote_host` `https://ollama.com:443` |
| `POST /api/show`, `lm19-alias-mf:latest:local` | 404, `model 'lm19-alias-mf:latest:local' not found`, 57 ms |
| `POST /api/chat`, `lm19-alias-mf:latest:local` | 404, same message, 11 ms |
| `POST /api/show`, `lm19-alias-mf:local` (no tag) | 404 |
| `POST /api/show` and `/api/chat`, `gpt-oss:20b-cloud:local` | 400, `use either :local or :cloud, not both` |
| `POST /api/show`, `qwen3.5:9b:local` (local control, same minute) | 200 |

Shown on 0.40.21:
- `:local` refuses a local alias of a cloud model, for lookup and for
  generation. The refusal is a 404 `not found`, not a message that names the
  cloud;
- the alias carries `remote_model` and `remote_host` in `/api/tags`, so the
  contract's model-list check refuses it before any generation request;
- a `-cloud` tag with `:local` gets the selector error.

Afterwards `ollama rm` removed `lm19-alias-mf` and `gpt-oss:20b-cloud`, and
`ollama list` showed the original six models. No new `device lost` line
was logged during these runs.

### Device loss

Two of the eight chat requests ended in `ggml_vulkan: device lost on Vulkan0`,
at 13:07:45 and 13:10:42. Each reached the client as HTTP 500 with
`an error was encountered while running the model: read tcp …: wsarecv: An
existing connection was forcibly closed by the remote host.`: an HTTP error,
not a broken connection to Ollama. Both requests were small, at a 2048
context. The server log now holds 55 `device lost` lines. This adds to the
evidence for
[local-ai-proposals.md § P1](../local-ai-proposals.md#p1--arc-runtime-stability).

The model was unloaded afterwards (`keep_alive: 0`).
