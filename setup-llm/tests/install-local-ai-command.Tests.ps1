#Requires -Version 7.0

Describe 'S12.1 opt-in installer' {
    BeforeAll {
        $script:scripts = Join-Path (Split-Path $PSScriptRoot) 'scripts'
        $script:installer = Join-Path $script:scripts 'workstation/install-local-ai-command.ps1'
        $script:module = (Resolve-Path (Join-Path $script:scripts 'modules/LocalAI.psm1')).Path
        $script:names = 'OLLAMA_NO_CLOUD', 'OLLAMA_DEBUG', 'OLLAMA_DEBUG_LOG_REQUESTS'
        $script:saved = @{}
        foreach ($name in $script:names) {
            $script:saved[$name] = [Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name, "seen-$name")
        }
        # The installer reads $PROFILE from the calling scope, so no real one is touched.
        function script:Install([string] $Target, [switch] $WhatIf) {
            $PROFILE = $Target
            & $script:installer -WhatIf:$WhatIf 6>&1 | Out-String
        }
    }
    AfterAll {
        foreach ($name in $script:names) { [Environment]::SetEnvironmentVariable($name, $script:saved[$name]) }
    }

    It 'adds one line that imports the module' {
        $target = Join-Path $TestDrive 'new/profile.ps1'
        $null = Install $target
        @(Get-Content $target) | Should -Be "Import-Module '$($script:module -replace "'", "''")'"
        & (Get-Command pwsh).Source -NoProfile -Command ". '$target'; (Get-Command Invoke-LocalAI).ModuleName" |
            Should -Be 'LocalAI'
    }

    It 'changes nothing on a second run' {
        $target = Join-Path $TestDrive 'twice.ps1'
        $null = Install $target
        $first = Get-Content $target -Raw
        $null = Install $target
        Get-Content $target -Raw | Should -Be $first
    }

    It 'keeps what was there, also without a final newline' {
        $target = Join-Path $TestDrive 'existing.ps1'
        Set-Content $target -Value '$kept = 1' -NoNewline
        $null = Install $target
        $lines = @(Get-Content $target)
        $lines.Count | Should -Be 2
        $lines[0] | Should -Be '$kept = 1'
    }

    It 'leaves an import of the module from elsewhere alone' {
        $target = Join-Path $TestDrive 'elsewhere.ps1'
        Set-Content $target -Value "Import-Module '/elsewhere/LocalAI.psm1'"
        $output = Install $target
        @(Get-Content $target).Count | Should -Be 1
        $output | Should -Match 'from elsewhere'
    }

    It 'is not confused by another module with a similar name' {
        $target = Join-Path $TestDrive 'similar.ps1'
        Set-Content $target -Value "Import-Module 'MyLocalAI.psm1'"
        $null = Install $target
        @(Get-Content $target).Count | Should -Be 2
    }

    It 'fails, and claims nothing, when the profile cannot be written' {
        $file = Join-Path $TestDrive 'a-file'
        Set-Content $file -Value 'x'
        $failed = $false
        try { $null = Install (Join-Path $file 'profile.ps1') } catch { $failed = $true }
        $failed | Should -Be $true
        Get-Content $file -Raw | Should -Match '^x\r?\n$'
    }

    It 'changes nothing under -WhatIf' {
        $target = Join-Path $TestDrive 'whatif/profile.ps1'
        $null = Install $target -WhatIf
        Test-Path (Split-Path $target) | Should -Be $false
    }

    It 'reports the Ollama settings and leaves them' {
        $output = Install (Join-Path $TestDrive 'report.ps1')
        foreach ($name in $script:names) {
            $output | Should -Match "${name}: seen-$name \(Process\)"
            [Environment]::GetEnvironmentVariable($name) | Should -Be "seen-$name"
        }
        $output | Should -Match 'disable_ollama_cloud in '
    }

    It 'stores no model or device and pulls nothing' {
        $code = Get-Content $script:installer -Raw
        $code | Should -Not -Match '(?i)\bpull\b|-Model\b|-Device\b'
    }

    It 'is called by no default setup path' {
        $callers = Get-ChildItem $script:scripts -Recurse -File -Include *.ps1, *.psm1 |
            Where-Object Name -NE 'install-local-ai-command.ps1' |
            Select-String -SimpleMatch 'install-local-ai-command'
        @($callers).Count | Should -Be 0
    }
}
