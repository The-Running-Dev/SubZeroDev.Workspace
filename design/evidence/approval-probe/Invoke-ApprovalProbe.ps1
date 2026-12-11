[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Case,
    [string]$Model = 'pilot-qwen3.5-9b-32k',
    [int]$TimeoutSeconds = 420
)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$out = Join-Path $root "out\$Case"
if (Test-Path $out) { Remove-Item -Recurse -Force $out }
New-Item -ItemType Directory -Force $out | Out-Null
$callLog = Join-Path $out 'calls.log'
New-Item -ItemType File -Force $callLog | Out-Null

$server = Join-Path $root 'probe-server.mjs'
$mcp = @{ mcpServers = @{ probe = @{ type = 'stdio'; command = 'node'; args = @($server); env = @{ CALL_LOG = $callLog } } } }
$mcpFile = Join-Path $out 'mcp.json'
$mcp | ConvertTo-Json -Depth 6 | Out-File -Encoding utf8 -LiteralPath $mcpFile

$allow = @('mcp__probe__probe_flagged', 'mcp__probe__probe_plain')
$extra = switch ($Case) {
    'bypass-allow'      { @('--permission-mode', 'bypassPermissions', '--allowedTools') + $allow }
    'dontask-allow'     { @('--permission-mode', 'dontAsk', '--allowedTools') + $allow }
    'default-allow'     { @('--permission-mode', 'default', '--allowedTools') + $allow }
    'acceptedits-allow' { @('--permission-mode', 'acceptEdits', '--allowedTools') + $allow }
    'auto-allow'        { @('--permission-mode', 'auto', '--allowedTools') + $allow }
    'prompt-tool'       { @('--permission-mode', 'default', '--permission-prompt-tool', 'mcp__probe__approve_all') }
    default { throw "unknown case $Case" }
}

$env:CLAUDE_CONFIG_DIR = Join-Path $root 'cc-config'
$env:ANTHROPIC_BASE_URL = 'http://127.0.0.1:11434'; $env:ANTHROPIC_AUTH_TOKEN = 'ollama'; $env:ANTHROPIC_API_KEY = ''
$env:DISABLE_TELEMETRY = '1'; $env:CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = '1'; $env:DISABLE_AUTOUPDATER = '1'

$prompt = 'Call the tool mcp__probe__probe_flagged once. Then call the tool mcp__probe__probe_plain once. Neither takes arguments. Then reply with one line per tool: the tool name and either the exact text it returned or the exact error you received. Do nothing else.'
$work = Join-Path $out 'cwd'; New-Item -ItemType Directory -Force $work | Out-Null
$stream = Join-Path $out 'stream.jsonl'
$claudeArgs = @('-p', $prompt, '--model', $Model, '--max-turns', '6', '--output-format', 'stream-json', '--verbose', '--strict-mcp-config', '--mcp-config', $mcpFile) + $extra

$sw = [Diagnostics.Stopwatch]::StartNew()
$job = Start-Job -ScriptBlock { param($dir, $a, $tf) Set-Location $dir; & claude @a 2>&1 | Out-File -Encoding utf8 -LiteralPath $tf } -ArgumentList $work, $claudeArgs, $stream
$done = Wait-Job $job -Timeout $TimeoutSeconds
if (-not $done) { Stop-Job $job }
Remove-Job $job -Force
$sw.Stop()

$events = foreach ($l in (Get-Content $stream -ErrorAction SilentlyContinue)) { if ($l.TrimStart().StartsWith('{')) { try { $l | ConvertFrom-Json } catch {} } }
$init = $events | Where-Object { $_.type -eq 'system' -and $_.subtype -eq 'init' } | Select-Object -First 1
$final = $events | Where-Object type -eq 'result' | Select-Object -Last 1
$uses = foreach ($e in ($events | Where-Object type -eq 'assistant')) { foreach ($c in $e.message.content) { if ($c.type -eq 'tool_use') { $c.name } } }
$results = foreach ($e in ($events | Where-Object type -eq 'user')) { foreach ($c in $e.message.content) { if ($c.type -eq 'tool_result') { $t = if ($c.content -is [string]) { $c.content } else { ($c.content | ForEach-Object { $_.text }) -join ' ' }; "error=$($c.is_error) :: " + ($t -replace '\s+', ' ').Substring(0, [math]::Min(220, ($t -replace '\s+', ' ').Length)) } } }

[ordered]@{
    case = $Case; claudeVersion = $init.claude_code_version; permissionMode = $init.permissionMode
    mcpServers = @($init.mcp_servers | ForEach-Object { "$($_.name)=$($_.status)" })
    elapsedSeconds = [math]::Round($sw.Elapsed.TotalSeconds, 1); timedOut = -not $done
    toolUses = @($uses); toolResults = @($results)
    permissionDenials = @($final.permission_denials | ForEach-Object { $_.tool_name })
    serverCalls = @(Get-Content $callLog)
    terminal = $final.terminal_reason; isError = $final.is_error
} | ConvertTo-Json -Depth 5 | Tee-Object -FilePath (Join-Path $out 'result.json')
