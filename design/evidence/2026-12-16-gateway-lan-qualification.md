# Issue #101 gateway LAN prerequisite qualification

Current result for the amended contract: **18/18 prerequisite checks passed**.
The historical result was blocked under the original contract. Ben subsequently
removed both IP and firewall filtering on 2026-12-16; the superseding decision
is recorded in [the decision log](../90-decisions.md) and
[the amended contract](../gateway-lan-access.md). The IP failure and host
firewall/profile observations below no longer block that amended contract.
They are retained as measured evidence, not current filtering requirements.
This report records prerequisite checks and isolated operator verification.
Ben assigned implementation from the private handoff on 2026-12-16. The
handoff's personal source material is not reproduced here.

## Runtime experiment

The [manual harness](../../setup-llm/ai-cluster/tests/qualify-lan-gateway.mjs)
uses an isolated Compose project, a random loopback port, disposable credentials
in a restricted temporary directory, PostgreSQL and synthetic HTTP backends.
It does not read or replace the production `.env`, change the live stack, bind
to the LAN, change Windows networking or remove a model. Containers are stopped
after the experiment; private files, containers and database storage are retained
for inspection. Docker error output is retained privately rather than printed.

Run without arguments for a plan. `--apply` executes the isolated experiment.
Exit 2 denotes a completed experiment that fails the LAN contract; exit 1 denotes
an incomplete experiment or failure to stop its containers. The harness is manual
and is not included in the default CI test selection.

All three images are pinned by digest in the harness. The LiteLLM image is the
immutable image used by the existing gateway; its installed version was checked
as 1.113.1. PostgreSQL was qualified at 17.7-alpine. These are qualification
pins also used by the opt-in LAN layer.

## Amended contract run

The manual harness completed with exit 0 and stopped all of its containers.
Missing and invalid keys returned HTTP 401. A scoped key received HTTP 403
from key management, and a models-only key received HTTP 403 on chat. A
configured model outside the client key's scope also returned HTTP 403.
The standard scoped key listed all six aliases and completed synthetic chat
and an eight-dimensional embedding. The generated key had no expiry.

The admin UI static paths and API documentation paths returned HTTP 404.
The SSO endpoint returned HTTP 200 with the gateway's disabled-status page.
Listing keys returned the labels and metadata needed by the operator. Blocking
and deleting separate keys returned HTTP 401 after 56 ms and 69 ms respectively,
with an unchanged gateway start timestamp in both tests. The synthetic content
canary was absent from the database dump and gateway logs.

## Historical filtering experiment

The repository harness run on BEAST produced 11 passing checks and one failed
check. A second repository-harness run reproduced the same results, measured
65 ms for revocation, saw source `172.23.0.1`, stopped its containers and returned
exit 2. A plan invocation succeeded under Node's permission model without file
write or child-process permission. Syntax checking passed; an unknown argument
was rejected with exit 1.

First repository-harness run:

| Check | Observation | Result |
| --- | --- | --- |
| Startup and publication | Healthy HTTP listener at a random `127.0.0.1` port | Pass |
| Key expiry | Generated key had `expires: null` | Pass |
| Missing credential | HTTP 401 | Pass |
| Invalid credential | HTTP 401 | Pass |
| Scoped key on `/key/list` | HTTP 403 | Pass |
| Model listing | Exactly the six local alias names | Pass |
| Key issued with `allowed_ips: ["203.0.113.254"]` | HTTP 200 from another address; returned key record omitted `allowed_ips` | **Fail** |
| Synthetic chat | HTTP 200 and nonempty response | Pass |
| Synthetic embeddings | HTTP 200, eight finite dimensions, as the fixture defines | Pass |
| Unlisted model name | HTTP 403 | Pass |
| Block key, then request again | HTTP 401 after 81 ms, same container start timestamp | Pass |
| Synthetic prompt/response canary | Absent from database dump and container logs | Pass |

The database and log check covers that synthetic request window only; it is not
a general proof about all logging paths. The rejected model name was unlisted;
this did not test real-backend URL validation or off-host/cloud refusal.

LiteLLM's access log saw `172.22.0.1`, a Docker bridge address, for the host's
loopback requests. A preceding isolated probe saw `172.21.0.1` and independently
reproduced the ignored IP field (revocation took 64 ms). Neither experiment
establishes what source address a BSTYLE request will expose to LiteLLM.

Inspection inside the pinned image also found no `allowed_ips` field on
`GenerateKeyRequest`; its Pydantic model ignores extra fields. The available
`general_settings.allowed_ips` filter is global and the startup code rejects it
without an Enterprise license. Neither property implemented the original L3's
per-key address restriction. No license was installed or changed.

## Host preflight

Read-only inspection on BEAST found:

- `192.168.1.50` assigned by DHCP. A reservation was not verified.
- The active network profile was Public. All three Windows Firewall profiles
  reported disabled. An exact allow rule alone would therefore not establish
  the design's BSTYLE-only restriction.
- The live gateway and WebUI published only on loopback. Ollama listened on
  loopback. The live gateway's backend containers were synthetic fixtures.
- Compose labels pointed to a separate `SubZeroDev.Workspace-local-llm`
  worktree. This checkout must not recreate that project using different
  mounts or configuration by accident.
- A TCP 22 probe to BSTYLE did not connect. No authenticated access to BSTYLE
  was established.

No network profile, firewall profile, existing rule, live gateway configuration
or BSTYLE model inventory was changed.

## Historical blocker and superseding decision

The original L3 required per-key address filtering. The handoff required this
capability discrepancy to be resolved before deployment. The user
decision was whether to amend L3 and the security review to use Windows Firewall
for BSTYLE address filtering while LiteLLM enforces scoped keys and routes, or
retain per-key filtering and choose a gateway solution that implements it.
Ben chose neither: both IP and firewall filtering are removed for internal LAN
use. The amended contract is the implementation authority; the original
private handoff's filtering instructions are superseded by that decision.

Private-profile firewall enforcement, client address reservations and
second-host denial by address are outside the amended acceptance criteria.

## Isolated operator verification on BEAST

The operator used the same Compose overlays with an isolated project and
alternate published ports. The first run left the gateway and Open WebUI on
loopback when chat returned no content. With the larger readiness response
budget and a valid PNG fixture, the gateway served all six aliases against
BEAST's native Ollama before publishing. The WebUI required sign-in and
disabled sign-up.

| Check | Observation |
| --- | --- |
| LAN bindings | BEAST reached its own LAN address on gateway port 44000 and WebUI port 43001. TCP connections to Ollama port 11434 and PostgreSQL port 5432 failed. |
| Gateway coding | HTTP 200, synthetic answer `42`, request `chatcmpl-5c22dbdf-bd65-41b9-9b59-37cf602fc2dc`. |
| WebUI login and chat | HTTP 200 through a signed-in session and the UI's scoped key, synthetic answer `43`, request `chatcmpl-d9284bfe-0c52-40d2-b8ad-b4896bf94ab6`. |
| Runtime attribution | The BEAST Ollama log recorded both chats at 17:30:19–20 UTC. Ollama reported GPU placement for `gemma4:e4b` and `embeddinggemma:latest`. |
| Off-scope model | HTTP 403 for an alias omitted from the disposable key. |
| Repeat enable | The gateway start timestamp stayed unchanged. |
| Block from the operator | The disposable client key returned HTTP 401 after 1,364 ms including command startup. The gateway start timestamp stayed unchanged. |
| Disable and repeat | Both LAN ports closed. The operator restored loopback, stopped Postgres, retained its volume, and reported default mode on the second disable. |
| Route preflight | Deliberate off-host and cloud configurations were rejected without changing the environment file. |

A separate Ollama process on BEAST listened on loopback with GPU device
visibility disabled. The full readiness run reached the 75-second request
timeout and stopped before LAN publication. A smaller coding request through
the isolated loopback gateway then returned HTTP 200 at 17:39:36 UTC. Ollama
recorded the matching request, and the loaded `qwen2.5:0.5b` reported
`size_vram: 0`. The gateway request ID was
`chatcmpl-db4d4eca-4c2b-40e4-b003-02e3761ea39c`. The temporary runtime and test
containers were stopped after verification.

## Remaining acceptance

The production Compose project still belongs to the separate worktree.
The host address is assigned by DHCP and its reservation has not been verified.
Production activation, BSTYLE acceptance, and the gated laptop inventory and
model removal checks remain open. The isolated LAN smoke used GPU-backed
inference. The CPU result covers the isolated loopback coding request only.
