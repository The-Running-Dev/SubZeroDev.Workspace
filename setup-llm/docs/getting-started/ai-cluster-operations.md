---
title: AI Cluster Operations
sidebar_position: 4
description: Operator setup, smoke testing, lifecycle, and troubleshooting for the Local AI Compute Cluster MVP.
---

## Scope and Defaults

The Local AI Compute Cluster is opt-in. Default workstation setup does not download model artifacts and does not auto-enable the AI cluster.

## One-Command Setup with Ollama

On Windows or macOS, with Docker running:

```powershell
pwsh -File setup-llm/scripts/setup-ai-cluster.ps1 -Ollama -WhatIf
```

```powershell
pwsh -File setup-llm/scripts/setup-ai-cluster.ps1 -Ollama
```

The first command previews. The second one:

1. installs Ollama (winget or brew) if it is missing, and starts it
2. creates `setup-llm/ai-cluster/.env`, generates the three secrets and applies the Ollama + Gemma 4 profile, including embeddings
3. pulls `gemma4:12b`, `gemma4:e4b` and `embeddinggemma` if they are missing (many gigabytes)
4. runs the runtime check for both chat models, retrying a failed check once with a warning, then the doctor
5. starts the compose `ui` profile (gateway on `127.0.0.1:4000`, Open WebUI on `127.0.0.1:3001`) and probes the gateway

It never prompts, and it keeps any `.env` value you have set yourself, so it is safe to run again. It refuses a non-loopback `OLLAMA_HOST` and cloud tags.

On Linux it does not install Ollama and stops if `ollama` is not found. A container may not reach an Ollama bound to loopback there.

## Manual Setup

Use these entry points for the llama.cpp path, or to set things up by hand:

Use these entry points:

```powershell
pwsh -File setup-llm/scripts/setup-ai-cluster.ps1 -InitializeEnv -InitializeLocalInferenceConfig
pwsh -File setup-llm/scripts/doctor-ai-cluster.ps1
```

## Prerequisites

- Docker Desktop (Windows/macOS) or Docker Engine (Linux)
- PowerShell
- Host-native `llama-server` binaries and model files for local SYCL workflows, or Ollama with pulled models ([Local Inference with Ollama and Gemma 4](../architecture/local-inference-ollama-gemma4.md))
- Runtime keys in `setup-llm/ai-cluster/.env`

## Model Acquisition and Integrity

For Ollama models, `-Ollama` pulls them; it runs only when you ask for it. For llama.cpp models, acquisition is manual:

1. Select model artifact sources and licenses.
2. Record model identity and hash in `setup-llm/ai-cluster/config/model-manifest.example.yaml` (or local derived manifest).
3. Configure local paths in `setup-llm/ai-cluster/config/local-inference.json` (copied from the example file).
4. Verify hashes before startup via `Start-LocalInference.ps1`.

Do not commit model binaries, local absolute model paths, or secrets.

## Configuration

Required local files:

- `setup-llm/ai-cluster/.env`
- `setup-llm/ai-cluster/config/local-inference.json`

Bootstrap from templates:

```powershell
Copy-Item setup-llm/ai-cluster/.env.example setup-llm/ai-cluster/.env
Copy-Item setup-llm/ai-cluster/config/local-inference.example.json setup-llm/ai-cluster/config/local-inference.json
```

## Startup and Smoke Test

1. Start host-native providers.

```powershell
pwsh -File setup-llm/ai-cluster/scripts/Start-LocalInference.ps1
```

1. Validate local provider status.

```powershell
pwsh -File setup-llm/ai-cluster/scripts/Get-LocalInferenceStatus.ps1
```

1. Run gateway/contract checks (GPU-independent deterministic backend tests).

```powershell
pwsh -File setup-llm/ai-cluster/scripts/Test-GatewayContract.ps1
pwsh -File setup-llm/ai-cluster/scripts/Test-EmbeddingsContract.ps1
pwsh -File setup-llm/ai-cluster/scripts/Test-ProviderReplacementAndFailure.ps1
```

1. On the GPU host, if a route points at Ollama, run the runtime check (it skips in CI).

```powershell
pwsh -File setup-llm/ai-cluster/scripts/Test-OllamaRuntime.ps1 -Force -Model gemma4:12b
```

1. Run doctor summary.

```powershell
pwsh -File setup-llm/scripts/doctor-ai-cluster.ps1 -RunContracts
```

## Opt in to LAN access on BEAST

Run the LAN operator from the checkout that owns the existing `ai-cluster`
Compose project. Set the six local alias routes to BEAST's native Ollama in
`.env` and create the first Open WebUI account while the UI is still on
loopback. LAN mode requires sign-in and disables sign-up.

```powershell
pwsh -File setup-llm/scripts/Invoke-AiClusterLan.ps1 -Action Enable -BeastAddress 192.168.1.50
pwsh -File setup-llm/scripts/Invoke-AiClusterLan.ps1 -Action Enable -BeastAddress 192.168.1.50 -Apply
```

The first command prints the plan. Applying it checks the local Ollama models,
starts the key database and services on loopback, and tests scoped inference
before opening the gateway and Open WebUI on the specified LAN address. The
default ports are 4000 for the OpenAI-compatible gateway and 3001 for Open WebUI.
Run `doctor-ai-cluster.ps1` to check the live bindings, database and UI posture.

Issue a separate key for each API client from the local operator terminal. Copy
the secret directly into the client's local credential store. List shows labels,
state and creation time. Revoke defaults to block. Use `-Revocation Delete` to
delete the key. Run issuance outside PowerShell transcription.

```powershell
pwsh -File setup-llm/scripts/Invoke-AiClusterLan.ps1 -Action Issue -Label bstyle
pwsh -File setup-llm/scripts/Invoke-AiClusterLan.ps1 -Action List
pwsh -File setup-llm/scripts/Invoke-AiClusterLan.ps1 -Action Revoke -Label bstyle
```

Use the gateway and WebUI over a trusted internal LAN. Both listeners use HTTP.
The gateway relies on scoped bearer keys, and Open WebUI uses its own login.

To roll back, run `-Action Disable -Apply`. Both LAN listeners stop before the
default loopback configuration is restored. The key database stops and its
volume is retained for a future enable operation. For immediate containment,
stop the gateway and Open WebUI containers in the owning Compose project.

## Shutdown

Stop host-native providers:

```powershell
pwsh -File setup-llm/ai-cluster/scripts/Stop-LocalInference.ps1
```

Contract scripts automatically perform `docker compose down --volumes --remove-orphans` for temporary projects.

## Upgrade and Backup

- Upgrade cluster scripts/configuration from source control first.
- Re-check local `.env` and `local-inference.json` for new keys/flags.
- Keep a local backup copy of:
  - `setup-llm/ai-cluster/.env`
  - `setup-llm/ai-cluster/config/local-inference.json`
  - any custom local manifests outside source control

## Retention and Deletion

- Runtime state/log paths: `setup-llm/ai-cluster/state` and `setup-llm/ai-cluster/logs`
- Compose validation/contract runs are ephemeral and cleaned up automatically.
- To fully reset local state:

```powershell
Remove-Item setup-llm/ai-cluster/state -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item setup-llm/ai-cluster/logs -Recurse -Force -ErrorAction SilentlyContinue
```

## Troubleshooting

- SYCL discovery failure: confirm Intel runtime/drivers and `llama-server` build compatibility.
- Out-of-device-memory: reduce model size, reduce context, or reduce GPU layers.
- Partial offload instability: adjust `default_gpu_layers` and context settings in local inference config.
- Gateway connectivity failure: run `Test-GatewayContract.ps1` and `Get-AiClusterDiagnostics.ps1 -ProbeGateway -AsJson`.
- Model hash mismatch: update local model artifact or expected hash in local config/manifest.
- Ollama model only partly in GPU memory (`placement` warning): use a smaller model or a smaller `-ContextTokens`.
- Ollama `loopback-binding` failure: `OLLAMA_HOST` is set to a non-loopback address; unset it or set it to `127.0.0.1`.
- Windows vs Linux profile caveat: host-native Windows SYCL is the verified path in this milestone; Linux `/dev/dri` container profile remains optional and environment-dependent.

## Security Boundary Notes

- Gateway bearer-key auth is separate from MCP authentication.
- MCP tool plane remains independently authenticated and least-privileged.
- Default profile avoids silent fallback to billable providers.
- Open WebUI runs with auth enabled, strict cookies, a required secret key, and persistent config disabled by default.
- The downgrade path for local-only experimentation is to set `WEBUI_AUTH=false` and restart the service; keep the port bound to `127.0.0.1` either way.
- The doctor checks that posture without changing anything: `open-webui-auth` and `open-webui-secret-key` read `.env` (warning when sign-in is off or the key is missing or a placeholder), `open-webui-compose-port` reads `compose.yaml` (error when the port is published on anything but loopback), and `open-webui-live-port`, `open-webui-live-auth` and `open-webui-live-health` read the running container (port is an error, sign-in off is a warning, unhealthy is an error). With the `ui` profile off or Docker unreachable, the live check is skipped.

## Follow-up Backlog Seeds

Recommended follow-up issue topics after this milestone:

- Vision/multimodal routing and contract extension
- Memory/RAG retention and retrieval boundary definition
- Additional MCP services with least-privilege profiles
- Open WebUI hardening and auth posture
- Monitoring stack expansion (metrics aggregation and dashboards)
- Autonomous orchestration workflow progression
