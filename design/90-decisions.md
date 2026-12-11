# Decision log

Append-only. Newest at the top. The rejected alternatives are the point — without them, every future session relitigates the same choice.

## Open
<A staging area, not a home. Things noticed mid-slice that were deliberately not acted on. `/track` turns each into a GitHub issue and removes it from here. An item that is a *decision* rather than a *todo* belongs below as an entry, not in an issue.>

- Local inference phase 6 (multi-GPU, dual RTX 3090) needs a brief before it can be sliced, because it changes runtime topology. Phase 5 is now the proposed local model tool (LM1, below). Phases 1–4 follow-ups are #48 and #49.

### 2026-12-11 — `local_ask` is called only on Ben's request and takes a supplied excerpt

Context: the local-first pilot on BEAST (2026-12-11) ran Claude Code directly
against Ollama on five tasks. Without manual correction, `qwen3.5:9b` passed 2
of 5 and `gemma4:12b` 1 of 5, plus 1 more after a one-line correction. Runs
timed out at the 20-minute limit, aborted with Ollama's "token repeat limit
reached", or lost the Vulkan device (13 times across 4 `qwen3.5:9b` runs).
Local models handled short, clearly specified text edits; they did not handle
test-gated fixes, behaviour-preserving refactors or runtime-correct PowerShell.
The proposed tool let Sonnet decide when to call it and let it read files
itself.

Chosen: the tool runs only when Ben asks for the local model in the current
request. Its description states that, and the installer adds no permission allow
rule, so Claude Code asks before each call. It takes `task` and `excerpt` text
only and reads nothing. The contract states that both the call and its result
enter Sonnet's context, later requests to Anthropic and the session transcript.

Rejected:
- Sonnet calling the tool on its own judgement: the pilot gives no basis for
  trusting local output without Ben choosing the task, and a wrong result costs
  more Sonnet turns to find and undo than the call saved.
- The tool reading `files` itself: it needed its own path, link, secret-name and
  size rules because Claude Code's `Read` deny rules do not govern an MCP server —
  a second file boundary to keep in step with the first. A supplied excerpt is
  text the session already holds under Claude Code's own rules.
- Giving the local model tools or an agent loop: the pilot's failures came from
  exactly that mode.
- Describing the tool as keeping text away from Anthropic: false, because the
  excerpt is written by Sonnet and the result is read by Sonnet.
- A server-side check that the user asked: any such argument is set by the
  caller and proves nothing.

Accepted cost: Sonnet spends output tokens copying the excerpt into the call.
Under a permission mode that skips prompts, or with an allow rule added for
the tool, the description is the only guard.

Reversibility: cheap — nothing is implemented; a `files` input can be added
later with the rules this removes.

### 2026-12-10 — Write the local model tool's MCP server without the MCP SDK

Context: the tool needs three MCP methods over stdio. The repository adds no
dependency without a recorded reason, and its MCP dependency audit already
treats mutable `npx` launch selectors as a risk.

Chosen: one TypeScript file, run by the existing Node 22.18 requirement,
implementing `initialize`, `tools/list` and `tools/call` over newline-delimited
JSON-RPC. No package added.

Rejected: `@modelcontextprotocol/sdk` (pulls a dependency tree for three methods);
a third-party Ollama MCP server (unaudited, launched through a mutable selector,
and typically exposes model pull/delete and arbitrary hosts); a Python server
(the repository moved its last Python engine to Node on 2026-10-30).

Reversibility: cheap — swapping in the SDK later changes one file.

### 2026-12-10 — `qwen2.5-coder:14b` as the local tool's default model

Context: Ben asked for Qwen. The Arc B580 has 12 GB of VRAM.

Chosen: `qwen2.5-coder:14b` (about 9 GB), set by the tool's own environment
variable, so the gateway's Gemma aliases stay unchanged. Its fit with an
8192-token context is unmeasured; slice LM1 measures it and stops if it offloads
to the CPU.

Rejected: `qwen3-coder:30b` (about 19 GB, needs CPU offload on 12 GB); reusing
`gemma4:12b` as the default (not what Ben asked for, though the variable allows
it); a 7B Qwen (weaker; kept as the fallback to propose if the measurement fails).

Reversibility: cheap — one environment variable at registration.

### 2026-12-10 — The local model tool calls loopback Ollama directly

Context: an MCP tool that calls the local model must break the MCP tool-plane
rule (`setup-specification.md`: MCP tools get no "model routing credentials or
private provider endpoints") one way or another. Ben chose direct Ollama.
This narrows the 2026-10-08 rejection of "clients calling Ollama directly" for
this tool only.

Chosen: the tool calls Ollama on a loopback address, holds no key, refuses any
other host and any `:cloud` model, and re-implements the gateway's
no-silent-fallback rule itself. The MCP rule is narrowed to: an MCP tool may call
loopback Ollama, and never receives a gateway, provider or cloud credential.

Rejected: calling the gateway with its master key (opens every model route to a
tool, which is what the rule forbids); a restricted gateway key for the tool alone
(LiteLLM's scoped keys are expected to need a database the compose stack does not
run — not verified, and it would grow the stack for one consumer).

Accepted cost: the tool's requests miss the gateway's alias names and request
logging, and Ollama has no authentication of its own — any local process can
already call it, so the tool adds no new exposure.

Reversibility: cheap — the tool is opt-in, and the narrowed rule reverts with it.

### 2026-12-10 — Local model as a tool, not as a model router

Context: Ben wants some requests in a Claude Code session to go to a local Qwen
model, mixed with Sonnet in the same session.

Chosen: Sonnet stays the session model and calls an opt-in MCP tool that sends
self-contained text work to the local model and returns labelled, untrusted text.
Contract: `design/local-model-tool.md`.

Rejected:
- Pointing `ANTHROPIC_BASE_URL` at the LiteLLM gateway and mapping some model
  aliases to Qwen: one base URL carries every request in the session; Anthropic
  does not support routing Claude Code to non-Claude models through a gateway;
  it disables Remote Control; the subscription token passes through the proxy;
  and Docker becomes a single point of failure for every session.
- A per-subagent local model: Claude Code has no per-subagent base URL, so this
  reduces to the router above.
- A "Claude (local)" provider in SkyNetHR: possible per session, but cannot mix
  within one session, and hosting or routing models is a SkyNetHR non-goal.

Reversibility: cheap — nothing in the default setup changes.

### 2026-10-30 — Node/TypeScript AI settings engine

Context: Ben explicitly requested removal of the AI settings Python dependency
and implementation in Node/TypeScript, following the repository's Node tooling.
This supersedes the runtime choice in the earlier S1 decision below.

Chosen: Node 22.18 or later runs erasable TypeScript directly, with `node:test`
acceptance tests and a separate TypeScript typecheck. Pin `@ltd/j-toml` for full
TOML 1.0 validation and `lossless-json` for duplicate rejection and unowned number
precision. Keep the PowerShell entry point, lexical TOML edits, before/after
semantic verification, bounded retries, sandbox and rollback semantics. Use a
small PowerShell/.NET Windows ACL adapter before writing staging contents.
Install the lockfile with npm ci; no package lifecycle scripts are needed.

Rejected: retaining the Python engine or tests; a PowerShell engine rewrite
(superseded by Ben's Node/TypeScript instruction); a bounded TOML subset or whole
file TOML serialization; ordinary JSON.parse for unowned numbers (can round them).

Reversibility: cheap — the optional engine and its dependencies remain isolated
under setup-llm; no app profile or machine installation is changed.

### 2026-10-30 — Fixture-only AI preferences and full TOML validation

Context: Ben accepted S1 after reviewing preference ownership, removal semantics,
concurrent writes and recovery limitations, and restricted implementation to
temporary profiles. The original design files contain no AI settings contract.

Chosen: add the accepted S1 contract linked from 20-contract.md. Require an
explicit sandbox for both the PowerShell wrapper and Python engine. Use Python
3.11–3.14 standard-library json and tomllib, with a lexical span scanner for
TOML edits and full before/after semantic verification. Python 3.15 expands
tomllib to TOML 1.1 and is refused until that contract is reconsidered.
Python JSON object parsing replaces the proposed ConvertFrom-Json implementation
detail while retaining case-sensitive unowned values and rejecting duplicates.
No third-party package installation. Existing Python sidecars provide a repo
precedent. The small skill stays in this repository, uninstalled.

Rejected: reusing the MCP auditor's bounded TOML subset for writes (not a full
validator); first-bracket-line scanning (strings can contain fake headers);
rewriting whole TOML files (destroys unrelated formatting); adding TOMLKit
(unneeded third-party dependency); live root defaults or silently enabling a
schedule (outside current authorization); claiming fingerprint checks are a
transaction (rename has no compare-and-swap precondition).

Reversibility: remove this optional command, fixtures, skill and workflow.
No existing setup path, app profile or chezmoi configuration changes.

### 2026-10-28 — Explicit, read-only hook registration audit

Context: the ECC reassessment identified value in spotting repeated registrations
without importing its hook runtime or duplicating AgentKit and SkyNetHR ownership.

Chosen: an opt-in local data reader with an explicit host and a conservative command
subset. Compare exact supported registrations, including optional-field presence;
never infer shell equivalence or effective host loading. Unknown fields remain
unverified. Redact commands, matchers, paths and descriptive strings without
publishing reversible fingerprints. See the linked contract in `20-contract.md`.

Rejected: installing ECC; executing candidate hooks; scanning user profiles;
automatically rewriting registrations; claiming identical presence proves double
execution; adding runtime monitoring or permission-policy enforcement here.

Reversibility: cheap — remove the optional auditor and its CI; no host configuration
or existing setup/doctor path is changed.

### 2026-10-28 — Validate Codex metadata without filtering disabled dependencies

Context: ordinary enablement and timeout metadata currently obscures otherwise recognizable direct dependency selectors in the optional MCP audit.

Chosen: validate a bounded set of metadata in the shared classifier, independently of enablement. Reject malformed metadata and conflicting startup aliases without copying their values into reports. Keep unknown launch options unverified and preserve the report schema and read-only boundary.

Rejected: skipping disabled entries, which hides mutable dependencies that can later be enabled; ignoring every extra field, which could promote an unsupported launch shape to exact; inferring precedence between startup aliases, which would bind the static auditor to a client-specific resolution rule.

Reversibility: cheap — remove the metadata allowance; launch parsing and host configuration remain independent.

### 2026-10-28 — Bounded native Codex TOML input for the read-only MCP auditor

Context: the existing MCP dependency audit accepts JSON/JSONC, leaving native Codex configuration unverified even when it describes the same direct launch selectors.

Chosen: parse an explicit, bounded TOML 1.0 subset locally in PowerShell and normalize `mcp_servers` into the existing classifier. Unsupported syntax anywhere rejects the whole input. Keep the existing report schema, exit codes, redaction and no-execution/no-network boundary; no parser or runtime dependency is installed.

Rejected: regex extraction of MCP sections, which can overlook later conflicting definitions or malformed unrelated content; invoking Codex exports, which crosses the read-only data boundary; requiring Python or downloading a general TOML library, which adds a runtime or supply-chain dependency to the optional standalone audit. Full TOML coverage can be considered separately if real configurations require it.

Reversibility: cheap — the adapter is isolated from the existing JSON parser and selector classification.

### 2026-10-27 — Thin opt-in VS Code conversation entry points (#58)

Context: merged AgentKit branching, reviewed memory and native outbox helpers own
conversation semantics; Workspace capability evidence does not establish an editor API.

Chosen: manual process tasks with explicit private selections in the task environment,
installed helper argv dispatch, and private result/packet files beside each request.
Review, selected candidate storage and acceptance stay separate. Native selection uses
AgentKit's existing capability contract and outbox; Workspace adds no host transport.
Node is already required by the installed helpers; no package dependency is added.

Rejected: shell interpolation or private paths in editor command lines/terminal output;
copying source, revision or memory rules into Workspace; inferred extension commands;
automatic configuration, graph ingestion or another memory store.

Reversibility: remove the additive tasks/wrapper/tests; existing provisioning and the
canonical private archive remain independent.

---
### 2026-10-27 — Selected Graphify projection, with persistent exclusions (#57)

Context: AgentKit #495–#497 own portable branch capture, reviewed memory extraction
and host dispatch. Workspace #56 verified Graphify 0.9.91, but tracked files bypass
gitignore discovery filtering and a live context-graph owner remains unknown.

Decision: use the installed Graphify Python validator/build/export APIs through an
opt-in PowerShell entry point. Read only an explicit strict selection, never a branch
archive. Carry stable IDs, source revisions, attribution and corpus/schema provenance.
Persist selected state, revision high-water hashes and exclusion tombstones separately
from disposable graph output. Invalidate owned derivatives on correction/removal or
failed rebuild; intentional restoration needs a higher selection revision and explicit
restore IDs. Use synthetic fixtures and an actual installed Graphify path smoke.

Rejected: broad Notes ingestion protected only by gitignore; automatic extraction of
branch manifests containing prompt material; a new graph database; using historical
design state as a live graph API; automatic memory synchronization or enabling an
unconfigured store. MemoryKit remains AgentKit #496's configured reviewed authority.
No live context-graph adapter is claimed until its owner/schema is verified.

### 2026-10-27 — Opt-in conversation capability evidence (#56)

Context: AgentKit #495–#497 provide portable branching, reviewed MemoryKit extraction
and native host dispatch. Installers and registration do not establish runtime access.

Chosen: an opt-in read-only report alongside the workstation doctor, preserving default
JSON and required-profile exits. Execute only fixed version/registration probes; inspect
supplied Graphify source and extension declarations with hashes. Record host exposure
and smoke results as dated operator evidence. Keep live graph ownership and MemoryKit
namespace access unknown without evidence. Project host names into the existing #497
contract. Keep personal material in private Notes and graph adaptation in #57.

Rejected: opening MemoryKit merely to inspect status (can initialize history/sidecars),
assuming installer settings prove functional support, reviving historical AgentKit design
state as a graph API, or adding a database, dependency, installer or automatic capture.

Reversibility: remove the opt-in entry point/switch; default doctor behavior is unchanged.

---

### 2026-10-27 — Bound the MCP dependency audit to static direct selectors
Context: issue #54 needs visibility into mutable launch dependencies without changing registration, executing a server or claiming vulnerability coverage. Workspace's Windows memory launcher uses a tokenized cmd wrapper, so blanket shell rejection would obscure the known mutable selector.
Chosen: recognize that wrapper and a bounded argv grammar, parse explicit local JSON/JSONC as data, project only dependency identity, and leave ambiguity unverified. Keep the audit opt-in and separate from doctor/provisioning; the security guide owns invocation and interpretation.
Rejected: execute client exports or package resolution, because the review must not run untrusted configuration or contact a registry; accept arbitrary shell syntax, because static token guesses could create a false exact result; install an external scanner or ECC, because this pilot needs no runtime dependency; silently pin memory, because choosing a dependency version is a separate operator decision. Unsupported formats remain unverified rather than being inferred from another client's contract.
Reversibility: remove the optional entry point and its dedicated tests/workflow; no existing host or retention configuration is changed.

### 2026-10-08 — Serve Gemma 4 through Ollama behind the existing gateway
Context: the Local Inference Infrastructure plan targets Gemma 4 on Ollama, starting on an Intel Arc B580 workstation. ADR 0001 (`setup-llm/docs/decisions/0001-ai-cluster-mvp-architecture.md`) chose host-native llama.cpp SYCL behind a loopback LiteLLM gateway. Ollama's OpenAI-compatible endpoint routes on the model id, which llama-server ignores, and the versioned routes hard-coded llama.cpp ids.
Chosen:
- Ollama is an additional host-native backend, not a replacement. llama.cpp SYCL stays supported.
- Every local route reads its model id from `LOCAL_*_MODEL`. The defaults keep the llama.cpp ids, so existing `.env` files behave exactly as before.
- One new alias, `fast`, with its own base URL. The existing alias names are unchanged.
- No `reasoning` or `large` alias yet: `gemma4:31b` would need CPU offload on 12 GB and has not been measured.
- The Phase 1 proof is `Test-OllamaRuntime.ps1`. `Test-HardwareSmoke.ps1` delegates to it. It never pulls a model, refuses non-loopback URLs and cloud models, and stores no prompt or response text.
- Ollama itself is a host install the operator performs. No package dependency is added to this repository.
Rejected:
- Replacing llama.cpp with Ollama outright: it would discard the SYCL path ADR 0001 chose, while Ollama on Arc is still unmeasured here.
- A separate set of Ollama-specific aliases (`ollama-coding`, …): clients would have to name a runtime, which breaks the alias contract.
- Clients calling Ollama directly: Ollama has no authentication, and the gateway's no-silent-fallback and redaction controls would be bypassed.
- Pulling models from the check script: downloads stay explicit operator actions, as for llama.cpp models.
Reversibility: cheap. Unsetting the `LOCAL_*_MODEL` overrides restores the llama.cpp routes, and `fast` is additive.

### 2026-10-06 — Remove the per-repository SessionEnd cost hook
Context: `.claude/settings.json` ran `pwsh … tools/Measure-Session.ps1` on `SessionEnd`, but that script no longer exists — it left this repository when the kit moved to a single home install, and the kit later ported it to Node as `measure-session.ts` — so the hook failed at the end of every session. The kit's setup installs one global `SessionEnd` hook in `~/.claude/settings.json` that logs every project.
Chosen: remove this repository's `hooks.SessionEnd` entry, in the AgentKit sync to `v2026.10.06.1`. Nothing else in `settings.json` changes.
Rejected: point it at `measure-session.ts` — the global hook already runs that script, so every session would be logged twice; leave it — it keeps failing at every session end.

### 2026-08-23 — Re-install: sync cores/tools to kit HEAD `9911712`, catch `AGENTS.md` up
Context: a re-install from `SubZeroDev.AgentKit` (kit HEAD `9911712619cd3e6522d015158edf702371a5971c`), reconciling this repository, which was last synced at `syncedCommit` `80a19bdd25d715248ba40fdad93eddd2e2538984` (2026-08-20, PR #36, already merged to `main`). `.claude/kit.json`'s `commit` field was still `6bdd8dcc` — the 2026-08-13 install's own record — never advanced to `80a19bd`, evidently missed by that pass.
Chosen:
- `.claude/commands/{done,install-all,kit-help,kit-sync}.md`, `install-code-review-agent.md` (new) — taken outright via `tools/Sync-Kit.ps1`, no reconciliation; cores are the kit's.
- `tools/{Read-DesignState,Test-CIWorkflow,Test-DesignState,Update-DesignProjection}.Tests.ps1`, `tools/Invoke-CodexCommand.ps1` (new) — same, taken outright.
- `AGENTS.md` — hand-reconciled four spots stale since the 2026-08-13 merge: added the `/install-code-review-agent` routing row; widened the *External writes* carve-out to name `/install`/`/kit-sync` opening PRs (and `/install-all`'s deliberate exclusion); added the new *Marked regions* section; updated the agent-block bullet to reference it instead of restating the marker form inline. None competed with the target's own `Project identity` section or any target-authored rule — this was the kit's rule content advancing past what the target had merged, not a value conflict.
- `.github/ISSUE_TEMPLATE/bug.md` — left untouched. The kit's wording changed, but the target already has its own template; `INSTALL.md` phase 1 stops on divergence here rather than reconciling.
- `.claude/kit.json` — `commit` advances to `9911712619cd3e6522d015158edf702371a5971c`, `installed` to `2026-08-23`, `syncedCommit` left as `Sync-Kit.ps1` wrote it.
Rejected:
- Leaving `AGENTS.md`'s four gaps unmerged — the alternative was to defer them to a later install, which is exactly the drift the 2026-08-13 entry's own missed `commit` bump shows compounds silently.
- Overwriting `.github/ISSUE_TEMPLATE/bug.md` with the kit's newer wording — rejected per `INSTALL.md`'s explicit rule: a target with its own template has its own triage process, and silent replacement changes how every future issue is filed.
Reversibility: cheap — each file change here is independently revertible; the `AGENTS.md` edits are additive except the one routing-row relocation, which is cosmetic (table order only).

### 2026-08-13 — Install `design/`, the `codex/PROFILES.md` seed, and the `Measure-Session.ps1` hooks
Context: an interactive `/install` from SubZeroDev.AgentKit (kit commit `6bdd8dcc347bb3c09a746bb27a204e7fbb205d49`) reconciling this repository, which already carried the kit's command cores, `agent.md`, and `AGENTS.md`/`CLAUDE.md` from an earlier unattended `/install-all` run (kit commit `9b8313cd67cbfbf38c95d105b7f35fffe341532d`, 2026-08-04) that left several named forks unresolved because an unattended pass cannot decide them.
Chosen:
- `design/` — install the `templates/design/` seed at the repository root. Neither occupied nor shadowed by an existing `plans/`/`adr/`/`decisions/`/`rfc/` directory, and `AGENTS.md`'s precedence list was already referencing files that did not exist.
- `codex/PROFILES.md` — install it now, ahead of direct evidence (no `.codex/` directory or profile reference in this repository), on explicit request.
- `.claude/settings.json` — create it containing only `hooks.SessionEnd` and `hooks.UserPromptSubmit`, both calling `tools/Measure-Session.ps1` (`-Hook` / `-Watch`). `pwsh` confirmed on `PATH`; no prior hook on either event to collide with; no other `settings.json` key touched.
- `AGENTS.md` — reconcile the stale 2026-08-04 content up to kit HEAD (Vendor model aliases, Third-party text, The design freeze, work-start/session-boundary banners, and the rewritten `Tracking work`/`Git and delivery` delegation language), preserving the target's `Project identity` section verbatim. Its `Why it is installed this way` section is superseded by this entry and removed, since `design/` is now this repository's canonical decision log.
Rejected:
- Leaving `design/` out again — the alternative was to keep the precedence list aspirational indefinitely, which is what the 2026-08-04 run's own unresolved-fork note flagged as needing a decision.
- Skipping `codex/PROFILES.md` pending evidence — the alternative was to wait for a `.codex/` directory or profile reference to appear before installing, deferring a cheap, reversible file for no operational reason once explicitly requested.
- Leaving the hooks unwritten — the alternative was to keep deferring `Measure-Session.ps1`'s SessionEnd/UserPromptSubmit wiring indefinitely; nothing blocked it once `pwsh` was confirmed present and both hook slots were confirmed empty.
- Keeping `AGENTS.md`'s decision history inline under `Why it is installed this way` — the alternative duplicates this file once `design/` exists, which `AGENTS.md`'s own *Single ownership* rule forbids.
Reversibility: cheap — `design/`, `codex/PROFILES.md`, and the hooks in `.claude/settings.json` are each independently deletable without touching the rest of the install.

### 2026-08-04 — First install via unattended `/install-all`, three forks left unresolved
Context: `SubZeroDev.AgentKit` installed unattended (`/install-all`) at kit commit `9b8313cd67cbfbf38c95d105b7f35fffe341532d`, into a repository with neither `AGENTS.md` nor `CLAUDE.md` and no prior kit install.
Chosen:
- `AGENTS.md`/`CLAUDE.md` direction — the kit's default arrangement: `AGENTS.md` holds the contract, `CLAUDE.md` becomes a pointer. Install-time additions limited to a `Project identity` section sourced from `README.md`; the rest of `AGENTS.md` is the kit's contract verbatim.
- `agent.md` — install the kit's full seed unpruned; pruning requires proposing deletions and waiting for sign-off, which an unattended run cannot do.
- `.claude/commands/`, `.github/ISSUE_TEMPLATE/`, `tools/Measure-Session.ps1` — install as-is; no name collisions, no path rewrite needed since `design/` was not relocated.
Rejected (left open, not decided):
- `design/` — not created; an unattended run cannot resolve this named fork on its own authority. Resolved above, 2026-08-13.
- `codex/PROFILES.md` — skipped per `INSTALL.md`'s default (no `.codex/` evidence in this repository's own agent workflow, as distinct from the projects it scaffolds *for* Codex). Reversed above, 2026-08-13.
- `SessionEnd`/`UserPromptSubmit` hooks — not written; `INSTALL.md` requires proposing the exact JSON and waiting, unconditionally, which an unattended run does not do regardless of `pwsh` availability. Resolved above, 2026-08-13.
Reversibility: cheap.

---
