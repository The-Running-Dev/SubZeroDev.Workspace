<#
.SYNOPSIS
Opt-in setup for the Local AI Compute Cluster.
.DESCRIPTION
-Ollama runs the whole local setup: installs Ollama (winget or Homebrew), writes
.env secrets and the Ollama routes, pulls the routed models (many gigabytes),
verifies them, and starts the gateway and Open WebUI. Preview with -WhatIf.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [switch]$Ollama,
    [switch]$InitializeEnv,
    [switch]$InitializeLocalInferenceConfig,
    [switch]$RunHeadlessConfigTest,
    [switch]$RunDoctor
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$clusterRoot = Join-Path $repoRoot 'ai-cluster'
$composeFile = Join-Path $clusterRoot 'compose.yaml'
$envExample = Join-Path $clusterRoot '.env.example'
$envFile = Join-Path $clusterRoot '.env'
$localInferenceExample = Join-Path $clusterRoot 'config/local-inference.example.json'
$localInferenceConfig = Join-Path $clusterRoot 'config/local-inference.json'
$doctorScript = Join-Path $PSScriptRoot 'doctor-ai-cluster.ps1'
$testScript = Join-Path $clusterRoot 'scripts/Test-AiCluster.ps1'

if (-not (Test-Path -LiteralPath $composeFile -PathType Leaf)) {
    throw "AI cluster compose file was not found: $composeFile"
}
if (-not (Test-Path -LiteralPath $envExample -PathType Leaf)) {
    throw "AI cluster .env example was not found: $envExample"
}
if (-not (Test-Path -LiteralPath $localInferenceExample -PathType Leaf)) {
    throw "AI cluster local inference template was not found: $localInferenceExample"
}

Write-Host 'Preparing Local AI Compute Cluster (opt-in).' -ForegroundColor Cyan
if ($Ollama) {
    Write-Host '-Ollama installs Ollama if needed and downloads models (many gigabytes).'
}
else {
    Write-Host 'Without -Ollama this entry point does not download models or modify default workstation setup.'
}

if ($InitializeEnv) {
    if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
        if ($PSCmdlet.ShouldProcess($envFile, 'Create from .env.example')) {
            Copy-Item -LiteralPath $envExample -Destination $envFile -Force
            Write-Host "[OK] Created $envFile from .env.example" -ForegroundColor Green
        }
    }
    else {
        Write-Host "[INFO] $envFile already exists; leaving it unchanged." -ForegroundColor Yellow
    }
}

if ($InitializeLocalInferenceConfig) {
    if (-not (Test-Path -LiteralPath $localInferenceConfig -PathType Leaf)) {
        if ($PSCmdlet.ShouldProcess($localInferenceConfig, 'Create from local-inference.example.json')) {
            Copy-Item -LiteralPath $localInferenceExample -Destination $localInferenceConfig -Force
            Write-Host "[OK] Created $localInferenceConfig from template" -ForegroundColor Green
        }
    }
    else {
        Write-Host "[INFO] $localInferenceConfig already exists; leaving it unchanged." -ForegroundColor Yellow
    }
}

if ($RunHeadlessConfigTest) {
    if ($WhatIfPreference) {
        Write-Host '[INFO] Skipping RunHeadlessConfigTest during -WhatIf preview.' -ForegroundColor Yellow
        Write-Host '[INFO] Re-run without -WhatIf to execute Test-AiCluster.' -ForegroundColor Yellow
    }

    if (-not $WhatIfPreference) {
    if (-not (Test-Path -LiteralPath $testScript -PathType Leaf)) {
        throw "Missing validation script: $testScript"
    }

    & $testScript
    if ($LASTEXITCODE -ne 0) {
        throw 'Test-AiCluster failed.'
    }
    }
}

function Test-OllamaServer {
    try { $null = Invoke-RestMethod -Uri "$ollamaUrl/api/version" -TimeoutSec 3; return $true }
    catch { return $false }
}

function Install-OllamaRuntime {
    if (Get-Command ollama -ErrorAction SilentlyContinue) {
        Write-Host '[OK] Ollama is installed.' -ForegroundColor Green
        return
    }

    if ($IsWindows) {
        $installer = 'winget'
        $arguments = @('install', '--id', 'Ollama.Ollama', '--exact', '--accept-package-agreements', '--accept-source-agreements')
    }
    elseif ($IsMacOS) {
        $installer = 'brew'
        $arguments = @('install', 'ollama')
    }
    else {
        throw 'Ollama is not installed. Install it from https://ollama.com/download/linux, then rerun with -Ollama.'
    }

    if (-not $PSCmdlet.ShouldProcess('Ollama', "Install with $installer")) { return }
    if (-not (Get-Command $installer -ErrorAction SilentlyContinue)) {
        throw "$installer was not found. Install Ollama manually, then rerun with -Ollama."
    }

    & $installer @arguments
    if ($LASTEXITCODE -ne 0) { throw "$installer failed to install Ollama (exit $LASTEXITCODE)." }

    if ($IsWindows) {
        # The installer changes PATH for new processes only.
        $env:Path = @($env:Path, [Environment]::GetEnvironmentVariable('Path', 'Machine'), [Environment]::GetEnvironmentVariable('Path', 'User'), (Join-Path $env:LOCALAPPDATA 'Programs\Ollama')) -join ';'
    }
    if (-not (Get-Command ollama -ErrorAction SilentlyContinue)) {
        throw 'Ollama was installed but the ollama command is not on PATH. Open a new terminal and rerun.'
    }
}

function Start-OllamaRuntime {
    if (Test-OllamaServer) {
        Write-Host "[OK] Ollama is serving at $ollamaUrl." -ForegroundColor Green
        return
    }
    if (-not $PSCmdlet.ShouldProcess($ollamaUrl, 'Start ollama serve')) { return }

    $startArgs = @{ FilePath = 'ollama'; ArgumentList = 'serve' }
    if ($IsWindows) { $startArgs.WindowStyle = 'Hidden' }
    Start-Process @startArgs

    $deadline = (Get-Date).AddSeconds(60)
    while (-not (Test-OllamaServer)) {
        if ((Get-Date) -ge $deadline) { throw "Ollama did not answer at $ollamaUrl within 60 seconds." }
        Start-Sleep -Seconds 1
    }
    Write-Host "[OK] Ollama is serving at $ollamaUrl." -ForegroundColor Green
}

function Invoke-OllamaSetup {
    . (Join-Path $clusterRoot 'scripts/OllamaProbe.ps1')
    . (Join-Path $clusterRoot 'scripts/OllamaSetup.ps1')
    . (Join-Path $clusterRoot 'scripts/ComposeEnv.ps1')

    # OLLAMA_HOST is honoured only on loopback: Ollama has no authentication.
    $script:ollamaUrl = Get-OllamaBaseUrl -Setting $env:OLLAMA_HOST
    if (-not (Test-LoopbackUrl -Url $ollamaUrl)) {
        throw "OLLAMA_HOST is '$env:OLLAMA_HOST', which is not loopback. Unset it or set it to 127.0.0.1."
    }
    $port = ([Uri]$ollamaUrl).Port

    # Fail before any large download when the gateway could not be started anyway.
    if (-not $WhatIfPreference) {
        if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { throw 'Docker CLI not found. Install Docker, then rerun with -Ollama.' }
        $null = docker info 2>&1
        if ($LASTEXITCODE -ne 0) { throw 'Docker engine is not reachable. Start Docker, then rerun with -Ollama.' }
    }

    Install-OllamaRuntime
    Start-OllamaRuntime

    $exampleLines = @(Get-Content -LiteralPath $envExample)
    $envExists = Test-Path -LiteralPath $envFile -PathType Leaf
    $currentLines = if ($envExists) { @(Get-Content -LiteralPath $envFile) } else { $exampleLines }
    # Compose reads .env here, so even a preview needs the Docker CLI.
    if ($WhatIfPreference -and -not (Get-Command docker -ErrorAction SilentlyContinue)) {
        Write-Host '[INFO] -WhatIf: Docker CLI not found, so .env is not read and no route changes are previewed.' -ForegroundColor Yellow
        return
    }
    $update = Update-ClusterEnv -Lines $currentLines -ExampleLines $exampleLines -Port $port -Current (Get-ComposeEnvMap -Lines $currentLines -FileOnly)
    foreach ($kept in $update.Kept) {
        Write-Host "[WARN] Keeping your own setting: $kept" -ForegroundColor Yellow
    }
    if (-not $envExists -or $update.Changed.Count -gt 0) {
        # Key names only: values are secrets.
        if ($PSCmdlet.ShouldProcess($envFile, "Set $($update.Changed -join ', ')")) {
            Set-Content -LiteralPath $envFile -Value $update.Lines -Encoding utf8NoBOM
            Write-Host "[OK] Wrote $envFile" -ForegroundColor Green
        }
    }
    else {
        Write-Host "[OK] $envFile is already configured." -ForegroundColor Green
    }

    $settings = Get-ComposeEnvMap -Lines $update.Lines
    $models = Get-OllamaRouteModels -Settings $settings -Port $port
    $installed = @()
    if (Test-OllamaServer) {
        $installed = @(Get-OllamaField (Invoke-RestMethod -Uri "$ollamaUrl/api/tags" -TimeoutSec 10) 'models')
    }
    foreach ($model in @($models.Chat) + @($models.Embeddings)) {
        if ($installed.Count -gt 0 -and $null -ne (Find-OllamaModel -Models $installed -Name $model)) {
            Write-Host "[OK] $model is already pulled." -ForegroundColor Green
            continue
        }
        if ($PSCmdlet.ShouldProcess($model, 'ollama pull')) {
            & ollama pull $model
            if ($LASTEXITCODE -ne 0) { throw "ollama pull $model failed (exit $LASTEXITCODE)." }
        }
    }

    if ($WhatIfPreference) {
        Write-Host '[INFO] -WhatIf: would verify the models, run the doctor, start the ui profile and probe the gateway.' -ForegroundColor Yellow
        return
    }

    Assert-OllamaImageRoute -ImageRoutes $models.Image -GetCapability { param($model) Get-OllamaModelCapability -BaseUrl $ollamaUrl -Model $model }

    foreach ($model in $models.Chat) {
        $check = Join-Path $clusterRoot 'scripts/Test-OllamaRuntime.ps1'
        & $check -Force -BaseUrl $ollamaUrl -Model $model
        if ($LASTEXITCODE -ne 0) {
            # The model runner can die once (GPU "device lost") and work on the next load.
            Write-Host "[WARN] Ollama runtime check failed for $model; retrying once." -ForegroundColor Yellow
            & $check -Force -BaseUrl $ollamaUrl -Model $model
        }
        if ($LASTEXITCODE -ne 0) { throw "Ollama runtime check failed twice for $model." }
    }

    & $doctorScript
    if ($LASTEXITCODE -ne 0) { throw 'doctor-ai-cluster reported errors.' }

    & docker compose --file $composeFile --profile ui up --detach --wait
    if ($LASTEXITCODE -ne 0) { throw "docker compose up failed (exit $LASTEXITCODE). See: docker compose --file `"$composeFile`" --profile ui logs" }

    $gatewayPort = if ($settings['GATEWAY_BIND_PORT']) { [int]$settings['GATEWAY_BIND_PORT'] } else { 4000 }
    $diagnostics = & (Join-Path $clusterRoot 'scripts/Get-AiClusterDiagnostics.ps1') -ProbeGateway -AsJson -GatewayPort $gatewayPort |
        Out-String | ConvertFrom-Json
    $probe = $diagnostics.gateway_probe
    if (-not $probe.PSObject.Properties['coding_route_probe'] -or -not $probe.coding_route_probe.PSObject.Properties['status']) {
        throw "Gateway probe failed: $($probe | ConvertTo-Json -Depth 6 -Compress)"
    }
    Write-Host '[OK] Gateway answered on the coding route.' -ForegroundColor Green

    if ($models.Embeddings.Count -gt 0) {
        $body = @{ model = 'embeddings'; input = 'setup probe' } | ConvertTo-Json
        $null = Invoke-RestMethod -Uri "http://127.0.0.1:$gatewayPort/v1/embeddings" -Method Post -Body $body -ContentType 'application/json' -Headers @{ Authorization = "Bearer $($settings['LITELLM_MASTER_KEY'])" } -TimeoutSec 120
        Write-Host '[OK] Gateway answered on the embeddings route.' -ForegroundColor Green
    }

    Write-Host "[OK] Gateway: http://127.0.0.1:$gatewayPort/v1 (bearer key: LITELLM_MASTER_KEY in $envFile)" -ForegroundColor Green
    Write-Host '[OK] Open WebUI: http://127.0.0.1:3001 (the first account you create is the admin)' -ForegroundColor Green
}

if ($Ollama) {
    Invoke-OllamaSetup
}

# -Ollama already runs the doctor.
if ($RunDoctor -and -not $Ollama) {
    if (-not (Test-Path -LiteralPath $doctorScript -PathType Leaf)) {
        throw "Missing doctor script: $doctorScript"
    }

    & $doctorScript
    if ($LASTEXITCODE -ne 0) {
        throw 'doctor-ai-cluster reported errors.'
    }
}

Write-Host '[OK] AI cluster setup entry point completed.' -ForegroundColor Green
