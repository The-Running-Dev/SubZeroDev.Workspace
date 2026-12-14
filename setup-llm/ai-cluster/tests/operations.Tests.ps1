Describe 'Operational controls and diagnostics scripts' {
    It 'has the T8 operational validator script' {
        $scriptPath = Join-Path $PSScriptRoot '../scripts/Test-OperationalControls.ps1'
        Test-Path -LiteralPath $scriptPath -PathType Leaf | Should -BeTrue
    }

    It 'has the T8 diagnostics script' {
        $scriptPath = Join-Path $PSScriptRoot '../scripts/Get-AiClusterDiagnostics.ps1'
        Test-Path -LiteralPath $scriptPath -PathType Leaf | Should -BeTrue
    }

    It 'captures route/backend/status/latency/token coverage in diagnostics script' {
        $scriptPath = Join-Path $PSScriptRoot '../scripts/Get-AiClusterDiagnostics.ps1'
        $text = Get-Content -LiteralPath $scriptPath -Raw

        $text | Should -Match 'coding_route_probe'
        $text | Should -Match 'backend'
        $text | Should -Match 'latency_ms'
        $text | Should -Match 'token_usage'
    }

    It 'includes placeholder-secret validation in operational controls script' {
        $scriptPath = Join-Path $PSScriptRoot '../scripts/Test-OperationalControls.ps1'
        $text = Get-Content -LiteralPath $scriptPath -Raw

        $text | Should -Match 'placeholder'
        $text | Should -Match 'LITELLM_MASTER_KEY'
        $text | Should -Match 'LOCAL_INFERENCE_API_KEY'
        $text | Should -Match 'WEBUI_SECRET_KEY'
    }
}

Describe 'Ollama setup .env handling' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../scripts/OllamaSetup.ps1')
        $exampleLines = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../.env.example')
    }

    It 'replaces placeholder secrets with random values and applies the profile' {
        $update = Update-ClusterEnv -Lines $exampleLines -ExampleLines $exampleLines
        $map = Get-EnvLineMap -Lines $update.Lines

        $map['LITELLM_MASTER_KEY'] | Should -Match '^sk-[0-9a-f]{64}$'
        $map['LOCAL_INFERENCE_API_KEY'] | Should -Match '^[0-9a-f]{64}$'
        $map['WEBUI_SECRET_KEY'] | Should -Match '^[0-9a-f]{64}$'
        $map['LOCAL_INFERENCE_API_KEY'] | Should -Not -Be $map['WEBUI_SECRET_KEY']
        $map['LOCAL_CODING_MODEL'] | Should -Be 'openai/gemma4:12b'
    }

    It 'keeps values the operator set' {
        $lines = 'LITELLM_MASTER_KEY=sk-mine', 'LOCAL_CODING_BASE_URL=http://my-box:9000/v1'

        $update = Update-ClusterEnv -Lines $lines -ExampleLines $exampleLines
        $map = Get-EnvLineMap -Lines $update.Lines

        $map['LITELLM_MASTER_KEY'] | Should -Be 'sk-mine'
        $map['LOCAL_CODING_BASE_URL'] | Should -Be 'http://my-box:9000/v1'
        $update.Kept | Should -Contain 'LOCAL_CODING_BASE_URL=http://my-box:9000/v1'
    }

    It 'changes nothing on a second run' {
        $first = Update-ClusterEnv -Lines $exampleLines -ExampleLines $exampleLines

        $second = Update-ClusterEnv -Lines $first.Lines -ExampleLines $exampleLines

        $second.Changed.Count | Should -Be 0
        $second.Lines | Should -Be $first.Lines
    }

    It 'probes gateway health without calling every backend model' {
        $text = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../scripts/Get-AiClusterDiagnostics.ps1') -Raw

        $text | Should -Match '/health/liveliness'
    }
}
