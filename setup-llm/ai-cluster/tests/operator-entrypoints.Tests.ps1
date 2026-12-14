Describe 'AI cluster setup/doctor entry points' {
    It 'includes opt-in setup and doctor scripts' {
        (Test-Path -LiteralPath (Join-Path $PSScriptRoot '../../scripts/setup-ai-cluster.ps1') -PathType Leaf) | Should -BeTrue
        (Test-Path -LiteralPath (Join-Path $PSScriptRoot '../../scripts/doctor-ai-cluster.ps1') -PathType Leaf) | Should -BeTrue
    }

    It 'keeps setup opt-in and non-default for model downloads' {
        $setupText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../../scripts/setup-ai-cluster.ps1') -Raw

        $setupText | Should -Match 'opt-in'
        $setupText | Should -Match 'does not download models'
        $setupText | Should -Match 'InitializeEnv'
        $setupText | Should -Match 'InitializeLocalInferenceConfig'
    }

    It 'provides doctor controls for contracts and warning policy' {
        $doctorText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../../scripts/doctor-ai-cluster.ps1') -Raw

        $doctorText | Should -Match 'RunContracts'
        $doctorText | Should -Match 'RunHardwareSmoke'
        $doctorText | Should -Match 'FailOnWarnings'
        $doctorText | Should -Match 'AsJson'
    }
}

Describe 'setup-ai-cluster.ps1 -Ollama' {
    BeforeAll {
        $script:sourceRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path

        # Runs the real entry point from a throwaway copy, with ollama and docker
        # replaced by shims and the slow child checks stubbed.
        function New-SetupSandbox {
            # The runtime check fails this many times for gemma4:e4b, then passes.
            param([int]$RuntimeFailures = 0)

            $root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $bin = Join-Path $root 'bin'
            New-Item -ItemType Directory -Path $bin, (Join-Path $root 'scripts'), (Join-Path $root 'ai-cluster/scripts'), (Join-Path $root 'ai-cluster/config') | Out-Null
            Copy-Item (Join-Path $script:sourceRoot 'scripts/setup-ai-cluster.ps1') (Join-Path $root 'scripts')
            foreach ($file in 'compose.yaml', '.env.example', 'config/local-inference.example.json', 'scripts/OllamaProbe.ps1', 'scripts/OllamaSetup.ps1') {
                Copy-Item (Join-Path $script:sourceRoot "ai-cluster/$file") (Join-Path $root "ai-cluster/$file")
            }

            $log = Join-Path $root 'calls.log'
            foreach ($name in 'ollama', 'docker') {
                Set-Content (Join-Path $bin "$name.ps1") "Add-Content -LiteralPath '$log' -Value ('$name ' + (`$args -join ' ')); exit 0"
            }
            Set-Content (Join-Path $root 'scripts/doctor-ai-cluster.ps1') "Add-Content -LiteralPath '$log' -Value 'doctor'; exit 0"
            Set-Content (Join-Path $root 'ai-cluster/scripts/Test-OllamaRuntime.ps1') @"
param([switch]`$Force, `$BaseUrl, `$Model)
Add-Content -LiteralPath '$log' -Value "runtime `$Model"
`$attempts = @(Get-Content -LiteralPath '$log' | Where-Object { `$_ -eq 'runtime gemma4:e4b' }).Count
if (`$Model -eq 'gemma4:e4b' -and `$attempts -le $RuntimeFailures) { exit 1 }
exit 0
"@
            Set-Content (Join-Path $root 'ai-cluster/scripts/Get-AiClusterDiagnostics.ps1') "param([switch]`$ProbeGateway, [switch]`$AsJson, `$GatewayPort) Add-Content -LiteralPath '$log' -Value 'probe'; '{`"gateway_probe`":{`"coding_route_probe`":{`"status`":`"ok`"}}}'"

            return [pscustomobject]@{ Root = $root; Bin = $bin; Log = $log; Env = (Join-Path $root 'ai-cluster/.env') }
        }

        function Invoke-Setup {
            param($Sandbox, [int]$Port, [string[]]$Arguments = @())

            $originalPath = $env:PATH
            $originalHost = $env:OLLAMA_HOST
            try {
                $env:PATH = "$($Sandbox.Bin)$([IO.Path]::PathSeparator)$originalPath"
                $env:OLLAMA_HOST = "127.0.0.1:$Port"
                $output = & pwsh -NoProfile -NonInteractive -File (Join-Path $Sandbox.Root 'scripts/setup-ai-cluster.ps1') -Ollama @Arguments 2>&1
                return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
            }
            finally {
                $env:PATH = $originalPath
                $env:OLLAMA_HOST = $originalHost
            }
        }

        function Start-StandInServer {
            param([int]$Port, [string]$Capabilities = '"completion","vision"')

            Start-ThreadJob -ArgumentList $port, $Capabilities {
                param($port, $capabilities)
                $listener = [System.Net.HttpListener]::new()
                $listener.Prefixes.Add("http://127.0.0.1:$port/")
                $listener.Start()
                try {
                    while ($true) {
                        $pending = $listener.GetContextAsync()
                        while (-not $pending.Wait(200)) { }
                        $context = $pending.Result
                        $body = switch ($context.Request.Url.AbsolutePath) {
                            '/api/version' { '{"version":"test"}' }
                            '/api/tags' { '{"models":[{"name":"gemma4:e4b"}]}' }
                            '/api/show' { "{`"capabilities`":[$capabilities]}" }
                            default { '{"data":[]}' }
                        }
                        $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
                        $context.Response.ContentType = 'application/json'
                        $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
                        $context.Response.Close()
                    }
                }
                finally { $listener.Stop() }
            }
        }

        function Get-FreePort {
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
            $listener.Start()
            $port = $listener.LocalEndpoint.Port
            $listener.Stop()
            return $port
        }
    }

    It 'changes nothing under -WhatIf' {
        $sandbox = New-SetupSandbox

        $result = Invoke-Setup -Sandbox $sandbox -Port (Get-FreePort) -Arguments '-WhatIf'

        $result.ExitCode | Should -Be 0 -Because $result.Output
        $result.Output | Should -Match 'ollama pull'
        Test-Path -LiteralPath $sandbox.Env | Should -BeFalse
        Test-Path -LiteralPath $sandbox.Log | Should -BeFalse
    }

    It 'refuses an OLLAMA_HOST that is not loopback' {
        $sandbox = New-SetupSandbox
        $originalHost = $env:OLLAMA_HOST
        try {
            $env:OLLAMA_HOST = '0.0.0.0:11434'
            $output = & pwsh -NoProfile -NonInteractive -File (Join-Path $sandbox.Root 'scripts/setup-ai-cluster.ps1') -Ollama -WhatIf 2>&1
            $LASTEXITCODE | Should -Not -Be 0
            ($output -join "`n") | Should -Match 'not loopback'
        }
        finally {
            $env:OLLAMA_HOST = $originalHost
        }
    }

    It 'pulls missing models, writes .env, verifies, starts the ui profile and probes' {
        $sandbox = New-SetupSandbox
        $port = Get-FreePort
        $examplePath = Join-Path $sandbox.Root 'ai-cluster/.env.example'
        # The embeddings probe goes to the gateway port, so the stand-in server serves both.
        (Get-Content -LiteralPath $examplePath) -replace '^GATEWAY_BIND_PORT=.*', "GATEWAY_BIND_PORT=$port" |
            Set-Content -LiteralPath $examplePath

        $server = Start-StandInServer -Port $port

        try {
            $result = Invoke-Setup -Sandbox $sandbox -Port $port
            $result.ExitCode | Should -Be 0 -Because $result.Output

            $calls = @(Get-Content -LiteralPath $sandbox.Log)
            $calls | Should -Contain 'ollama pull gemma4:12b'
            $calls | Should -Contain 'ollama pull embeddinggemma'
            $calls | Should -Not -Contain 'ollama pull gemma4:e4b'
            $calls | Should -Contain 'runtime gemma4:12b'
            $calls | Should -Contain 'runtime gemma4:e4b'
            $calls | Should -Contain 'doctor'
            ($calls -match '^docker compose .* --profile ui up --detach --wait$').Count | Should -Be 1
            $calls[-1] | Should -Be 'probe'

            $envText = Get-Content -LiteralPath $sandbox.Env -Raw
            $envText | Should -Match "(?m)^LOCAL_EMBEDDINGS_MODEL=openai/embeddinggemma\r?$"
            $envText | Should -Not -Match 'replace_me'
            $result.Output | Should -Not -Match ([regex]::Match($envText, 'sk-[0-9a-f]{64}').Value)

            $second = Invoke-Setup -Sandbox $sandbox -Port $port
            $second.ExitCode | Should -Be 0 -Because $second.Output
            Get-Content -LiteralPath $sandbox.Env -Raw | Should -Be $envText
        }
        finally {
            Stop-Job $server
            Remove-Job $server -Force
        }
    }

    It 'stops before starting anything when an image alias model is text-only' {
        $sandbox = New-SetupSandbox
        $port = Get-FreePort
        $server = Start-StandInServer -Port $port -Capabilities '"completion"'

        try {
            $result = Invoke-Setup -Sandbox $sandbox -Port $port

            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'no image input'
            @(Get-Content -LiteralPath $sandbox.Log) -match '^docker compose .* up ' | Should -BeNullOrEmpty
        }
        finally {
            Stop-Job $server
            Remove-Job $server -Force
        }
    }

    It 'retries a failed runtime check once and carries on' {
        $sandbox = New-SetupSandbox -RuntimeFailures 1
        $port = Get-FreePort
        $examplePath = Join-Path $sandbox.Root 'ai-cluster/.env.example'
        (Get-Content -LiteralPath $examplePath) -replace '^GATEWAY_BIND_PORT=.*', "GATEWAY_BIND_PORT=$port" |
            Set-Content -LiteralPath $examplePath
        $server = Start-StandInServer -Port $port

        try {
            $result = Invoke-Setup -Sandbox $sandbox -Port $port

            $result.ExitCode | Should -Be 0 -Because $result.Output
            $result.Output | Should -Match 'retrying once'
            $calls = @(Get-Content -LiteralPath $sandbox.Log)
            @($calls -eq 'runtime gemma4:e4b').Count | Should -Be 2
            @($calls -eq 'runtime gemma4:12b').Count | Should -Be 1
            $calls[-1] | Should -Be 'probe'
        }
        finally {
            Stop-Job $server
            Remove-Job $server -Force
        }
    }

    It 'stops when the runtime check fails twice' {
        $sandbox = New-SetupSandbox -RuntimeFailures 2
        $port = Get-FreePort
        $server = Start-StandInServer -Port $port

        try {
            $result = Invoke-Setup -Sandbox $sandbox -Port $port

            $result.ExitCode | Should -Not -Be 0
            $result.Output | Should -Match 'failed twice for gemma4:e4b'
            $calls = @(Get-Content -LiteralPath $sandbox.Log)
            @($calls -eq 'runtime gemma4:e4b').Count | Should -Be 2
            $calls | Should -Not -Contain 'doctor'
        }
        finally {
            Stop-Job $server
            Remove-Job $server -Force
        }
    }
}
