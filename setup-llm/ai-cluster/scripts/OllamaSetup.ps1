# Dot-source library for setup-ai-cluster.ps1 -Ollama: .env editing and route model
# selection. No I/O, so tests can drive it with plain line arrays.

Set-StrictMode -Version Latest

$script:PlaceholderPattern = '(?i)replace[_-]?me|changeme|example|your[_-]?key|todo'

function Get-EnvLineMap {
    # Active (uncommented) KEY=VALUE lines. The last one wins, as in Compose.
    param([string[]]$Lines)

    $map = @{}
    foreach ($line in $Lines) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=(.*)$') { $map[$Matches[1]] = $Matches[2].Trim() }
    }
    return $map
}

function Test-EnvReference {
    # Whether the line that sets Key takes its value from a variable.
    param([string[]]$Lines, [Parameter(Mandatory)][string]$Key)

    $line = @($Lines -match "^\s*(?:export\s+)?$Key\s*[=:]") | Select-Object -Last 1
    return ($line -replace '\s#.*$') -match '\$\{?[A-Za-z_]'
}

function Set-EnvLine {
    param([string[]]$Lines, [Parameter(Mandatory)][string]$Key, [Parameter(Mandatory)][string]$Value)

    $pattern = '^\s*' + [regex]::Escape($Key) + '\s*='
    $found = $false
    $result = @(foreach ($line in $Lines) {
        if ($line -match $pattern) { $found = $true; "$Key=$Value" } else { $line }
    })
    if (-not $found) { $result += "$Key=$Value" }
    return $result
}

function Get-OllamaProfile {
    # The commented "Ollama + Gemma 4 profile" block in .env.example is the one list
    # of routes and models; setup applies that block rather than keeping its own copy.
    param([string[]]$ExampleLines, [int]$Port = 11434)

    $routes = [ordered]@{}
    $inBlock = $false
    foreach ($line in $ExampleLines) {
        if ($line -match '^#\s*Ollama \+ Gemma 4 profile') { $inBlock = $true; continue }
        if (-not $inBlock) { continue }
        if ([string]::IsNullOrWhiteSpace($line)) { break }
        if ($line -match '^#\s*(LOCAL_[A-Z_]+)=(\S+)\s*$') {
            $routes[$Matches[1]] = $Matches[2].Replace(':11434/', ":$Port/")
        }
    }
    if ($routes.Count -eq 0) { throw 'No Ollama profile block was found in .env.example.' }
    return $routes
}

function Update-ClusterEnv {
    # Fills placeholder secrets and applies the Ollama profile. A value the operator
    # set themselves is kept and reported; only placeholders and shipped defaults change.
    # Current holds the values of those lines as Compose reads them. A line that refers
    # to a variable is the operator's, even when it reads as empty in this shell.
    param(
        [string[]]$Lines,
        [string[]]$ExampleLines,
        [int]$Port = 11434,
        [System.Collections.IDictionary]$Current = (Get-EnvLineMap -Lines $Lines)
    )

    $result = @($Lines)
    $changed = [System.Collections.Generic.List[string]]::new()
    $kept = [System.Collections.Generic.List[string]]::new()

    foreach ($key in 'LITELLM_MASTER_KEY', 'LOCAL_INFERENCE_API_KEY', 'WEBUI_SECRET_KEY') {
        if (Test-EnvReference -Lines $Lines -Key $key) { continue }
        $value = $Current[$key]
        if ([string]::IsNullOrWhiteSpace($value) -or $value -match $script:PlaceholderPattern) {
            $secret = [Convert]::ToHexString([System.Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
            if ($key -eq 'LITELLM_MASTER_KEY') { $secret = "sk-$secret" }
            $result = @(Set-EnvLine -Lines $result -Key $key -Value $secret)
            $changed.Add($key)
        }
    }

    $defaults = Get-EnvLineMap -Lines $ExampleLines
    $routes = Get-OllamaProfile -ExampleLines $ExampleLines -Port $Port
    foreach ($key in $routes.Keys) {
        $value = $Current[$key]
        if ($value -eq $routes[$key]) { continue }
        if (Test-EnvReference -Lines $Lines -Key $key) {
            $kept.Add("$key=$value")
        }
        elseif ([string]::IsNullOrWhiteSpace($value) -or $value -eq $defaults[$key]) {
            $result = @(Set-EnvLine -Lines $result -Key $key -Value $routes[$key])
            $changed.Add($key)
        }
        else {
            $kept.Add("$key=$value")
        }
    }

    return [pscustomobject]@{ Lines = $result; Changed = @($changed); Kept = @($kept) }
}

function Get-OllamaRouteModels {
    # Which local tags the effective .env sends to Ollama, split by how they are verified.
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Settings, [int]$Port = 11434)

    $chat = [System.Collections.Generic.List[string]]::new()
    $embeddings = [System.Collections.Generic.List[string]]::new()
    $image = [System.Collections.Generic.List[object]]::new()
    foreach ($route in 'CODING', 'GENERAL', 'VISION', 'MULTIMODAL', 'FAST', 'EMBEDDINGS') {
        # As in compose.yaml: an unset or empty alias setting is the coding one.
        $alias = @{}
        foreach ($name in 'BASE_URL', 'MODEL') {
            $key = "LOCAL_${route}_$name"
            if ($route -in 'GENERAL', 'VISION', 'MULTIMODAL' -and [string]::IsNullOrWhiteSpace($Settings[$key])) { $key = "LOCAL_CODING_$name" }
            $alias[$name] = [string]$Settings[$key]
        }
        if ($alias['BASE_URL'] -notmatch ":$Port(/|$)") { continue }
        $model = $alias['MODEL'] -replace '^openai/', ''
        if ([string]::IsNullOrWhiteSpace($model)) { throw "LOCAL_${route}_BASE_URL points at Ollama but LOCAL_${route}_MODEL is empty." }
        if ($model -match '[:-]cloud$') { throw "LOCAL_${route}_MODEL names an Ollama cloud tag ($model); it would send prompts off this machine." }
        # Capabilities are asked of this machine's Ollama, so only routes that reach it.
        if ($route -in 'VISION', 'MULTIMODAL' -and $alias['BASE_URL'] -match '//(host\.docker\.internal|127\.0\.0\.1|localhost|\[::1\]):') { $image.Add([pscustomobject]@{ Route = $route; Model = $model }) }
        # Not "$list = if ...": an empty list leaving an if block unrolls to $null.
        if ($route -eq 'EMBEDDINGS') { $list = $embeddings } else { $list = $chat }
        if (-not $list.Contains($model)) { $list.Add($model) }
    }
    return [pscustomobject]@{ Chat = @($chat); Embeddings = @($embeddings); Image = @($image) }
}

function Assert-OllamaImageRoute {
    # A text-only model behind vision or multimodal must fail here, not answer
    # without the image. GetCapability returns what /api/show lists for a model.
    param([object[]]$ImageRoutes, [Parameter(Mandatory)][scriptblock]$GetCapability)

    foreach ($entry in $ImageRoutes) {
        if (@(& $GetCapability $entry.Model) -notcontains 'vision') {
            throw "LOCAL_$($entry.Route)_MODEL resolves to $($entry.Model), which has no image input. Set LOCAL_$($entry.Route)_MODEL in .env to a model that takes images."
        }
    }
}
