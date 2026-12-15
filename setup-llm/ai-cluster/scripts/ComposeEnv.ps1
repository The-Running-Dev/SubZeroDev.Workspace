# Dot-source library: reads .env as the gateway's Compose run does, by asking Compose,
# so quoting, inline comments and process environment overrides cannot drift from it.
# The values hold secrets: never print them.

Set-StrictMode -Version Latest

# The cluster's own setting names; the rest of the process environment is not returned.
$script:ClusterKeyPattern = '^(LITELLM|LOCAL|WEBUI|GATEWAY)_'

function Get-ComposeEnvMap {
    # NamedOnly returns only the settings the file names, for output that gets shared.
    # FileOnly also stops the process environment overriding them, for callers that
    # are about to edit the file and must judge what the file itself says.
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][AllowEmptyString()][string[]]$Lines,
        [switch]$FileOnly,
        [switch]$NamedOnly
    )

    $named = @(foreach ($line in $Lines) {
        if ($line -match '^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.-]*)\s*[=:]') { $Matches[1] }
    })
    $path = [System.IO.Path]::GetTempFileName()
    $hidden = @{}
    try {
        [System.IO.File]::WriteAllLines($path, $Lines)
        if ($FileOnly) {
            # Not Remove-Item Env: - that does nothing under -WhatIf.
            # Only the names the file sets: its ${...} references still need the rest.
            foreach ($name in @([System.Environment]::GetEnvironmentVariables().Keys)) {
                if ($name -in $named) {
                    $hidden[$name] = [System.Environment]::GetEnvironmentVariable($name)
                    # NullString: a plain $null arrives as '', which .NET 9 keeps as a set, empty value.
                    [System.Environment]::SetEnvironmentVariable($name, [NullString]::Value)
                }
            }
        }
        # An empty project: compose.yaml's required settings must not stop the read.
        $output = @('services: {}' | & docker compose --project-name ai-cluster-env --file - --env-file $path config --environment 2>&1)
        if ($LASTEXITCODE -ne 0) {
            # Compose quotes the offending text, which can be a secret: stop at the first quote.
            $reason = @($output | ForEach-Object { [string]$_ } | Where-Object { $_ -notmatch 'level=warning' }) -join ' '
            $reason = $reason.Replace($path, '.env') -replace '(?s)["''].*$', '(value withheld)'
            throw "docker compose could not read .env: $reason"
        }
    }
    finally {
        foreach ($name in $hidden.Keys) { [System.Environment]::SetEnvironmentVariable($name, $hidden[$name]) }
        [System.IO.File]::Delete($path)
    }

    $map = @{}
    foreach ($line in $output) {
        if ($line -isnot [string]) { continue }
        $name, $value = $line -split '=', 2
        if ($null -ne $value -and ($name -in $named -or (-not ($FileOnly -or $NamedOnly) -and $name -match $script:ClusterKeyPattern))) { $map[$name] = $value }
    }
    return $map
}
