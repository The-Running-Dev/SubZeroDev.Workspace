# Gateway access from BSTYLE

Status: brief answered by Ben on 2026-12-15 except for two open items below;
not designed and not sliced. Scope came from
[local-ai-proposals.md § P6](local-ai-proposals.md#p6--bstylebeast-through-the-authenticated-gateway)
and issue #101. Every line below is labelled: unlabelled text is stated in
#101 or § P6, `Ben:` is his answer on 2026-12-15, `Assumed:` is inferred and
needs his confirmation, `Open:` needs his answer before `/design`.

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
- Ben: BSTYLE has a fixed or reserved address.
- `Assumed:` the master key in `ai-cluster/.env` never leaves BEAST and is
  never one of the per-client keys.
- `Assumed:` the gateway and Open WebUI stay reachable on loopback for BEAST's
  own clients, as today.
- `Assumed:` BSTYLE's requests and BEAST's local work share the same models, so
  a long request from BSTYLE can delay local work. Whether that needs a limit
  is for `/design`, not this brief.

## Open

- `Open:` BSTYLE's address. Ben will check it. The firewall rule cannot be
  written without it.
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
