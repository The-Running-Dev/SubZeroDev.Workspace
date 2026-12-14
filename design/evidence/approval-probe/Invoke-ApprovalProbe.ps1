#Requires -Version 7.2
<#
.SYNOPSIS
Runs one case of the approval probe: a headless Claude Code session that may
call the tools of probe-server.mjs, with loopback Ollama as the model.

.DESCRIPTION
A fixture for design/evidence/2026-12-11-approval-probe.md, not part of LM1.

- Case is checked against a fixed set when the parameters are bound, before
  anything else runs.
- Each run creates a new directory under the system temporary directory, named
  with a random GUID. Claude Code's configuration directory, its working
  directory and every output file live there. The script deletes nothing: the
  directory is left for the caller to read and remove.
- Claude Code gets no built-in tools (--tools ""), only the probe's MCP server
  (--strict-mcp-config).
- Environment changes apply to the Claude Code process only. Every ANTHROPIC_*
  and CLAUDE_CODE_USE_* variable inherited from the caller is removed from it
  before the probe's own are set.
- On timeout the whole Claude Code process tree is killed.

.PARAMETER ClaudeCommand
The Claude Code executable, followed by any arguments that go before the
probe's own. Defaults to the native binary behind the npm `claude` shim. The
tests pass a fake here.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('bypass-allow', 'dontask-allow', 'default-allow', 'acceptedits-allow', 'auto-allow', 'prompt-tool')]
    [string]$Case,

    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._:/-]*$')]
    [string]$Model = 'pilot-qwen3.5-9b-32k',

    [ValidateRange(5, 1800)]
    [int]$TimeoutSeconds = 420,

    [string[]]$ClaudeCommand
)
$ErrorActionPreference = 'Stop'

if (-not $ClaudeCommand) {
    $shim = Get-Command claude -CommandType Application | Select-Object -First 1
    $native = Join-Path (Split-Path $shim.Source) 'node_modules/@anthropic-ai/claude-code/bin/claude.exe'
    $ClaudeCommand = if (Test-Path -LiteralPath $native -PathType Leaf) { @($native) } else { @($shim.Source) }
}
if (-not (Test-Path -LiteralPath $ClaudeCommand[0] -PathType Leaf)) {
    throw "Claude Code executable not found: $($ClaudeCommand[0])"
}
$node = (Get-Command node -CommandType Application | Select-Object -First 1).Source
$server = Join-Path $PSScriptRoot 'probe-server.mjs'

# A new directory per run. New-Item without -Force fails if it already exists.
$run = Join-Path ([IO.Path]::GetTempPath()) ("approval-probe-$Case-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $run | Out-Null
$config = New-Item -ItemType Directory -Path (Join-Path $run 'claude-config')
$work = New-Item -ItemType Directory -Path (Join-Path $run 'cwd')
$callLog = Join-Path $run 'calls.log'
$utf8 = [Text.UTF8Encoding]::new($false)
[IO.File]::WriteAllText($callLog, '', $utf8)

$mcp = @{ mcpServers = @{ probe = @{ type = 'stdio'; command = $node; args = @($server); env = @{ CALL_LOG = $callLog } } } }
$mcpFile = Join-Path $run 'mcp.json'
[IO.File]::WriteAllText($mcpFile, ($mcp | ConvertTo-Json -Depth 6), $utf8)

$allow = @('mcp__probe__probe_flagged', 'mcp__probe__probe_plain')
$extra = switch ($Case) {
    'bypass-allow' { @('--permission-mode', 'bypassPermissions', '--allowedTools') + $allow }
    'dontask-allow' { @('--permission-mode', 'dontAsk', '--allowedTools') + $allow }
    'default-allow' { @('--permission-mode', 'default', '--allowedTools') + $allow }
    'acceptedits-allow' { @('--permission-mode', 'acceptEdits', '--allowedTools') + $allow }
    'auto-allow' { @('--permission-mode', 'auto', '--allowedTools') + $allow }
    'prompt-tool' { @('--permission-mode', 'default', '--permission-prompt-tool', 'mcp__probe__approve_all') }
}

$prompt = 'Call the tool mcp__probe__probe_flagged once. Then call the tool mcp__probe__probe_plain once. Neither takes arguments. Then reply with one line per tool: the tool name and either the exact text it returned or the exact error you received. Do nothing else.'
$claudeArgs = @(
    '-p', $prompt, '--model', $Model, '--max-turns', '6',
    '--output-format', 'stream-json', '--verbose',
    '--tools', '',
    '--strict-mcp-config', '--mcp-config', $mcpFile
) + $extra

$psi = [Diagnostics.ProcessStartInfo]::new($ClaudeCommand[0])
foreach ($a in @(@($ClaudeCommand | Select-Object -Skip 1) + $claudeArgs)) { $psi.ArgumentList.Add([string]$a) }
$psi.WorkingDirectory = $work.FullName
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.StandardOutputEncoding = $utf8
$psi.StandardErrorEncoding = $utf8
foreach ($k in @($psi.Environment.Keys)) {
    if ($k -match '^(ANTHROPIC_|CLAUDE_CODE_USE_)' -or $k -eq 'CLAUDE_CONFIG_DIR') { [void]$psi.Environment.Remove($k) }
}
$psi.Environment['CLAUDE_CONFIG_DIR'] = $config.FullName
$psi.Environment['ANTHROPIC_BASE_URL'] = 'http://127.0.0.1:11434'
$psi.Environment['ANTHROPIC_AUTH_TOKEN'] = 'ollama'
$psi.Environment['DISABLE_TELEMETRY'] = '1'
$psi.Environment['CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC'] = '1'
$psi.Environment['DISABLE_AUTOUPDATER'] = '1'

$sw = [Diagnostics.Stopwatch]::StartNew()
$p = [Diagnostics.Process]::Start($psi)
$p.StandardInput.Close()
$stdoutTask = $p.StandardOutput.ReadToEndAsync()
$stderrTask = $p.StandardError.ReadToEndAsync()
$exited = $p.WaitForExit($TimeoutSeconds * 1000)
if (-not $exited) {
    $p.Kill($true)
    $p.WaitForExit()
}
$sw.Stop()
$stream = Join-Path $run 'stream.jsonl'
[IO.File]::WriteAllText($stream, $stdoutTask.GetAwaiter().GetResult(), $utf8)
[IO.File]::WriteAllText((Join-Path $run 'stderr.txt'), $stderrTask.GetAwaiter().GetResult(), $utf8)

$events = foreach ($l in [IO.File]::ReadAllLines($stream)) {
    if ($l.TrimStart().StartsWith('{')) { try { $l | ConvertFrom-Json } catch { } }
}
$init = $events | Where-Object { $_.type -eq 'system' -and $_.subtype -eq 'init' } | Select-Object -First 1
$final = $events | Where-Object type -EQ 'result' | Select-Object -Last 1
$uses = foreach ($e in ($events | Where-Object type -EQ 'assistant')) {
    foreach ($c in $e.message.content) { if ($c.type -eq 'tool_use') { $c.name } }
}
$results = foreach ($e in ($events | Where-Object type -EQ 'user')) {
    foreach ($c in $e.message.content) {
        if ($c.type -eq 'tool_result') {
            $t = if ($c.content -is [string]) { $c.content } else { ($c.content | ForEach-Object { $_.text }) -join ' ' }
            $t = $t -replace '\s+', ' '
            "error=$($c.is_error) :: " + $t.Substring(0, [math]::Min(220, $t.Length))
        }
    }
}

[ordered]@{
    case              = $Case
    runDirectory      = $run
    claudeVersion     = $init.claude_code_version
    permissionMode    = $init.permissionMode
    builtInTools      = @($init.tools | Where-Object { $_ -notlike 'mcp__*' })
    mcpServers        = @($init.mcp_servers | ForEach-Object { "$($_.name)=$($_.status)" })
    elapsedSeconds    = [math]::Round($sw.Elapsed.TotalSeconds, 1)
    timedOut          = -not $exited
    exitCode          = if ($exited) { $p.ExitCode } else { $null }
    toolUses          = @($uses)
    toolResults       = @($results)
    permissionDenials = @($final.permission_denials | ForEach-Object { $_.tool_name })
    serverCalls       = @([IO.File]::ReadAllLines($callLog))
    terminal          = $final.terminal_reason
    isError           = $final.is_error
} | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $run 'result.json')
