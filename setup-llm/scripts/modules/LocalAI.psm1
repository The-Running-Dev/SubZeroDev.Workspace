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

# The one file -Path names, or nothing after a refusal.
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
        return $full
    } catch {
        return Write-LocalAIFailure 'file-not-found' 'The path could not be resolved.'
    }
}

# How a process ends when Ctrl+C or a signal takes it.
$script:CancelCodes = -1073741510, 130, 143

# No NODE_ variable reaches Node: NODE_OPTIONS can widen the permissions or
# stop Node from starting, and others make it print or write.
function Get-NodeStart([string] $Node, [string[]] $Argument) {
    $start = [System.Diagnostics.ProcessStartInfo]::new($Node)
    foreach ($value in $Argument) { $start.ArgumentList.Add($value) }
    foreach ($name in @($start.Environment.Keys) -like 'NODE_*') { $null = $start.Environment.Remove($name) }
    $start.RedirectStandardOutput = $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = $start.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    return $start
}

# Whether this Node also denies network access under the permission model, then
# the real path of each file. A grant and Node's loader must name the same path,
# and only the operating system's own walk follows every link correctly.
function Get-NodeFact([string] $Node, [string[]] $Path) {
    $code = "JSON.stringify([process.allowedNodeEnvironmentFlags.has('--allow-net'), ...process.argv.slice(1).map((path) => require('node:fs').realpathSync(path))])"
    $process = [System.Diagnostics.Process]::Start((Get-NodeStart $Node (@('-p', $code) + $Path)))
    try {
        $errors = $process.StandardError.ReadToEndAsync()
        $facts = $process.StandardOutput.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop
        $null = $errors.GetAwaiter().GetResult()
    } catch {
        $process.WaitForExit()
        if ($process.ExitCode -in $script:CancelCodes) { return }
        throw
    } finally { $process.WaitForExit() }
    if ($process.ExitCode -in $script:CancelCodes) { return }
    if ($process.ExitCode -ne 0 -or @($facts).Count -ne $Path.Count + 1) { throw 'Node.js gave no paths.' }
    return $facts
}

# Everything Node is started with: the entry may read these files and no more.
function Get-LocalAIArgument([bool] $NetworkFlag, [string[]] $Readable) {
    '--permission'
    '--no-warnings'
    if ($NetworkFlag) { '--allow-net' }
    foreach ($path in $Readable) { "--allow-fs-read=$path" }
    $Readable[0]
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
    # Far over the client's limit, and too long for a command line.
    if ($Task.Length -gt 8000) { return Write-LocalAIFailure 'input-too-large' 'The task is too long.' }
    if ($piped -eq $hasPath) {
        return Write-LocalAIFailure 'invalid-arguments' 'Give the input through the pipeline or with -Path, not both.'
    }
    # From here every way out sets the exit code, so one that did not was stopped.
    $process = $null
    $global:LASTEXITCODE = $null
    try {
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
            $facts = @(Get-NodeFact $node.Source @(@($script:Entry, $script:Client, $file).Where({ $_ })))
        } catch { return Write-LocalAIFailure 'runtime-error' 'The command could not be started.' }
        if (-not $facts) { return Write-LocalAIFailure 'cancelled' 'The call was cancelled.' }
        $readable = @($facts | Select-Object -Skip 1)
        if ($file) {
            $file = $readable[-1]
            # Node reads '*' in a grant as a wildcard.
            if ($file.Contains('*')) { return Write-LocalAIFailure 'not-a-file' 'The target cannot be granted alone.' }
        }
        $start = Get-NodeStart $node.Source @(Get-LocalAIArgument $facts[0] $readable)
        $values = [ordered]@{ task = $Task; model = $Model; device = $Device }
        if ($PSBoundParameters.ContainsKey('OllamaUrl')) { $values.url = $OllamaUrl }
        if ($PSBoundParameters.ContainsKey('ContextSize')) { $values.contextSize = $ContextSize }
        if ($PSBoundParameters.ContainsKey('OutputReserve')) { $values.outputReserve = $OutputReserve }
        if ($PSBoundParameters.ContainsKey('TimeoutSeconds')) { $values.timeoutSeconds = $TimeoutSeconds }
        if ($file) { $values.path = $file }
        foreach ($name in $values.Keys) { $start.ArgumentList.Add("$name=$($values[$name])") }

        $utf8 = [System.Text.UTF8Encoding]::new($false)
        $start.WorkingDirectory = Split-Path $readable[0]
        $start.RedirectStandardInput = $true
        $start.StandardInputEncoding = $utf8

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
        $line = $errors.GetAwaiter().GetResult().TrimEnd("`r", "`n")
        if ($process.ExitCode -eq 0) {
            $global:LASTEXITCODE = 0
            $text -replace '\n$', ''
        } elseif ($line -match '^Invoke-LocalAI: [a-z-]+: [^\r\n]*\z') {
            [Console]::Error.WriteLine($line)
            $global:LASTEXITCODE = 1
        } elseif ($process.ExitCode -in $script:CancelCodes) {
            # Ctrl+C reached Node before it could answer for itself.
            Write-LocalAIFailure 'cancelled' 'The call was cancelled.'
        } else {
            # Never Node's own text: it holds paths and may quote input.
            Write-LocalAIFailure 'runtime-error' 'Node.js stopped without a result.'
        }
    } finally {
        # Ending the entry closes its connection to Ollama.
        if ($process -and -not $process.HasExited) {
            $process.Kill($true)
            $process.WaitForExit()
        }
        if ($null -eq $global:LASTEXITCODE) { Write-LocalAIFailure 'cancelled' 'The call was cancelled.' }
    }
}

Export-ModuleMember -Function Invoke-LocalAI
