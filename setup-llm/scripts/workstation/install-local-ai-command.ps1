#Requires -Version 7.0
<#
.SYNOPSIS
Makes Invoke-LocalAI available in the current user's PowerShell profile.

.DESCRIPTION
Opt-in (design/local-command.md, Installer). Adds one Import-Module line to
$PROFILE and nothing else. Reports the Ollama settings that decide where a
prompt can end up, and changes none of them.
#>
[CmdletBinding(SupportsShouldProcess)]
param()

# A profile that cannot be read or written must stop the script, not be reported
# as done. The module's own preference does not reach this scope.
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot '../modules/Setup.psm1') -Force

Write-Step 'Installing the Invoke-LocalAI command'

foreach ($name in 'node', 'ollama') {
    if (-not (Test-CommandAvailable -Name $name)) {
        Write-WarningMessage "$name was not found. Invoke-LocalAI needs it."
    }
}

# The command reads none of these, and Ollama's own service may see other values
# than this session does.
$scopes = @('Process')
if ($IsWindows) { $scopes += 'User', 'Machine' }
foreach ($name in 'OLLAMA_NO_CLOUD', 'OLLAMA_DEBUG', 'OLLAMA_DEBUG_LOG_REQUESTS') {
    $found = foreach ($scope in $scopes) {
        $value = [Environment]::GetEnvironmentVariable($name, $scope)
        if ($value) { "$value ($scope)" }
    }
    Write-Output "${name}: $(if ($found) { $found -join ', ' } else { 'not set' })"
}
$settings = Join-Path $HOME '.ollama/server.json'
$disabled = 'not set'
if (Test-Path -LiteralPath $settings) {
    try {
        $value = (Get-Content -LiteralPath $settings -Raw | ConvertFrom-Json -AsHashtable)['disable_ollama_cloud']
        if ($null -ne $value) { $disabled = "$value" }
    } catch { $disabled = 'unreadable' }
}
Write-Output "disable_ollama_cloud in ${settings}: $disabled"
Write-Output 'These are what this session sees; an Ollama service can run with others.'

$module = (Resolve-Path (Join-Path $PSScriptRoot '../modules/LocalAI.psm1')).Path
$line = "Import-Module '$([System.Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($module))'"
$text = if (Test-Path -LiteralPath $PROFILE) { [string](Get-Content -LiteralPath $PROFILE -Raw) } else { '' }
$lines = $text -split '\r?\n'

if ($lines -contains $line) {
    Write-Success "The profile already imports the module: $PROFILE"
    return
}
$other = @($lines -match '^\s*Import-Module\b.*(?<![\w.-])LocalAI\.psm1')
if ($other) {
    Write-WarningMessage "The profile imports the module from elsewhere; leaving it unchanged: $($other[0])"
    return
}
if (-not $PSCmdlet.ShouldProcess($PROFILE, "Add $line")) { return }

$directory = Split-Path $PROFILE
if (-not (Test-Path -LiteralPath $directory)) { $null = New-Item -ItemType Directory -Path $directory }
# A profile without a final newline would otherwise gain a broken last line.
if ($text -and -not $text.EndsWith("`n")) { $line = [Environment]::NewLine + $line }
Add-Content -LiteralPath $PROFILE -Value $line
Write-Success "Added to $PROFILE. Open a new session to use Invoke-LocalAI."
