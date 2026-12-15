# Interface for SkyNetHR local sessions

Status: written on 2026-12-15 for issue #100. It records what this workspace
provides today and what it does not; nothing is built or changed by it. Scope
came from
[local-ai-proposals.md § P5](local-ai-proposals.md#p5--skynethr-local-runtime-integration).
SkyNetHR owns sessions, permissions, runtime selection and escalation, and
hosting or routing models is its own non-goal. **Nothing here is written to the
SkyNetHR repository.**

## What a SkyNetHR session can call

- **Endpoint.** The LiteLLM gateway of the AI cluster, an OpenAI-compatible
  API under `/v1`, with a bearer key. Open WebUI reaches it the same way
  (`OPENAI_API_BASE_URL` and `OPENAI_API_KEY` in
  [compose.yaml](../setup-llm/ai-cluster/compose.yaml)).
- **Aliases.** `coding`, `general`, `vision`, `multimodal`, `fast` and
  `embeddings`. Each takes its backend model from the environment, and a
  cloud-hosted model tag is never a valid value
  ([contract](../setup-llm/docs/architecture/ai-cluster-mvp-contract.md)).
- **Where it listens today.** `127.0.0.1` on BEAST, on `GATEWAY_BIND_PORT`
  (4000 unless changed). Only a process on BEAST can reach it, and the only
  key that exists is the gateway's master key. A session on another machine
  has no way in until [gateway-lan-access.md](gateway-lan-access.md) (#101) is
  approved and built; it is designed but neither approved nor built.
- **Failures.** An unavailable backend, a timeout and an auth or config error
  each return an explicit error with a stable shape, and the gateway never
  reroutes to another model. Any fallback that is turned on must emit
  route and fallback metadata (same contract).

The tool path is separate: `local_ask` and `Invoke-LocalAI` call Ollama on
loopback directly and hold no gateway key
([local-model-tool.md](local-model-tool.md),
[local-command.md](local-command.md)). A SkyNetHR session does not use them.

## The qualification result

There is no qualified local model, so there is no default for a session to
start with. As of 2026-12-15:

- **GPU.** No runtime qualifies on BEAST's Arc B580 on driver 32.0.101.9261:
  Ollama, llama.cpp Vulkan and llama.cpp SYCL each fail on device loss, hangs
  or repeats ([decision log](90-decisions.md), entries of 2026-12-11 to
  2026-12-13).
- **CPU.** LM2 measured `qwen3.5:9b`, `gemma4:12b` and `gemma4:e4b` and none
  meets the 70 % correctness threshold; it names no default model
  ([evidence](evidence/2026-12-13-lm2-cpu.md), decision of 2026-12-14).
- **Codex.** No local profile exists and none has been tested; P4's
  qualification has not run (#99).
- **Claude Code.** Routing Claude Code to a non-Claude model through the
  gateway was rejected on 2026-12-10, and a "Claude (local)" provider cannot
  mix models within one session (decision log).

The result lives in those decision-log entries and evidence files. No
machine-readable form exists, and none is promised here. A later qualification
adds an entry to the decision log; SkyNetHR reads it from there.

## Moving to a commercial model

This workspace's side of the rule:
- Nothing here switches a session to a commercial model. A local failure is
  reported, and switching is a person's choice
  ([local-ai-proposals.md](local-ai-proposals.md), cross-cutting rules).
- The gateway serves local aliases only and does not reroute.

SkyNetHR's side, which this workspace does not implement: the switch is an
explicit action the user takes, and SkyNetHR records it. What it records and
where is SkyNetHR's decision.

## What this workspace does not provide

- A default local model, a Codex profile or any session-level runtime choice.
- Access from another machine (#101), per-client keys, or any network change.
- Changes to the SkyNetHR repository, or SkyNetHR's permission model.
