$ErrorActionPreference = 'Stop'
$script:Gateway = 'http://192.168.1.50:4000'
$script:WebUi = 'http://192.168.1.50:3001'
$script:Ollama = 'http://127.0.0.1:11434'
$script:Aliases = 'coding', 'embeddings', 'fast', 'general', 'multimodal', 'vision'

function Get-AcceptanceUtc {
    [DateTimeOffset]::UtcNow.ToString('o')
}

function Write-AcceptanceJson {
    param([string]$Path, [System.Collections.IDictionary]$Data)
    $temporary = "$Path.$PID.tmp"
    [IO.File]::WriteAllText($temporary, (($Data | ConvertTo-Json -Depth 12) + "`n"), [Text.UTF8Encoding]::new($false))
    [IO.File]::Move($temporary, $Path, $true)
}

function Save-Acceptance {
    $report.updatedUtc = Get-AcceptanceUtc
    Write-AcceptanceJson $ownReport $report
}

function Wait-Acceptance {
    param([string]$Field, [int]$Seconds = 600)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ([IO.File]::Exists($peerReport)) {
            # A sync provider can deliver a snapshot while replacing the previous one.
            $peer = $null
            try { $peer = [IO.File]::ReadAllText($peerReport) | ConvertFrom-Json -AsHashtable } catch {}
            if ($peer) {
                if ($report.runId -and $peer.runId -cne $report.runId) { throw 'The peer report belongs to another run.' }
                if ($peer.status -eq 'failed') { throw 'The other machine reported a failure. See its JSON report.' }
                if ($peer[$Field]) { return $peer }
            }
        }
        Start-Sleep -Seconds 1
    } while ($timer.Elapsed.TotalSeconds -lt $Seconds)
    throw "Timed out waiting for $Field from the other machine."
}

function Export-Acceptance {
    $results = Join-Path $PSScriptRoot '../../../../design/evidence'
    $path = [IO.Path]::GetFullPath((Join-Path $results "issue-101-$($report.machine.ToLowerInvariant()).json"))
    Write-AcceptanceJson $path $report
    Write-Host "Result saved to $path"
}

function Invoke-AcceptanceHttp {
    param([string]$Uri, [securestring]$Token, [System.Collections.IDictionary]$Body, [int]$Timeout = 20)
    $request = @{
        Uri = $Uri; NoProxy = $true; TimeoutSec = $Timeout; MaximumRedirection = 0
        SkipHttpErrorCheck = $true; ErrorAction = 'Stop'
    }
    if ($Token) {
        $request.Authentication = 'Bearer'
        $request.Token = $Token
        $request.AllowUnencryptedAuthentication = $true
    }
    if ($null -ne $Body) {
        $request.Method = 'Post'
        $request.ContentType = 'application/json'
        $request.Body = $Body | ConvertTo-Json -Depth 10 -Compress
    }
    try { $response = Invoke-WebRequest @request }
    catch { throw 'A local acceptance HTTP request could not be completed.' }
    $data = $null
    try { $data = ConvertFrom-Json -InputObject $response.Content -AsHashtable -ErrorAction Stop } catch {}
    @{ status = $response.StatusCode; data = $data }
}

function Invoke-AcceptanceChat {
    param([string]$Endpoint, [securestring]$Token)
    $marker = 'BEAST-' + [guid]::NewGuid().ToString('N').Substring(0, 12)
    $start = Get-AcceptanceUtc
    $response = Invoke-AcceptanceHttp $Endpoint $Token @{
        model = 'coding'; max_tokens = 1024; stream = $false
        messages = @(@{ role = 'user'; content = "Add 18 and 24. Return exactly $marker followed by a space and the sum." })
    } 180
    $finish = Get-AcceptanceUtc
    if ($response.status -ne 200 -or !$response.data.choices -or
        ([string]$response.data.choices[0].message.content).Trim() -cne "$marker 42" -or
        $response.data.id -cnotmatch '^chatcmpl-[a-zA-Z0-9_-]+$') {
        throw "The synthetic coding request failed (HTTP $($response.status))."
    }
    [ordered]@{
        endpoint = $Endpoint; alias = 'coding'; requestId = $response.data.id
        startedUtc = $start; finishedUtc = $finish; answerVerified = $true
    }
}
