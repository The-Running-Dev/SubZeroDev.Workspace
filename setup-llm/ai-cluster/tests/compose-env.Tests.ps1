Describe 'Get-OllamaBaseUrl' {
    BeforeAll { . (Join-Path $PSScriptRoot '../scripts/OllamaProbe.ps1') }

    It 'reads OLLAMA_HOST as Ollama does' {
        $cases = @(
            @('', 'http://127.0.0.1:11434'),
            @('127.0.0.1', 'http://127.0.0.1:11434'),
            @('"127.0.0.1"', 'http://127.0.0.1:11434'),
            @('localhost', 'http://localhost:11434'),
            @(':11435', 'http://127.0.0.1:11435'),
            @('::1', 'http://[::1]:11434'),
            @('[::1]:7', 'http://[::1]:7'),
            @('http://127.0.0.1:5/', 'http://127.0.0.1:5'),
            # An explicit scheme without a port is that scheme's port to Ollama too.
            @('http://127.0.0.1', 'http://127.0.0.1')
        )
        foreach ($case in $cases) {
            Get-OllamaBaseUrl -Setting $case[0] | Should -Be $case[1] -Because "OLLAMA_HOST='$($case[0])'"
        }
    }
}

Describe 'Get-ComposeEnvMap' {
    BeforeAll { . (Join-Path $PSScriptRoot '../scripts/ComposeEnv.ps1') }

    It 'reads quotes and inline comments as Compose does' {
        $map = Get-ComposeEnvMap -Lines 'LOCAL_T_QUOTED="openai/a"', 'LOCAL_T_COMMENT=openai/b # main', 'LOCAL_T_EMPTY=""', 'export LOCAL_T_EXPORT=openai/c'

        $map['LOCAL_T_QUOTED'] | Should -Be 'openai/a'
        $map['LOCAL_T_COMMENT'] | Should -Be 'openai/b'
        $map['LOCAL_T_EMPTY'] | Should -Be ''
        $map['LOCAL_T_EXPORT'] | Should -Be 'openai/c'
    }

    It 'still resolves references to shell variables with -FileOnly' {
        try {
            $env:LOCAL_T_SOURCE = 'from-shell'

            (Get-ComposeEnvMap -Lines 'LOCAL_T_REF=${LOCAL_T_SOURCE}' -FileOnly)['LOCAL_T_REF'] | Should -Be 'from-shell'
        }
        finally {
            $env:LOCAL_T_SOURCE = $null
        }
    }

    It 'returns a setting the file does not name only without -NamedOnly' {
        try {
            $env:LOCAL_T_SHELL_ONLY = 'from-shell'

            (Get-ComposeEnvMap -Lines 'LOCAL_T_A=1')['LOCAL_T_SHELL_ONLY'] | Should -Be 'from-shell'
            (Get-ComposeEnvMap -Lines 'LOCAL_T_A=1' -NamedOnly).Keys | Should -Be 'LOCAL_T_A'
            (Get-ComposeEnvMap -Lines 'LOCAL_T_A=1' -FileOnly).Keys | Should -Be 'LOCAL_T_A'
        }
        finally {
            $env:LOCAL_T_SHELL_ONLY = $null
        }
    }

    It 'lets the process environment override the file, except with -FileOnly' {
        try {
            $env:LOCAL_T_OVERRIDE = 'from-process'

            (Get-ComposeEnvMap -Lines 'LOCAL_T_OVERRIDE=from-file')['LOCAL_T_OVERRIDE'] | Should -Be 'from-process'
            (Get-ComposeEnvMap -Lines 'LOCAL_T_OVERRIDE=from-file' -FileOnly)['LOCAL_T_OVERRIDE'] | Should -Be 'from-file'
            $env:LOCAL_T_OVERRIDE | Should -Be 'from-process'
        }
        finally {
            $env:LOCAL_T_OVERRIDE = $null
        }
    }

    It 'does not echo the value of a line Compose rejects' {
        $message = ''
        try { $null = Get-ComposeEnvMap -Lines 'LITELLM_MASTER_KEY="sk-t-unterminated' }
        catch { $message = $_.Exception.Message }

        $message | Should -Match 'could not read \.env'
        $message | Should -Not -Match 'sk-t-'
    }
}

Describe 'AI cluster diagnostics env summary' {
    It 'leaves out shell settings that .env does not name' {
        $envFile = Join-Path $TestDrive 'diagnostics.env'
        Set-Content -LiteralPath $envFile -Value 'LOCAL_T_A=visible'
        try {
            $env:LOCAL_T_DATABASE_URL = 'postgres://user:shell-only@host/db'

            $report = & (Join-Path $PSScriptRoot '../scripts/Get-AiClusterDiagnostics.ps1') -EnvFile $envFile -AsJson | Out-String

            $report | Should -Match 'LOCAL_T_A'
            $report | Should -Not -Match 'shell-only'
        }
        finally {
            $env:LOCAL_T_DATABASE_URL = $null
        }
    }
}

Describe 'Update-ClusterEnv' {
    BeforeAll { . (Join-Path $PSScriptRoot '../scripts/OllamaSetup.ps1') }

    It 'never replaces a line that refers to a variable' {
        $example = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot '../.env.example'))
        $lines = 'LITELLM_MASTER_KEY=${LITELLM_PROD_KEY}', 'export WEBUI_SECRET_KEY="$WEBUI_PROD_KEY"', 'LOCAL_CODING_BASE_URL=${CODING_URL}'

        $update = Update-ClusterEnv -Lines $lines -ExampleLines $example -Current @{}

        foreach ($line in $lines) { $update.Lines | Should -Contain $line }
        $update.Changed | Should -Not -Contain 'LITELLM_MASTER_KEY'
        $update.Changed | Should -Not -Contain 'WEBUI_SECRET_KEY'
        $update.Changed | Should -Not -Contain 'LOCAL_CODING_BASE_URL'
        $update.Changed | Should -Contain 'LOCAL_INFERENCE_API_KEY'
    }
}

Describe 'AI cluster contract cleanup' {
    # One argument: PowerShell on Linux and macOS expands a lone * into file names, even from an array.
    It 'takes profiled services down too' {
        foreach ($script in 'Test-GatewayContract.ps1', 'Test-EmbeddingsContract.ps1', 'Test-ProviderReplacementAndFailure.ps1') {
            $downs = @(Get-Content -LiteralPath (Join-Path $PSScriptRoot "../scripts/$script") | Where-Object { $_ -match "'down'" })

            $downs.Count | Should -Be 2 -Because $script
            @($downs -notmatch "'--profile=\*', 'down'") | Should -BeNullOrEmpty -Because $script
        }
    }
}
