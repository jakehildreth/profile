BeforeAll {
    $script:ProfilePath = Join-Path -Path $PSScriptRoot -ChildPath '../profiles/DollarSignPROFILE.ps1'
    $script:OriginalHome = $HOME
    $script:OriginalXdgStateHome = $env:XDG_STATE_HOME

    Mock Set-PSReadLineKeyHandler { }
    Mock Invoke-WebRequest { throw 'Profile self-update isolated for tests.' }
    . $script:ProfilePath
}

AfterAll {
    Set-Variable -Name HOME -Value $script:OriginalHome -Scope Global -Force
    $env:XDG_STATE_HOME = $script:OriginalXdgStateHome
}

Describe 'gai run logging' {
    BeforeEach {
        $script:TestHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $null = New-Item -ItemType Directory -Path $script:TestHome
        Set-Variable -Name HOME -Value $script:TestHome -Scope Global -Force
        $script:StateHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $env:XDG_STATE_HOME = $script:StateHome
        $script:Downloads = @{}
        $script:FailUri = $null
        $script:BreakLog = $false

        Mock Invoke-WebRequest {
            $uriString = "$Uri"
            if ($uriString -like '*/installers/Install-DollarSignPROFILE.ps1') {
                throw 'Profile self-update isolated for tests.'
            }
            if ($uriString -eq $script:FailUri) { throw 'Injected download failure.' }
            $null = New-Item -ItemType Directory -Path (Split-Path -Path $OutFile -Parent) -Force
            if ($script:Downloads.ContainsKey($uriString) -and $script:Downloads[$uriString] -is [byte[]]) {
                [System.IO.File]::WriteAllBytes($OutFile, $script:Downloads[$uriString])
            } else {
                $content = if ($script:Downloads.ContainsKey($uriString)) { $script:Downloads[$uriString] } else { "Fixture content for $uriString`n" }
                [System.IO.File]::WriteAllText($OutFile, [string]$content, [System.Text.UTF8Encoding]::new($false))
            }
        }
        Mock Invoke-RestMethod {
            $path = if ($Uri -like '*jakehildreth/jakehildreth*') {
                'skills/writing-voice/SKILL.md'
            } elseif ($Uri -like '*mattpocock/skills*') {
                'skills/engineering/example/SKILL.md'
            } else {
                'skills/ponytail-example/SKILL.md'
            }
            [pscustomobject]@{
                truncated = $false
                tree = @([pscustomobject]@{ type = 'blob'; path = $path })
            }
        }
    }

    It 'shows a changed text diff before writing and records the same diff with its backup' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, "old line`n", [System.Text.UTF8Encoding]::new($false))
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = "new line`n"
        $outputPath = Join-Path -Path $TestDrive -ChildPath 'verbose-output.txt'

        gai -Verbose *> $outputPath

        $output = [System.IO.File]::ReadAllText($outputPath)
        $output | Should -Match 'Run log:'
        $output | Should -Match '(?m)^--- .+personal\.md'
        $output | Should -Match '(?m)^-old line'
        $output | Should -Match '(?m)^\+new line'
        [System.IO.File]::ReadAllText($destination) | Should -Be "new line`n"
        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^-old line'
        $log | Should -Match '(?m)^\+new line'
        $log | Should -Match "backup=$([regex]::Escape($destination))\.bak\."
        $log | Should -Not -Match "\u001b\["
    }

    It 'writes content and creates a continuous private run log without concise diff output' {
        $outputPath = Join-Path -Path $TestDrive -ChildPath 'concise-output.txt'

        gai *> $outputPath

        $output = [System.IO.File]::ReadAllText($outputPath)
        $output | Should -Not -Match 'Run log:'
        $output | Should -Not -Match '^--- '
        $logPath = Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'
        Test-Path -LiteralPath $logPath | Should -BeTrue
        $log = [System.IO.File]::ReadAllText($logPath)
        $log | Should -Match 'run start'
        $log | Should -Match 'shell=PowerShell'
        $log | Should -Match 'source start'
        $log | Should -Match 'file destination='
        $log | Should -Match 'run end'
        $log | Should -Match 'status=Succeeded'
        if (-not $IsWindows) {
            $mode = (& stat -f '%Lp' $logPath 2>$null)
            if ($LASTEXITCODE -ne 0) { $mode = (& stat -c '%a' $logPath) }
            "$mode" | Should -Be '600'
        }
    }

    It 'marks a new empty file explicitly' {
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = ''

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^new empty file$'
        [System.IO.File]::ReadAllBytes((Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md')).Length | Should -Be 0
    }

    It 'omits invalid UTF-8 content while preserving its bytes' {
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/hooks/no-ai-attribution.json'
        $bytes = [byte[]](0, 255, 1, 254, 2)
        $script:Downloads[$uri] = $bytes

        gai | Out-Null

        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        [System.IO.File]::ReadAllBytes($destination) | Should -Be $bytes
        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^binary content diff omitted$'
    }

    It 'replaces a text diff larger than 64 KiB with one omission marker' {
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = 'x' * 70000

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^large text diff omitted$'
        $log | Should -Not -Match 'x{1000}'
    }

    It 'recognizes CRLF and marks a missing final newline' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, "context`r`nold", [System.Text.UTF8Encoding]::new($false))
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = "context`r`nnew"

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^ context\r?$'
        $log | Should -Match '(?m)^-old\r?$'
        $log | Should -Match '(?m)^\+new\r?$'
        $log | Should -Match '(?m)^\\ No newline at end of file$'
    }

    It 'omits unchanged files and appends later runs to the same log' {
        gai | Out-Null
        $logPath = Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'
        $firstLog = [System.IO.File]::ReadAllText($logPath)
        $firstFileRecords = [regex]::Matches($firstLog, '(?m)^file destination=').Count

        gai -Verbose *> $null

        $secondLog = [System.IO.File]::ReadAllText($logPath)
        $secondLog.StartsWith($firstLog) | Should -BeTrue
        [regex]::Matches($secondLog, '(?m)^file destination=').Count | Should -Be $firstFileRecords
        [regex]::Matches($secondLog, '(?m)^--- gai run start ---$').Count | Should -Be 2
    }

    It 'uses a whole-file diff for managed Markdown and retains user context' {
        $managedPath = Join-Path -Path $script:TestHome -ChildPath 'AGENTS.md'
        $existing = "user-owned`n<!-- BEGIN gai (managed block; edits here are overwritten) -->`nold`n<!-- END gai -->`ntail`n"
        [System.IO.File]::WriteAllText($managedPath, $existing, [System.Text.UTF8Encoding]::new($false))
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = "new`n"

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^ user-owned\r?$'
        $log | Should -Match '(?m)^ tail\r?$'
        $log | Should -Match '(?m)^-old\r?$'
        $log | Should -Match '(?m)^\+new\r?$'
        [System.IO.File]::ReadAllText($managedPath) | Should -Match 'user-owned'
    }

    It 'diffs UTF-8 content with a byte-order mark as text' {
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/hooks/no-ai-attribution.json'
        $script:Downloads[$uri] = [byte[]]([System.Text.UTF8Encoding]::new($true).GetPreamble() + [System.Text.UTF8Encoding]::new($false).GetBytes("new`n"))

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Not -Match '(?m)^binary content diff omitted$'
        $log | Should -Match '(?m)^\+.*new'
    }

    It 'uses an ordinary unified diff when an empty file gains content' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllBytes($destination, [byte[]]@())
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = "new`n"

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '@@ -0,0 \+1,1 @@'
        $log | Should -Not -Match '(?m)^new empty file$'
    }

    It 'limits unified-diff hunks to three context lines' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        $oldLines = 1..10 | ForEach-Object { "line$_" }
        $oldLines[4] = 'old'
        [System.IO.File]::WriteAllText($destination, ($oldLines -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
        $newLines = 1..10 | ForEach-Object { "line$_" }
        $newLines[4] = 'new'
        $uri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
        $script:Downloads[$uri] = ($newLines -join "`n") + "`n"

        gai | Out-Null

        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '@@ -2,7 \+2,7 @@'
        $log | Should -Match '(?m)^ line2$'
        $log | Should -Match '(?m)^ line8$'
        $log | Should -Not -Match '(?m)^ line1$'
        $log | Should -Not -Match '(?m)^ line9$'
    }

    It 'continues other sources after a partial failure and records final failure' {
        $script:FailUri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'

        gai -ErrorAction SilentlyContinue -ErrorVariable updateErrors *> $null

        @($updateErrors).Count | Should -BeGreaterThan 0
        Test-Path -LiteralPath (Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/powershell.md') | Should -BeTrue
        $log = [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'))
        $log | Should -Match '(?m)^source failure name=jakehildreth:'
        $log | Should -Match '(?m)^source success name=awesome-copilot:'
        $log | Should -Match '(?m)^status=Failed$'
        $log | Should -Match '(?m)^error operation=source path='
        $stagingPath = [regex]::Match($log, '(?m)^error operation=source path=([^ ]+)').Groups[1].Value
        Test-Path -LiteralPath $stagingPath | Should -BeFalse
    }

    It 'warns and continues writes when log privacy cannot be enforced' {
        Mock chmod {
            if ($args[0] -eq '600') { throw 'Injected privacy failure.' }
        }
        $warningPath = Join-Path -Path $TestDrive -ChildPath 'privacy-warnings.txt'

        gai 3> $warningPath | Out-Null

        [System.IO.File]::ReadAllText($warningPath) | Should -Match 'private permissions'
        Test-Path -LiteralPath (Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md') | Should -BeTrue
        [System.IO.File]::ReadAllText((Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log')) | Should -Be ''
    }

    It 'warns and continues writes after a later log append failure' {
        $script:BreakLog = $false
        $warningPath = Join-Path -Path $TestDrive -ChildPath 'append-warnings.txt'
        # The download double removes the log and replaces it with a directory after initialization.
        Mock Invoke-WebRequest {
            $uriString = "$Uri"
            $logPath = Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'
            if (-not $script:BreakLog) {
                $script:BreakLog = $true
                Remove-Item -LiteralPath $logPath -Force
                $null = New-Item -ItemType Directory -Path $logPath
            }
            $null = New-Item -ItemType Directory -Path (Split-Path -Path $OutFile -Parent) -Force
            [System.IO.File]::WriteAllText($OutFile, "Fixture content for $uriString`n", [System.Text.UTF8Encoding]::new($false))
        }

        gai 3> $warningPath | Out-Null

        [System.IO.File]::ReadAllText($warningPath) | Should -Match 'Could not append'
        Test-Path -LiteralPath (Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md') | Should -BeTrue
    }

    It 'keeps WhatIf non-mutating outside temporary staging' {
        gai -WhatIf *> $null

        Test-Path -LiteralPath (Join-Path -Path $script:TestHome -ChildPath '.agents') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path -Path $script:StateHome -ChildPath 'gai') | Should -BeFalse
    }
}

Describe 'concurrent gai invocation' {
    It 'terminates without deadlock and leaves valid destination content' {
        $testHome = Join-Path -Path $TestDrive -ChildPath 'concurrent-home'
        $stateHome = Join-Path -Path $TestDrive -ChildPath 'concurrent-state'
        $barrier = Join-Path -Path $TestDrive -ChildPath 'download-barrier'
        $null = New-Item -ItemType Directory -Path $testHome, $barrier
        $runnerPath = Join-Path -Path $TestDrive -ChildPath 'Invoke-GaiFixture.ps1'
        $runner = @'
param($ProfilePath, $TestHome, $StateHome, $Barrier)
Set-Variable -Name HOME -Value $TestHome -Scope Global -Force
$env:XDG_STATE_HOME = $StateHome
function Set-PSReadLineKeyHandler { param($Chord, $Function) }
function Invoke-WebRequest {
    param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec, $ErrorAction)
    $uriString = "$Uri"
    if ($uriString -like '*/installers/Install-DollarSignPROFILE.ps1') { throw 'Self-update isolated.' }
    $marker = Join-Path -Path $Barrier -ChildPath "$PID"
    [System.IO.File]::WriteAllText($marker, $PID)
    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    while (@(Get-ChildItem -LiteralPath $Barrier -File).Count -lt 2 -and [DateTime]::UtcNow -lt $deadline) {
        Start-Sleep -Milliseconds 50
    }
    if (@(Get-ChildItem -LiteralPath $Barrier -File).Count -lt 2) { throw 'Download barrier timed out.' }
    $null = New-Item -ItemType Directory -Path (Split-Path -Path $OutFile -Parent) -Force
    [System.IO.File]::WriteAllText($OutFile, "Fixture content for $uriString`n", [System.Text.UTF8Encoding]::new($false))
}
function Invoke-RestMethod {
    param($Uri, $Headers, $ErrorAction)
    $path = if ($Uri -like '*jakehildreth/jakehildreth*') {
        'skills/writing-voice/SKILL.md'
    } elseif ($Uri -like '*mattpocock/skills*') {
        'skills/engineering/example/SKILL.md'
    } else {
        'skills/ponytail-example/SKILL.md'
    }
    [pscustomobject]@{ truncated = $false; tree = @([pscustomobject]@{ type = 'blob'; path = $path }) }
}
. $ProfilePath
gai | Out-Null
'@
        [System.IO.File]::WriteAllText($runnerPath, $runner, [System.Text.UTF8Encoding]::new($false))
        $processes = @()
        foreach ($index in 1..2) {
            $stdout = Join-Path -Path $TestDrive -ChildPath "concurrent-$index.out"
            $stderr = Join-Path -Path $TestDrive -ChildPath "concurrent-$index.err"
            $arguments = @('-NoLogo', '-NoProfile', '-File', $runnerPath, $script:ProfilePath, $testHome, $stateHome, $barrier)
            $processes += Start-Process -FilePath 'pwsh' -ArgumentList $arguments -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
        }

        foreach ($process in $processes) {
            $finished = $process.WaitForExit(30000)
            if (-not $finished) { $process.Kill() }
            $finished | Should -BeTrue
            $process.ExitCode | Should -Be 0
            $standardError = [System.IO.File]::ReadAllText((Join-Path -Path $TestDrive -ChildPath "concurrent-$($processes.IndexOf($process) + 1).err"))
            if ($standardError) { throw $standardError }
        }
        $destination = Join-Path -Path $testHome -ChildPath '.agents/instructions/personal.md'
        [System.IO.File]::ReadAllText($destination) | Should -Match 'copilot-instructions\.md'
    }
}

Describe 'gai -LogPath' {
    BeforeEach {
        $script:TestHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $null = New-Item -ItemType Directory -Path $script:TestHome
        Set-Variable -Name HOME -Value $script:TestHome -Scope Global -Force
        $script:StateHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $env:XDG_STATE_HOME = $script:StateHome
    }

    It 'fails without creating the state directory when the log is missing' {
        $output = gai -LogPath 2>&1
        $LASTEXITCODE = 0

        $output | Should -Not -BeNullOrEmpty
        "$output" | Should -Match 'gai\.log'
        Test-Path -LiteralPath (Join-Path -Path $script:StateHome -ChildPath 'gai') | Should -BeFalse
    }

    It 'rejects invalid arguments through native parameter binding before downloads' {
        Mock Invoke-WebRequest { throw 'No download is allowed for invalid arguments.' }

        { gai -NotAParameter } | Should -Throw
        Should -Invoke Invoke-WebRequest -Exactly 0
    }

    It 'prints only the existing log path without downloading' {
        $logDirectory = Join-Path -Path $script:StateHome -ChildPath 'gai'
        $null = New-Item -ItemType Directory -Path $logDirectory
        $logPath = Join-Path -Path $logDirectory -ChildPath 'gai.log'
        [System.IO.File]::WriteAllText($logPath, 'existing log')
        Mock Invoke-WebRequest { throw 'No download is allowed in log-path mode.' }

        $output = gai -LogPath

        @($output).Count | Should -Be 1
        "$output" | Should -Be $logPath
        Should -Invoke Invoke-WebRequest -Exactly 0
    }
}
