[CmdletBinding()]
param(
    [switch]$RunContracts,
    [switch]$RunHardwareSmoke,
    [switch]$FailOnWarnings,
    [switch]$AsJson
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function Test-PlaceholderValue {
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return $true
    }

    return ($Value -match '(?i)replace[_-]?me|changeme|example|your[_-]?key|todo')
}

function Add-Check {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][ValidateSet('ok', 'warning', 'error', 'skipped')][string]$Status,
        [Parameter(Mandatory)][string]$Message
    )

    $script:checks += [ordered]@{
        name = $Name
        status = $Status
        message = $Message
    }
}

$repoRoot = Split-Path -Parent $PSScriptRoot
$clusterRoot = Join-Path $repoRoot 'ai-cluster'
$composeFile = Join-Path $clusterRoot 'compose.yaml'
$envFile = Join-Path $clusterRoot '.env'
$localInferenceConfig = Join-Path $clusterRoot 'config/local-inference.json'
$testAiCluster = Join-Path $clusterRoot 'scripts/Test-AiCluster.ps1'
$testOperationalControls = Join-Path $clusterRoot 'scripts/Test-OperationalControls.ps1'
$testGateway = Join-Path $clusterRoot 'scripts/Test-GatewayContract.ps1'
$testEmbeddings = Join-Path $clusterRoot 'scripts/Test-EmbeddingsContract.ps1'
$testProviderReplacement = Join-Path $clusterRoot 'scripts/Test-ProviderReplacementAndFailure.ps1'
$testAutonomousOrchestration = Join-Path $repoRoot 'scripts/Test-AutonomousOrchestrationContract.ps1'
$testHardwareSmoke = Join-Path $clusterRoot 'scripts/Test-HardwareSmoke.ps1'

$checks = @()
$dockerReachable = $false

if (-not (Test-Path -LiteralPath $composeFile -PathType Leaf)) {
    Add-Check -Name 'compose-file' -Status 'error' -Message "Missing compose file: $composeFile"
}
else {
    Add-Check -Name 'compose-file' -Status 'ok' -Message 'compose.yaml found'
}

if ($null -eq (Get-Command docker -ErrorAction SilentlyContinue)) {
    Add-Check -Name 'docker-cli' -Status 'warning' -Message 'Docker CLI not found; contract tests cannot run.'
}
else {
    Add-Check -Name 'docker-cli' -Status 'ok' -Message 'Docker CLI available'

    & docker info *> $null
    if ($LASTEXITCODE -ne 0) {
        Add-Check -Name 'docker-engine' -Status 'warning' -Message 'Docker engine not reachable; start Docker Desktop or Docker Engine.'
    }
    else {
        Add-Check -Name 'docker-engine' -Status 'ok' -Message 'Docker engine reachable'
        $dockerReachable = $true
    }
}

# .env as the gateway's Compose run reads it; null when it cannot be read.
$envMap = $null
if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    Add-Check -Name 'runtime-env' -Status 'warning' -Message '.env not found. Copy .env.example before running gateway contracts.'
}
elseif ($null -eq (Get-Command docker -ErrorAction SilentlyContinue)) {
    Add-Check -Name 'runtime-env' -Status 'warning' -Message 'Docker CLI not found, so .env was not read.'
}
else {
    . (Join-Path $clusterRoot 'scripts/ComposeEnv.ps1')
    try { $envMap = Get-ComposeEnvMap -Lines @(Get-Content -LiteralPath $envFile) }
    catch { Add-Check -Name 'runtime-env' -Status 'error' -Message $_.Exception.Message }
}

if ($null -ne $envMap) {
    $master = if ($envMap.ContainsKey('LITELLM_MASTER_KEY')) { [string]$envMap['LITELLM_MASTER_KEY'] } else { '' }
    $backend = if ($envMap.ContainsKey('LOCAL_INFERENCE_API_KEY')) { [string]$envMap['LOCAL_INFERENCE_API_KEY'] } else { '' }

    if (Test-PlaceholderValue -Value $master) {
        Add-Check -Name 'runtime-env-master-key' -Status 'warning' -Message 'LITELLM_MASTER_KEY is missing or placeholder in .env'
    }
    else {
        Add-Check -Name 'runtime-env-master-key' -Status 'ok' -Message 'LITELLM_MASTER_KEY looks configured'
    }

    if (Test-PlaceholderValue -Value $backend) {
        Add-Check -Name 'runtime-env-backend-key' -Status 'warning' -Message 'LOCAL_INFERENCE_API_KEY is missing or placeholder in .env'
    }
    else {
        Add-Check -Name 'runtime-env-backend-key' -Status 'ok' -Message 'LOCAL_INFERENCE_API_KEY looks configured'
    }
}

# Open WebUI posture: .env and compose.yaml, then the running container. Read-only.
. (Join-Path $clusterRoot 'scripts/OpenWebUiPosture.ps1')
. (Join-Path $clusterRoot 'scripts/OllamaProbe.ps1')
$composeText = if (Test-Path -LiteralPath $composeFile -PathType Leaf) { Get-Content -LiteralPath $composeFile -Raw } else { $null }
foreach ($finding in @(Get-OpenWebUiConfigFinding -EnvMap $envMap -ComposeText $composeText)) {
    Add-Check -Name $finding.name -Status $finding.status -Message $finding.message
}

if (-not $dockerReachable) {
    Add-Check -Name 'open-webui-live' -Status 'skipped' -Message 'Docker engine not reachable, so the running Open WebUI was not checked.'
}
else {
    . (Join-Path $clusterRoot 'scripts/LanGateway.ps1')
    $lanPosture = $null
    try { $lanPosture = Get-LanDoctorFindings (Get-LanContainers) $envMap }
    catch { Add-Check -Name 'gateway-lan-posture' -Status 'error' -Message $_.Exception.Message }
    if ($lanPosture) {
        Add-Check -Name $lanPosture.name -Status $lanPosture.status -Message $lanPosture.message
    }
    $liveFindings = @()
    if ($lanPosture -and -not $lanPosture.prepared) {
        try { $liveFindings = @(Get-OpenWebUiLiveFinding -Container (Get-OpenWebUiContainer)) }
        catch { $liveFindings = @([ordered]@{ name = 'open-webui-live'; status = 'warning'; message = "Could not read the Open WebUI container: $($_.Exception.Message)" }) }
    }
    foreach ($finding in $liveFindings) {
        Add-Check -Name $finding.name -Status $finding.status -Message $finding.message
    }
}

# vision and multimodal on a text-only model must show here, not answer without the image.
if ($null -ne $envMap) {
    . (Join-Path $clusterRoot 'scripts/OllamaSetup.ps1')
    $ollamaUrl = Get-OllamaBaseUrl -Setting $env:OLLAMA_HOST

    try {
        $routes = Get-OllamaRouteModels -Settings $envMap -Port ([Uri]$ollamaUrl).Port
        if ($routes.Image.Count -gt 0) {
            # Only now: OLLAMA_HOST does not matter when no image alias uses Ollama.
            if (-not (Test-LoopbackUrl -Url $ollamaUrl)) { throw "OLLAMA_HOST is '$env:OLLAMA_HOST', which is not loopback." }
            try { $null = Invoke-RestMethod -Uri "$ollamaUrl/api/version" -TimeoutSec 5 }
            catch {
                Add-Check -Name 'image-routes' -Status 'warning' -Message 'Ollama is not reachable, so image input was not checked for vision and multimodal.'
                $routes = $null
            }
            if ($null -ne $routes) {
                Assert-OllamaImageRoute -ImageRoutes $routes.Image -GetCapability { param($model) Get-OllamaModelCapability -BaseUrl $ollamaUrl -Model $model }
                Add-Check -Name 'image-routes' -Status 'ok' -Message 'vision and multimodal models on Ollama take images.'
            }
        }
    }
    catch {
        Add-Check -Name 'image-routes' -Status 'error' -Message $_.Exception.Message
    }
}

if (-not (Test-Path -LiteralPath $localInferenceConfig -PathType Leaf)) {
    Add-Check -Name 'local-inference-config' -Status 'warning' -Message 'local-inference.json not found. Create it from local-inference.example.json before host-native runs.'
}
else {
    Add-Check -Name 'local-inference-config' -Status 'ok' -Message 'local-inference.json found'
}

$mustRun = @($testAiCluster, $testOperationalControls)
foreach ($scriptPath in $mustRun) {
    if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
        Add-Check -Name ([IO.Path]::GetFileNameWithoutExtension($scriptPath)) -Status 'error' -Message "Missing script: $scriptPath"
        continue
    }

    try {
        & $scriptPath
        Add-Check -Name ([IO.Path]::GetFileNameWithoutExtension($scriptPath)) -Status 'ok' -Message 'Pass'
    }
    catch {
        Add-Check -Name ([IO.Path]::GetFileNameWithoutExtension($scriptPath)) -Status 'error' -Message $_.Exception.Message
    }
}

if ($RunContracts) {
    foreach ($scriptPath in @($testGateway, $testEmbeddings, $testProviderReplacement, $testAutonomousOrchestration)) {
        if (-not (Test-Path -LiteralPath $scriptPath -PathType Leaf)) {
            Add-Check -Name ([IO.Path]::GetFileNameWithoutExtension($scriptPath)) -Status 'error' -Message "Missing script: $scriptPath"
            continue
        }

        try {
            & $scriptPath
            Add-Check -Name ([IO.Path]::GetFileNameWithoutExtension($scriptPath)) -Status 'ok' -Message 'Pass'
        }
        catch {
            Add-Check -Name ([IO.Path]::GetFileNameWithoutExtension($scriptPath)) -Status 'error' -Message $_.Exception.Message
        }
    }
}
else {
    Add-Check -Name 'contract-suite' -Status 'skipped' -Message 'Use -RunContracts to execute deterministic gateway/embeddings/provider contract tests.'
}

if ($RunHardwareSmoke) {
    if (-not (Test-Path -LiteralPath $testHardwareSmoke -PathType Leaf)) {
        Add-Check -Name 'hardware-smoke' -Status 'error' -Message "Missing script: $testHardwareSmoke"
    }
    else {
        try {
            & $testHardwareSmoke -Force
            if ($LASTEXITCODE -eq 0) {
                Add-Check -Name 'hardware-smoke' -Status 'ok' -Message 'Hardware smoke invocation completed.'
            }
            else {
                Add-Check -Name 'hardware-smoke' -Status 'error' -Message "Exited with code $LASTEXITCODE"
            }
        }
        catch {
            Add-Check -Name 'hardware-smoke' -Status 'error' -Message $_.Exception.Message
        }
    }
}
else {
    Add-Check -Name 'hardware-smoke' -Status 'skipped' -Message 'Use -RunHardwareSmoke to force hardware smoke checks.'
}

$summary = [ordered]@{
    generated_at_utc = (Get-Date).ToUniversalTime().ToString('o')
    checks = $checks
    totals = [ordered]@{
        ok = @($checks | Where-Object { $_.status -eq 'ok' }).Count
        warning = @($checks | Where-Object { $_.status -eq 'warning' }).Count
        error = @($checks | Where-Object { $_.status -eq 'error' }).Count
        skipped = @($checks | Where-Object { $_.status -eq 'skipped' }).Count
    }
}

if ($AsJson) {
    $summary | ConvertTo-Json -Depth 8
}
else {
    Write-Host 'AI cluster doctor summary:' -ForegroundColor Cyan
    foreach ($entry in $checks) {
        $color = switch ($entry.status) {
            'ok' { 'Green' }
            'warning' { 'Yellow' }
            'error' { 'Red' }
            default { 'Gray' }
        }

        Write-Host ("[{0}] {1}: {2}" -f $entry.status.ToUpperInvariant(), $entry.name, $entry.message) -ForegroundColor $color
    }

    Write-Host ("Totals -> ok: {0}, warning: {1}, error: {2}, skipped: {3}" -f $summary.totals.ok, $summary.totals.warning, $summary.totals.error, $summary.totals.skipped)
}

$hasErrors = $summary.totals.error -gt 0
$hasWarnings = $summary.totals.warning -gt 0

if ($hasErrors -or ($FailOnWarnings -and $hasWarnings)) {
    exit 1
}

exit 0
