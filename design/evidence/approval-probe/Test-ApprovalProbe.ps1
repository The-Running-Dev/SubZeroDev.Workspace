#Requires -Version 7.2
<#
.SYNOPSIS
Tests the approval-probe fixtures with no model and no Claude Code.

.DESCRIPTION
- Both scripts parse.
- An invalid -Case is refused before the runner touches the filesystem.
- probe-server.mjs answers initialize, tools/list and tools/call, flags only
  probe_flagged, and logs each tools/call.
- Invoke-ApprovalProbe.ps1, driving test/fake-claude.mjs, for every case:
  passes --tools "" and --strict-mcp-config; sets the permission mode; uses a
  new directory under the system temporary directory for each run; keeps
  inherited ANTHROPIC_* and CLAUDE_CODE_USE_* variables out of the child; and
  never deletes an earlier run.
- A run that exceeds -TimeoutSeconds is stopped, child processes included.

Run directories this test creates are removed at the end, each only after
checking that the runner reported it and that it matches the runner's naming.
Exit code is the number of failed checks.
#>
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'

$runner = Join-Path $PSScriptRoot 'Invoke-ApprovalProbe.ps1'
$server = Join-Path $PSScriptRoot 'probe-server.mjs'
$fake = Join-Path $PSScriptRoot 'test/fake-claude.mjs'
$node = (Get-Command node -CommandType Application | Select-Object -First 1).Source
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$cases = 'bypass-allow', 'dontask-allow', 'default-allow', 'acceptedits-allow', 'auto-allow', 'prompt-tool'
$modes = @{ 'bypass-allow' = 'bypassPermissions'; 'dontask-allow' = 'dontAsk'; 'default-allow' = 'default'; 'acceptedits-allow' = 'acceptEdits'; 'auto-allow' = 'auto'; 'prompt-tool' = 'default' }
$script:failed = 0
$script:passed = 0
$created = [Collections.Generic.List[string]]::new()

function Assert-That([string]$Name, [bool]$Condition, [string]$Detail = '') {
    if ($Condition) { $script:passed++; Write-Host "PASS  $Name" }
    else { $script:failed++; Write-Host "FAIL  $Name $Detail" }
}
function Get-RunDirectories { @(Get-ChildItem -LiteralPath $temp -Directory -Filter 'approval-probe-*' | ForEach-Object FullName) }
function Invoke-Runner([hashtable]$Arguments) {
    $json = & $runner @Arguments
    $r = ($json -join "`n") | ConvertFrom-Json
    $created.Add($r.runDirectory)
    $r
}

# 1. Parse
$errors = $null
[void][Management.Automation.Language.Parser]::ParseFile($runner, [ref]$null, [ref]$errors)
Assert-That 'runner parses' ($errors.Count -eq 0) ($errors -join '; ')
[void][Management.Automation.Language.Parser]::ParseFile($PSCommandPath, [ref]$null, [ref]$errors)
Assert-That 'test parses' ($errors.Count -eq 0) ($errors -join '; ')
foreach ($f in $server, $fake) {
    & $node --check $f 2>&1 | Out-Null
    Assert-That "node --check $(Split-Path $f -Leaf)" ($LASTEXITCODE -eq 0)
}

# 2. Invalid Case is refused before any filesystem operation
$before = Get-RunDirectories
$tempBefore = @(Get-ChildItem -LiteralPath $temp -Force | ForEach-Object Name)
foreach ($bad in @('..\..\Windows', 'C:\', 'out', 'bypass-allow\..\..', '')) {
    $threw = $false
    try { & $runner -Case $bad -ClaudeCommand $node, $fake | Out-Null }
    catch { $threw = $_.FullyQualifiedErrorId -like 'ParameterArgumentValidationError*' }
    Assert-That "invalid Case '$bad' refused at binding" $threw
}
$tempAfter = @(Get-ChildItem -LiteralPath $temp -Force | ForEach-Object Name)
Assert-That 'invalid Case created nothing in the temporary directory' (-not (Compare-Object $tempBefore $tempAfter | Where-Object SideIndicator -EQ '=>'))
Assert-That 'invalid Case created no run directory' ((Get-RunDirectories).Count -eq $before.Count)

# 3. probe-server.mjs on its own
$scratch = Join-Path $temp ('approval-probe-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
$created.Add($scratch)
$log = Join-Path $scratch 'calls.log'
$requests = @(
    @{ jsonrpc = '2.0'; id = 1; method = 'initialize'; params = @{ protocolVersion = '2025-11-25'; clientInfo = @{ name = 'test'; version = '0' }; capabilities = @{} } }
    @{ jsonrpc = '2.0'; method = 'notifications/initialized' }
    @{ jsonrpc = '2.0'; id = 2; method = 'tools/list'; params = @{} }
    @{ jsonrpc = '2.0'; id = 3; method = 'tools/call'; params = @{ name = 'probe_flagged'; arguments = @{} } }
    @{ jsonrpc = '2.0'; id = 4; method = 'tools/call'; params = @{ name = 'probe_plain'; arguments = @{} } }
    @{ jsonrpc = '2.0'; id = 5; method = 'nope'; params = @{} }
) | ForEach-Object { $_ | ConvertTo-Json -Depth 6 -Compress }
$env:CALL_LOG = $log
try { $replies = $requests | & $node $server | ForEach-Object { $_ | ConvertFrom-Json } }
finally { Remove-Item Env:CALL_LOG }
$byId = @{}; foreach ($r in $replies) { $byId[[int]$r.id] = $r }
Assert-That 'server: one reply per request, none for the notification' ($replies.Count -eq 5) "got $($replies.Count)"
Assert-That 'server: initialize echoes protocol version' ($byId[1].result.protocolVersion -eq '2025-11-25')
$listed = $byId[2].result.tools
Assert-That 'server: probe_flagged carries requiresUserInteraction' (($listed | Where-Object name -EQ 'probe_flagged')._meta.'anthropic/requiresUserInteraction' -eq $true)
Assert-That 'server: probe_plain carries no _meta' ($null -eq ($listed | Where-Object name -EQ 'probe_plain')._meta)
Assert-That 'server: calls return their words' ($byId[3].result.content[0].text -eq 'FLAGGED-OK' -and $byId[4].result.content[0].text -eq 'PLAIN-OK')
Assert-That 'server: unknown method is -32601' ($byId[5].error.code -eq -32601)
$lines = @([IO.File]::ReadAllLines($log))
Assert-That 'server: one log line per tools/call' ($lines.Count -eq 2 -and $lines[0] -match 'probe_flagged$' -and $lines[1] -match 'probe_plain$') ($lines -join ' | ')
Assert-That 'server: initialize logged' ((Test-Path -LiteralPath "$log.init") -and ([IO.File]::ReadAllText("$log.init") -match '"clientInfo"'))

# 4. Runner, every case, against the fake
$env:ANTHROPIC_API_KEY = 'probe-test-must-not-reach-child'
$env:ANTHROPIC_MODEL = 'probe-test-must-not-reach-child'
$env:CLAUDE_CODE_USE_BEDROCK = '1'
try {
    $firstDirs = @{}
    foreach ($case in $cases) {
        $r = Invoke-Runner @{ Case = $case; ClaudeCommand = @($node, $fake); TimeoutSeconds = 60 }
        $dir = $r.runDirectory
        $firstDirs[$case] = $dir
        $obs = Get-Content -LiteralPath (Join-Path $dir 'cwd/fake-observed.json') -Raw | ConvertFrom-Json
        $a = @($obs.argv)
        $ti = [array]::IndexOf($a, '--tools')
        Assert-That "${case}: run directory is new, under temp, named for the case" ($dir -match ('^' + [regex]::Escape($temp) + "approval-probe-$case-[0-9a-f]{32}$") -and $before -notcontains $dir) $dir
        Assert-That "${case}: --tools is given an empty value" ($ti -ge 0 -and $a[$ti + 1] -eq '') ($a -join ' ')
        Assert-That "${case}: --strict-mcp-config is passed" ($a -contains '--strict-mcp-config')
        Assert-That "${case}: permission mode $($modes[$case])" ($a[[array]::IndexOf($a, '--permission-mode') + 1] -eq $modes[$case] -and $r.permissionMode -eq $modes[$case])
        $hasAllow = $a -contains '--allowedTools'; $hasPrompt = $a -contains '--permission-prompt-tool'
        Assert-That "${case}: allow rule or prompt tool as the case says" ($(if ($case -eq 'prompt-tool') { $hasPrompt -and -not $hasAllow } else { $hasAllow -and -not $hasPrompt }))
        Assert-That "${case}: config directory inside the run directory" ($obs.env.CLAUDE_CONFIG_DIR -eq (Join-Path $dir 'claude-config'))
        Assert-That "${case}: working directory inside the run directory" ([IO.Path]::GetFullPath($obs.cwd).TrimEnd('\') -eq (Join-Path $dir 'cwd'))
        Assert-That "${case}: base URL is loopback Ollama" ($obs.env.ANTHROPIC_BASE_URL -eq 'http://127.0.0.1:11434')
        Assert-That "${case}: inherited ANTHROPIC_* and CLAUDE_CODE_USE_* removed" ($null -eq $obs.env.ANTHROPIC_API_KEY -and $null -eq $obs.env.ANTHROPIC_MODEL -and $null -eq $obs.env.CLAUDE_CODE_USE_BEDROCK)
        Assert-That "${case}: no built-in tools reported" (@($r.builtInTools).Count -eq 0)
        Assert-That "${case}: server reached through mcp.json, one logged call" (@($r.serverCalls).Count -eq 1 -and $r.serverCalls[0] -match 'probe_plain$') ($r.serverCalls -join ' | ')
        Assert-That "${case}: denial and results parsed" ($r.permissionDenials -contains 'mcp__probe__probe_flagged' -and @($r.toolResults).Count -eq 2 -and -not $r.timedOut -and $r.exitCode -eq 0)
        Assert-That "${case}: result.json written" (Test-Path -LiteralPath (Join-Path $dir 'result.json'))
    }

    # A second run of the same case gets its own directory and leaves the first alone.
    $again = Invoke-Runner @{ Case = 'bypass-allow'; ClaudeCommand = @($node, $fake); TimeoutSeconds = 60 }
    Assert-That 'repeat run: new directory' ($again.runDirectory -ne $firstDirs['bypass-allow'])
    Assert-That 'repeat run: earlier run untouched' ((Test-Path -LiteralPath (Join-Path $firstDirs['bypass-allow'] 'result.json')) -and @([IO.File]::ReadAllLines((Join-Path $firstDirs['bypass-allow'] 'calls.log'))).Count -eq 1)
}
finally {
    Remove-Item Env:ANTHROPIC_API_KEY, Env:ANTHROPIC_MODEL, Env:CLAUDE_CODE_USE_BEDROCK -ErrorAction SilentlyContinue
}

# 5. Timeout kills the whole tree
$t = Invoke-Runner @{ Case = 'default-allow'; ClaudeCommand = @($node, $fake, '--fake-mode=sleep'); TimeoutSeconds = 5 }
$fakePid = (Get-Content -LiteralPath (Join-Path $t.runDirectory 'cwd/fake-observed.json') -Raw | ConvertFrom-Json).pid
$childPid = [int](Get-Content -LiteralPath (Join-Path $t.runDirectory 'cwd/fake-child.pid') -Raw)
Assert-That 'timeout: reported' ($t.timedOut -eq $true -and $t.elapsedSeconds -lt 20) "elapsed $($t.elapsedSeconds)"
Assert-That 'timeout: Claude Code process and its child stopped' (-not (Get-Process -Id $fakePid, $childPid -ErrorAction SilentlyContinue))

# Remove only the directories this test made, each checked against the runner's naming.
$pattern = '^' + [regex]::Escape($temp) + 'approval-probe-[a-z-]+-[0-9a-f]{32}$'
foreach ($d in $created) {
    if ($d -match $pattern -and $before -notcontains $d -and (Test-Path -LiteralPath $d -PathType Container)) {
        Remove-Item -LiteralPath $d -Recurse -Force
    }
    else { Write-Host "left in place: $d" }
}

Write-Host "`n$script:passed passed, $script:failed failed"
exit $script:failed
