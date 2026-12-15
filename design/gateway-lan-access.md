# Gateway access from BSTYLE

Status: brief drafted on 2026-12-15 for issue #101; not yet answered by Ben,
not designed and not sliced. Scope came from
[local-ai-proposals.md § P6](local-ai-proposals.md#p6--bstylebeast-through-the-authenticated-gateway).
Every line below is labelled: unlabelled text is stated in #101 or § P6,
`Assumed:` is inferred and needs Ben's confirmation, `Open:` needs Ben's
answer before `/design`.

**Nothing in this file authorises a change to BEAST.** Opening the gateway to
the LAN, adding a firewall rule and issuing keys are a permanent workstation
configuration change, and Ben approves the network change before it is made
(§ P6, *Needs*).

## Brief

**Problem.** Someone on BSTYLE cannot use the models running on BEAST. The
gateway, Open WebUI and Ollama all listen on loopback only, so another machine
has no authenticated way in. The MCP tool's loopback-only path does not reach
other machines, by design, and stays that way.

**What happens instead today.** `Open:` what, if anything, BSTYLE uses now in
place of BEAST's models (a commercial model, a model on BSTYLE itself, or
nothing), and what that costs.

**Who and where.** A user on BSTYLE, reaching the gateway on BEAST over the
local network only. BEAST is Windows 11 with the Intel Arc B580; the gateway
is the LiteLLM service of the AI cluster compose stack.
- `Open:` who that user is: Ben alone, or someone else as well. The answer
  sets how many keys exist and who holds them.
- `Open:` which clients on BSTYLE make the calls (an editor, a CLI, Claude
  Code, scripts). The answer sets how a key is stored on BSTYLE.

**Lifespan.** `Open:` maintained, or a trial that is removed afterwards.
`Assumed:` maintained, since § P6 calls it a permanent configuration change.

**Done when** (from #101):
- The gateway is reachable on the LAN only, with a scoped key per client.
- A firewall rule limits access to BSTYLE, and Ollama stays on loopback.
- A security review records what a stolen key could do and how a key is
  revoked.
- Ben approved the network change before it was made.

**Narrowest useful version.** `Assumed:` one key, for one client on BSTYLE,
able to call the local aliases only; a working request from BSTYLE is the
first proof.

## Non-goals

Stated (§ P6, *Out of scope*):
- Changing the MCP tool.
- Exposing Ollama directly.
- Any internet exposure.

`Assumed:` (inferred, not stated; each needs Ben's confirmation):
- Machines other than BSTYLE. The firewall rule names BSTYLE only.
- Exposing Open WebUI on the LAN. #101 names the gateway, not the web UI.
- Commercial-model routes through the LAN key. The proposals' cross-cutting
  rule already forbids silent fallback to a commercial model; this goes
  further and keeps any commercial route out of the key's reach.
- Making the gateway required. The proposals' cross-cutting rule says no
  component needs the gateway to work, and the loopback path stays the default.

## Assumptions and open questions

- `Open:` **which aliases a BSTYLE key may call.** The gateway serves
  `coding`, `general`, `vision`, `multimodal`, `fast` and `embeddings`
  (`setup-llm/ai-cluster/config/litellm.yaml`). All of them, or a named subset.
- `Open:` **whether a key expires**, or lives until it is revoked.
- `Open:` **how BSTYLE is identified to the firewall.** A rule limited to
  BSTYLE needs an address that does not change; whether BSTYLE has a fixed
  address or a DHCP reservation is not recorded anywhere in this repository.
- `Open:` **whether traffic on the LAN must be encrypted.** The brief says
  LAN only and says nothing about transport; a key sent in clear text can be
  read by anything else on the same network.
- `Open:` **which network the rule applies on.** Whether BEAST's LAN is
  marked private in Windows, and whether the rule must also hold if BEAST
  joins a different network.
- `Open:` **who revokes a key, and how fast** it must stop working.
- `Assumed:` the master key in `ai-cluster/.env` never leaves BEAST and is
  never one of the per-client keys.
- `Assumed:` the gateway stays reachable on loopback for BEAST's own clients
  (Open WebUI, local tools), as today.
- `Assumed:` BEAST's requests and BSTYLE's share the same models, so a long
  request from BSTYLE can delay local work. Whether that needs a limit is for
  `/design`, not this brief.

Known before design, not a requirement: the 2026-12-10 decision on the MCP
tool rejected a restricted gateway key partly because LiteLLM's scoped keys
are "expected to need a database the compose stack does not run — not
verified" ([90-decisions.md](90-decisions.md)). A scoped key per client is
stated here, so `/design` has to verify that and, if it holds, record the new
dependency with its rejected alternatives.
