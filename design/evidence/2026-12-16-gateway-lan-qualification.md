# Issue #101 gateway LAN prerequisite qualification

Historical result: **BLOCKED under the original contract**. Ben subsequently
removed both IP and firewall filtering on 2026-12-16; the superseding decision
is recorded in [the decision log](../90-decisions.md) and
[the amended contract](../gateway-lan-access.md). The IP failure and host
firewall/profile observations below no longer block that amended contract.
They are retained as measured evidence, not current filtering requirements.
This report records prerequisite checks, not completion of LAN access.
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
pins, not changes to the production Compose configuration.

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

The harness at the recorded revision still checks the original IP requirement
and returns exit 2. It must be updated and rerun against the amended contract
before claiming a current qualification pass. Private-profile firewall
enforcement, client address reservations and second-host denial by address are
no longer acceptance gates. Existing firewall policy is not changed.

## Remaining acceptance

Not run: production overlay/operator implementation and its recovery tests;
real local BEAST alias and CPU/device verification; real backend cloud/off-host
refusal; BSTYLE six-alias acceptance; WebUI login and chat;
real-client revocation; rollback of an activated deployment;
BSTYLE inventory and conditional model removal. No deployment revision is
reported, and no BSTYLE model was removed.
