# Shared operator and read-only doctor checks. Docker and HTTP failures are sanitized
# here because both tools can include credentials or inference content in their errors.
$script:LanAliases = @('coding', 'general', 'vision', 'multimodal', 'fast', 'embeddings')
$script:LanRoutes = @('/v1/models', '/models', '/v1/chat/completions', '/chat/completions', '/v1/embeddings', '/embeddings')
$script:LanServices = [ordered]@{ gateway = '4000/tcp'; 'open-webui' = '8080/tcp' }
$script:LanWebUiLabel = 'open-webui'

function Invoke-LanDocker {
    param([string[]]$Arguments)
    $PSNativeCommandUseErrorActionPreference = $false
    $result = @(& docker @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) { throw "DockerOperationFailed: Docker $($Arguments[0]) failed (exit $LASTEXITCODE)." }
    return ($result | Where-Object { $_ -is [string] }) -join "`n"
}

function Get-LanContainers {
    $rows = Invoke-LanDocker @('ps', '-a', '--filter', 'label=com.docker.compose.project=ai-cluster', '--format', '{{.ID}}')
    $containers = @{}
    foreach ($id in ($rows -split '\s+' | Where-Object { $_ })) {
        $template = '{"id":{{json .Id}},"labels":{{json .Config.Labels}},"running":{{json .State.Running}},"health":{{if .State.Health}}{{json .State.Health.Status}}{{else}}null{{end}},"ports":{{json .NetworkSettings.Ports}},"networkMode":{{json .HostConfig.NetworkMode}}}'
        $container = Invoke-LanDocker @('inspect', '--format', $template, $id) | ConvertFrom-Json -AsHashtable
        $service = $container.labels['com.docker.compose.service']
        if ($container.labels['com.docker.compose.oneoff'] -eq 'True') { continue }
        if ($containers.ContainsKey($service)) { throw 'AmbiguousCluster: More than one container represents a cluster service.' }
        $containers[$service] = $container
    }
    return $containers
}

function Get-LanContainerEnvValue {
    param([string]$Id, [ValidatePattern('^[A-Z_]+$')][string]$Name)
    $format = '{{range .Config.Env}}{{if eq (index (split . "=") 0) "' + $Name + '"}}{{slice . ' + ($Name.Length + 1) + '}}{{end}}{{end}}'
    return Invoke-LanDocker @('inspect', '--format', $format, $Id)
}

function Assert-LanBindings {
    param([hashtable]$Bindings, [string]$Address, [string]$GatewayPort, [switch]$RequireBoth)
    foreach ($service in $Bindings.Keys) {
        $actual = @($Bindings[$service])
        $expected = @()
        if ($script:LanServices.Contains($service)) {
            $port = if ($service -eq 'gateway') { $GatewayPort } else { '3001' }
            $expected = @("127.0.0.1:${port}:$($script:LanServices[$service])")
            if ($Address) { $expected += "${Address}:${port}:$($script:LanServices[$service])" }
        }
        if ((($actual | Sort-Object) -join ',') -cne (($expected | Sort-Object) -join ',')) {
            throw "UnexpectedBindings: Invalid published ports for $service."
        }
    }
    if ($RequireBoth -and (-not $Bindings.ContainsKey('gateway') -or -not $Bindings.ContainsKey('open-webui'))) {
        throw 'UnexpectedBindings: The gateway and Open WebUI must both be running.'
    }
}

function Get-LanLiveBindings {
    param([hashtable]$Containers)
    $result = @{}
    foreach ($service in $Containers.Keys) {
        $container = $Containers[$service]
        if (-not $container.running) { continue }
        if ($container.networkMode -eq 'host') { throw "UnexpectedBindings: $service uses host networking." }
        $result[$service] = @(if ($container.ports) { foreach ($target in $container.ports.Keys) {
            foreach ($binding in $container.ports[$target]) {
                if ($binding) { "$($binding.HostIp):$($binding.HostPort):$target" }
            }
        } })
    }
    return $result
}

function Invoke-LanHttp {
    param([string]$Endpoint, [string]$Path, [string]$Key, [hashtable]$Body, [int]$Timeout = 12)
    $params = @{
        Uri = "$Endpoint$Path"; NoProxy = $true; TimeoutSec = $Timeout; MaximumRedirection = 0
        SkipHttpErrorCheck = $true; ErrorAction = 'Stop'
    }
    if ($Key) { $params.Headers = @{ Authorization = "Bearer $Key" } }
    if ($Body) {
        $params.Method = 'Post'
        $params.ContentType = 'application/json'
        $params.Body = $Body | ConvertTo-Json -Depth 10 -Compress
    }
    try { $response = Invoke-WebRequest @params }
    catch { throw 'GatewayUnreachable: A local HTTP request could not be completed.' }
    $data = @{}
    try { $data = (ConvertFrom-Json -InputObject $response.Content -AsHashtable -ErrorAction Stop) ?? @{} } catch {}
    return @{ Status = [int]$response.StatusCode; Data = $data; Text = $response.Content }
}

function Assert-LanWebUi {
    param([string]$Endpoint)
    $config = Invoke-LanHttp $Endpoint '/api/config'
    $signedOut = Invoke-LanHttp $Endpoint '/api/models'
    $features = $config.Data['features'] ?? @{}
    if ($config.Status -ne 200 -or $features['auth'] -ne $true -or
        $features['enable_signup'] -ne $false -or $signedOut.Status -notin @(401, 403)) {
        throw 'WebUiPostureInvalid: Open WebUI must require sign-in and disable sign-up.'
    }
}

function Get-LanComposeFiles {
    param([hashtable]$Containers, [switch]$Running)
    foreach ($service in $script:LanServices.Keys) {
        $container = $Containers[$service]
        if ($container -and (-not $Running -or $container.running)) {
            foreach ($path in ($container.labels['com.docker.compose.project.config_files'] -split ',')) {
                [IO.Path]::GetFileName($path)
            }
        }
    }
}

function Get-LanDoctorFindings {
    param([hashtable]$Containers, $EnvMap)
    $live = Get-LanLiveBindings $Containers
    $port = if ($EnvMap -and $EnvMap['GATEWAY_BIND_PORT']) { $EnvMap['GATEWAY_BIND_PORT'] } else { '4000' }
    $address = ''
    $files = @(Get-LanComposeFiles $Containers -Running)
    $published = 'compose.lan-publish.yaml' -in $files
    $prepared = 'compose.lan.yaml' -in $files
    if ($published) {
        $address = if ($EnvMap) { $EnvMap['LAN_BEAST_ADDRESS'] } else { '' }
        if (-not $address) { throw 'LanAddressMissing: Cannot verify the live LAN bindings against .env.' }
    }
    Assert-LanBindings $live $address $port -RequireBoth:([bool]$address)
    if (-not $prepared -and $live.ContainsKey('lan-db')) {
        throw 'UnexpectedDatabase: Postgres is running while the default gateway is selected.'
    }
    if ($prepared -and (-not $Containers['lan-db'] -or $Containers['lan-db'].health -ne 'healthy')) {
        throw 'DatabaseNotConnected: The LAN database is not healthy.'
    }
    if ($prepared -and -not (Test-LoopbackOnlyBinding (Get-TcpListenAddresses 11434))) {
        throw 'OllamaBindingInvalid: Ollama must listen only on loopback.'
    }
    if ($prepared -and $live.ContainsKey('open-webui') -and $live.ContainsKey('gateway')) {
        $webUi = $Containers['open-webui']
        Assert-LanWebUi 'http://127.0.0.1:3001'
        $key = Get-LanContainerEnvValue $webUi.id 'OPENAI_API_KEY'
        $master = Get-LanContainerEnvValue $Containers.gateway.id 'LITELLM_MASTER_KEY'
        if (-not $key -or -not $master -or $key -ceq $master) {
            throw 'WebUiPostureInvalid: Open WebUI must use a separate gateway key.'
        }
        $models = Invoke-LanHttp "http://127.0.0.1:$port" '/v1/models' $key
        if ($models.Status -ne 200) { throw 'WebUiPostureInvalid: The Open WebUI key is rejected.' }
    }
    $mode = if ($address) { 'LAN bindings and database verified.' } elseif ($prepared) { 'LAN preparation remains on loopback.' } else { 'Default bindings are loopback-only and no LAN database is running.' }
    return @{ name = 'gateway-lan-posture'; status = 'ok'; message = $mode; prepared = $prepared }
}
