Describe 'LiteLLM route contract skeleton' {
    BeforeAll {
        $configText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../config/litellm.yaml') -Raw
        $composeText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../compose.yaml') -Raw
        $envExampleText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../.env.example') -Raw
    }

    It 'defines coding, general, vision, multimodal, fast, and embeddings aliases' {
        foreach ($alias in @('coding', 'general', 'vision', 'multimodal', 'fast', 'embeddings')) {
            $configText | Should -Match "model_name:\s*$alias\b"
        }
    }

    It 'takes every backend model id from the environment' {
        $configText | Should -Match 'model:\s*os\.environ/LOCAL_CODING_MODEL'
        $configText | Should -Match 'model:\s*os\.environ/LOCAL_FAST_MODEL'
        $configText | Should -Match 'model:\s*os\.environ/LOCAL_EMBEDDINGS_MODEL'
        $configText | Should -Not -Match 'model:\s*openai/'
    }

    It 'defaults the backend model ids to the llama-server names' {
        $composeText | Should -Match 'LOCAL_CODING_MODEL:\s*\$\{LOCAL_CODING_MODEL:-openai/local-coding\}'
        $composeText | Should -Match 'LOCAL_FAST_MODEL:\s*\$\{LOCAL_FAST_MODEL:-openai/local-coding\}'
        $composeText | Should -Match 'LOCAL_EMBEDDINGS_MODEL:\s*\$\{LOCAL_EMBEDDINGS_MODEL:-openai/local-embeddings\}'
    }

    It 'never routes an alias to an Ollama cloud tag by default' {
        $active = ($envExampleText -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
        $active | Should -Not -Match '[-:]cloud\b'
        $configText | Should -Not -Match '-cloud\b|:cloud\b'
        $composeText | Should -Not -Match 'gemma4:[^\s}]*cloud'
    }
}

Describe 'Ollama route profile' {
    BeforeAll {
        . (Join-Path $PSScriptRoot '../scripts/OllamaSetup.ps1')
        $exampleLines = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../.env.example')
    }

    It 'sends every alias backend to Ollama, so no other runtime is needed' {
        $routes = Get-OllamaProfile -ExampleLines $exampleLines

        foreach ($route in 'CODING', 'FAST', 'EMBEDDINGS') {
            $routes["LOCAL_${route}_BASE_URL"] | Should -Be 'http://host.docker.internal:11434/v1'
        }
        $routes['LOCAL_CODING_MODEL'] | Should -Be 'openai/gemma4:12b'
        $routes['LOCAL_FAST_MODEL'] | Should -Be 'openai/gemma4:e4b'
        $routes['LOCAL_EMBEDDINGS_MODEL'] | Should -Be 'openai/embeddinggemma'
    }

    It 'refuses a route that names a cloud tag' {
        $lines = 'LOCAL_CODING_BASE_URL=http://host.docker.internal:11434/v1', 'LOCAL_CODING_MODEL=openai/gemma4:31b-cloud'

        { Get-OllamaRouteModels -Lines $lines } | Should -Throw '*cloud tag*'
    }

    It 'checks gateway health without calling every backend model' {
        $composeText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../compose.yaml') -Raw

        $composeText | Should -Match '127\.0\.0\.1:4000/health/liveliness'
    }
}

Describe 'Open WebUI healthcheck' {
    It 'uses a tool the image ships' {
        $composeText = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../compose.yaml') -Raw

        $composeText | Should -Not -Match '"wget"'
    }
}
