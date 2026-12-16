# Dot-source library for doctor-ai-cluster.ps1: is Open WebUI locked down? The
# finding functions are pure so tests can drive them with recorded values; only
# Get-OpenWebUiContainer touches Docker, and it only reads.

Set-StrictMode -Version Latest

function Test-WebUiAuthOn {
    # Empty means on (Compose defaults WEBUI_AUTH to true). Anything but true counts as
    # off, which is the safe direction if Open WebUI reads the value more loosely.
    param([string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return $true }
    return $Value.Trim().Trim('"', "'").Trim().ToLowerInvariant() -eq 'true'
}

function Test-LoopbackHostAddress {
    # $true loopback, $false anything else (including "all interfaces", which is ''),
    # $null when the address is a Compose variable that was not resolved.
    param([AllowEmptyString()][string]$Address)

    if ($Address -match '\$') { return $null }
    $value = $Address.Trim().Trim('[', ']')
    if ($value -eq 'localhost') { return $true }

    $parsed = $null
    if ([System.Net.IPAddress]::TryParse($value, [ref]$parsed)) {
        return [System.Net.IPAddress]::IsLoopback($parsed)
    }
    return $false
}

function Get-ComposePublishedAddress {
    # The host address of each port a compose service publishes; '' means every interface.
    param([Parameter(Mandatory)][string]$ComposeText, [Parameter(Mandatory)][string]$Service)

    $inServices = $false
    $inService = $false
    $inPorts = $false
    $addresses = @()

    foreach ($line in ($ComposeText -split "\r?\n")) {
        if ($line -match '^\S') { $inServices = $line -match '^services:\s*$'; $inService = $false; $inPorts = $false; continue }
        if (-not $inServices) { continue }
        if ($line -match '^  (\S[^:]*):\s*$') { $inService = $Matches[1] -eq $Service; $inPorts = $false; continue }
        if (-not $inService) { continue }
        if ($line -match '^    ports:\s*$') { $inPorts = $true; continue }
        if ($line -match '^    \S') { $inPorts = $false; continue }

        if ($inPorts -and $line -match '^\s+-\s*["'']?([^"''\s#]+)') {
            $spec = $Matches[1]
            if ($spec -match '\$') { $addresses += '${unresolved}'; continue }
            if ($spec -match '^(?:(\[[^\]]+\]|[^:]+):)?\d+(?:-\d+)?:\d+(?:-\d+)?(?:/\w+)?$') {
                $addresses += [string]$Matches[1]
            }
            elseif ($spec -match '^\d+(?:-\d+)?(?:/\w+)?$') { $addresses += '' }
        }
    }
    return $addresses
}

function Get-PublishedAddressFromPortsText {
    # docker ps prints "127.0.0.1:3001->8080/tcp, [::]:3001->8080/tcp"; exposed-only ports
    # have no arrow and are not published.
    param([string]$PortsText)

    $addresses = @()
    foreach ($entry in ([string]$PortsText -split ',')) {
        if ($entry.Trim() -match '^(\[[^\]]+\]|[^:\s]+):\d+(?:-\d+)?->') { $addresses += $Matches[1].Trim('[', ']') }
    }
    return $addresses
}

function Get-OpenWebUiConfigFinding {
    # EnvMap is .env as Compose reads it ($null when it could not be read); ComposeText is compose.yaml.
    param($EnvMap, [string]$ComposeText)

    $findings = @()

    if ($null -ne $EnvMap) {
        $secret = if ($EnvMap.ContainsKey('WEBUI_SECRET_KEY')) { [string]$EnvMap['WEBUI_SECRET_KEY'] } else { '' }
        $secretPlaceholder = [string]::IsNullOrWhiteSpace($secret) -or $secret -match '(?i)replace[_-]?me|changeme|example|your[_-]?key|todo'
        $findings += if ($secretPlaceholder) {
            [ordered]@{ name = 'open-webui-secret-key'; status = 'warning'; message = 'WEBUI_SECRET_KEY is missing or placeholder in .env' }
        }
        else {
            [ordered]@{ name = 'open-webui-secret-key'; status = 'ok'; message = 'WEBUI_SECRET_KEY looks configured' }
        }

        $auth = if ($EnvMap.ContainsKey('WEBUI_AUTH')) { [string]$EnvMap['WEBUI_AUTH'] } else { '' }
        $findings += if (Test-WebUiAuthOn -Value $auth) {
            [ordered]@{ name = 'open-webui-auth'; status = 'ok'; message = 'WEBUI_AUTH is on in .env, so Open WebUI asks for sign-in' }
        }
        else {
            [ordered]@{ name = 'open-webui-auth'; status = 'warning'; message = "WEBUI_AUTH is '$auth' in .env, so Open WebUI would start without sign-in. Set it to true unless this is local-only experimentation." }
        }
    }

    if ($ComposeText) {
        $addresses = @(Get-ComposePublishedAddress -ComposeText $ComposeText -Service 'open-webui')
        $verdicts = @($addresses | ForEach-Object { Test-LoopbackHostAddress -Address $_ })
        $shown = (@($addresses | ForEach-Object { if ($_ -eq '') { 'every interface' } else { $_ } }) -join ', ')

        $findings += if ($addresses.Count -eq 0) {
            [ordered]@{ name = 'open-webui-compose-port'; status = 'warning'; message = 'compose.yaml publishes no port for open-webui, so the bind address was not checked.' }
        }
        elseif ($verdicts -contains $false) {
            [ordered]@{ name = 'open-webui-compose-port'; status = 'error'; message = "compose.yaml publishes Open WebUI on $shown, which is not loopback. Bind it to 127.0.0.1." }
        }
        elseif ($verdicts -contains $null) {
            [ordered]@{ name = 'open-webui-compose-port'; status = 'warning'; message = 'compose.yaml publishes Open WebUI on an address set by a variable, so loopback was not confirmed.' }
        }
        else {
            [ordered]@{ name = 'open-webui-compose-port'; status = 'ok'; message = "compose.yaml publishes Open WebUI on loopback only ($shown)" }
        }
    }

    return $findings
}

function Get-OpenWebUiLiveFinding {
    # Container is what Get-OpenWebUiContainer returned: $null when none is running.
    param($Container)

    if ($null -eq $Container) {
        return @([ordered]@{ name = 'open-webui-live'; status = 'skipped'; message = 'Open WebUI is not running (the ui profile is off), so the live posture was not checked.' })
    }

    $findings = @()
    $addresses = @(Get-PublishedAddressFromPortsText -PortsText $Container.Ports)
    $verdicts = @($addresses | ForEach-Object { Test-LoopbackHostAddress -Address $_ })
    $shown = $addresses -join ', '

    $findings += if ($addresses.Count -eq 0) {
        [ordered]@{ name = 'open-webui-live-port'; status = 'warning'; message = "$($Container.Name) publishes no port, so the bind address was not checked." }
    }
    elseif ($verdicts -contains $false) {
        [ordered]@{ name = 'open-webui-live-port'; status = 'error'; message = "$($Container.Name) is published on $shown, which is not loopback." }
    }
    else {
        [ordered]@{ name = 'open-webui-live-port'; status = 'ok'; message = "$($Container.Name) is published on loopback only ($shown)" }
    }

    $findings += if (Test-WebUiAuthOn -Value $Container.Auth) {
        [ordered]@{ name = 'open-webui-live-auth'; status = 'ok'; message = "$($Container.Name) runs with sign-in on" }
    }
    else {
        [ordered]@{ name = 'open-webui-live-auth'; status = 'warning'; message = "$($Container.Name) runs with WEBUI_AUTH='$($Container.Auth)', so it has no sign-in." }
    }

    $findings += if ($Container.Status -match '\(unhealthy\)') {
        [ordered]@{ name = 'open-webui-live-health'; status = 'error'; message = "$($Container.Name) is unhealthy ($($Container.Status))." }
    }
    elseif ($Container.Status -match '\(healthy\)') {
        [ordered]@{ name = 'open-webui-live-health'; status = 'ok'; message = "$($Container.Name) is healthy" }
    }
    else {
        [ordered]@{ name = 'open-webui-live-health'; status = 'warning'; message = "$($Container.Name) is not reported healthy yet ($($Container.Status))." }
    }

    return $findings
}

function Get-OpenWebUiContainer {
    # Reads the running Open WebUI container, or returns $null when there is none. Only
    # docker ps and docker inspect, and inspect is filtered to WEBUI_AUTH so no other
    # variable (the secret key among them) reaches this process.
    $row = @(& docker ps --filter 'label=com.docker.compose.project=ai-cluster' --filter 'label=com.docker.compose.service=open-webui' --format '{{.Names}}|{{.Status}}|{{.Ports}}')
    if ($LASTEXITCODE -ne 0) { throw 'docker ps failed.' }
    if ($row.Count -eq 0 -or [string]::IsNullOrWhiteSpace($row[0])) { return $null }

    $name, $status, $ports = ([string]$row[0]) -split '\|', 3
    $template = '{{range .Config.Env}}{{$p := split . `=`}}{{if eq (index $p 0) `WEBUI_AUTH`}}{{index $p 1}}{{end}}{{end}}'
    $auth = (& docker inspect --format $template $name | Out-String).Trim()
    if ($LASTEXITCODE -ne 0) { throw "docker inspect $name failed." }

    return [pscustomobject]@{ Name = $name; Status = $status; Ports = $ports; Auth = $auth }
}
