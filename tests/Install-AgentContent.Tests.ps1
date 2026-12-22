BeforeAll {
    $script:ProfilePath = Join-Path -Path $PSScriptRoot -ChildPath '../profiles/DollarSignPROFILE.ps1'
    $script:OriginalHome = $HOME
    $script:OriginalXdgStateHome = $env:XDG_STATE_HOME
    $script:OriginalLocalAppData = $env:LOCALAPPDATA
    $script:IsWindowsPlatform = $PSVersionTable.PSEdition -ne 'Core' -or $IsWindows
    $script:PersonalUri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/.github/copilot-instructions.md'
    $script:HookUri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD/hooks/no-ai-attribution.json'

    function Initialize-GaiTest {
        $script:TestHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $null = New-Item -ItemType Directory -Path $script:TestHome
        Set-Variable -Name HOME -Value $script:TestHome -Scope Global -Force
        $script:StateHome = Join-Path -Path $TestDrive -ChildPath ([guid]::NewGuid().ToString())
        $env:XDG_STATE_HOME = $script:StateHome
        $env:LOCALAPPDATA = $script:StateHome
    }

    function Get-GaiLogPath {
        Join-Path -Path $script:StateHome -ChildPath 'gai/gai.log'
    }

    function Read-GaiLog {
        [System.IO.File]::ReadAllText((Get-GaiLogPath))
    }

    function Set-PersonalFixture {
        param($Content)
        $script:Downloads[$script:PersonalUri] = $Content
    }

    function Set-HookFixture {
        param($Content)
        $script:Downloads[$script:HookUri] = $Content
    }

    function Get-HookDiff {
        param([string]$OldContent, [string]$NewContent)
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, $OldContent, [System.Text.UTF8Encoding]::new($false))
        Set-HookFixture -Content ([byte[]]([System.Text.UTF8Encoding]::new($false).GetBytes($NewContent)))
        gai | Out-Null
        Get-DiffPayload -Text (Read-GaiLog) -Destination $destination
    }

    function Get-DiffPayload {
        param([string]$Text, [string]$Destination)
        $start = $Text.IndexOf("--- $Destination`n", [System.StringComparison]::Ordinal)
        if ($start -lt 0) { return $null }
        $end = $Text.Length
        foreach ($marker in "`n--- ", "`nfile destination=", "`nsource ", "`nend=", "`nSource", "`nReplaced") {
            $candidate = $Text.IndexOf($marker, $start + 4, [System.StringComparison]::Ordinal)
            if ($candidate -ge 0) { $end = [Math]::Min($end, $candidate + 1) }
        }
        $Text.Substring($start, $end - $start)
    }

    Mock Set-PSReadLineKeyHandler { }
    Mock Invoke-WebRequest { throw 'Profile self-update isolated for tests.' }
    . $script:ProfilePath
}

AfterAll {
    Set-Variable -Name HOME -Value $script:OriginalHome -Scope Global -Force
    $env:XDG_STATE_HOME = $script:OriginalXdgStateHome
    $env:LOCALAPPDATA = $script:OriginalLocalAppData
}

Describe 'gai run logging' {
    BeforeEach {
        Initialize-GaiTest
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
        Set-PersonalFixture -Content "new line`n"
        $outputPath = Join-Path -Path $TestDrive -ChildPath 'verbose-output.txt'
        $script:ObservedDestination = $destination
        $script:DiffBeforeWrite = $false
        $script:HostOutput = ''
        Mock Write-Host {
            $script:HostOutput += "$Object`n"
        }
        Mock Copy-Item {
            if ($script:HostOutput -match '(?m)^\+new line\r?$') { $script:DiffBeforeWrite = $true }
            [System.IO.File]::Copy($LiteralPath, $Destination, $true)
        }

        gai -Verbose *> $outputPath

        $script:DiffBeforeWrite | Should -BeTrue
        $output = $script:HostOutput
        $output | Should -Match 'Run log:'
        $output | Should -Match '(?m)^--- .+personal\.md'
        $output | Should -Match '(?m)^-old line'
        $output | Should -Match '(?m)^\+new line'
        [System.IO.File]::ReadAllText($destination) | Should -Be "new line`n"
        $log = Read-GaiLog
        $log | Should -Match '(?m)^-old line'
        $log | Should -Match '(?m)^\+new line'
        $log | Should -Match "backup=$([regex]::Escape($destination))\.bak\."
        $log | Should -Not -Match "\u001b\["
        Get-DiffPayload -Text $output -Destination $destination | Should -Be (Get-DiffPayload -Text $log -Destination $destination)
    }

    It 'writes content and creates a continuous private run log without concise diff output' {
        $outputPath = Join-Path -Path $TestDrive -ChildPath 'concise-output.txt'

        gai *> $outputPath

        $output = [System.IO.File]::ReadAllText($outputPath)
        $output | Should -Not -Match 'Run log:'
        $output | Should -Not -Match '^--- '
        $logPath = Get-GaiLogPath
        Test-Path -LiteralPath $logPath | Should -BeTrue
        $log = Read-GaiLog
        $log | Should -Match 'run start'
        $log | Should -Match 'shell=PowerShell'
        $log | Should -Match 'source start'
        $log | Should -Match 'file destination='
        $log | Should -Match 'run end'
        $log | Should -Match 'status=Succeeded'
        $start = [DateTime]::Parse([regex]::Match($log, '(?m)^start=([^\r\n]+)').Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $end = [DateTime]::Parse([regex]::Match($log, '(?m)^end=([^\r\n]+)').Groups[1].Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
        $start.Kind | Should -Be Utc
        $end.Kind | Should -Be Utc
        $end | Should -BeGreaterOrEqual $start
        [regex]::Match($log, '(?m)^pid=(\d+)$').Groups[1].Value | Should -Be "$PID"
        [regex]::Match($log, '(?m)^files-written=(\d+)$').Groups[1].Value | Should -Be '21'
        [regex]::Match($log, '(?m)^logging-warnings=(\d+)$').Groups[1].Value | Should -Be '0'
        if (-not $script:IsWindowsPlatform) {
            $mode = (& stat -f '%Lp' $logPath 2>$null)
            if ($LASTEXITCODE -ne 0) { $mode = (& stat -c '%a' $logPath) }
            "$mode" | Should -Be '600'
        } else {
            $acl = Get-Acl -LiteralPath $logPath
            $acl.AreAccessRulesProtected | Should -BeTrue
            $rules = @($acl.Access)
            $rules.Count | Should -Be 1
            $rules[0].IsInherited | Should -BeFalse
            $rules[0].AccessControlType | Should -Be Allow
            $currentSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
            $rules[0].IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]) | Should -Be $currentSid
        }
    }

    It 'marks a new empty file explicitly' {
        $uri = $script:PersonalUri
        $script:Downloads[$uri] = ''

        gai | Out-Null

        $log = Read-GaiLog
        $log | Should -Match '(?m)^new empty file$'
        [System.IO.File]::ReadAllBytes((Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md')).Length | Should -Be 0
    }

    It 'omits invalid UTF-8 content while preserving its bytes and labeling the preview' {
        $bytes = [byte[]](0, 255, 1, 254, 2)
        Set-HookFixture -Content $bytes
        $outputPath = Join-Path -Path $TestDrive -ChildPath 'binary-preview.txt'

        gai -Verbose *> $outputPath

        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        [System.IO.File]::ReadAllBytes($destination) | Should -Be $bytes
        $log = Read-GaiLog
        $log | Should -Match '(?m)^binary content diff omitted$'
        $output = [System.IO.File]::ReadAllText($outputPath)
        $output | Should -Match '(?m)^change=new\r?\nbinary content diff omitted$'
        Get-DiffPayload -Text $output -Destination $destination | Should -Be (Get-DiffPayload -Text $log -Destination $destination)
    }

    It 'treats BOM-less UTF-16 and valid UTF-8 control bytes as binary' {
        $bytes = [byte[]](104, 0, 101, 0, 108, 0, 108, 0, 111, 0, 1)
        Set-HookFixture -Content $bytes

        gai | Out-Null

        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        [System.IO.File]::ReadAllBytes($destination) | Should -Be $bytes
        Read-GaiLog | Should -Match '(?m)^change=new\r?\nbinary content diff omitted$'
    }

    It 'replaces a text diff larger than 64 KiB with one labeled omission marker' {
        Set-PersonalFixture -Content ('x' * 70000)
        $outputPath = Join-Path -Path $TestDrive -ChildPath 'large-preview.txt'

        gai -Verbose *> $outputPath

        $log = Read-GaiLog
        $log | Should -Match '(?m)^large text diff omitted$'
        $log | Should -Not -Match 'x{1000}'
        [System.IO.File]::ReadAllText($outputPath) | Should -Match '(?m)^change=new\r?\nlarge text diff omitted$'
    }

    It 'uses an ordinary unified diff when content becomes empty' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, "old`n", [System.Text.UTF8Encoding]::new($false))
        Set-PersonalFixture -Content ''

        gai | Out-Null

        $log = Read-GaiLog
        $log | Should -Match '@@ -1,1 \+0,0 @@'
        $log | Should -Match '(?m)^-old\r?$'
        $log | Should -Not -Match '(?m)^new empty file$'
    }

    It 'marks a missing final newline added to an otherwise identical file' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, 'line', [System.Text.UTF8Encoding]::new($false))
        Set-HookFixture -Content ([byte[]]([System.Text.UTF8Encoding]::new($false).GetBytes("line`n")))

        gai | Out-Null

        $log = Read-GaiLog
        $log | Should -Match '(?m)^@@ -1,1 \+1,1 @@$'
        $log | Should -Match '(?m)^-line\r?\n\\ No newline at end of file\r?\n\+line\r?$'
    }

    It 'marks a final newline removed from an otherwise identical file' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, "line`n", [System.Text.UTF8Encoding]::new($false))
        Set-HookFixture -Content ([byte[]]([System.Text.UTF8Encoding]::new($false).GetBytes('line')))

        gai | Out-Null

        $log = Read-GaiLog
        $log | Should -Match '(?m)^@@ -1,1 \+1,1 @@$'
        $log | Should -Match '(?m)^-line\r?\n\+line\r?\n\\ No newline at end of file\r?$'
    }

    It 'marks the final line when another edit creates multiple hunks' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/hooks/no-ai-attribution.json'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        $oldLines = 1..10 | ForEach-Object { "line$_" }
        $newLines = @($oldLines)
        $newLines[1] = 'changed'
        [System.IO.File]::WriteAllText($destination, ($oldLines -join "`n"), [System.Text.UTF8Encoding]::new($false))
        Set-HookFixture -Content ([byte[]]([System.Text.UTF8Encoding]::new($false).GetBytes(($newLines -join "`n") + "`n")))

        gai | Out-Null

        $diff = Get-DiffPayload -Text (Read-GaiLog) -Destination $destination
        [regex]::Matches($diff, '(?m)^@@ ').Count | Should -Be 2
        $diff | Should -Match '(?m)^-line2\r?\n\+changed\r?$'
        $diff | Should -Match '(?m)^-line10\r?\n\\ No newline at end of file\r?\n\+line10\r?$'
    }

    It 'reconstructs an incomplete context line before an appended line' {
        $diff = Get-HookDiff -OldContent 'b' -NewContent "b`nb`n"

        $diff | Should -Match '(?m)^-b\r?\n\\ No newline at end of file\r?\n\+b\r?\n\+b\r?$'
        $diff | Should -Not -Match '(?m)^ b\r?$'
    }

    It 'reconstructs an incomplete final context line with surrounding context' {
        $diff = Get-HookDiff -OldContent "a`nb" -NewContent "a`nb`nc`n"

        $diff | Should -Match '(?m)^ a\r?\n-b\r?\n\\ No newline at end of file\r?\n\+b\r?\n\+c\r?$'
    }

    It 'reconstructs repeated content when truncating to an incomplete line' {
        $diff = Get-HookDiff -OldContent "b`nb`n" -NewContent 'b'

        $diff | Should -Match '(?m)^-b\r?\n\+b\r?\n\\ No newline at end of file\r?\n-b\r?$'
        $diff | Should -Not -Match '(?m)^ b\r?$'
    }

    It 'colors only the two file headers as headers' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, "--- old`n", [System.Text.UTF8Encoding]::new($false))
        Set-PersonalFixture -Content "+++ new`n"
        $script:ColoredHostLines = @()
        Mock Write-Host {
            $script:ColoredHostLines += [pscustomobject]@{ Text = "$Object"; Color = $ForegroundColor }
        }

        gai -Verbose | Out-Null

        @($script:ColoredHostLines | Where-Object { $_.Text -eq "--- $destination" -and -not $_.Color }).Count | Should -Be 1
        @($script:ColoredHostLines | Where-Object { $_.Text -eq "+++ $destination" -and -not $_.Color }).Count | Should -Be 1
        @($script:ColoredHostLines | Where-Object { $_.Text -eq '---- old' -and $_.Color -eq 'Red' }).Count | Should -BeGreaterOrEqual 1
        @($script:ColoredHostLines | Where-Object { $_.Text -eq '++++ new' -and $_.Color -eq 'Green' }).Count | Should -BeGreaterOrEqual 1
    }

    It 'preserves sparse edits in a large region as two normal hunks' {
        $oldLines = 1..300 | ForEach-Object { "line$_" }
        $newLines = @($oldLines)
        $newLines[0] = 'first'
        $newLines[299] = 'last'

        $diff = Get-HookDiff -OldContent (($oldLines -join "`n") + "`n") -NewContent (($newLines -join "`n") + "`n")

        [regex]::Matches($diff, '(?m)^@@ ').Count | Should -Be 2
        [regex]::Matches($diff, '(?m)^[-+][^-+]').Count | Should -Be 4
        $diff | Should -Match '(?m)^-line1\r?\n\+first\r?$'
        $diff | Should -Match '(?m)^-line300\r?\n\+last\r?$'
        $diff | Should -Not -Match 'large text diff omitted'
    }

    It 'keeps sparse long-line edits below the omission boundary' {
        $oldLines = 1..300 | ForEach-Object { "line$_ $('x' * 180)" }
        $newLines = @($oldLines)
        $newLines[0] = "first $('y' * 180)"
        $newLines[299] = "last $('y' * 180)"

        $diff = Get-HookDiff -OldContent (($oldLines -join "`n") + "`n") -NewContent (($newLines -join "`n") + "`n")

        [System.Text.UTF8Encoding]::new($false).GetByteCount($diff) | Should -BeLessThan 65536
        [regex]::Matches($diff, '(?m)^@@ ').Count | Should -Be 2
        [regex]::Matches($diff, '(?m)^[-+][^-+]').Count | Should -Be 4
        $diff | Should -Not -Match 'large text diff omitted'
    }

    It 'bounds memory for large mismatched inputs and emits the exact omission marker' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        $oldLines = 1..1200 | ForEach-Object { "old$_ $('x' * 40)" }
        $newLines = 1..1200 | ForEach-Object { "new$_ $('y' * 40)" }
        [System.IO.File]::WriteAllText($destination, ($oldLines -join "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
        Set-PersonalFixture -Content (($newLines -join "`n") + "`n")

        $elapsed = Measure-Command { gai | Out-Null }

        $diff = Get-DiffPayload -Text (Read-GaiLog) -Destination $destination
        $diff | Should -Be "--- $destination`n+++ $destination`nchange=changed`nlarge text diff omitted`n"
        $elapsed.TotalSeconds | Should -BeLessThan 30
    }

    It 'recognizes CRLF and marks a missing final newline' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllText($destination, "context`r`nold", [System.Text.UTF8Encoding]::new($false))
        $uri = $script:PersonalUri
        $script:Downloads[$uri] = "context`r`nnew"

        gai | Out-Null

        $log = Read-GaiLog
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

        $previewPath = Join-Path -Path $TestDrive -ChildPath 'unchanged-preview.txt'
        gai -Verbose *> $previewPath

        $preview = [System.IO.File]::ReadAllText($previewPath)
        $preview | Should -Not -Match '(?m)^--- '
        $preview | Should -Not -Match 'content diff omitted'
        $secondLog = [System.IO.File]::ReadAllText($logPath)
        $secondLog.StartsWith($firstLog) | Should -BeTrue
        [regex]::Matches($secondLog, '(?m)^file destination=').Count | Should -Be $firstFileRecords
        [regex]::Matches($secondLog, '(?m)^--- gai run start ---$').Count | Should -Be 2
    }

    It 'updates canonical AGENTS.md without concatenating instructions and retains user context' {
        $managedPath = Join-Path -Path $script:TestHome -ChildPath 'AGENTS.md'
        $existing = "user-owned`n<!-- BEGIN gai (managed block; edits here are overwritten) -->`nold`n<!-- END gai -->`ntail`n"
        [System.IO.File]::WriteAllText($managedPath, $existing, [System.Text.UTF8Encoding]::new($false))
        $uri = $script:PersonalUri
        $script:Downloads[$uri] = "new`n"

        gai | Out-Null

        $content = [System.IO.File]::ReadAllText($managedPath)
        $content | Should -Match 'user-owned'
        $content | Should -Match 'tail'
        $content | Should -Match 'Read `~/.agents/instructions/personal.md`'
        $content | Should -Not -Match '(?m)^new$'
    }

    It 'links OMP and Copilot user instructions to canonical AGENTS.md' {
        $null = New-Item -ItemType Directory -Path (Join-Path -Path $script:TestHome -ChildPath '.omp/agent'), (Join-Path -Path $script:TestHome -ChildPath '.copilot')

        gai | Out-Null

        $canonicalPath = Join-Path -Path $script:TestHome -ChildPath 'AGENTS.md'
        foreach ($path in (Join-Path -Path $script:TestHome -ChildPath '.omp/agent/AGENTS.md'), (Join-Path -Path $script:TestHome -ChildPath '.copilot/copilot-instructions.md')) {
            if ($script:IsWindowsPlatform -and (Get-Item -LiteralPath $path).LinkType -ne 'SymbolicLink') {
                [System.IO.File]::ReadAllText($path) | Should -Be ([System.IO.File]::ReadAllText($canonicalPath))
            } else {
                (Get-Item -LiteralPath $path).Target | Should -Be $canonicalPath
            }
        }
    }

    It 'diffs UTF-8 content with a byte-order mark as text' {
        $uri = $script:HookUri
        $script:Downloads[$uri] = [byte[]]([System.Text.UTF8Encoding]::new($true).GetPreamble() + [System.Text.UTF8Encoding]::new($false).GetBytes("new`n"))

        gai | Out-Null

        $log = Read-GaiLog
        $log | Should -Not -Match '(?m)^binary content diff omitted$'
        $log | Should -Match '(?m)^\+.*new'
    }

    It 'uses an ordinary unified diff when an empty file gains content' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        [System.IO.File]::WriteAllBytes($destination, [byte[]]@())
        $uri = $script:PersonalUri
        $script:Downloads[$uri] = "new`n"

        gai | Out-Null

        $log = Read-GaiLog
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
        $uri = $script:PersonalUri
        $script:Downloads[$uri] = ($newLines -join "`n") + "`n"

        gai | Out-Null

        $log = Read-GaiLog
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
        $log = Read-GaiLog
        $log | Should -Match '(?m)^source failure name=jakehildreth:'
        $log | Should -Match '(?m)^source success name=awesome-copilot:'
        $log | Should -Match '(?m)^status=Failed$'
        $log | Should -Match '(?m)^error operation=source path='
        $stagingPath = [regex]::Match($log, '(?m)^error operation=source path=([^ ]+)').Groups[1].Value
        Test-Path -LiteralPath $stagingPath | Should -BeFalse
    }

    It 'warns and continues writes when log privacy cannot be enforced' {
        if ($script:IsWindowsPlatform) {
            Mock Set-Acl { throw 'Injected Windows ACL failure.' }
        } else {
            Mock chmod {
                if ($args[0] -eq '600') { throw 'Injected Unix privacy failure.' }
            }
        }
        $warningPath = Join-Path -Path $TestDrive -ChildPath 'privacy-warnings.txt'

        gai 3> $warningPath | Out-Null

        [System.IO.File]::ReadAllText($warningPath) | Should -Match 'private permissions'
        Test-Path -LiteralPath (Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md') | Should -BeTrue
        Read-GaiLog | Should -Be ''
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

    It 'does not create a state directory or run log during WhatIf without existing state' {
        gai -WhatIf *> $null

        Test-Path -LiteralPath (Join-Path -Path $script:StateHome -ChildPath 'gai') | Should -BeFalse
        Test-Path -LiteralPath (Get-GaiLogPath) | Should -BeFalse
    }

    It 'keeps existing content, backups, and logs unchanged during WhatIf' {
        $destination = Join-Path -Path $script:TestHome -ChildPath '.agents/instructions/personal.md'
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $destination -Parent)
        $backup = "$destination.bak.existing"
        [System.IO.File]::WriteAllText($destination, 'installed content', [System.Text.UTF8Encoding]::new($false))
        [System.IO.File]::WriteAllText($backup, 'existing backup', [System.Text.UTF8Encoding]::new($false))
        $logPath = Get-GaiLogPath
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $logPath -Parent)
        [System.IO.File]::WriteAllText($logPath, 'existing log', [System.Text.UTF8Encoding]::new($false))
        Set-PersonalFixture -Content "replacement content`n"

        gai -WhatIf *> $null

        [System.IO.File]::ReadAllText($destination) | Should -Be 'installed content'
        [System.IO.File]::ReadAllText($backup) | Should -Be 'existing backup'
        [System.IO.File]::ReadAllText($logPath) | Should -Be 'existing log'
        @(Get-ChildItem -LiteralPath (Split-Path -Path $destination -Parent) -File).Count | Should -Be 2
        Test-Path -LiteralPath (Join-Path -Path $script:TestHome -ChildPath 'AGENTS.md') | Should -BeFalse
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
$env:LOCALAPPDATA = $StateHome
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
            $powerShellPath = (Get-Process -Id $PID).Path
            $processes += Start-Process -FilePath $powerShellPath -ArgumentList $arguments -PassThru -RedirectStandardOutput $stdout -RedirectStandardError $stderr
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
        Initialize-GaiTest
    }

    It 'returns a failing status without creating the state directory when the log is missing' {
        $output = gai -LogPath -ErrorAction SilentlyContinue -ErrorVariable logPathErrors 2>&1
        $logPathSucceeded = $?

        $logPathSucceeded | Should -BeFalse
        @($logPathErrors).Count | Should -BeGreaterThan 0
        "$($logPathErrors[0].Exception.Message)" | Should -Match 'gai\.log'
        Test-Path -LiteralPath (Join-Path -Path $script:StateHome -ChildPath 'gai') | Should -BeFalse
    }

    It 'rejects drive-relative and root-relative LOCALAPPDATA paths' -Skip:(-not $script:IsWindowsPlatform) -ForEach @('C:relative', '\root-relative') {
        $env:LOCALAPPDATA = $_
        $fallbackDirectory = Join-Path -Path $script:TestHome -ChildPath 'AppData/Local/gai'
        $null = New-Item -ItemType Directory -Path $fallbackDirectory
        $fallbackLog = Join-Path -Path $fallbackDirectory -ChildPath 'gai.log'
        [System.IO.File]::WriteAllText($fallbackLog, 'existing log')

        gai -LogPath | Should -Be $fallbackLog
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
