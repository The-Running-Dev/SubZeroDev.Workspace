# Local AI proposals outside LM1 — proposed

Status: proposed on 2026-12-11. P2 was built on 2026-12-14 as S10 to S13 under
its own contract, [local-command.md](local-command.md). P6 is accepted and
authorised under [gateway-lan-access.md](gateway-lan-access.md), including
Ben's 2026-12-16 filtering amendment. The other proposals are not accepted.
These are scoped separately so that none of them grows inside the
[local model tool](local-model-tool.md). Each needs its own brief, or story,
before it is sliced. Their issues are opened from `design/90-decisions.md`
`## Open`. None of the remaining proposals is authorised for implementation.

## Ownership

Who owns what, so that local inference does not spread into every component:

| Owner | Owns | Does not own |
|---|---|---|
| This workspace | Setup, configuration, the local model tool, diagnostics (`doctor-ai-cluster.ps1`), evaluation harnesses | Running models, session policy |
| Ollama / llama.cpp | Running models on the GPU | Routing, aliases, credentials |
| LiteLLM gateway | Aliases, authenticated access, no-silent-fallback routing | The MCP tool's path, which is loopback-direct |
| Claude Code | Commercial sessions; delegation to the local tool, approved per call | Choosing local models |
| Codex | Profiles that pass qualification (P4) | Anything not qualified |
| SkyNetHR | Sessions, permissions, runtime selection, escalation (P5) | Hosting or routing models (its own non-goal) |
| AgentKit | Task classification, conventions, session measurement (`measure-session.ts`) | Runtime configuration |
| OpenRouter | Optional remote models, only when chosen explicitly | Any fallback |

Two rules hold across all of them:
- **No component needs the gateway to work.** It is optional, though
  recommended for shared access.
- **Nothing falls back to a commercial model automatically.** A local
  failure is reported, and switching is a person's choice.

## P1 — Arc runtime stability

**Problem.** Vulkan device loss on the B580 under Ollama 0.40.21 happens
with both Qwen and Gemma, at 32K context. It happens under sustained load
([pilot evidence](evidence/2026-12-11-local-first-pilot.md)), and also on
short requests with small prompts: 29 losses in 28 minutes of the
[approval probe](evidence/2026-12-11-approval-probe.md). ADR 0001 chose
llama.cpp SYCL, and Ollama was added as a second backend on 2026-10-08
without a comparison on this card.

**Scope:**
- **Runtimes:** Ollama (Vulkan), llama.cpp with SYCL/oneAPI, and llama.cpp
  with Vulkan.
- **Model:** the same GGUF file and quantisation on every runtime.
- **Conditions:**
  - cold and warm starts;
  - 20 repeated identical requests;
  - 30 minutes of sustained load;
  - contexts of 8K, 16K and 32K;
  - switching between two models;
  - recovery after a device loss.
- **Driver:** the version is recorded, and changed only as a separate
  variable.

**Measures.**
- **Per request:** success, model failure or runtime failure. A retry that
  succeeds is recorded as a failure followed by a recovery.
- **Device losses:** counted from logs by timestamp.
- **Performance:** throughput and time to first token.
- **Recovery:** time to recover, and whether a manual restart was needed.

**Relates to:** #48, which runs the Ollama check once. This proposal compares
runtimes. It extends #48 rather than replacing it.

**Out of scope:**
- choosing the LM1 model (LM2);
- changing gateway routes;
- installing drivers without Ben's approval.

## P2 — Standalone local command

**Problem.** Some local work needs no Sonnet at all. Sending it through Claude
Code costs Sonnet tokens for the copy and the read-back, which LM3 measures.

**Scope:**
- **Command:** a PowerShell command, for example
  `git diff | Invoke-LocalAI -Task Review`.
- **Input:** standard input or a named file, with the same byte budgets,
  output-truncation rule, failure categories and local-only rules as
  `local_ask`.
- **Shared code:** one inference client module, used by both the command and
  the MCP server, so the rules exist once.

**Needs its own contract.** It reads files, which `local_ask` deliberately
does not, so it needs file rules of its own. It also runs without Claude
Code's approval prompt, so its output must not go anywhere automatically.

**Out of scope:** an agent loop, editing files, or calling Sonnet.

## P3 — Gateway alias independence

**Problem.** In `setup-llm/ai-cluster/config/litellm.yaml`, the `coding`,
`general`, `vision` and `multimodal` aliases all use one model setting and
one base URL. So pointing `coding` at a code model also changes `vision`,
which a code model may not support.

**Scope:**
- **Settings:** each alias gets its own model and base URL, defaulting to
  today's shared value, so nothing changes until someone sets one.
- **Checks:** the gateway contract test checks each alias separately.
- **Capability check:** a `vision` or `multimodal` alias that points at a
  model without image input fails, rather than answering without the image.

**Relates to:** #24 (vision and multimodal routing, capability matrix) and #49
(Gemma reasoning and large aliases).

**Out of scope:** the MCP tool, which does not use the gateway.

## P4 — Codex local profile qualification

**Problem.** `codex/PROFILES.md` defines `architect`, `author`, `builder` and
`quick`, all on OpenAI models, and no local profile. Codex can use an
OpenAI-compatible endpoint, but no local model has been shown to meet
Codex's needs: tool calls, patch format and long contexts. The pilot
suggests the local models here would fail them, though it measured Claude
Code, not Codex.

**Scope:**
- **Test:** a qualification test, using the pilot's fixed tasks with an
  acceptance check each.
- **Path:** through the authenticated gateway, never a direct Ollama
  address.
- **Bar:** a profile is published only if it passes a stated threshold.
  Otherwise the result is recorded and no profile is added.

**Out of scope:** making a local profile the default, or falling back to it.

## P5 — SkyNetHR local runtime integration

**Problem.** SkyNetHR owns sessions, permissions, runtime selection and
escalation. On 2026-12-10 a "Claude (local)" provider there was rejected for
the in-session mixing goal (decision log). A session that runs entirely
locally is still possible.

**Scope:**
- **Runtime:** a session-level choice of local runtime, through the gateway,
  with SkyNetHR's permission model unchanged.
- **Escalation:** moving to a commercial model is an explicit action that
  SkyNetHR records, never a fallback.
- **Evaluation:** this workspace supplies the qualification result (P4's
  method) as an input.

**Owned by SkyNetHR.** This proposal only records the interface this workspace
would provide. Writing to that repository is not part of it.

## P6 — BSTYLE→BEAST through the authenticated gateway

**Problem.** Another machine using BEAST's models has to go through the
gateway, with authentication. The MCP tool's loopback-only path does not
reach other machines, by design.

**Scope:**
- **Exposure:** the gateway is exposed on the LAN only, with a scoped key per
  client.
- **Network:** governed by [the LAN contract, L2 and L5](gateway-lan-access.md#invariants).
- **Endpoint:** Ollama itself stays on loopback.
- **Security review:** what a stolen key could do, and how a key is revoked.

**Out of scope:**
- changing the MCP tool;
- exposing Ollama directly;
- any internet exposure.

**Authorization and implementation contract:**
[gateway-lan-access.md](gateway-lan-access.md).
