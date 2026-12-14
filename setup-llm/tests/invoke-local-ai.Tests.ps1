# S11: the Invoke-LocalAI function. No real Ollama is contacted; the fake is
# fixtures/fake-ollama.mjs. The entry's own tests are in invoke-local-ai.test.ts.

BeforeAll {
    $module = Join-Path $PSScriptRoot '../scripts/modules/LocalAI.psm1'
    # A console on an old code page, as Windows PowerShell 7 starts: the module
    # must replace it, or a native command's UTF-8 is garbled on the pipeline.
    $script:PreviousEncoding = [Console]::OutputEncoding
    [Console]::OutputEncoding = [System.Text.Encoding]::Latin1
    Import-Module $module -Force

    function Start-Fake([string] $Mode) {
        $log = Join-Path $TestDrive "$([guid]::NewGuid()).log"
        $start = [System.Diagnostics.ProcessStartInfo]::new((Get-Command node -CommandType Application)[0].Source)
        foreach ($argument in (Join-Path $PSScriptRoot 'fixtures/fake-ollama.mjs'), $log, $Mode) { $start.ArgumentList.Add($argument) }
        $start.RedirectStandardOutput = $true
        $process = [System.Diagnostics.Process]::Start($start)
        $port = $process.StandardOutput.ReadLine()
        [pscustomobject]@{ Process = $process; Log = $log; Url = "http://127.0.0.1:$port" }
    }

    function Get-Log($Fake) {
        if (Test-Path $Fake.Log) { Get-Content $Fake.Log -Encoding utf8 | ConvertFrom-Json }
    }

    function Get-Sent($Fake) {
        (Get-Log $Fake | Where-Object path -EQ '/api/chat' | Select-Object -Last 1).body.messages[1].content
    }

    # Runs a call and returns its output, its stderr text and its exit code.
    function Invoke-Captured([scriptblock] $Call) {
        $errors = [System.IO.StringWriter]::new()
        $previous = [Console]::Error
        [Console]::SetError($errors)
        $global:LASTEXITCODE = 99
        try { $output = & $Call } finally { [Console]::SetError($previous) }
        [pscustomobject]@{ Output = @($output) -join "`n"; Errors = $errors.ToString().TrimEnd(); Code = $global:LASTEXITCODE }
    }

    function Assert-Refused($Result, [string] $Category) {
        $Result.Output | Should -BeExactly ''
        $Result.Errors | Should -Match "^Invoke-LocalAI: ${Category}: [^\n]*$"
        $Result.Code | Should -Be 1
    }

    $script:Fake = Start-Fake 'answer'
    $script:Base = @{ Task = 'Say it'; Model = 'fake:1b'; Device = 'CPU'; OllamaUrl = $script:Fake.Url }
}

AfterAll {
    $script:Fake.Process.Kill()
    [Console]::OutputEncoding = $script:PreviousEncoding
}

Describe 'S11.2 parameters' {
    It 'refuses <Name> with no request' -ForEach @(
        @{ Name = 'a missing task'; Change = { $p.Remove('Task') }; Piped = $true }
        @{ Name = 'a missing model'; Change = { $p.Remove('Model') }; Piped = $true }
        @{ Name = 'a missing device'; Change = { $p.Remove('Device') }; Piped = $true }
        @{ Name = 'a cloud model'; Change = { $p.Model = 'big-cloud' }; Piped = $true }
        @{ Name = 'a remote URL'; Change = { $p.OllamaUrl = 'http://example.com:11434' }; Piped = $true }
        @{ Name = 'an unknown parameter'; Change = { $p.Nope = 'x' }; Piped = $true }
        @{ Name = 'a pipeline and a path'; Change = { $p.Path = $PSCommandPath }; Piped = $true }
        @{ Name = 'neither input'; Change = {}; Piped = $false }
    ) {
        $p = $script:Base.Clone()
        . $Change
        $before = @(Get-Log $script:Fake).Count
        $result = Invoke-Captured { if ($Piped) { 'x' | Invoke-LocalAI @p } else { Invoke-LocalAI @p } }
        Assert-Refused $result 'invalid-arguments'
        @(Get-Log $script:Fake).Count | Should -Be $before
    }

    It 'refuses empty input' {
        $before = @(Get-Log $script:Fake).Count
        $p = $script:Base
        Assert-Refused (Invoke-Captured { @() | Invoke-LocalAI @p }) 'invalid-arguments'
        @(Get-Log $script:Fake).Count | Should -Be $before
    }
}

Describe 'S11.4 pipeline input' {
    It 'sends a here-string with its lines joined by LF' {
        $p = $script:Base
        $result = Invoke-Captured { "first`r`nnaïve ☃`r`nlast" | Invoke-LocalAI @p }
        $result.Code | Should -Be 0
        Get-Sent $script:Fake | Should -BeExactly "Say it`n`nfirst`nnaïve ☃`nlast"
    }

    It 'sends the output of git diff intact' {
        $left = Join-Path $TestDrive 'left.txt'
        $right = Join-Path $TestDrive 'right.txt'
        [System.IO.File]::WriteAllText($left, "same`n")
        [System.IO.File]::WriteAllText($right, "same`nnaïve ☃`n")
        $expected = (git -c core.autocrlf=false diff --no-index --no-color $left $right) -join "`n"
        $p = $script:Base
        $result = Invoke-Captured { git -c core.autocrlf=false diff --no-index --no-color $left $right | Invoke-LocalAI @p }
        $result.Code | Should -Be 0
        Get-Sent $script:Fake | Should -BeExactly "Say it`n`n$expected"
        $expected | Should -Match '\+naïve ☃'
    }
}

Describe 'S11.5 files' {
    It 'reads the named file, relative to the current location' {
        Set-Content -LiteralPath (Join-Path $TestDrive 'a[1].txt') -Value 'named ☃' -NoNewline -Encoding utf8BOM
        $p = $script:Base
        Push-Location $TestDrive
        try { $result = Invoke-Captured { Invoke-LocalAI @p -Path './a[1].txt' } } finally { Pop-Location }
        $result.Code | Should -Be 0
        Get-Sent $script:Fake | Should -BeExactly "Say it`n`nnamed ☃"
    }

    It 'follows a link to a regular file' {
        $target = Join-Path $TestDrive 'target.txt'
        $link = Join-Path $TestDrive 'link.txt'
        Set-Content $target -Value 'through the link' -NoNewline
        try { $null = New-Item -ItemType SymbolicLink -Path $link -Target $target -ErrorAction Stop }
        catch { Set-ItResult -Skipped -Because 'this account cannot create a link'; return }
        $p = $script:Base
        $result = Invoke-Captured { Invoke-LocalAI @p -Path $link }
        $result.Code | Should -Be 0
        Get-Sent $script:Fake | Should -BeExactly "Say it`n`nthrough the link"
    }

    It 'refuses <Name> with no request' -ForEach @(
        @{ Name = 'a missing file'; File = 'absent.txt'; Category = 'file-not-found' }
        @{ Name = 'a directory'; File = '.'; Category = 'not-a-file' }
        @{ Name = 'a star pattern'; File = '*.txt'; Category = 'not-a-file' }
        @{ Name = 'a question mark pattern'; File = 'targe?.txt'; Category = 'not-a-file' }
    ) {
        $p = $script:Base
        $before = @(Get-Log $script:Fake).Count
        $result = Invoke-Captured { Invoke-LocalAI @p -Path (Join-Path $TestDrive $File) }
        Assert-Refused $result $Category
        @(Get-Log $script:Fake).Count | Should -Be $before
    }

    It 'refuses an alternate data stream' -Skip:(-not $IsWindows) {
        $path = Join-Path $TestDrive 'streamed.txt'
        Set-Content $path -Value 'x'
        Set-Content $path -Stream hidden -Value 'canary'
        $p = $script:Base
        $before = @(Get-Log $script:Fake).Count
        Assert-Refused (Invoke-Captured { Invoke-LocalAI @p -Path "${path}:hidden" }) 'not-a-file'
        @(Get-Log $script:Fake).Count | Should -Be $before
    }
}

Describe 'S11.6 output' {
    It 'prints the label, a blank line and the answer' {
        $p = $script:Base
        $result = Invoke-Captured { 'x' | Invoke-LocalAI @p }
        $result.Output | Should -BeExactly "Local model: fake:1b (abc123def456)`nUnverified output from a local model.`n`nthe answer ☃"
        $result.Errors | Should -BeExactly ''
        $result.Code | Should -Be 0
    }

    It 'keeps stdout and stderr apart in a real shell, with NODE_OPTIONS set' {
        $driver = Join-Path $TestDrive 'driver.ps1'
        $errorFile = Join-Path $TestDrive 'driver.err'
        Set-Content $driver -Value @"
`$env:NODE_OPTIONS = '--allow-child-process --trace-warnings'
Import-Module '$(Resolve-Path (Join-Path $PSScriptRoot '../scripts/modules/LocalAI.psm1'))'
'x' | Invoke-LocalAI -Task Say -Model missing:1b -Device CPU -OllamaUrl $($script:Fake.Url)
exit `$LASTEXITCODE
"@
        $output = & (Get-Process -Id $PID).Path -NoProfile -File $driver 2> $errorFile
        $LASTEXITCODE | Should -Be 1
        @($output) | Should -HaveCount 0
        @(Get-Content $errorFile) | Should -HaveCount 1
        Get-Content $errorFile | Should -Match '^Invoke-LocalAI: model-missing: '
    }
}

Describe 'S11 how Node is started' {
    It 'grants reading the named files and nothing else' {
        $arguments = & (Get-Module LocalAI) { Get-LocalAIArgument $true 'entry.ts', 'client.ts', 'input.txt' }
        $arguments -join '|' | Should -BeExactly '--permission|--no-warnings|--allow-net|--allow-fs-read=entry.ts|--allow-fs-read=client.ts|--allow-fs-read=input.txt|entry.ts'
    }

    It 'runs when the module is reached through a linked folder' {
        $link = Join-Path $TestDrive 'linked-scripts'
        $type = if ($IsWindows) { 'Junction' } else { 'SymbolicLink' }
        $null = New-Item -ItemType $type -Path $link -Target (Resolve-Path (Join-Path $PSScriptRoot '../scripts')).Path
        Remove-Module LocalAI -Force
        Import-Module (Join-Path $link 'modules/LocalAI.psm1') -Force
        try {
            $p = $script:Base
            $result = Invoke-Captured { 'x' | Invoke-LocalAI @p }
            $result.Errors | Should -BeExactly ''
            $result.Code | Should -Be 0
        } finally {
            Remove-Module LocalAI -Force
            Import-Module (Join-Path $PSScriptRoot '../scripts/modules/LocalAI.psm1') -Force
        }
    }

    It 'prints one line of its own when Node fails' {
        $broken = Join-Path $TestDrive 'broken.ts'
        Set-Content -LiteralPath $broken -Value 'throw new Error("canary");'
        & (Get-Module LocalAI) { param($entry) $script:Entry = $entry } $broken
        try {
            $p = $script:Base
            $result = Invoke-Captured { 'x' | Invoke-LocalAI @p }
            Assert-Refused $result 'runtime-error'
            $result.Errors | Should -Not -Match 'canary'
        } finally {
            Remove-Module LocalAI -Force
            Import-Module (Join-Path $PSScriptRoot '../scripts/modules/LocalAI.psm1') -Force
        }
    }

    It 'refuses a task too long for a command line' {
        $p = $script:Base.Clone()
        $p.Task = 'x' * 40000
        Assert-Refused (Invoke-Captured { 'x' | Invoke-LocalAI @p }) 'input-too-large'
    }
}

Describe 'S11.7 cancellation' {
    It 'closes the connection and sets exit code 1 when the pipeline is stopped' {
        $hanging = Start-Fake 'hang'
        $shell = [powershell]::Create()
        try {
            $null = $shell.AddScript({
                    param($Module, $Url)
                    Import-Module $Module
                    'x' | Invoke-LocalAI -Task Say -Model fake:1b -Device CPU -OllamaUrl $Url
                }).AddArgument((Join-Path $PSScriptRoot '../scripts/modules/LocalAI.psm1')).AddArgument($hanging.Url)
            $errors = [System.IO.StringWriter]::new()
            $previous = [Console]::Error
            [Console]::SetError($errors)
            try {
                $null = $shell.BeginInvoke()
                $deadline = [datetime]::UtcNow.AddSeconds(30)
                while (-not (Get-Log $hanging | Where-Object path -EQ '/api/chat') -and [datetime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
                Get-Log $hanging | Where-Object path -EQ '/api/chat' | Should -Not -BeNullOrEmpty
                $shell.Stop()
            } finally { [Console]::SetError($previous) }
            while (-not (Get-Log $hanging | Where-Object closed) -and [datetime]::UtcNow -lt $deadline) { Start-Sleep -Milliseconds 100 }
            Get-Log $hanging | Where-Object closed | Should -Not -BeNullOrEmpty
            $errors.ToString().TrimEnd() | Should -Match '^Invoke-LocalAI: cancelled: [^\n]*$'
            $shell.Runspace.SessionStateProxy.GetVariable('LASTEXITCODE') | Should -Be 1
        } finally {
            $shell.Dispose()
            $hanging.Process.Kill()
        }
    }
}

Describe 'S11.7 cancellation before Node answers' {
    It 'reports a stop that arrives while the command is still starting' {
        $shell = [powershell]::Create()
        $errors = [System.IO.StringWriter]::new()
        $previous = [Console]::Error
        $starting = [System.Threading.ManualResetEventSlim]::new()
        try {
            $null = $shell.AddScript({
                    param($Module, $Starting)
                    Import-Module $Module
                    & (Get-Module LocalAI) { function script:Get-NodeFact { $global:Starting.Set(); Start-Sleep 30 } }
                    $global:LASTEXITCODE = 0
                    $global:Starting = $Starting
                    'x' | Invoke-LocalAI -Task Say -Model fake:1b -Device CPU
                }).AddArgument((Join-Path $PSScriptRoot '../scripts/modules/LocalAI.psm1')).AddArgument($starting)
            [Console]::SetError($errors)
            $null = $shell.BeginInvoke()
            $starting.Wait(30000) | Should -Be $true
            $shell.Stop()
            $errors.ToString().TrimEnd() | Should -Match '^Invoke-LocalAI: cancelled: [^\n]*$'
            $shell.Runspace.SessionStateProxy.GetVariable('LASTEXITCODE') | Should -Be 1
        } finally {
            [Console]::SetError($previous)
            $shell.Dispose()
        }
    }
}
