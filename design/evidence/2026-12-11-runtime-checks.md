# Runtime checks for LM1: Node proxies and Ollama 0.40.21

Version 1, 2026-12-11, on BEAST. These checks answer the PR 73 review's
questions about the transport and Ollama's enforcement. They used loopback
only. Nothing was downloaded and no workstation setting was changed.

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

Not shown:
- that `shift: false` ends generation at the context limit with `done_reason` `length`. Both attempts ended for other reasons;
- that `:local` refuses a model that is a local alias of a cloud model. No cloud model is installed, and creating one was not authorised.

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
