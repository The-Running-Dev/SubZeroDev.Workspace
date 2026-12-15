# Gateway access from BSTYLE

Status: brief answered by Ben on 2026-12-15; designed the same day with his
answers to the premises, the approach and the Open WebUI question (§ Design and
§ Contract below). Not red-teamed, not sliced, nothing built, and no change to
BEAST has been made or approved. Scope came from
[local-ai-proposals.md § P6](local-ai-proposals.md#p6--bstylebeast-through-the-authenticated-gateway)
and issue #101. In the brief, unlabelled text is stated in #101 or § P6,
`Ben:` is his answer on 2026-12-15, `Assumed:` is inferred and needs his
confirmation, `Open:` needed his answer before `/design`.

**Nothing in this file authorises a change to BEAST.** Opening the gateway to
the LAN, adding a firewall rule and issuing keys are a permanent workstation
configuration change, and Ben approves the network change before it is made
(§ P6, *Needs*).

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

From #101:
- The gateway is reachable on the LAN only, with a scoped key per client.
- A firewall rule limits access to BSTYLE, and Ollama stays on loopback.
- A security review records what a stolen key could do and how a key is
  revoked.
- Ben approved the network change before it was made.

Added by Ben's answers:
- Ben: the browser chat page is in scope, so Open WebUI is also reachable
  from BSTYLE only, under the same firewall rule. This goes beyond #101's
  wording, which names the gateway; #101's text is unchanged.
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
- Machines other than BSTYLE. The firewall rule names BSTYLE only.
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
- Ben: the firewall rule applies on the Private network profile only. On any
  other network the gateway and Open WebUI stay unreachable.
- Ben: BSTYLE has a fixed or reserved address, 192.168.1.60. The firewall rule
  can name it as the only permitted remote address.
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

Written on 2026-12-15 by `/design`. Everything above is the brief and is not
restated here. The decisions are logged in [90-decisions.md](90-decisions.md)
under the same date.

## Decisions taken with Ben

Premises, all agreed on 2026-12-15:
1. A key's value over a shared password is revocation and identity, not model
   restriction. Every alias is local and every key may call all six.
2. "Per client" means one key per client program on BSTYLE (editor, command
   line, agent), up to four, identical in power, issued by Ben on BEAST.
3. "The next request fails, with no restart" holds if revocation lands within
   seconds, not strictly instantly. The real delay is measured at build time.
4. The LAN layer is opt-in and additive. A default install stays loopback-only
   and database-free.
5. 192.168.1.60 is a filter, not an identity: a DHCP reservation does not
   authenticate BSTYLE, so the key is the credential.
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
- **Documented, not tested here.** Per-key model, route and client-address
  limits (`models`, `allowed_routes`, `allowed_ips`); `/key/block` and
  `/key/delete`; a roughly 60 second authentication cache
  (`user_api_key_cache_ttl`), which the docs frame around a database outage;
  and, from 1.112.7, a gateway that refuses to boot when it cannot reach its
  database. None was run, because this session makes no change to BEAST. Each
  is a build-time check in § Open questions.
- **Not found in the docs:** whether `allowed_ips` is open source or
  enterprise-only, whether a block is instant, and whether
  `disable_spend_logs` is compatible with virtual keys.

## Data model

| Entity | Fields | Owner and lifecycle |
|---|---|---|
| **Client key** | label (unique, e.g. an editor, a CLI); secret; allowed models = the six aliases; allowed routes = inference routes only; allowed client address = BSTYLE's; no expiry; state (active, blocked, deleted) | The gateway's database. Issued by Ben on BEAST. The secret is shown once; the gateway keeps only a hash, so a lost secret is reissued, never recovered. `blocked` is reversible, `deleted` is not. |
| **Open WebUI key** | Same as a client key, label `open-webui`, with no client-address limit, because the gateway sees Open WebUI's container address, not BSTYLE's. | Issued when the LAN layer is enabled. Its secret is also held in `ai-cluster/.env` and passed to the Open WebUI container, the one place a key's value is stored on BEAST. A stolen copy is worth exactly one client key. |
| **Master key** | One secret in `ai-cluster/.env`. | BEAST only. It mints, blocks and deletes keys. Used by the gateway itself, its health check and the operator commands, over loopback. Never a client key (brief, § Answers). |
| **LAN settings** | BEAST's LAN address (where the two listeners bind), BSTYLE's address, the two ports, the database password. | `ai-cluster/.env`. Absent unless the LAN layer is enabled. |
| **Firewall rule** | One inbound allow rule: both ports, remote address BSTYLE, Private profile only. | Windows. Created and removed by the operator command, found by its name. |
| **Key database** | LiteLLM's own tables. No prompt or response text is persisted. | A named volume. Treated as disposable: losing it revokes every client key and Ben reissues them. It fails closed. No backup is designed. |

Persisted: the database volume, `.env`, the firewall rule. In memory only: the
gateway's authentication cache. Derived: nothing.

## Module boundaries

- **LAN layer** — an additive set of compose settings. It owns the Postgres
  container, the gateway's database connection, the two LAN bindings, Open
  WebUI's key and its sign-up setting. It depends on the existing stack and is
  absent from a default install. It exposes two listeners on one address.
- **Operator commands** — enable, disable, issue, revoke, list. They own the
  secrets they print and the firewall rule. They depend on `.env`, Docker, the
  gateway's key API over loopback, and Windows Firewall.
- **Doctor checks** — read-only. The existing Open WebUI posture check treats
  any non-loopback publish as an error (#27); it learns exactly one exception,
  the configured BEAST LAN address with the LAN layer active. It also checks
  that Postgres, Ollama and the backends publish nothing.
- **The gateway and Open WebUI** are unchanged in role. The gateway gains a
  database; Open WebUI's key changes.

Direction: operator commands → LAN layer, gateway key API, firewall; doctor →
LAN layer, read-only; Open WebUI → gateway → Postgres and the local backends.
Nothing depends on the operator commands. Acyclic.

## Control flow

1. **Enable the LAN layer** (Ben, on BEAST). Check that BEAST's address exists
   on an interface and the network is Private; print the plan; apply only on
   the explicit apply flag. Then: start Postgres and wait until healthy; start
   the gateway with the database and the LAN binding; issue the Open WebUI key
   and store it; recreate Open WebUI with that key, sign-up off and the LAN
   binding; create the firewall rule last.
2. **Issue a key** (Ben, on BEAST). The command calls the gateway on loopback
   with the master key, creates the key with its limits, and prints the secret
   once. Ben puts it in the client's own configuration.
3. **A request from BSTYLE.** Client → BEAST's address and port → Windows
   Firewall (BSTYLE address, Private profile) → gateway (key state, route,
   client address, model) → the local backend. A browser goes to Open WebUI
   instead: its own login, then Open WebUI calls the gateway with its key.
4. **Revoke a key** (Ben, on BEAST). Block it, or delete it, by label. The next
   request after the authentication cache expires gets 401. No container is
   restarted.
5. **Disable the LAN layer.** Remove the firewall rule first, then rebind to
   loopback and recreate Open WebUI with the master key as today. Postgres and
   its volume are stopped; the volume is kept unless Ben removes it.
6. **Emergency.** Removing the firewall rule closes all LAN access at once,
   whatever state the gateway is in.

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
| Network profile changes to Public | The rule does not apply | Windows | Gateway and Open WebUI are unreachable from BSTYLE, as Ben asked. | A timeout on BSTYLE, not an HTTP error. |
| BSTYLE's address is used by another device | Firewall passes it | Not detected by BEAST | The key is still required. A device without a key gets 401. | Nothing. |
| Key stolen | Used from the permitted address | Not detected; spend logs are off | Calls the six aliases and nothing else. | Ben revokes by label. |
| Enable stops half way | Partial state | The command | Firewall rule is last, so nothing is reachable. Re-running resumes. | The command names the step that stopped. |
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
Open WebUI key, then Open WebUI, then the firewall rule. On disable it is
reversed, with the firewall rule first.

## Security review

**What a stolen client key can do.** Call the six aliases and the model list
from an address the firewall admits. That spends BEAST's compute and can delay
Ben's local work. It cannot reach key, user or configuration routes, cannot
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
this figure once built. To cut everything at once, remove the firewall rule.

**Accepted risks (Ben, 2026-12-15, unless noted).**
- Traffic is not encrypted. A device on the same network that can capture
  traffic can read a key. It can also read Open WebUI chats and the password
  typed at its login page, which is a larger exposure than the key, and
  follows from the same choice.
- A thief who controls BSTYLE has the keys in its clients' configurations.
- The Open WebUI login page is reachable from BSTYLE's address. Sign-up is off
  and a new account would be pending in any case, so an unknown person gets no
  models.
- BSTYLE load can slow BEAST's local work (premise 6).

**Layers.** The firewall (address, port, Private profile), the key, the
per-key client address if the gateway supports it in this edition, and the
route and model limits. No single one is relied on. The browser admin UI and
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
  leaves the firewall as the only layer and would also listen on any other
  network BEAST joins.
- **The database.** Chosen: Postgres, which LiteLLM documents as its primary
  supported database, kept disposable. Rejected: SQLite or a file store (not
  documented for virtual keys); a backed-up volume (the keys are reissuable,
  so a backup protects nothing worth the upkeep).
- **A client-address limit as identity.** Rejected: 192.168.1.60 is a filter,
  not a credential (premise 5).

## Open questions

For Ben:
1. BEAST's LAN address, and whether it is fixed or reserved. The listeners
   bind to it, and the firewall rule names it. Until it is recorded, nothing
   can be built that binds.

Checked at build time, none needing Ben (a failed check stops the slice and
is reported, it does not change the design silently):
- Revocation delay of block and delete on 1.113.1, measured.
- `allowed_ips` and `allowed_routes` present and enforced in this edition. If
  `allowed_ips` is not, the layer is firewall plus key, and § Security review
  is amended.
- A key with inference routes only is refused on key-management routes.
- The gateway can be given a chosen key value, or the Open WebUI key is
  generated and written to `.env`.
- `disable_spend_logs` with a database, and that no prompt text reaches it.
- The admin UI and API documentation can be switched off.
- Docker Desktop on Windows honours a bind to a specific address and the
  firewall rule on the published ports.
- The exact pinned gateway image and Postgres version.
- A negative test from an address other than BSTYLE's, which needs a second
  device; if none is available the build reports it as not run.

# Contract

Written once. When the build departs from it, the pull request says so
(`AGENTS.shared.md` § *The design is the spec*). It is not an authorisation:
no step below changes BEAST until Ben approves the network change separately.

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
  aliases and inference routes, has no expiry, carries a unique label, and
  carries BSTYLE's address unless it is the Open WebUI key. *Issue command,
  gateway.*
- **L4. Revocation needs no restart.** A blocked or deleted key never
  authenticates again once the authentication cache has expired, and no
  container is stopped or recreated to achieve it. *Gateway, revoke command.*
- **L5. The firewall rule is exact.** Inbound, TCP, the two ports, remote
  address BSTYLE, Private profile only; at most one such rule; created last on
  enable and removed first on disable. *Operator commands.*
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
  apply flag; tests and CI use fakes for Docker, the gateway and the firewall.
  *Operator commands.*
- **L11. Nothing falls back.** A failed key, route or address check returns an
  error and never reroutes to another model or key. *Gateway.*

## Public surface

Five operator operations on BEAST, plus the doctor's checks. Names and
parameter spelling are unresolved (below); the behaviour is fixed.

| Operation | Inputs | Output | A caller may rely on | A caller must never |
|---|---|---|---|---|
| **Enable LAN** | BEAST address, BSTYLE address (from `.env`); apply flag | The plan, or the applied steps | Re-runnable; changes nothing without the apply flag | Run it from CI; expect it to open the firewall before the gateway is ready |
| **Disable LAN** | apply flag | The plan, or the applied steps | Firewall rule gone before anything else changes | Expect it to delete the key database |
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
  address, BSTYLE's address, the database password, the Open WebUI key. An
  existing `.env` without them behaves exactly as today. Nothing already there
  is changed or read differently.
- **Firewall rule.** One named rule (L5). Existing rules are never edited.

## Error semantics

Gateway, as a client sees it:

| Condition | Result | Retryable | Caller does |
|---|---|---|---|
| Missing, unknown, blocked or deleted key | 401 | No | Stop; ask Ben for a key |
| Route or model outside the key's limits | 401 or 403, as the gateway returns | No | Stop |
| Request from an address the key does not allow | 403 | No | Stop |
| Database unreachable, cache expired | 5xx | Yes, later | Wait; Ben checks the doctor |
| Backend model down | The existing explicit error | Per that contract | As on loopback |
| Firewall, wrong profile or wrong address | Connection timeout, not HTTP | No | Tell Ben |

Operator commands (each a distinct, named error, never a bare string):

| Error | Raised when | Retryable |
|---|---|---|
| `LanAddressMissing` / `LanAddressNotLocal` | The BEAST address is unset, or is on no interface | After fixing `.env` |
| `NetworkNotPrivate` | BEAST's active network is not Private | After changing the network |
| `MasterKeyMissing` | `.env` has no master key | After fixing `.env` |
| `GatewayUnreachable` | The gateway does not answer on loopback | Yes |
| `DatabaseNotConnected` | The gateway reports no database | After the database is healthy |
| `LabelInUse` / `LabelUnknown` | Issuing a duplicate label, or revoking one that does not exist | No |
| `LockHeld` | Another enable or disable is running | Yes |
| `ApplyNotConfirmed` | A change was requested without the apply flag | Re-run with it |

## Unresolved

- Command names, parameter spelling and the firewall rule's name: fixed in the
  first slice and recorded in its pull request.
- The exact pinned gateway image, the Postgres image and version, and the
  ports if BEAST's are not 4000 and 3001.
- BEAST's LAN address (§ Open questions, for Ben).
- The build-time checks listed in § Open questions.
