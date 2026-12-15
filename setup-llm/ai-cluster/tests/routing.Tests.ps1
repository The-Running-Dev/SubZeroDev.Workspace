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

    It 'gives each chat alias its own model and base URL setting' {
        foreach ($alias in @('coding', 'general', 'vision', 'multimodal')) {
            $prefix = 'LOCAL_' + $alias.ToUpperInvariant()
            $configText | Should -Match "model_name:\s*$alias\s+litellm_params:\s+model:\s*os\.environ/${prefix}_MODEL\s+api_base:\s*os\.environ/${prefix}_BASE_URL"
        }
    }

    It 'defaults the general, vision, and multimodal settings to the coding ones' {
        foreach ($route in 'GENERAL', 'VISION', 'MULTIMODAL') {
            $composeText | Should -Match "LOCAL_${route}_MODEL:\s*\$\{LOCAL_${route}_MODEL:-\$\{LOCAL_CODING_MODEL:-openai/local-coding\}\}"
            $composeText | Should -Match "LOCAL_${route}_BASE_URL:\s*\$\{LOCAL_${route}_BASE_URL:-\$\{LOCAL_CODING_BASE_URL:-http://host\.docker\.internal:8081/v1\}\}"
        }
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

        { Get-OllamaRouteModels -Settings (Get-EnvLineMap -Lines $lines) } | Should -Throw '*cloud tag*'
    }

    It 'follows the coding route for an alias without its own setting' {
        $lines = 'LOCAL_CODING_BASE_URL=http://host.docker.internal:11434/v1', 'LOCAL_CODING_MODEL=openai/gemma4:12b',
            'LOCAL_GENERAL_MODEL=openai/qwen3.5:9b', 'LOCAL_VISION_MODEL='

        $models = Get-OllamaRouteModels -Settings (Get-EnvLineMap -Lines $lines)

        $models.Chat | Should -Be @('gemma4:12b', 'qwen3.5:9b')
        ($models.Image | ForEach-Object { "$($_.Route)=$($_.Model)" }) | Should -Be @('VISION=gemma4:12b', 'MULTIMODAL=gemma4:12b')
    }

    It 'leaves out an image alias that points somewhere other than Ollama' {
        $lines = 'LOCAL_CODING_BASE_URL=http://host.docker.internal:11434/v1', 'LOCAL_CODING_MODEL=openai/gemma4:12b',
            'LOCAL_VISION_BASE_URL=http://my-box:9000/v1', 'LOCAL_VISION_MODEL=openai/other'

        $models = Get-OllamaRouteModels -Settings (Get-EnvLineMap -Lines $lines)

        @($models.Image).Route | Should -Be 'MULTIMODAL'
    }

    It 'does not check the local Ollama for an image alias on another host' {
        $lines = 'LOCAL_CODING_BASE_URL=http://host.docker.internal:11434/v1', 'LOCAL_CODING_MODEL=openai/gemma4:12b',
            'LOCAL_VISION_BASE_URL=http://gpu-box:11434/v1', 'LOCAL_VISION_MODEL=openai/remote-model'

        $models = Get-OllamaRouteModels -Settings (Get-EnvLineMap -Lines $lines)

        @($models.Image).Route | Should -Be 'MULTIMODAL'
    }

    It 'refuses a cloud tag on an alias with its own setting' {
        $lines = 'LOCAL_CODING_BASE_URL=http://host.docker.internal:11434/v1', 'LOCAL_CODING_MODEL=openai/gemma4:12b',
            'LOCAL_VISION_MODEL=openai/gemma4:31b-cloud'

        { Get-OllamaRouteModels -Settings (Get-EnvLineMap -Lines $lines) } | Should -Throw '*LOCAL_VISION_MODEL*cloud tag*'
    }

    It 'refuses an image alias whose model has no image input' {
        $routes = [pscustomobject]@{ Route = 'VISION'; Model = 'coder' }, [pscustomobject]@{ Route = 'MULTIMODAL'; Model = 'sees' }
        $capabilities = @{ coder = @('completion', 'tools'); sees = @('completion', 'vision') }

        { Assert-OllamaImageRoute -ImageRoutes $routes -GetCapability { param($model) $capabilities[$model] } } |
            Should -Throw '*LOCAL_VISION_MODEL*coder*no image input*'
    }

    It 'accepts image aliases whose models take images' {
        $routes = @([pscustomobject]@{ Route = 'VISION'; Model = 'sees' })

        { Assert-OllamaImageRoute -ImageRoutes $routes -GetCapability { @('completion', 'vision') } } | Should -Not -Throw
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
