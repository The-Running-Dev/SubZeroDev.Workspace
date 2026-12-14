# Invoke-LocalAI (design/local-command.md). It checks parameters, collects
# pipeline input and starts scripts/invoke-local-ai.ts under Node's permission
# model. It holds no inference logic.

# PowerShell decodes a native command's output, such as git diff, with this
# encoding before any function sees it, so it is set when the module loads
# (decision log, S11).
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) }
catch { Write-Verbose "The console output encoding could not be set: $_" }

$script:Entry = Join-Path (Split-Path $PSScriptRoot) 'invoke-local-ai.ts'
$script:Client = Join-Path (Split-Path $PSScriptRoot) 'local-inference.ts'

function Write-LocalAIFailure([string] $Category, [string] $Message) {
    [Console]::Error.WriteLine("Invoke-LocalAI: ${Category}: $Message")
    $global:LASTEXITCODE = 1
}

# The one file -Path names, with a link followed, or nothing after a refusal.
function Resolve-LocalAIFile([string] $Path) {
    if ($IsWindows -and ($Path -replace '^[A-Za-z]:', '').Contains(':')) {
        return Write-LocalAIFailure 'not-a-file' 'A stream or drive path is not a file.'
    }
    # Node reads '*' in a grant as a wildcard.
    if ($Path.Contains('*')) { return Write-LocalAIFailure 'not-a-file' 'A wildcard pattern is not one file.' }
    try {
        $expanded = $Path -replace '^~(?=$|[\\/])', $HOME
        $full = [System.IO.Path]::GetFullPath($expanded, (Get-Location -PSProvider FileSystem).ProviderPath)
        if ($full.StartsWith('\\.\')) { return Write-LocalAIFailure 'not-a-file' 'A device is not a file.' }
        if ([System.IO.Directory]::Exists($full)) { return Write-LocalAIFailure 'not-a-file' 'The path is a directory.' }
        if (-not [System.IO.File]::Exists($full)) {
            if ($Path -match '[?\[]') { return Write-LocalAIFailure 'not-a-file' 'A wildcard pattern is not one file.' }
            return Write-LocalAIFailure 'file-not-found' 'The file does not exist.'
        }
        $target = [System.IO.File]::ResolveLinkTarget($full, $true)
        if ($target) { $full = $target.FullName }
        if ($full.Contains('*')) { return Write-LocalAIFailure 'not-a-file' 'The target cannot be granted alone.' }
        return $full
    } catch {
        return Write-LocalAIFailure 'file-not-found' 'The path could not be resolved.'
    }
}

# No NODE_ variable reaches Node: NODE_OPTIONS can widen the permissions or
# stop Node from starting, and others make it print or write.
function Get-NodeStart([string] $Node, [string[]] $Argument) {
    $start = [System.Diagnostics.ProcessStartInfo]::new($Node)
    foreach ($value in $Argument) { $start.ArgumentList.Add($value) }
    foreach ($name in @($start.Environment.Keys) -like 'NODE_*') { $null = $start.Environment.Remove($name) }
    $start.RedirectStandardOutput = $true
    return $start
}

# Newer Node also denies network access under the permission model.
function Test-NodeNetworkFlag([string] $Node) {
    $start = Get-NodeStart $Node '-p', "process.allowedNodeEnvironmentFlags.has('--allow-net')"
    $process = [System.Diagnostics.Process]::Start($start)
    try { return $process.StandardOutput.ReadToEnd().Trim() -eq 'true' }
    finally { $process.WaitForExit() }
}

function Invoke-LocalAI {
    # A simple function on purpose: $input takes the pipeline without adding a
    # parameter, and a mistyped one is refused below in the command's own format.
    param(
        [string] $Task,
        [string] $Model,
        [string] $Device,
        [string] $Path,
        [string] $OllamaUrl,
        [string] $ContextSize,
        [string] $OutputReserve,
        [string] $TimeoutSeconds
    )
    $piped = $MyInvocation.ExpectingInput
    $hasPath = $PSBoundParameters.ContainsKey('Path')
    if ($args.Count) { return Write-LocalAIFailure 'invalid-arguments' 'An unknown parameter was given.' }
    if (-not $Task -or -not $Model -or -not $Device) {
        return Write-LocalAIFailure 'invalid-arguments' '-Task, -Model and -Device are all required.'
    }
    if ($piped -eq $hasPath) {
        return Write-LocalAIFailure 'invalid-arguments' 'Give the input through the pipeline or with -Path, not both.'
    }
    $file = $null
    if ($hasPath) {
        $file = Resolve-LocalAIFile $Path
        if (-not $file) { return }
    }
    $excerpt = if ($piped) { (@($input) | ForEach-Object { "$_" -replace "`r`n", "`n" }) -join "`n" } else { '' }

    $node = Get-Command node -CommandType Application -ErrorAction SilentlyContinue |
        Where-Object Extension -NotIn '.cmd', '.bat' | Select-Object -First 1
    if (-not $node) { return Write-LocalAIFailure 'runtime-error' 'Node.js was not found.' }

    try {
        $arguments = @('--permission', '--no-warnings')
        if (Test-NodeNetworkFlag $node.Source) { $arguments += '--allow-net' }
    } catch { return Write-LocalAIFailure 'runtime-error' 'The command could not be started.' }
    $start = Get-NodeStart $node.Source $arguments
    foreach ($readable in @($script:Entry, $script:Client, $file).Where({ $_ })) {
        $start.ArgumentList.Add("--allow-fs-read=$readable")
    }
    $start.ArgumentList.Add($script:Entry)
    $values = [ordered]@{ task = $Task; model = $Model; device = $Device }
    if ($PSBoundParameters.ContainsKey('OllamaUrl')) { $values.url = $OllamaUrl }
    if ($PSBoundParameters.ContainsKey('ContextSize')) { $values.contextSize = $ContextSize }
    if ($PSBoundParameters.ContainsKey('OutputReserve')) { $values.outputReserve = $OutputReserve }
    if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $values.timeoutSeconds = $TimeoutSeconds }
    if ($file) { $values.path = $file }
    foreach ($name in $values.Keys) { $start.ArgumentList.Add("$name=$($values[$name])") }

    $utf8 = [System.Text.UTF8Encoding]::new($false)
    $start.WorkingDirectory = Split-Path $script:Entry
    $start.RedirectStandardInput = $start.RedirectStandardError = $true
    $start.StandardInputEncoding = $start.StandardOutputEncoding = $start.StandardErrorEncoding = $utf8

    $process = $null
    try {
        try { $process = [System.Diagnostics.Process]::Start($start) }
        catch { return Write-LocalAIFailure 'runtime-error' 'The command could not be started.' }
        $output = $process.StandardOutput.ReadToEndAsync()
        $errors = $process.StandardError.ReadToEndAsync()
        try {
            $process.StandardInput.Write($excerpt)
            $process.StandardInput.Close()
        } catch [System.IO.IOException] {
            Write-Verbose 'The entry stopped before reading all of its input.'
        }
        # Short waits, so Ctrl+C or a stopped pipeline is noticed.
        while (-not $process.WaitForExit(100)) { }
        $text = $output.GetAwaiter().GetResult()
        [Console]::Error.Write($errors.GetAwaiter().GetResult())
        $global:LASTEXITCODE = [int] ($process.ExitCode -ne 0)
        if ($process.ExitCode -eq 0) { $text -replace '\n$', '' }
    } finally {
        if ($process -and -not $process.HasExited) {
            # Ending the entry closes its connection to Ollama.
            $process.Kill($true)
            $process.WaitForExit()
            Write-LocalAIFailure 'cancelled' 'The call was cancelled.'
        }
    }
}

Export-ModuleMember -Function Invoke-LocalAI
