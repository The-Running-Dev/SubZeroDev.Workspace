#Requires -Version 7.2
[CmdletBinding()]
param([Parameter(Mandatory)][string]$ExchangeDirectory)

. (Join-Path $PSScriptRoot 'Acceptance.ps1')
. (Join-Path $PSScriptRoot '../../scripts/LanGateway.ps1')
. (Join-Path $PSScriptRoot '../../scripts/OllamaProbe.ps1')
if ($env:COMPUTERNAME -ne 'BEAST') { throw 'Run this script on BEAST.' }
if ([Console]::IsOutputRedirected) { throw 'Run from a local console with transcription off.' }

function Find-AcceptanceInference {
    param([System.Collections.IDictionary]$Request, [string]$Endpoint)
    if ($Request.endpoint -cne $Endpoint -or $Request.alias -cne 'coding' -or
        $Request.answerVerified -ne $true -or $Request.requestId -cnotmatch '^chatcmpl-[a-zA-Z0-9_-]+$') {
        throw 'BSTYLE did not report a successful coding request.'
    }
    $start = [DateTimeOffset]$Request.startedUtc
    $finish = [DateTimeOffset]$Request.finishedUtc
    if ($finish -lt $start -or ($finish - $start).TotalSeconds -gt 180 -or $finish -gt [DateTimeOffset]::UtcNow.AddSeconds(3)) {
        throw 'Unexpected client timestamps. Check both machine clocks.'
    }
    $since = $start.AddSeconds(-2)
    $until = $finish.AddSeconds(3)
    $log = Invoke-LanDocker @('logs', '--since', $since.ToString('o'), '--until', $until.ToString('o'), '--timestamps', $gatewayId)
    $gatewayHits = @(
        foreach ($line in ($log -split "`n")) {
            if ($line -match '^(\S+) .*"POST /v1/chat/completions HTTP/[^"]+" 200\b') {
                $timestamp = [DateTimeOffset]::Parse($Matches[1]).ToUniversalTime()
                if ($timestamp -gt $correlated.gatewayUtc) { $timestamp }
            }
        }
    )
    $ollamaHits = @(
        foreach ($line in (Get-Content -LiteralPath $ollamaLog -Tail 1000)) {
            if ($line -match '\[GIN\] (\d{4}/\d{2}/\d{2} - \d{2}:\d{2}:\d{2})\s*\|\s*200\s*\|.*POST\s+"(?:/v1/chat/completions|/api/chat)"\s*$') {
                $timestamp = [DateTimeOffset]::new([datetime]::ParseExact(
                    $Matches[1], 'yyyy/MM/dd - HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture
                )).ToUniversalTime()
                if ($timestamp -ge $since -and $timestamp -le $until -and $timestamp -gt $correlated.ollamaUtc) { $timestamp }
            }
        }
    )
    if ($gatewayHits.Count -ne 1 -or $ollamaHits.Count -ne 1 -or
        [math]::Abs(($gatewayHits[0] - $ollamaHits[0]).TotalSeconds) -gt 3) {
        throw 'The request could not be matched to one gateway and one native Ollama completion. Pause other inference and check both clocks.'
    }
    $loaded = Invoke-AcceptanceHttp "$script:Ollama/api/ps"
    $match = @($loaded.data.models | Where-Object name -CEQ $model)
    if ($loaded.status -ne 200 -or $match.Count -ne 1 -or $null -eq $match[0].size_vram) {
        throw 'The native coding model could not be confirmed in the live Ollama inventory.'
    }
    $correlated.gatewayUtc = $gatewayHits[0]
    $correlated.ollamaUtc = $ollamaHits[0]
    @{
        requestId = $Request.requestId; gatewayUtc = $gatewayHits[0].ToString('o')
        ollamaUtc = $ollamaHits[0].ToString('o'); model = $model
        device = if ($match[0].size_vram -gt 0) { 'GPU participation' } else { 'CPU' }
        vramBytes = $match[0].size_vram
    }
}

$containers = Get-LanContainers
$gatewayId = $containers.gateway.id
if (!$gatewayId -or 'compose.lan-publish.yaml' -notin @(Get-LanComposeFiles $containers -Running)) {
    throw 'The live ai-cluster project must already be in LAN mode.'
}
$owner = $containers.gateway.labels['com.docker.compose.project.working_dir']
$operator = Join-Path $owner '../scripts/Invoke-AiClusterLan.ps1'
$ollamaLog = Join-Path $env:LOCALAPPDATA 'Ollama/server.log'
if (!(Test-Path -LiteralPath $operator -PathType Leaf) -or !(Test-Path -LiteralPath $ollamaLog -PathType Leaf)) {
    throw 'The live cluster operator or native Ollama server log is missing.'
}
$null = Get-LanDoctorFindings $containers @{ LAN_BEAST_ADDRESS = '192.168.1.50'; GATEWAY_BIND_PORT = '4000' }
$codingRoute = Get-LanContainerEnvValue $gatewayId LOCAL_CODING_MODEL
$codingUrl = Get-LanContainerEnvValue $gatewayId LOCAL_CODING_BASE_URL
if ($codingUrl -cne 'http://host.docker.internal:11434/v1' -or $codingRoute -cnotmatch '^openai/(.+):local$') {
    throw 'The live coding route must target native BEAST Ollama.'
}
$model = $Matches[1]
if ($model -notmatch ':[^/]+$') { $model += ':latest' }
$gatewayStart = Invoke-LanDocker @('inspect', $gatewayId, '--format', '{{.State.StartedAt}}')
$clusterRevision = git -C $owner rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Unable to record the live cluster revision.' }
$scriptRevision = git -C $PSScriptRoot rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Unable to record the acceptance script revision.' }

$folder = (New-Item -ItemType Directory -Path $ExchangeDirectory).FullName
$ownReport = Join-Path $folder 'beast.json'
$peerReport = Join-Path $folder 'bstyle.json'
$runId = [guid]::NewGuid().ToString('N')
$label = "bstyle-acceptance-$($runId.Substring(0,12))"
$report = [ordered]@{
    machine = 'BEAST'; runId = $runId; status = 'running'; stage = 'issue'
    scriptRevision = $scriptRevision; clusterRevision = $clusterRevision; gatewayStartedUtc = $gatewayStart
}
$correlated = @{ gatewayUtc = [DateTimeOffset]::MinValue; ollamaUtc = [DateTimeOffset]::MinValue }
$issued = $false
try {
    Save-Acceptance
    Write-Host 'Paste the next line directly into the secure key prompt on BSTYLE.'
    & $operator -Action Issue -Label $label
    $issued = $true
    $report.ready = $true
    $report.stage = 'baseline'
    Save-Acceptance
    $peer = Wait-Acceptance 'before'
    $report.before = Find-AcceptanceInference $peer.before "$script:Gateway/v1/chat/completions"
    $report.stage = 'webui'
    Save-Acceptance
    $peer = Wait-Acceptance 'webui'
    $report.webui = Find-AcceptanceInference $peer.webui "$script:WebUi/api/chat/completions"
    $report.stage = 'retest'
    Save-Acceptance
    $peer = Wait-Acceptance 'after'
    $report.after = Find-AcceptanceInference $peer.after "$script:Gateway/v1/chat/completions"

    $report.stage = 'revocation'
    $report.revokeStartedUtc = Get-AcceptanceUtc
    $null = & $operator -Action Revoke -Apply -Label $label
    $issued = $false
    $report.revokeCompletedUtc = Get-AcceptanceUtc
    $currentGatewayId = (Get-LanContainers).gateway.id
    $report.gatewayRestarted = $gatewayId -cne $currentGatewayId -or
        $gatewayStart -cne (Invoke-LanDocker @('inspect', $currentGatewayId, '--format', '{{.State.StartedAt}}'))
    if ($report.gatewayRestarted) { throw 'The gateway restarted during acceptance.' }
    Save-Acceptance
    $null = Wait-Acceptance 'revocation'
    $report.status = 'passed'
}
catch {
    $report.status = 'failed'
    Write-Warning "BEAST failed at $($report.stage). $($_.Exception.Message)"
    throw
}
finally {
    if ($issued) {
        try {
            $null = & $operator -Action Revoke -Apply -Label $label
            $report.abortKeyBlocked = $true
        }
        catch {
            $report.abortKeyBlocked = $false
            Write-Warning "Block the disposable key labeled $label in the BEAST operator console."
        }
    }
    try { Save-Acceptance }
    finally { Export-Acceptance }
}
