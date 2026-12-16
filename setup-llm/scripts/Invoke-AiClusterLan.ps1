[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Enable', 'Disable', 'Issue', 'Revoke', 'List')][string]$Action,
    [string]$BeastAddress,
    [ValidatePattern('^[a-zA-Z0-9][a-zA-Z0-9._-]{0,62}$')][string]$Label,
    [ValidateSet('Block', 'Delete')][string]$Revocation = 'Block',
    [switch]$Apply
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../ai-cluster'))
$envFile = Join-Path $root '.env'
. (Join-Path $root 'scripts/LanGateway.ps1')
. (Join-Path $root 'scripts/OllamaProbe.ps1')

if (($Action -in @('Issue', 'Revoke')) -ne [bool]$Label -or $Label -eq $script:LanWebUiLabel) {
    throw 'InvalidLabel: Issue and Revoke require a client label. The Open WebUI label is reserved.'
}
if (($BeastAddress -and $Action -ne 'Enable') -or ($Apply -and $Action -notin @('Enable', 'Disable', 'Revoke')) -or
    ($PSBoundParameters.ContainsKey('Revocation') -and $Action -ne 'Revoke')) {
    throw 'InvalidArguments: Parameters must match the selected LAN operation.'
}

$stored = @{}
$originalEnv = if (Test-Path -LiteralPath $envFile -PathType Leaf) { [IO.File]::ReadAllText($envFile) } else { '' }
foreach ($line in ($originalEnv -split '\r?\n')) {
    if ($line -match '^\s*(?:export\s+)?(LAN_BEAST_ADDRESS|LAN_DB_PASSWORD|LAN_WEBUI_KEY)\s*=\s*(\S+)\s*$') {
        $stored[$Matches[1]] = $Matches[2].Trim('"', "'")
    }
}
if (-not $BeastAddress) { $BeastAddress = $stored['LAN_BEAST_ADDRESS'] }
if ($Action -eq 'Enable') {
    if (-not $BeastAddress) { throw 'LanAddressMissing: Specify -BeastAddress or set LAN_BEAST_ADDRESS in .env.' }
    $ip = $null
    $addresses = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | ForEach-Object {
        $_.GetIPProperties().UnicastAddresses | ForEach-Object { $_.Address }
    }
    if (-not [Net.IPAddress]::TryParse($BeastAddress, [ref]$ip) -or $ip.ToString() -cne $BeastAddress -or
        $ip.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or [Net.IPAddress]::IsLoopback($ip) -or
        $ip -notin $addresses) {
        throw 'LanAddressNotLocal: The address must be an IPv4 address assigned to a local LAN interface.'
    }
}
if ($Action -in @('Enable', 'Disable') -and -not $Apply) {
    if ($Action -eq 'Enable') {
        "Plan: Validate local Ollama routes. Start Postgres, gateway and Open WebUI on loopback. Verify readiness, then publish on $BeastAddress."
    } else {
        'Plan: Stop both LAN listeners, restore the default loopback gateway and Open WebUI, then stop Postgres and retain its volume.'
    }
    return
}
if ($Action -eq 'Issue' -and [Console]::IsOutputRedirected) {
    throw 'ConsoleRequired: Issue keys from the local operator terminal.'
}

function Invoke-ClusterCompose {
    param([ValidateSet('Default', 'Prepare', 'Publish')][string]$Mode, [string[]]$Arguments)
    $composeArgs = @('compose', '-p', 'ai-cluster', '--env-file', $envFile, '-f', (Join-Path $root 'compose.yaml'), '--profile', 'ui')
    if ($Mode -ne 'Default') { $composeArgs += @('-f', (Join-Path $root 'compose.lan.yaml')) }
    if ($Mode -eq 'Publish') { $composeArgs += @('-f', (Join-Path $root 'compose.lan-publish.yaml')) }
    return Invoke-LanDocker ($composeArgs + $Arguments)
}

function Get-ClusterCompose {
    param([string]$Mode)
    return Invoke-ClusterCompose $Mode @('config', '--format', 'json') | ConvertFrom-Json -AsHashtable
}

function Assert-ClusterCompose {
    param($Config, [string]$Address, [string]$GatewayPort)
    $bindings = @{}
    foreach ($service in $Config.services.Keys) {
        $definition = $Config.services[$service]
        if ($definition['network_mode'] -eq 'host') { throw 'UnexpectedBindings: Compose uses host networking.' }
        $bindings[$service] = @(foreach ($port in $definition['ports']) {
            if ($null -ne $port) { "$($port.host_ip):$($port.published):$($port.target)/$($port.protocol)" }
        })
    }
    Assert-LanBindings $bindings $Address $GatewayPort -RequireBoth
}

function Set-LanStoredValues {
    param([hashtable]$Values)
    $pattern = '(?m)^[ \t]*(?:export[ \t]+)?(?:LAN_BEAST_ADDRESS|LAN_DB_PASSWORD|LAN_WEBUI_KEY)[ \t]*=[^\r\n]*(?:\r?\n|$)'
    $new = [regex]::Replace($originalEnv, $pattern, '')
    if (-not $new.EndsWith("`n")) { $new += "`n" }
    foreach ($name in @('LAN_BEAST_ADDRESS', 'LAN_DB_PASSWORD', 'LAN_WEBUI_KEY')) { $new += "$name=$($Values[$name])`n" }
    if ([IO.File]::ReadAllText($envFile) -cne $originalEnv) { throw 'EnvironmentChanged: .env changed during preflight.' }
    if ($new -ceq $originalEnv) { return }
    $temporary = Join-Path $root ".env.lan-$([guid]::NewGuid().ToString('N'))"
    try {
        $options = [IO.FileStreamOptions]::new()
        $options.Mode = [IO.FileMode]::CreateNew
        $options.Access = [IO.FileAccess]::Write
        if (-not $IsWindows) { $options.UnixCreateMode = [IO.UnixFileMode]'UserRead, UserWrite' }
        $stream = [IO.FileStream]::new($temporary, $options)
        $stream.Dispose()
        if ($IsWindows) {
            $acl = Get-Acl -LiteralPath $temporary
            $acl.SetAccessRuleProtection($true, $false)
            $user = [Security.Principal.WindowsIdentity]::GetCurrent().User
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($user, 'FullControl', 'Allow'))
            Set-Acl -LiteralPath $temporary -AclObject $acl
        }
        [IO.File]::WriteAllText($temporary, $new)
        if ([IO.File]::ReadAllText($envFile) -cne $originalEnv) { throw 'EnvironmentChanged: .env changed before the write.' }
        [IO.File]::Move($temporary, $envFile, $true)
    }
    finally { [IO.File]::Delete($temporary) }
}

function Get-LocalLanModels {
    param([System.Collections.IDictionary]$Settings)
    $models = @{}
    foreach ($alias in $script:LanAliases) {
        $prefix = 'LOCAL_' + $alias.ToUpperInvariant()
        $route = $Settings["${prefix}_BASE_URL"]
        $model = $Settings["${prefix}_MODEL"]
        $modelMatch = [regex]::Match($model, '^openai/([a-zA-Z0-9][a-zA-Z0-9._/-]*(?::[a-zA-Z0-9][a-zA-Z0-9._-]*)?)(?::local)?$')
        if ($route -cne 'http://host.docker.internal:11434/v1' -or -not $modelMatch.Success -or
            $modelMatch.Groups[1].Value -match '[:-]cloud$') {
            throw "LocalRouteRequired: $alias must target a local model on BEAST's Ollama."
        }
        $tag = $modelMatch.Groups[1].Value -creplace ':local$', ''
        if ($tag -notmatch ':') { $tag += ':latest' }
        $models[$alias] = $tag
    }
    if (-not (Test-LoopbackOnlyBinding (Get-TcpListenAddresses 11434))) {
        throw 'OllamaBindingInvalid: Ollama must listen on loopback only and its binding must be verifiable.'
    }
    $ollama = 'http://127.0.0.1:11434'
    $inventory = @((Invoke-LanHttp $ollama '/api/tags').Data['models'] | Where-Object { $_ })
    if (-not $inventory.Count) { throw 'LocalModelRequired: Ollama did not report installed models.' }
    $details = @{}
    foreach ($tag in ($models.Values | Sort-Object -Unique)) {
        $entry = Find-OllamaModel -Models $inventory -Name $tag
        if (-not $entry -or -not (Get-OllamaField $entry 'digest') -or (Get-OllamaField $entry 'remote_model') -or (Test-OllamaCloudModel $entry)) {
            throw 'LocalModelRequired: A configured Ollama model is missing or remote.'
        }
        $show = Invoke-LanHttp $ollama '/api/show' -Body @{ model = $tag }
        if ($show.Status -ne 200 -or -not $show.Data['capabilities'] -or $show.Data['remote_host'] -or $show.Data['remote_model']) {
            throw 'LocalModelRequired: Ollama could not verify a configured model.'
        }
        $details[$tag] = $show.Data
    }
    foreach ($alias in $script:LanAliases) {
        $capability = switch ($alias) { 'embeddings' { 'embedding' } { $_ -in @('vision', 'multimodal') } { 'vision' } default { 'completion' } }
        if ($capability -notin $details[$models[$alias]].capabilities) { throw "ModelCapabilityMissing: $alias requires $capability." }
    }
    $metadata = $details[$models.embeddings].model_info
    $dimensions = @($metadata.Keys | Where-Object { $_ -like '*.embedding_length' } | ForEach-Object { $metadata[$_] })
    if ($dimensions.Count -ne 1 -or $dimensions[0] -le 0) { throw 'EmbeddingDimensionUnknown: Ollama did not report the expected vector length.' }
    return @{ Models = $models; Dimensions = $dimensions[0] }
}

function Invoke-LanAdmin {
    param([string]$Path, [hashtable]$Body)
    $result = Invoke-LanHttp $gateway $Path $master $Body
    if ($result.Status -ne 200) {
        if ($result.Text -match 'db_not_connected|no connected db') { throw 'DatabaseNotConnected: The gateway cannot reach Postgres.' }
        throw "KeyOperationFailed: The gateway returned HTTP $($result.Status)."
    }
    return $result.Data
}

function Get-LanKeys {
    param([string]$KeyLabel)
    $query = '/key/list?return_full_object=true&size=100'
    if ($KeyLabel) { $query += '&key_alias=' + [uri]::EscapeDataString($KeyLabel) }
    $page = 1
    do {
        $result = Invoke-LanAdmin "$query&page=$page"
        $result.keys | Where-Object { $_.key_alias -and (-not $KeyLabel -or $_.key_alias -ceq $KeyLabel) }
        $page++
    } while ($page -le $result.total_pages)
}

function New-LanKey {
    param([string]$KeyLabel, [string]$Secret)
    $body = @{ key_alias = $KeyLabel; models = $script:LanAliases; allowed_routes = $script:LanRoutes }
    if ($Secret) { $body.key = $Secret }
    $created = Invoke-LanAdmin '/key/generate' $body
    if (-not $created.key -or ($Secret -and $created.key -cne $Secret)) {
        throw 'KeyOperationFailed: The gateway did not return the expected key.'
    }
    return $created.key
}

function Assert-LanReady {
    param([string]$Endpoint, [string]$WebUiEndpoint, [int]$Dimensions, [switch]$Inference)
    foreach ($credential in @('', 'sk-invalid')) {
        if ((Invoke-LanHttp $Endpoint '/v1/models' $credential).Status -notin @(401, 403)) {
            throw 'GatewayAuthInvalid: The gateway admitted a missing or invalid credential.'
        }
    }
    $models = Invoke-LanHttp $Endpoint '/v1/models' $stored.LAN_WEBUI_KEY
    $aliases = @($models.Data['data'] | Where-Object { $_ } | ForEach-Object { $_['id'] } | Sort-Object)
    if ($models.Status -ne 200 -or ($aliases -join ',') -cne (($script:LanAliases | Sort-Object) -join ',')) {
        throw 'GatewayReadinessFailed: The scoped key did not resolve the six model aliases.'
    }
    if ((Invoke-LanHttp $Endpoint '/key/list' $stored.LAN_WEBUI_KEY).Status -notin @(401, 403)) {
        throw 'GatewayAuthInvalid: The scoped key was admitted to an admin endpoint.'
    }
    foreach ($path in @('/ui/', '/openapi.json', '/swagger', '/redoc')) {
        if ((Invoke-LanHttp $Endpoint $path).Status -ne 404) {
            throw 'GatewayAdminSurfaceEnabled: The gateway must disable its admin UI and API documentation.'
        }
    }
    Assert-LanWebUi $WebUiEndpoint
    if (-not $Inference) { return }

    $marker = 'Readiness ' + [guid]::NewGuid().ToString('N') + '. Reply with OK.'
    $image = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII='
    foreach ($alias in $script:LanAliases | Where-Object { $_ -ne 'embeddings' }) {
        $content = if ($alias -in @('vision', 'multimodal')) {
            @(@{ type = 'text'; text = $marker }, @{ type = 'image_url'; image_url = @{ url = $image } })
        } else { $marker }
        $chat = Invoke-LanHttp $Endpoint '/v1/chat/completions' $stored.LAN_WEBUI_KEY @{
            model = $alias; messages = @(@{ role = 'user'; content = $content }); max_tokens = 1024
        } 75
        $choices = $chat.Data['choices']
        if ($chat.Status -ne 200 -or -not $choices -or
            [string]::IsNullOrWhiteSpace($choices[0]['message']?['content'])) {
            throw "GatewayReadinessFailed: $alias returned no chat content (HTTP $($chat.Status))."
        }
    }
    $embedding = Invoke-LanHttp $Endpoint '/v1/embeddings' $stored.LAN_WEBUI_KEY @{ model = 'embeddings'; input = $marker } 75
    if ($embedding.Status -ne 200 -or -not $embedding.Data['data']) { throw 'GatewayReadinessFailed: Embeddings returned no vector.' }
    $vector = @($embedding.Data['data'][0]['embedding'])
    if ($vector.Count -ne $Dimensions -or @($vector | Where-Object {
        ($_ -isnot [ValueType]) -or ($_ -is [bool]) -or -not [double]::IsFinite([double]$_)
    }).Count) { throw 'GatewayReadinessFailed: Embeddings returned an invalid vector.' }
}

function Stop-LanListeners {
    param([hashtable]$Containers)
    $ids = @(foreach ($service in $script:LanServices.Keys) {
        if ($Containers[$service] -and $Containers[$service].running) { $Containers[$service].id }
    })
    if ($ids.Count) { $null = Invoke-LanDocker (@('stop') + $ids) }
}

function Test-LanComposeCurrent {
    param([hashtable]$Containers)
    $services = @('lan-db', 'gateway', 'open-webui')
    $hashes = @{}
    foreach ($line in ((Invoke-ClusterCompose 'Publish' @('config', '--hash', '*')) -split "`n")) {
        if ($line -match '^(\S+) ([a-f0-9]{64})$') { $hashes[$Matches[1]] = $Matches[2] }
    }
    foreach ($service in $services) {
        $container = $Containers[$service]
        if (-not $hashes[$service] -or -not $container -or -not $container.running -or $container.health -ne 'healthy' -or
            $container.labels['com.docker.compose.config-hash'] -cne $hashes[$service]) { return $false }
    }
    return $true
}

$lock = [Threading.Mutex]::new($false, 'SubZeroDev.Workspace.AiCluster.Lan')
$locked = $false
$changedEnvironment = @{}
try {
    try { $locked = $lock.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (-not $locked) { throw 'LockHeld: Another LAN operation is in progress.' }
    if ([IO.File]::Exists($envFile) -and [IO.File]::ReadAllText($envFile) -cne $originalEnv) {
        throw 'EnvironmentChanged: .env changed while acquiring the operation lock.'
    }
    $containers = Get-LanContainers
    foreach ($container in $containers.Values) {
        $owner = $container.labels['com.docker.compose.project.working_dir']
        if (-not $owner -or [IO.Path]::GetFullPath($owner).TrimEnd('/', '\') -ne $root.TrimEnd('/', '\')) {
            throw 'ForeignComposeProject: Use the checkout that owns the existing ai-cluster project.'
        }
    }
    $files = @(Get-LanComposeFiles $containers)
    $lanConfigured = 'compose.lan.yaml' -in $files
    $publishing = 'compose.lan-publish.yaml' -in $files
    if ($Action -eq 'Disable') {
        $database = $containers['lan-db']
        if (-not $lanConfigured -and (-not $database -or -not $database.running)) { 'Default mode is already selected.'; return }
        # Stop any LAN configuration before asking Compose to restore the previous policy.
        if ($lanConfigured -or $publishing) { Stop-LanListeners $containers }
        $default = Get-ClusterCompose 'Default'
        $gatewayPort = [string]$default.services.gateway.ports[0].published
        Assert-ClusterCompose $default '' $gatewayPort
        $null = Invoke-ClusterCompose 'Default' @('up', '-d', '--wait', '--wait-timeout', '240', 'gateway', 'open-webui')
        if ($database -and $database.running) { $null = Invoke-LanDocker @('stop', $database.id) }
        $null = Get-LanDoctorFindings (Get-LanContainers) @{ GATEWAY_BIND_PORT = $gatewayPort }
        'Default loopback listeners restored. The LAN key database volume was retained.'
        return
    }

    if (-not $originalEnv -or $originalEnv -notmatch '(?m)^\s*(?:export\s+)?LITELLM_MASTER_KEY\s*[:=]\s*\S+') {
        throw 'MasterKeyMissing: Set the master key in the cluster .env.'
    }
    $default = Get-ClusterCompose 'Default'
    $master = $default.services.gateway.environment.LITELLM_MASTER_KEY
    if (-not $master -or $master -match '^(replace|example|change)') { throw 'MasterKeyMissing: Configure a private master key.' }
    $gatewayPort = [string]$default.services.gateway.ports[0].published
    $gateway = "http://127.0.0.1:$gatewayPort"
    Assert-ClusterCompose $default '' $gatewayPort

    if ($Action -ne 'Enable') {
        if (-not $lanConfigured -or -not $containers['gateway'] -or -not $containers['gateway'].running -or
            -not $containers['lan-db'] -or $containers['lan-db'].health -ne 'healthy') {
            throw 'DatabaseNotConnected: Start LAN mode before managing keys.'
        }
        $master = Get-LanContainerEnvValue $containers.gateway.id 'LITELLM_MASTER_KEY'
        if (-not $master) { throw 'MasterKeyMissing: The running gateway has no master key.' }
        if ($Action -eq 'List') {
            Get-LanKeys | ForEach-Object { [pscustomobject]@{
                Label = $_.key_alias; State = if ($_.blocked) { 'blocked' } else { 'active' }; CreatedAt = $_.created_at
            } }
            return
        }
        $found = @(Get-LanKeys $Label)
        if ($Action -eq 'Issue') {
            if ($found.Count) { throw 'LabelInUse: A key already has that label.' }
            [Console]::WriteLine((New-LanKey $Label))
            return
        }
        if ($found.Count -ne 1 -or -not $found[0].token) { throw 'LabelUnknown: No unique key has that label.' }
        if ($Revocation -eq 'Block') {
            $null = Invoke-LanAdmin '/key/block' @{ key = $found[0].token }
        } else {
            $null = Invoke-LanAdmin '/key/delete' @{ keys = @($found[0].token) }
        }
        [pscustomobject]@{ Label = $Label; State = if ($Revocation -eq 'Block') { 'blocked' } else { 'deleted' } }
        return
    }

    $resolved = Get-LocalLanModels $default.services.gateway.environment
    if ($stored['LAN_DB_PASSWORD'] -and $stored['LAN_DB_PASSWORD'] -cnotmatch '^[a-f0-9]{64}$') { throw 'InvalidDatabasePassword: The LAN password has an unexpected format.' }
    if ($stored['LAN_WEBUI_KEY'] -and $stored['LAN_WEBUI_KEY'] -cnotmatch '^sk-[a-f0-9]{64}$') { throw 'InvalidWebUiKey: The LAN service key has an unexpected format.' }
    if (-not $stored['LAN_DB_PASSWORD'] -and $containers['lan-db']) { throw 'DatabasePasswordMissing: Recover the existing database password from .env.' }
    if (-not $stored['LAN_DB_PASSWORD']) { $stored.LAN_DB_PASSWORD = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant() }
    if (-not $stored['LAN_WEBUI_KEY']) { $stored.LAN_WEBUI_KEY = 'sk-' + [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant() }
    $stored.LAN_BEAST_ADDRESS = $BeastAddress
    $settings = $stored.Clone()
    foreach ($alias in $script:LanAliases) {
        $settings['LAN_' + $alias.ToUpperInvariant() + '_MODEL'] = 'openai/' + $resolved.Models[$alias] + ':local'
    }
    $configs = @('litellm.yaml', 'litellm-lan.yaml', 'litellm-lan-settings.yaml') | ForEach-Object { Join-Path $root "config/$_" }
    $settings.LAN_CONFIG_HASH = (Get-FileHash -LiteralPath $configs).Hash -join '-'
    foreach ($name in $settings.Keys) {
        $changedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $settings[$name])
    }
    Assert-ClusterCompose (Get-ClusterCompose 'Prepare') '' $gatewayPort
    Assert-ClusterCompose (Get-ClusterCompose 'Publish') $BeastAddress $gatewayPort
    Set-LanStoredValues $stored
    $liveSettings = @{ LAN_BEAST_ADDRESS = $BeastAddress; GATEWAY_BIND_PORT = $gatewayPort }
    $lanGateway = "http://${BeastAddress}:$gatewayPort"
    $lanWebUi = "http://${BeastAddress}:3001"
    if ($publishing -and (Test-LanComposeCurrent $containers)) {
        $null = Get-LanDoctorFindings $containers $liveSettings
        Assert-LanReady $lanGateway $lanWebUi $resolved.Dimensions
        "LAN mode is already ready at $BeastAddress (gateway $gatewayPort, Open WebUI 3001)."
        return
    }

    if ($publishing) { Stop-LanListeners $containers }
    $stage = 'loopback preparation'
    try {
        $null = Invoke-ClusterCompose 'Prepare' @('up', '-d', '--wait', '--wait-timeout', '240', 'lan-db', 'gateway')
        $found = @(Get-LanKeys $script:LanWebUiLabel)
        if (-not $found.Count) { $null = New-LanKey $script:LanWebUiLabel $stored.LAN_WEBUI_KEY }
        $null = Invoke-ClusterCompose 'Prepare' @('up', '-d', '--wait', '--wait-timeout', '240', 'open-webui')
        Assert-LanBindings (Get-LanLiveBindings (Get-LanContainers)) '' $gatewayPort -RequireBoth
        Assert-LanReady $gateway 'http://127.0.0.1:3001' $resolved.Dimensions -Inference
        $stage = 'LAN publication'
        $null = Invoke-ClusterCompose 'Publish' @('up', '-d', '--wait', '--wait-timeout', '240', 'gateway', 'open-webui')
        $null = Get-LanDoctorFindings (Get-LanContainers) $liveSettings
        Assert-LanReady $lanGateway $lanWebUi $resolved.Dimensions
        "LAN mode is ready at $BeastAddress (gateway $gatewayPort, Open WebUI 3001)."
    }
    catch {
        $failure = $_
        if ($stage -eq 'LAN publication') {
            try {
                Stop-LanListeners (Get-LanContainers)
                $null = Invoke-ClusterCompose 'Prepare' @('up', '-d', '--wait', '--wait-timeout', '240', 'gateway', 'open-webui')
                Assert-LanBindings (Get-LanLiveBindings (Get-LanContainers)) '' $gatewayPort -RequireBoth
            }
            catch { throw 'LanRollbackFailed: Check gateway and Open WebUI immediately. Restoring loopback failed.' }
        }
        throw $failure
    }
}
finally {
    foreach ($name in $changedEnvironment.Keys) {
        $value = $changedEnvironment[$name]
        if ($null -eq $value) { [Environment]::SetEnvironmentVariable($name, [NullString]::Value) }
        else { [Environment]::SetEnvironmentVariable($name, $value) }
    }
    if ($locked) { $lock.ReleaseMutex() }
    $lock.Dispose()
}
