# Gateway access from BSTYLE

Status: brief answered and designed with Ben on 2026-12-15. Ben assigned
implementation on 2026-12-16, then explicitly removed IP and firewall filtering
because all use is internal to the same LAN. That amendment supersedes the
original BSTYLE-only address and Private-profile requirements throughout this
document. Prerequisite qualification is recorded in
[the evidence report](evidence/2026-12-16-gateway-lan-qualification.md); LAN
implementation and activation are not yet complete. Scope came from
[local-ai-proposals.md § P6](local-ai-proposals.md#p6--bstylebeast-through-the-authenticated-gateway)
and issue #101. In the brief, unlabelled text is stated in #101 or § P6,
`Ben:` is his answer on 2026-12-15 unless dated otherwise, `Assumed:` is inferred and needs his
confirmation, `Open:` needed his answer before `/design`.

Ben's implementation assignment authorises the opt-in LAN change described
here. It does not authorise unrelated workstation or network changes. The
operator commands still plan by default and apply only on an explicit flag.

## Brief

**Problem.** Someone on BSTYLE cannot use the models running on BEAST. The
gateway, Open WebUI and Ollama all listen on loopback only, so another machine
has no authenticated way in. The MCP tool's loopback-only path does not reach
other machines, by design, and stays that way.

**What happens instead today.** Ben: nothing. BSTYLE has no local model, so
this is a missing capability, not a cost.

**Who and where.** Ben: Ben alone, on BSTYLE, reaching BEAST over the local
network only. BEAST is Windows 11 with the Intel Arc B580; the gateway is the
LiteLLM service of the AI cluster compose stack.

Ben: the clients on BSTYLE are an editor or IDE plugin, command-line tools and
scripts, Claude Code or another agent, and a browser chat page. The key is
stored in each client's own configuration.

**Lifespan.** Ben: lasting. Maintained like the rest of the cluster.

**Done when:**

From #101, as amended by Ben on 2026-12-16:
- The gateway is reachable on the LAN only, with a scoped key per client.
- LAN access uses key authentication without IP or firewall filtering;
  Ollama stays on loopback.
- A security review records what a stolen key could do and how a key is
  revoked.
- Ben approved the network change before it was made.

Added by Ben's answers:
- Ben: the browser chat page is in scope, so Open WebUI is also reachable
  on the internal LAN, with its own login.
- Ben: a key is revoked at the gateway by Ben and the next request with it
  fails, with no restart of the stack.

**Narrowest useful version.** `Assumed:` one key, for one client on BSTYLE,
able to call the local aliases; a working request from BSTYLE is the first
proof.

## Non-goals

Stated (§ P6, *Out of scope*):
- Changing the MCP tool.
- Exposing Ollama directly.
- Any internet exposure.

`Assumed:` (inferred, not stated; each needs Ben's confirmation):
- Commercial-model routes through a BSTYLE key. The proposals' cross-cutting
  rule already forbids silent fallback to a commercial model; this goes
  further and keeps any commercial route out of the key's reach.
- Making the gateway required. The proposals' cross-cutting rule says no
  component needs the gateway to work, and the loopback path stays the default.

## Answers and constraints

- Ben: a BSTYLE key may call all six aliases (`coding`, `general`, `vision`,
  `multimodal`, `fast`, `embeddings`). All run locally, so a stolen key can
  spend BEAST's compute and nothing else.
- Ben: a key does not expire; it lasts until revoked.
- Ben: traffic on the LAN is not encrypted. The security review records that
  another device on the same network could read a key.
- Ben, 2026-12-16: no IP or firewall filtering is needed on the internal LAN.
  Client addresses, reservations and the Windows network profile are not
  access-control prerequisites. Authentication remains required.
- `Assumed:` the master key in `ai-cluster/.env` never leaves BEAST and is
  never one of the per-client keys.
- `Assumed:` the gateway and Open WebUI stay reachable on loopback for BEAST's
  own clients, as today.
- `Assumed:` BSTYLE's requests and BEAST's local work share the same models, so
  a long request from BSTYLE can delay local work. Whether that needs a limit
  is for `/design`, not this brief.

## Open

Both items below were settled by the design (answers in § Design, *Decisions
taken with Ben*).

- `Open:` whether Open WebUI's own accounts are enough for BSTYLE. Its login
  is separate from the gateway key, and Open WebUI uses the gateway's master
  key to reach the gateway today (`compose.yaml`, `OPENAI_API_KEY`). A browser
  chat page from BSTYLE would reach every alias through that key, and the
  "scoped key per client" rule does not cover it as written. `/design` has to
  settle this with Ben; it is raised here because it contradicts the brief's
  own done-when.

Known before design, not a requirement: the 2026-12-10 decision on the MCP
tool rejected a restricted gateway key partly because LiteLLM's scoped keys
are "expected to need a database the compose stack does not run — not
verified" ([90-decisions.md](90-decisions.md)). A scoped key per client is
stated here, so `/design` has to verify that and, if it holds, record the new
dependency with its rejected alternatives.

# Design

Written on 2026-12-15 by `/design`, amended on 2026-12-16 for Ben's LAN
filtering decision. The decisions are logged in
[90-decisions.md](90-decisions.md) under their respective dates.

## Decisions taken with Ben

Premises, agreed on 2026-12-15 except the explicitly dated amendment:
1. A key's value over a shared password is revocation and identity, not model
   restriction. Every alias is local and every key may call all six.
2. "Per client" means one key per client program on BSTYLE (editor, command
   line, agent), up to four, identical in power, issued by Ben on BEAST.
3. "The next request fails, with no restart" holds if revocation lands within
   seconds, not strictly instantly. The real delay is measured at build time.
4. The LAN layer is opt-in and additive. A default install stays loopback-only
   and database-free.
5. Ben, 2026-12-16: the key is the credential, with no client-address filter
   or firewall policy managed by this layer (contract L5).
6. Ben is the only user, so no rate or concurrency cap is designed. A long
   BSTYLE request can delay BEAST's own local work; that is accepted.

Approach: LiteLLM virtual keys, with a Postgres container added by the LAN
layer only. Open WebUI reaches the gateway with its own scoped key, not the
master key.

## What was verified

- **Scoped keys need a database.** LiteLLM documents virtual keys as requiring
  Postgres through `DATABASE_URL`. A request that carries one without a
  database fails with "No connected db". No file-defined key mode is
  documented, and the Quickstart's no-database mode excludes virtual keys
  ([virtual keys](https://docs.litellm.ai/docs/proxy/virtual_keys),
  [quickstart](https://docs.litellm.ai/docs/proxy/docker_quick_start),
  [production](https://docs.litellm.ai/docs/proxy/prod)). This turns the
  2026-12-10 entry's "expected, not verified" into verified.
- **The running gateway has no database.** Read-only `docker inspect` of
  `ai-cluster-gateway-1` on 2026-12-15 shows LiteLLM 1.113.1 (image tag
  `main-stable`, a floating tag), with no `DATABASE_URL` in its environment.
  The image already carries the database client libraries, so what is missing
  is the Postgres server, not the gateway.
- **Originally documented, not tested in the design session.** Per-key model
  and route limits (`models`, `allowed_routes`); `/key/block` and
  `/key/delete`; a roughly 60 second authentication cache
  (`user_api_key_cache_ttl`), which the docs frame around a database outage;
  and, from 1.112.7, a gateway that refuses to boot when it cannot reach its
  database. Subsequent isolated runtime checks, their limits and measured
  results are in [the qualification report](evidence/2026-12-16-gateway-lan-qualification.md).
- **Address filtering is no longer a qualification gate.** The same report
  records why the original per-key IP requirement failed in the pinned image;
  Ben removed that requirement rather than substituting a firewall filter.

## Data model

| Entity | Fields | Owner and lifecycle |
|---|---|---|
| **Client key** | label (unique, e.g. an editor, a CLI); secret; allowed models = the six aliases; allowed routes = inference routes only; no expiry; state (active, blocked, deleted) | The gateway's database. Issued by Ben on BEAST. The secret is shown once; the gateway keeps only a hash, so a lost secret is reissued, never recovered. `blocked` is reversible, `deleted` is not. |
| **Open WebUI key** | Same as a client key, label `open-webui`. | Issued when the LAN layer is enabled. Its secret is also held in `ai-cluster/.env` and passed to the Open WebUI container, the one place a key's value is stored on BEAST. A stolen copy is worth exactly one client key. |
| **Master key** | One secret in `ai-cluster/.env`. | BEAST only. It mints, blocks and deletes keys. Used by the gateway itself, its health check and the operator commands, over loopback. Never a client key (brief, § Answers). |
| **LAN settings** | BEAST's LAN address (where the two listeners bind), the two ports, the database password. | `ai-cluster/.env`. Absent unless the LAN layer is enabled. |
| **Key database** | LiteLLM's own tables. No prompt or response text is persisted. | A named volume. Treated as disposable: losing it revokes every client key and Ben reissues them. It fails closed. No backup is designed. |

Persisted: the database volume and `.env`. In memory only: the
gateway's authentication cache. Derived: nothing.

## Module boundaries

- **LAN layer** — an additive set of compose settings. It owns the Postgres
  container, the gateway's database connection, the two LAN bindings, Open
  WebUI's key and its sign-up setting. It depends on the existing stack and is
  absent from a default install. It exposes two listeners on one address.
- **Operator commands** — enable, disable, issue, revoke, list. They own the
  secrets they print. They depend on `.env`, Docker and the gateway's key API
  over loopback.
- **Doctor checks** — read-only. The existing Open WebUI posture check treats
  any non-loopback publish as an error (#27); it learns exactly one exception,
  the configured BEAST LAN address with the LAN layer active. It also checks
  that Postgres, Ollama and the backends publish nothing.
- **The gateway and Open WebUI** are unchanged in role. The gateway gains a
  database; Open WebUI's key changes.

Direction: operator commands → LAN layer, gateway key API; doctor →
LAN layer, read-only; Open WebUI → gateway → Postgres and the local backends.
Nothing depends on the operator commands. Acyclic.

## Control flow

1. **Enable the LAN layer** (Ben, on BEAST). Check that BEAST's address exists
   on an interface; print the plan; apply only on the explicit apply flag.
   Start Postgres and wait until healthy; start the gateway with the database
   on loopback; issue the Open WebUI key and store it; recreate Open WebUI on
   loopback with that key and sign-up off. Check authenticated readiness and
   the required settings before publishing the two LAN bindings as the final
   step. If publication or its verification fails, remove those bindings and
   restore loopback before reporting failure.
2. **Issue a key** (Ben, on BEAST). The command calls the gateway on loopback
   with the master key, creates the key with its limits, and prints the secret
   once. Ben puts it in the client's own configuration.
3. **A request from the LAN.** Client → BEAST's address and port → gateway
   (key state, route, model) → the local backend. A browser goes to Open WebUI
   instead: its own login, then Open WebUI calls the gateway with its key.
4. **Revoke a key** (Ben, on BEAST). Block it, or delete it, by label. The next
   request after the authentication cache expires gets 401. No container is
   restarted.
5. **Disable the LAN layer.** Remove both LAN bindings first, retaining
   loopback, then recreate Open WebUI with the master key as today. Postgres and
   its volume are stopped; the volume is kept unless Ben removes it.
6. **Emergency.** Remove both LAN bindings, or stop the gateway and Open WebUI
   if binding removal cannot be completed. Do not rely on a firewall rule to
   close access.

## Distribution

Ships inside this repository, with the rest of the AI cluster scripts and
compose files. A person who does not enable the LAN layer gets nothing new:
no database image is pulled and no listener changes. Enabling is Ben running
the operator command; the first run prints the plan and changes nothing.
Upgrading is pulling the repository and re-running the same command. Because a
persistent database makes a gateway upgrade one-way, the gateway image is
pinned to an exact version when the LAN layer lands (see the decision log),
not left on `main-stable`.

## Failure modes

| Boundary | Failure | Detected by | What happens | What Ben sees |
|---|---|---|---|---|
| Postgres | Down or unreachable at start | Gateway refuses to boot (1.112.7+) | Gateway, and with it loopback clients and Open WebUI, stay down. The default install is unaffected. | Doctor: gateway unhealthy, database unreachable. |
| Postgres | Goes down while running | Key lookups fail | Cached keys keep working for the cache window, then fail closed. The master key, checked first, still works on loopback. | 401 or 5xx for BSTYLE; doctor reports it. |
| Database volume lost | Keys gone | First request after | Every client key fails closed. | Reissue keys; no data loss. |
| BEAST's address changes | The listeners cannot bind | Container start fails | Nothing is exposed. It fails closed and does not fall back to all interfaces. | Enable reports the address is not on any interface. |
| Key stolen | Used from any host that can reach BEAST's LAN address | Not detected; spend logs are off | Calls the six aliases and nothing else. | Ben revokes by label. |
| Enable stops half way | Partial state | The command | Preparation remains on loopback; a failed publication removes the LAN bindings. If cleanup cannot complete, stop the two listeners and report the remaining state. Re-running resumes. | The command names the step that stopped and any incomplete cleanup. |
| Backend model server down | Gateway cannot reach it | Gateway | Explicit error, no reroute (existing cluster contract). | Same as on loopback. |

State left behind on a failed enable: a stopped or running Postgres, an `.env`
with the LAN settings, possibly an issued Open WebUI key. Disable and enable
are both safe to re-run.

## Concurrency and ordering

Everything on the model server is shared: BSTYLE requests and BEAST's local
work queue on the same backends, and nothing here limits that (premise 6).
Issuing and revoking are single calls to the gateway's database and are
atomic there. Enable and disable are multi-step and are not safe to run at
once; the commands hold an exclusive lock and refuse to start while another
run holds it. Fixed order on enable: database healthy, then gateway, then the
Open WebUI key, then Open WebUI and readiness checks on loopback, then LAN
publication. On disable, LAN bindings are removed before restoring default
credentials or stopping the database.

## Security review

**What a stolen client key can do.** Call the six aliases and the model list
from any host that can reach BEAST's LAN address. That spends BEAST's compute
and can delay Ben's local work. It cannot reach key, user or configuration routes, cannot
reach Ollama, cannot reach a commercial model (none is configured), and reads
nothing that is stored, because no prompt or response is persisted. It does
not expire. A stolen Open WebUI key is the same and nothing more.

**What the master key could do, and why it stays.** Mint, block and delete
every key and read gateway settings. It stays on BEAST: it is not in any
client, not in Open WebUI after this change, and the operator commands use it
only over loopback.

**How a key is revoked.** On BEAST, by label: block (reversible) or delete.
It takes effect within the authentication cache window, about 60 seconds if
the documented default applies, with no restart. The measured delay replaces
this figure once built. To cut all LAN access, disable the LAN bindings; if
that fails, stop both listeners (§ Control flow).

**Accepted risks (Ben, 2026-12-15, unless noted).**
- Traffic is not encrypted. A device on the same network that can capture
  traffic can read a key. It can also read Open WebUI chats and the password
  typed at its login page, which is a larger exposure than the key, and
  follows from the same choice.
- A thief who controls BSTYLE has the keys in its clients' configurations.
- The Open WebUI login page is reachable from the internal LAN. Sign-up is off
  and a new account would be pending in any case, so an unknown person gets no
  models.
- BSTYLE load can slow BEAST's local work (premise 6).
- Ben, 2026-12-16: no source-address or network-profile safeguard is required.
  Any host that can reach the LAN listeners can attempt authentication, and a
  stolen key can be used from such a host. Existing host firewall policy is
  unmanaged; the layer neither repairs nor bypasses it.

**Access controls.** Gateway keys with route and model limits; Open WebUI's
own authentication; exact listener bindings under L2. IP and firewall filtering
are explicitly omitted under L5. The browser admin UI and
the interactive API documentation of the gateway are switched off in the LAN
layer, so the master-key login page is not on the LAN.

## Alternatives considered

- **How scoped keys are provided.** Chosen: LiteLLM virtual keys with
  Postgres. Rejected: handing BSTYLE the master key (it can mint and delete
  keys, and the brief forbids it); an authenticating reverse proxy with a
  static token list and no database (custom security code that holds the
  master key, revocation by editing a file, and it must filter paths by hand);
  the same plus TLS (reopens Ben's no-encryption answer and adds certificate
  upkeep).
- **Which key Open WebUI uses.** Chosen: its own scoped key. Rejected: the
  master key (an Open WebUI admin could read a key that mints keys); leaving
  Open WebUI off the LAN (reverses Ben's earlier answer).
- **One gateway or two.** Chosen: one gateway, with the LAN layer adding the
  database to it. Rejected: a second gateway container for the LAN, which
  would leave the loopback gateway untouched but doubles the configuration,
  health checks and tests, and puts two processes on the same backends. The
  cost accepted: when the layer is on, Postgres down means the gateway down.
- **Where the listeners bind.** Chosen: BEAST's own LAN address, set in
  `.env`, failing closed if it is absent. Rejected: all interfaces, which
  would also listen on other interfaces and networks BEAST joins.
- **The database.** Chosen: Postgres, which LiteLLM documents as its primary
  supported database, kept disposable. Rejected: SQLite or a file store (not
  documented for virtual keys); a backed-up volume (the keys are reissuable,
  so a backup protects nothing worth the upkeep).
- **Client-address filtering.** Ben explicitly declined both gateway IP
  filters and a Windows Firewall substitute on 2026-12-16. See the decision
  log for the superseding decision and rejected alternatives.

## Open questions

The implementation handoff supplies BEAST's LAN address; enable must verify
that the configured address is local before binding. No client-address input,
reservation or Private network profile is required for authorization.

Checked at build time, none needing Ben (a failed check stops the slice and
is reported, it does not change the design silently):
- Revocation delay of block and delete on 1.113.1, measured.
- `allowed_routes` present and enforced in this edition.
- A key with inference routes only is refused on key-management routes.
- The gateway can be given a chosen key value, or the Open WebUI key is
  generated and written to `.env`.
- `disable_spend_logs` with a database, and that no prompt text reaches it.
- The admin UI and API documentation can be switched off.
- Docker Desktop on Windows honours a bind to a specific address.
- The exact pinned gateway image and Postgres version.
- Missing and invalid keys fail regardless of the LAN client's address.

# Contract

The original contract was amended with Ben's explicit filtering decision on
2026-12-16. When the build departs from it, the pull request says so
(`AGENTS.shared.md` § *The design is the spec*). The authorization and its
scope are recorded at the start of this document.

## Invariants

Each names the module that maintains it.

- **L1. The master key is never outside BEAST.** It is in no client, not in the
  Open WebUI container, not in any output, file or repository. It is used over
  loopback only. *LAN layer, operator commands.*
- **L2. Published addresses.** With the LAN layer active, the gateway and Open
  WebUI publish only on loopback and the configured BEAST LAN address. Postgres,
  Ollama and the model backends publish nothing. A missing or non-local LAN
  address is an error, never a fallback to all interfaces. *LAN layer; doctor
  asserts it.*
- **L3. Client keys are narrow.** Every issued key is limited to the six
  aliases and inference routes, has no expiry and carries a unique label.
  *Issue command, gateway.*
- **L4. Revocation needs no restart.** A blocked or deleted key never
  authenticates again once the authentication cache has expired, and no
  container is stopped or recreated to achieve it. *Gateway, revoke command.*
- **L5. No IP or firewall filtering.** LAN mode configures no per-key or global
  IP allowlist and creates, edits or removes no firewall rule or profile.
  Client addresses and Windows network profiles are not authorization gates.
  *LAN layer, operator commands; doctor asserts the configured posture.*
- **L6. A key's secret is shown once.** On the issuing command's console only,
  never to a log, a transcript file or the repository. The Open WebUI key's
  value is stored in `ai-cluster/.env` and nowhere else. *Operator commands.*
- **L7. A default install is unchanged.** Without the LAN opt-in: loopback
  binds, no database, no new image pulled, the master key as today. *LAN layer.*
- **L8. No content is persisted.** The key database holds no prompt or
  response text. *Gateway settings; checked at build.*
- **L9. Open WebUI keeps its authentication on and sign-up off while the LAN
  layer is active.** *LAN layer; doctor asserts it.*
- **L10. The repository never changes the workstation unprompted.** The enable
  and disable commands plan and print by default and apply only on an explicit
  apply flag; tests and CI use fakes for Docker and the gateway.
  *Operator commands.*
- **L11. Nothing falls back.** A failed key, route or binding-address check
  returns an error and never reroutes to another model or key.
  *Gateway, LAN layer, operator commands.*

## Public surface

Five operator operations on BEAST, plus the doctor's checks. Names and
parameter spelling are unresolved (below); the behaviour is fixed.

| Operation | Inputs | Output | A caller may rely on | A caller must never |
|---|---|---|---|---|
| **Enable LAN** | BEAST address (from `.env`); apply flag | The plan, or the applied steps | Re-runnable; changes nothing without the apply flag; LAN publication follows authenticated readiness | Run it from CI; expect LAN publication before readiness |
| **Disable LAN** | apply flag | The plan, or the applied steps | Both LAN bindings gone before default credentials are restored or the database stops | Expect it to delete the key database |
| **Issue key** | label | The secret, once | The key obeys L3 | Ask for a previously issued secret |
| **Revoke key** | label; block or delete | Confirmation naming the key and its state | Block is reversible, delete is not | Expect it to restart anything |
| **List keys** | none | Labels, state and creation time, never secrets | Read-only | — |
| **Doctor checks** | none | Findings per L2, L7 and L9, and the database's health | Read-only | — |

The client-facing surface is the gateway's existing OpenAI-compatible API on
the LAN address, authenticated by a bearer key, unchanged for the aliases
([ai-cluster-mvp-contract.md](../setup-llm/docs/architecture/ai-cluster-mvp-contract.md)).

## Persisted schemas

- **Key database.** LiteLLM's own schema, migrated by the gateway on start.
  Not edited by this repository. Loss is safe (it fails closed, § Failure modes): every client
  key stops working and is reissued.
- **`ai-cluster/.env`.** New keys, present only after enable: BEAST's LAN
  address, the database password, the Open WebUI key. An
  existing `.env` without them behaves exactly as today. Nothing already there
  is changed or read differently.

## Error semantics

Gateway, as a client sees it:

| Condition | Result | Retryable | Caller does |
|---|---|---|---|
| Missing, unknown, blocked or deleted key | 401 | No | Stop; ask Ben for a key |
| Route or model outside the key's limits | 401 or 403, as the gateway returns | No | Stop |
| Database unreachable, cache expired | 5xx | Yes, later | Wait; Ben checks the doctor |
| Backend model down | The existing explicit error | Per that contract | As on loopback |
| Listener address unreachable | Connection error, not HTTP | No | Tell Ben |

Operator commands (each a distinct, named error, never a bare string):

| Error | Raised when | Retryable |
|---|---|---|
| `LanAddressMissing` / `LanAddressNotLocal` | The BEAST address is unset, or is on no interface | After fixing `.env` |
| `MasterKeyMissing` | `.env` has no master key | After fixing `.env` |
| `GatewayUnreachable` | The gateway does not answer on loopback | Yes |
| `DatabaseNotConnected` | The gateway reports no database | After the database is healthy |
| `LabelInUse` / `LabelUnknown` | Issuing a duplicate label, or revoking one that does not exist | No |
| `LockHeld` | Another enable or disable is running | Yes |
| `ApplyNotConfirmed` | A change was requested without the apply flag | Re-run with it |

## Unresolved

- Command names and parameter spelling: fixed in the
  first slice and recorded in its pull request.
- The exact pinned gateway image, the Postgres image and version, and the
  ports if BEAST's are not 4000 and 3001.
- The build-time checks listed in § Open questions.
