Describe 'Open WebUI posture' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../scripts/OpenWebUiPosture.ps1')

        $script:compose = @'
services:
  gateway:
    ports:
      - "127.0.0.1:${GATEWAY_BIND_PORT:-4000}:4000"
  open-webui:
    image: example/open-webui:v1
    ports:
      - "PORTS_LINE"
    healthcheck:
      test: ["CMD", "true"]
volumes:
  open-webui-data:
'@
        function script:Get-Compose { param([string]$Ports) return $script:compose -replace 'PORTS_LINE', $Ports }
        function script:Get-Status { param($Findings, [string]$Name) return @($Findings | Where-Object { $_.name -eq $Name })[0].status }
    }

    Context 'Test-WebUiAuthOn' {
        It 'is on for true and unset, off for anything else' {
            foreach ($on in 'true', 'True', ' "true" ', '') { Test-WebUiAuthOn -Value $on | Should -BeTrue -Because "'$on'" }
            foreach ($off in 'false', 'False', '0', 'no', 'off') { Test-WebUiAuthOn -Value $off | Should -BeFalse -Because "'$off'" }
        }
    }

    Context 'Test-LoopbackHostAddress' {
        It 'accepts loopback and rejects everything else' {
            foreach ($loopback in '127.0.0.1', '127.0.0.2', '::1', '[::1]', 'localhost') { Test-LoopbackHostAddress -Address $loopback | Should -BeTrue -Because $loopback }
            foreach ($open in '0.0.0.0', '192.168.1.5', '::', '', 'somehost') { Test-LoopbackHostAddress -Address $open | Should -BeFalse -Because "'$open'" }
            Test-LoopbackHostAddress -Address '${BIND}' | Should -BeNullOrEmpty
        }
    }

    Context 'Get-ComposePublishedAddress' {
        It 'reads the open-webui service only' {
            $cases = @(
                @('127.0.0.1:3001:8080', @('127.0.0.1')),
                @('0.0.0.0:3001:8080', @('0.0.0.0')),
                @('3001:8080', @('')),
                @('[::1]:3001:8080', @('[::1]')),
                @('${WEBUI_BIND:-127.0.0.1}:3001:8080', @('${unresolved}'))
            )
            foreach ($case in $cases) {
                @(Get-ComposePublishedAddress -ComposeText (Get-Compose $case[0]) -Service 'open-webui') | Should -Be $case[1] -Because $case[0]
            }
        }

        It 'finds nothing for a service with no ports or for a name that is only a volume' {
            @(Get-ComposePublishedAddress -ComposeText (Get-Compose '127.0.0.1:3001:8080') -Service 'open-webui-data').Count | Should -Be 0
            @(Get-ComposePublishedAddress -ComposeText "services:`n  open-webui:`n    image: x`n" -Service 'open-webui').Count | Should -Be 0
        }
    }

    Context 'Get-PublishedAddressFromPortsText' {
        It 'reads docker ps ports and ignores exposed-only ones' {
            Get-PublishedAddressFromPortsText -PortsText '127.0.0.1:3001->8080/tcp' | Should -Be @('127.0.0.1')
            Get-PublishedAddressFromPortsText -PortsText '0.0.0.0:3001->8080/tcp, [::]:3001->8080/tcp' | Should -Be @('0.0.0.0', '::')
            @(Get-PublishedAddressFromPortsText -PortsText '8080/tcp').Count | Should -Be 0
        }
    }

    Context 'Get-OpenWebUiConfigFinding' {
        It 'passes a locked-down setup (3 ok)' {
            $findings = Get-OpenWebUiConfigFinding -EnvMap @{ WEBUI_SECRET_KEY = 'a1b2c3d4'; WEBUI_AUTH = 'true' } -ComposeText (Get-Compose '127.0.0.1:3001:8080')

            @($findings).Count | Should -Be 3
            @($findings | Where-Object { $_.status -ne 'ok' }).Count | Should -Be 0
        }

        It 'warns when sign-in is off, and not for unset' {
            Get-Status (Get-OpenWebUiConfigFinding -EnvMap @{ WEBUI_SECRET_KEY = 'a1b2c3d4'; WEBUI_AUTH = 'false' }) 'open-webui-auth' | Should -Be 'warning'
            Get-Status (Get-OpenWebUiConfigFinding -EnvMap @{ WEBUI_SECRET_KEY = 'a1b2c3d4' }) 'open-webui-auth' | Should -Be 'ok'
        }

        It 'warns for a missing or placeholder secret key' {
            Get-Status (Get-OpenWebUiConfigFinding -EnvMap @{ WEBUI_SECRET_KEY = 'replace_me_open_webui_secret_key' }) 'open-webui-secret-key' | Should -Be 'warning'
            Get-Status (Get-OpenWebUiConfigFinding -EnvMap @{}) 'open-webui-secret-key' | Should -Be 'warning'
        }

        It 'is an error when compose publishes on a non-loopback address' {
            foreach ($ports in '0.0.0.0:3001:8080', '3001:8080', '192.168.1.5:3001:8080') {
                $finding = @(Get-OpenWebUiConfigFinding -EnvMap $null -ComposeText (Get-Compose $ports))[0]

                $finding.status | Should -Be 'error' -Because $ports
                $finding.message | Should -Match 'not loopback'
            }
        }

        It 'warns, not errors, for an address set by a variable' {
            Get-Status (Get-OpenWebUiConfigFinding -EnvMap $null -ComposeText (Get-Compose '${B:-127.0.0.1}:3001:8080')) 'open-webui-compose-port' | Should -Be 'warning'
        }

        It 'skips the .env checks when .env could not be read' {
            @(Get-OpenWebUiConfigFinding -EnvMap $null -ComposeText (Get-Compose '127.0.0.1:3001:8080')).Count | Should -Be 1
        }
    }

    Context 'Get-OpenWebUiLiveFinding' {
        It 'is skipped when no container runs' {
            $findings = @(Get-OpenWebUiLiveFinding -Container $null)

            $findings.Count | Should -Be 1
            $findings[0].status | Should -Be 'skipped'
            $findings[0].message | Should -Match 'not running'
        }

        It 'passes a healthy loopback container with sign-in (3 ok)' {
            $container = [pscustomobject]@{ Name = 'c-1'; Status = 'Up 3 days (healthy)'; Ports = '127.0.0.1:3001->8080/tcp'; Auth = 'true' }

            $findings = @(Get-OpenWebUiLiveFinding -Container $container)

            $findings.Count | Should -Be 3
            @($findings | Where-Object { $_.status -ne 'ok' }).Count | Should -Be 0
        }

        It 'is an error for a non-loopback published port' {
            $container = [pscustomobject]@{ Name = 'c-1'; Status = 'Up (healthy)'; Ports = '0.0.0.0:3001->8080/tcp, [::]:3001->8080/tcp'; Auth = 'true' }

            Get-Status (Get-OpenWebUiLiveFinding -Container $container) 'open-webui-live-port' | Should -Be 'error'
        }

        It 'warns when the running container has sign-in off' {
            $container = [pscustomobject]@{ Name = 'c-1'; Status = 'Up (healthy)'; Ports = '127.0.0.1:3001->8080/tcp'; Auth = 'False' }

            Get-Status (Get-OpenWebUiLiveFinding -Container $container) 'open-webui-live-auth' | Should -Be 'warning'
        }

        It 'maps health to ok, error and warning' {
            foreach ($case in @(@('Up 1 hour (healthy)', 'ok'), @('Up 1 hour (unhealthy)', 'error'), @('Up 5 seconds (health: starting)', 'warning'), @('Up 1 hour', 'warning'))) {
                $container = [pscustomobject]@{ Name = 'c-1'; Status = $case[0]; Ports = '127.0.0.1:3001->8080/tcp'; Auth = 'true' }

                Get-Status (Get-OpenWebUiLiveFinding -Container $container) 'open-webui-live-health' | Should -Be $case[1] -Because $case[0]
            }
        }
    }
}
