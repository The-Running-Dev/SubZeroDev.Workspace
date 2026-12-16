#Requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$ExchangeDirectory,
    [switch]$RemoveLaptopModel
)

. (Join-Path $PSScriptRoot 'Acceptance.ps1')
if ($env:COMPUTERNAME -ne 'BSTYLE') { throw 'Run this script on BSTYLE.' }

function Assert-BstyleIdle {
    $running = Invoke-AcceptanceHttp "$script:Ollama/api/ps"
    if ($running.status -ne 200 -or !$running.data.Contains('models') -or @($running.data.models | Where-Object { $_ }).Count) {
        throw 'BSTYLE Ollama must be running on loopback with no loaded models.'
    }
}

function Get-BstyleInventory {
    $inventory = Invoke-AcceptanceHttp "$script:Ollama/api/tags"
    if ($inventory.status -ne 200 -or !$inventory.data.Contains('models')) { throw 'Could not read the BSTYLE Ollama inventory.' }
    $inventory.data.models | Where-Object { $_ }
}

function Invoke-BstyleWebUi {
    $features = Invoke-AcceptanceHttp "$script:WebUi/api/config"
    $signedOut = Invoke-AcceptanceHttp "$script:WebUi/api/models"
    if ($features.status -ne 200 -or $features.data.features.auth -ne $true -or
        $features.data.features.enable_signup -ne $false -or $signedOut.status -notin 401,403) {
        throw 'Open WebUI must require sign-in and disable sign-up.'
    }
    $email = Read-Host 'Existing Open WebUI email'
    $password = Read-Host 'Existing Open WebUI password' -AsSecureString
    try {
        $login = Invoke-AcceptanceHttp "$script:WebUi/api/v1/auths/signin" -Body @{
            email = $email; password = [Net.NetworkCredential]::new('', $password).Password
        }
    }
    finally { $password.Dispose() }
    if ($login.status -ne 200 -or !$login.data.token) { throw "Open WebUI sign-in failed (HTTP $($login.status))." }
    $webUiToken = ConvertTo-SecureString $login.data.token -AsPlainText
    $login = $null
    try {
        Invoke-AcceptanceChat "$script:WebUi/api/chat/completions" $webUiToken
    }
    finally { $webUiToken.Dispose() }
}

$folder = (Get-Item -LiteralPath $ExchangeDirectory).FullName
$ownReport = Join-Path $folder 'bstyle.json'
$peerReport = Join-Path $folder 'beast.json'
if (Test-Path -LiteralPath $ownReport) { throw 'BSTYLE already started this run. Use a new exchange directory for a new run.' }
$revision = git -C $PSScriptRoot rev-parse HEAD
if ($LASTEXITCODE -ne 0) { throw 'Unable to record the acceptance script revision.' }
$report = [ordered]@{
    machine = 'BSTYLE'; runId = $null; scriptRevision = $revision; status = 'running'; stage = 'connect'
    removal = [ordered]@{ requested = [bool]$RemoveLaptopModel; state = 'not-attempted' }
}
$key = $null
try {
    $peer = Wait-Acceptance 'ready'
    if ($peer.machine -cne 'BEAST' -or $peer.scriptRevision -cne $revision -or $peer.runId -cnotmatch '^[a-f0-9]{32}$') {
        throw 'Run both scripts from the same commit using a fresh exchange directory.'
    }
    $report.runId = $peer.runId
    Save-Acceptance
    $connection = Test-NetConnection -ComputerName '192.168.1.50' -Port 4000 -InformationLevel Detailed
    if (!$connection.TcpTestSucceeded -or !$connection.SourceAddress) { throw 'BSTYLE could not reach the BEAST gateway.' }
    $report.sourceAddress = [string]$connection.SourceAddress.IPAddress
    if (!$report.sourceAddress) { throw 'Windows did not report a BSTYLE source address.' }
    $report.ports = [ordered]@{ '4000' = $true }
    foreach ($port in 3001, 11434, 5432) {
        $reachable = Test-NetConnection -ComputerName '192.168.1.50' -Port $port -InformationLevel Quiet -WarningAction SilentlyContinue
        $report.ports[[string]$port] = $reachable
        if ($reachable -ne ($port -eq 3001)) { throw "Unexpected reachability on BEAST port $port." }
    }

    $report.stage = 'authorization'
    $key = Read-Host 'Disposable key shown on BEAST' -AsSecureString
    $invalidKey = ConvertTo-SecureString 'sk-invalid-acceptance' -AsPlainText
    try {
        $report.authorization = [ordered]@{
            missing = (Invoke-AcceptanceHttp "$script:Gateway/v1/models").status
            invalid = (Invoke-AcceptanceHttp "$script:Gateway/v1/models" $invalidKey).status
            admin = (Invoke-AcceptanceHttp "$script:Gateway/key/list" $key).status
        }
    }
    finally { $invalidKey.Dispose() }
    $models = Invoke-AcceptanceHttp "$script:Gateway/v1/models" $key
    $report.aliases = @($models.data.data.id | Sort-Object -Unique)
    if ($models.status -ne 200 -or $report.aliases.Count -ne 6 -or (Compare-Object $script:Aliases $report.aliases) -or
        @($report.authorization.Values | Where-Object { $_ -notin 401,403 }).Count) {
        throw 'The gateway did not enforce the expected scoped key and alias list.'
    }
    $offScope = Invoke-AcceptanceHttp "$script:Gateway/v1/chat/completions" $key @{
        model = 'gemma4:12b'; max_tokens = 2; messages = @(@{ role = 'user'; content = 'Reply OK.' })
    }
    $report.authorization.offScope = $offScope.status
    if ($offScope.status -notin 401,403) { throw 'The gateway did not deny the off-scope model.' }

    $report.stage = 'baseline'
    Assert-BstyleIdle
    $report.before = Invoke-AcceptanceChat "$script:Gateway/v1/chat/completions" $key
    Assert-BstyleIdle
    Save-Acceptance
    $peer = Wait-Acceptance 'before'
    if ($peer.before.requestId -cne $report.before.requestId) { throw 'BEAST matched a different baseline request.' }

    $report.stage = 'embeddings'
    $embedding = Invoke-AcceptanceHttp "$script:Gateway/v1/embeddings" $key @{ model = 'embeddings'; input = 'synthetic workspace acceptance' } 90
    if ($embedding.status -ne 200 -or !$embedding.data.data) { throw "Embeddings failed (HTTP $($embedding.status))." }
    $vector = @($embedding.data.data[0].embedding)
    if ($vector.Count -ne 768 -or @($vector | Where-Object {
        $_ -isnot [ValueType] -or $_ -is [bool] -or -not [double]::IsFinite([double]$_)
    }).Count) { throw 'Expected a finite 768-element embedding.' }
    $report.embeddingLength = $vector.Count

    $report.stage = 'webui'
    $report.webui = Invoke-BstyleWebUi
    $report.webui.signInRequired = $true
    $report.webui.signUpDisabled = $true
    Assert-BstyleIdle
    Save-Acceptance
    $peer = Wait-Acceptance 'webui'
    if ($peer.webui.requestId -cne $report.webui.requestId) { throw 'BEAST matched a different WebUI request.' }

    $report.stage = 'inventory'
    $tag = 'qwen2.5:7b'
    $inventory = @(Get-BstyleInventory)
    $target = @($inventory | Where-Object name -CEQ $tag)
    $report.removal.tag = $tag
    $report.removal.countBefore = $inventory.Count
    $report.removal.state = 'skipped'
    if ($RemoveLaptopModel) {
        $report.removal.state = 'refused'
        Assert-BstyleIdle
        if ($target.Count -ne 1 -or $target[0].digest -cnotmatch '^(?:sha256:)?845dbda0ea48[a-f0-9]{52}$') {
            throw 'The expected BSTYLE tag and digest did not match. Model kept.'
        }
        $report.removal.expectedDigestMatched = $true
        $report.removal.state = 'attempted'
        Save-Acceptance
        $previousHost = $env:OLLAMA_HOST
        try {
            $env:OLLAMA_HOST = $script:Ollama
            $cli = Get-Command ollama -CommandType Application | Select-Object -First 1
            $null = & $cli.Source rm $tag
            if ($LASTEXITCODE -ne 0) { throw 'Ollama model removal failed.' }
            $report.removal.state = 'removed'
        }
        finally { $env:OLLAMA_HOST = $previousHost }
        $remaining = @(Get-BstyleInventory)
        $expectedRows = @($inventory | Where-Object name -CNE $tag | ForEach-Object { "$($_.name)=$($_.digest)" } | Sort-Object)
        $actualRows = @($remaining | ForEach-Object { "$($_.name)=$($_.digest)" } | Sort-Object)
        $report.removal.countAfter = $remaining.Count
        $report.removal.otherTagsUnchanged = ($expectedRows -join "`n") -ceq ($actualRows -join "`n")
        if (!$report.removal.otherTagsUnchanged) { throw 'The resulting inventory differs from the expected single-tag removal.' }
    }
    $report.stage = 'retest'
    Save-Acceptance
    Assert-BstyleIdle
    $report.after = Invoke-AcceptanceChat "$script:Gateway/v1/chat/completions" $key
    Assert-BstyleIdle
    Save-Acceptance

    $report.stage = 'revocation'
    $peer = Wait-Acceptance 'revokeCompletedUtc'
    if ($peer.after.requestId -cne $report.after.requestId -or $peer.gatewayRestarted -ne $false) {
        throw 'BEAST could not verify the retest or the gateway restarted.'
    }
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $rejected = Invoke-AcceptanceHttp "$script:Gateway/v1/models" $key
        if ($rejected.status -eq 401) { break }
        if ($rejected.status -ne 200) { throw "Unexpected HTTP $($rejected.status) after revocation." }
        Start-Sleep -Seconds 1
    } while ($timer.Elapsed.TotalSeconds -lt 60)
    $report.revocation = [ordered]@{
        status = $rejected.status; observedUtc = Get-AcceptanceUtc; pollElapsedMs = $timer.ElapsedMilliseconds
    }
    if ($rejected.status -ne 401) { throw 'BSTYLE did not observe HTTP 401 after blocking the key.' }
    $report.status = 'passed'
}
catch {
    $report.status = 'failed'
    Write-Warning "BSTYLE failed at $($report.stage). $($_.Exception.Message)"
    throw
}
finally {
    if ($key) { $key.Dispose() }
    try { Save-Acceptance }
    finally { Export-Acceptance }
}
