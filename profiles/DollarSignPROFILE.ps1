# DollarSignPROFILE.ps1
# Version 2026.12.191828
# https://github.com/jakehildreth/profile/profiles/DollarSignPROFILE.ps1

#region Self-Update
try {
    $__installerContent = (Invoke-WebRequest -Uri 'https://raw.githubusercontent.com/jakehildreth/profile/refs/heads/main/installers/Install-DollarSignPROFILE.ps1' -UseBasicParsing -TimeoutSec 3).Content
    Invoke-Expression $__installerContent
} catch {
    # Network unavailable or timeout — continue loading profile as-is
} finally {
    Remove-Variable -Name __installerContent -ErrorAction SilentlyContinue
}
#endregion Self-Update

[Console]::OutputEncoding = [Text.Encoding]::UTF8

# Enable Ctrl+U to clear line on Windows
Set-PSReadLineKeyHandler -Chord 'Ctrl+u' -Function BackwardDeleteLine

# Enable ESC to clear full comand on macOS
Set-PSReadLineKeyHandler -Chord 'Escape' -Function RevertLine

# Make Alt+Arrow and Ctrl+Arrow work the same on Mac+Windows
Set-PSReadLineKeyHandler -Chord 'Alt+LeftArrow'  -Function BackwardWord
Set-PSReadLineKeyHandler -Chord 'Alt+RightArrow' -Function ForwardWord
Set-PSReadLineKeyHandler -Chord 'Ctrl+LeftArrow'  -Function BackwardWord
Set-PSReadLineKeyHandler -Chord 'Ctrl+RightArrow' -Function ForwardWord

# Make Ctrl+Backspace and Alt+Backspace work the same on Mac+Windows
Set-PSReadLineKeyHandler -Chord 'Ctrl+Backspace' -Function BackwardDeleteWord
Set-PSReadLineKeyHandler -Chord 'Alt+Backspace' -Function BackwardDeleteWord

# Make Ctrl+Delete and Alt+Delete work the same on Mac+Windows
Set-PSReadLineKeyHandler -Chord 'Ctrl+Delete' -Function DeleteWord
Set-PSReadLineKeyHandler -Chord 'Alt+Delete' -Function DeleteWord

function Get-CalVer {
    [Alias('calver')]
    param()
    (Get-Date -Format yyyy.M.dHHmm).ToString()
}

function New-Credential {
    param(
        [string]$User
    )

    Write-Host @"

PowerShell credential request
Enter your credentials.
"@
    if ($null -eq $User) { $User = Read-Host "User" }
    $Password = Read-Host "Password for user $User" -AsSecureString
    $Credential = [System.Management.Automation.PSCredential]::New($User, $Password)

    $Credential
}

function New-Function {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory, Position = 0)]
        [ValidateScript({ (Get-Verb).Verb -contains $_ })]
        [string]$Verb,
        [Parameter(Mandatory, Position = 1)]
        [string]$Noun,
        [Parameter(Mandatory, Position = 2)]
        [string]$Path
    )

    #requires -Version 5

    $FunctionName = "$Verb-$Noun"
    $Path = Join-Path -Path $Path -ChildPath "$($FunctionName).ps1"
    $Framework = @"
function $FunctionName {
    <#
        .SYNOPSIS

        .DESCRIPTION

        .PARAMETER Parameter

        .INPUTS

        .OUTPUTS

        .EXAMPLE

        .LINK
    #>
    [CmdletBinding()]
    param (
    )

    #requires -Version 5.1

    begin {
    }

    process {
    }

    end {
    }
}
"@
    $Framework | Out-File -FilePath $Path
}

function prompt {
    Write-Host
    $CurrentLocation = $executionContext.SessionState.Path.CurrentLocation
    # Set-Location does not change the process cwd. Sync it so terminals (Herdr) can follow it.
    if ($CurrentLocation.Provider.Name -eq 'FileSystem') {
        [Environment]::CurrentDirectory = $CurrentLocation.ProviderPath
    }
    $GitBranch = & { $ErrorActionPreference = 'SilentlyContinue'; git rev-parse --abbrev-ref HEAD 2>&1 } | Where-Object { $_ -is [string] }
    if ($LASTEXITCODE -eq 0 -and $GitBranch -and $GitBranch -ne 'HEAD') {
        Write-Host "[$($Host.UI.RawUI.WindowSize.Width)x$($Host.UI.RawUI.WindowSize.Height)] $($CurrentLocation.ToString() -ireplace [regex]::escape($HOME),'~') [$GitBranch]"
    } else {
        Write-Host "[$($Host.UI.RawUI.WindowSize.Width)x$($Host.UI.RawUI.WindowSize.Height)] $($CurrentLocation.ToString() -ireplace [regex]::escape($HOME),'~')"
    }
    "PS$($PSVersionTable.PSVersion.Major)$('>' * ($nestedPromptLevel + 1)) "
}

$PSDefaultParameterValues = @{
    'Out-Default:OutVariable' = 'LastOutput' # Saves output of the last command to the variable $LastOutput
}

function Get-IPAddress {
    if (Test-Path -Path /bin/zsh) {
        'for i in $(ifconfig -l); do
        case $i in
        (lo0)
            ;;
        (*)
            set -- $(ifconfig $i | grep "inet [1-9]")
            if test $# -gt 1; then
                echo $i: $2
            fi
        esac
        done' | /bin/zsh
    } elseif (Get-Command -Name Get-NetIPAddress) {
        Get-NetIPAddress | Where-Object AddressFamily -EQ 'IPv4' | ForEach-Object {
            "$($_.InterfaceAlias): $($_.IPAddress)"
        }
    } else {
        Write-Warning 'No IP address retrieval method found.'
    }
}

function Install-AgentContent {
    <#
    .SYNOPSIS
        Installs Jake's global agent instructions, agents, skills, and hooks.

    .DESCRIPTION
        Fetches instructions, agents, skills, and Copilot CLI hooks from their upstream repositories
        into ~/.agents, then copies them into each agent harness directory that already exists
        (~/.claude, ~/.omp/agent, ~/.copilot). A canonical ~/AGENTS.md links to the modular instructions;
        OMP and Copilot user instruction files link to that canonical file.

        Each source is fetched into a temporary directory and applied only if every download
        succeeded, so one failing source never blocks the others. A file whose content would change
        is first copied to <name>.bak.<yyyyMMddHHmmss>. Nothing is ever deleted.

    .EXAMPLE
        Install-AgentContent

        Installs or updates everything and returns one result object per source.

    .EXAMPLE
        gai -WhatIf

        Lists every file that would be written without changing anything. Sources are still
        downloaded to a temporary directory, and the harness copy step reads the current
        ~/.agents rather than the pending update.

    .EXAMPLE
        gai -Verbose

        Shows each content diff before its write and prints the continuous run-log path.

    .EXAMPLE
        gai -LogPath

        Prints the existing run-log path without downloading or updating content.

    .PARAMETER LogPath
        Prints the existing continuous run-log path without downloading or updating content.
        Returns an error when the log does not exist and never creates the state directory.

    .OUTPUTS
        System.Management.Automation.PSCustomObject

        One object per source with Source, Status, FilesWritten, and Message properties.

        System.String

        The existing run-log path when LogPath is specified.

    .NOTES
        Requires network access to github.com and raw.githubusercontent.com. Unauthenticated GitHub
        API calls are limited to 60 per hour per IP. Verbose output and the private run log can
        contain sensitive old and new file content. Logs are retained until deleted manually.
    #>
    [Alias('gai')]
    [CmdletBinding(SupportsShouldProcess)]
    [OutputType([pscustomobject], [string])]
    param(
        [switch]$LogPath
    )

    $isWindowsPlatform = $PSVersionTable.PSEdition -ne 'Core' -or $IsWindows
    $stateBasePath = if ($isWindowsPlatform) {
        if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA) -and $env:LOCALAPPDATA -match '^(?:[A-Za-z]:[\\/]|\\\\)') {
            $env:LOCALAPPDATA
        } else {
            Join-Path -Path $HOME -ChildPath 'AppData/Local'
        }
    } else {
        if (-not [string]::IsNullOrWhiteSpace($env:XDG_STATE_HOME) -and [System.IO.Path]::IsPathRooted($env:XDG_STATE_HOME)) {
            $env:XDG_STATE_HOME
        } else {
            Join-Path -Path $HOME -ChildPath '.local/state'
        }
    }
    $runLogDirectory = Join-Path -Path $stateBasePath -ChildPath 'gai'
    $runLogPath = Join-Path -Path $runLogDirectory -ChildPath 'gai.log'

    if ($LogPath.IsPresent) {
        if (Test-Path -LiteralPath $runLogPath -PathType Leaf) {
            $runLogPath
        } else {
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.IO.FileNotFoundException]::new("The gai run log does not exist: $runLogPath", $runLogPath),
                'RunLogNotFound',
                [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                $runLogPath
            )
            $PSCmdlet.WriteError($errorRecord)
        }
        return
    }

    # Progress rendering makes Invoke-WebRequest very slow in Windows PowerShell 5.1.
    $ProgressPreference = 'SilentlyContinue'
    $runState = @{
        FilesWritten = 0
        Timestamp = (Get-Date -Format 'yyyyMMddHHmmss')
        LogEnabled = $false
        LoggingWarnings = 0
    }
    $agentsPath = Join-Path -Path $HOME -ChildPath '.agents'
    $utf8NoBom = [System.Text.UTF8Encoding]::new($false)

    function Write-RunLog {
        <#
        .SYNOPSIS
            Appends a record to the continuous gai run log.
        .DESCRIPTION
            Writes plain UTF-8 without ANSI escape sequences. Logging failures produce a warning
            and never stop content installation.
        .PARAMETER Text
            The complete run-log record to append.
        .OUTPUTS
            None
        #>
        param([Parameter(Mandatory)][string]$Text)
        if (-not $runState.LogEnabled) { return }
        try {
            [System.IO.File]::AppendAllText($runLogPath, $Text, $utf8NoBom)
        } catch {
            $runState.LoggingWarnings++
            Write-Warning "Could not append to the gai run log at ${runLogPath}: $($_.Exception.Message)"
        }
    }

    if (-not $WhatIfPreference) {
        try {
            $null = New-Item -ItemType Directory -Path $runLogDirectory -Force -ErrorAction Stop
            $logStream = [System.IO.File]::Open($runLogPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::ReadWrite)
            $logStream.Dispose()
            if ($isWindowsPlatform) {
                $acl = Get-Acl -LiteralPath $runLogPath -ErrorAction Stop
                $acl.SetAccessRuleProtection($true, $false)
                foreach ($accessRule in @($acl.Access)) {
                    $null = $acl.RemoveAccessRuleAll($accessRule)
                }
                $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().User
                $accessRule = [System.Security.AccessControl.FileSystemAccessRule]::new(
                    $identity,
                    [System.Security.AccessControl.FileSystemRights]::FullControl,
                    [System.Security.AccessControl.InheritanceFlags]::None,
                    [System.Security.AccessControl.PropagationFlags]::None,
                    [System.Security.AccessControl.AccessControlType]::Allow
                )
                $null = $acl.AddAccessRule($accessRule)
                Set-Acl -LiteralPath $runLogPath -AclObject $acl -ErrorAction Stop
            } else {
                & chmod 600 $runLogPath
                if ($LASTEXITCODE -ne 0) { throw "chmod could not set mode 0600 on $runLogPath" }
            }
            $runState.LogEnabled = $true
        } catch {
            $runState.LoggingWarnings++
            Write-Warning "Run logging is disabled because private permissions could not be enforced at ${runLogPath}: $($_.Exception.Message)"
        }
        Write-RunLog -Text ("--- gai run start ---`nstart={0}`nshell=PowerShell`npid={1}`n" -f [DateTime]::UtcNow.ToString('o'), $PID)
        if ($VerbosePreference -eq 'Continue') {
            Write-Host "Run log: $runLogPath"
        }
    }

    function Save-RemoteFile {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$Uri,

            [Parameter(Mandatory)]
            [string]$Path
        )

        try {
            $null = New-Item -ItemType Directory -Path (Split-Path -Path $Path -Parent) -Force -WhatIf:$false -ErrorAction Stop
            Invoke-WebRequest -Uri $Uri -OutFile $Path -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop
        } catch {
            Write-RunLog -Text "error operation=download path=$Path uri=$Uri message=$($_.Exception.Message)`n"
            throw
        }
    }

    # Downloads an instruction file and strips its YAML frontmatter.
    function Save-InstructionFile {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$Uri,

            [Parameter(Mandatory)]
            [string]$Path
        )

        $downloadPath = [System.IO.Path]::GetTempFileName()
        try {
            Save-RemoteFile -Uri $Uri -Path $downloadPath
            $lines = [System.IO.File]::ReadAllLines($downloadPath)
            $bodyStart = 0
            if ($lines.Count -gt 0 -and $lines[0] -match '^---\s*$') {
                $bodyStart = 1
                while ($bodyStart -lt $lines.Count -and $lines[$bodyStart] -notmatch '^---\s*$') {
                    $bodyStart++
                }
                $bodyStart++
            }
            $body = ''
            if ($bodyStart -lt $lines.Count) {
                $body = ($lines[$bodyStart..($lines.Count - 1)] -join "`n") + "`n"
            }
            $null = New-Item -ItemType Directory -Path (Split-Path -Path $Path -Parent) -Force -WhatIf:$false -ErrorAction Stop
            [System.IO.File]::WriteAllText($Path, $body, $utf8NoBom)
        } finally {
            Remove-Item -LiteralPath $downloadPath -Force -WhatIf:$false -ErrorAction SilentlyContinue
        }
    }

    function Get-ContentDiff {
        <#
        .SYNOPSIS
            Builds the canonical diff for one changed file.
        .DESCRIPTION
            Returns a unified UTF-8 diff with three context lines, or an explicit omission marker
            for empty, binary, unsupported-encoding, or over-64-KiB content. The same payload is
            used by verbose previews and the run log.
        .PARAMETER Source
            The complete staged file.
        .PARAMETER Destination
            The destination path used in diff headers.
        .PARAMETER DestinationExists
            Indicates that an installed destination file exists.
        .OUTPUTS
            System.String
        #>
        param(
            [Parameter(Mandatory)][string]$Source,
            [Parameter(Mandatory)][string]$Destination,
            [Parameter(Mandatory)][switch]$DestinationExists
        )

        $newBytes = [System.IO.File]::ReadAllBytes($Source)
        $oldBytes = [byte[]]@()
        if ($DestinationExists.IsPresent) { $oldBytes = [System.IO.File]::ReadAllBytes($Destination) }
        $changeKind = if ($DestinationExists.IsPresent) { 'changed' } else { 'new' }
        $header = "--- $Destination`n+++ $Destination`n"
        if (-not $DestinationExists.IsPresent -and $newBytes.Length -eq 0) {
            return $header + 'new empty file' + "`n"
        }

        $containsBinaryControl = {
            param([byte[]]$Bytes)
            foreach ($byte in $Bytes) {
                if (($byte -le 8) -or ($byte -ge 11 -and $byte -le 12) -or ($byte -ge 14 -and $byte -le 31) -or $byte -eq 127) {
                    return $true
                }
            }
            return $false
        }
        $strictUtf8 = [System.Text.UTF8Encoding]::new($false, $true)
        try {
            if ((& $containsBinaryControl $oldBytes) -or (& $containsBinaryControl $newBytes)) {
                throw [System.Text.DecoderFallbackException]::new()
            }
            $oldText = $strictUtf8.GetString($oldBytes)
            $newText = $strictUtf8.GetString($newBytes)
        } catch {
            return $header + "change=$changeKind`nbinary content diff omitted`n"
        }

        $oldHasFinalNewline = $oldText.EndsWith("`n")
        $newHasFinalNewline = $newText.EndsWith("`n")
        $oldLines = @(if ($oldText.Length -eq 0) { @() } else { @($oldText -split "\r\n|\n") })
        $newLines = @(if ($newText.Length -eq 0) { @() } else { @($newText -split "\r\n|\n") })
        if ($oldHasFinalNewline -and $oldLines.Count -gt 0) { $oldLines = @($oldLines[0..($oldLines.Count - 2)]) }
        if ($newHasFinalNewline -and $newLines.Count -gt 0) { $newLines = @($newLines[0..($newLines.Count - 2)]) }

        # Trim shared edges and use Hirschberg's linear-memory LCS for the remaining edit region.
        $oldCount = $oldLines.Count
        $newCount = $newLines.Count
        $prefixCount = 0
        while ($prefixCount -lt $oldCount -and $prefixCount -lt $newCount -and $oldLines[$prefixCount] -ceq $newLines[$prefixCount]) {
            $prefixCount++
        }
        $suffixCount = 0
        while ($suffixCount -lt ($oldCount - $prefixCount) -and $suffixCount -lt ($newCount - $prefixCount) -and $oldLines[$oldCount - 1 - $suffixCount] -ceq $newLines[$newCount - 1 - $suffixCount]) {
            $suffixCount++
        }
        $oldMiddleCount = $oldCount - $prefixCount - $suffixCount
        $newMiddleCount = $newCount - $prefixCount - $suffixCount
        $operations = [System.Collections.Generic.List[object]]::new()
        for ($index = 0; $index -lt $prefixCount; $index++) {
            $operations.Add([pscustomobject]@{ Kind = ' '; OldIndex = $index; NewIndex = $index })
        }

        function Add-LcsOperations {
            <#
            .SYNOPSIS
                Appends a linear-memory longest-common-subsequence edit script.
            .DESCRIPTION
                Uses Hirschberg recursion over original line-array ranges. Two temporary rows
                determine each split and are released before child recursion.
            .PARAMETER OldStart
                First old-line index in this range.
            .PARAMETER OldLength
                Number of old lines in this range.
            .PARAMETER NewStart
                First new-line index in this range.
            .PARAMETER NewLength
                Number of new lines in this range.
            .OUTPUTS
                None
            #>
            param([int]$OldStart, [int]$OldLength, [int]$NewStart, [int]$NewLength)

            if ($OldLength -eq 0) {
                for ($newIndex = 0; $newIndex -lt $NewLength; $newIndex++) {
                    $operations.Add([pscustomobject]@{ Kind = '+'; OldIndex = -1; NewIndex = $NewStart + $newIndex })
                }
                return
            }
            if ($NewLength -eq 0) {
                for ($oldIndex = 0; $oldIndex -lt $OldLength; $oldIndex++) {
                    $operations.Add([pscustomobject]@{ Kind = '-'; OldIndex = $OldStart + $oldIndex; NewIndex = -1 })
                }
                return
            }
            if ($OldLength -eq 1) {
                $matchIndex = -1
                for ($newIndex = 0; $newIndex -lt $NewLength; $newIndex++) {
                    if ($oldLines[$OldStart] -ceq $newLines[$NewStart + $newIndex]) {
                        $matchIndex = $newIndex
                        break
                    }
                }
                if ($matchIndex -lt 0) {
                    $operations.Add([pscustomobject]@{ Kind = '-'; OldIndex = $OldStart; NewIndex = -1 })
                    for ($newIndex = 0; $newIndex -lt $NewLength; $newIndex++) {
                        $operations.Add([pscustomobject]@{ Kind = '+'; OldIndex = -1; NewIndex = $NewStart + $newIndex })
                    }
                    return
                }
                for ($newIndex = 0; $newIndex -lt $matchIndex; $newIndex++) {
                    $operations.Add([pscustomobject]@{ Kind = '+'; OldIndex = -1; NewIndex = $NewStart + $newIndex })
                }
                $operations.Add([pscustomobject]@{ Kind = ' '; OldIndex = $OldStart; NewIndex = $NewStart + $matchIndex })
                for ($newIndex = $matchIndex + 1; $newIndex -lt $NewLength; $newIndex++) {
                    $operations.Add([pscustomobject]@{ Kind = '+'; OldIndex = -1; NewIndex = $NewStart + $newIndex })
                }
                return
            }

            $oldHalfLength = [int]($OldLength / 2)
            [int[]] $forward = New-Object 'int[]' ($NewLength + 1)
            for ($oldIndex = 0; $oldIndex -lt $oldHalfLength; $oldIndex++) {
                $diagonal = 0
                for ($newIndex = 1; $newIndex -le $NewLength; $newIndex++) {
                    $above = $forward[$newIndex]
                    if ($oldLines[$OldStart + $oldIndex] -ceq $newLines[$NewStart + $newIndex - 1]) {
                        $forward[$newIndex] = $diagonal + 1
                    } else {
                        $forward[$newIndex] = [Math]::Max($above, $forward[$newIndex - 1])
                    }
                    $diagonal = $above
                }
            }

            [int[]] $backward = New-Object 'int[]' ($NewLength + 1)
            for ($oldIndex = 0; $oldIndex -lt ($OldLength - $oldHalfLength); $oldIndex++) {
                $diagonal = 0
                for ($newIndex = 1; $newIndex -le $NewLength; $newIndex++) {
                    $above = $backward[$newIndex]
                    if ($oldLines[$OldStart + $OldLength - 1 - $oldIndex] -ceq $newLines[$NewStart + $NewLength - $newIndex]) {
                        $backward[$newIndex] = $diagonal + 1
                    } else {
                        $backward[$newIndex] = [Math]::Max($above, $backward[$newIndex - 1])
                    }
                    $diagonal = $above
                }
            }

            $newSplit = 0
            $bestLength = -1
            for ($newIndex = 0; $newIndex -le $NewLength; $newIndex++) {
                $candidateLength = $forward[$newIndex] + $backward[$NewLength - $newIndex]
                if ($candidateLength -gt $bestLength) {
                    $bestLength = $candidateLength
                    $newSplit = $newIndex
                }
            }
            $forward = $null
            $backward = $null
            Add-LcsOperations -OldStart $OldStart -OldLength $oldHalfLength -NewStart $NewStart -NewLength $newSplit
            Add-LcsOperations -OldStart ($OldStart + $oldHalfLength) -OldLength ($OldLength - $oldHalfLength) -NewStart ($NewStart + $newSplit) -NewLength ($NewLength - $newSplit)
        }
        Add-LcsOperations -OldStart $prefixCount -OldLength $oldMiddleCount -NewStart $prefixCount -NewLength $newMiddleCount
        for ($index = 0; $index -lt $suffixCount; $index++) {
            $operations.Add([pscustomobject]@{ Kind = ' '; OldIndex = $prefixCount + $oldMiddleCount + $index; NewIndex = $prefixCount + $newMiddleCount + $index })
        }

        for ($index = 0; $index -lt $operations.Count; $index++) {
            $operation = $operations[$index]
            $oldIncomplete = -not $oldHasFinalNewline -and $operation.OldIndex -eq $oldCount - 1
            $newIncomplete = -not $newHasFinalNewline -and $operation.NewIndex -eq $newCount - 1
            if ($operation.Kind -eq ' ' -and $oldIncomplete -ne $newIncomplete) {
                # Split every context line whose EOF state differs between the old and new versions.
                $operations.RemoveAt($index)
                $operations.Insert($index, [pscustomobject]@{ Kind = '-'; OldIndex = $operation.OldIndex; NewIndex = -1 })
                $operations.Insert($index + 1, [pscustomobject]@{ Kind = '+'; OldIndex = -1; NewIndex = $operation.NewIndex })
            }
        }
        $changedIndexes = @(for ($index = 0; $index -lt $operations.Count; $index++) {
            if ($operations[$index].Kind -ne ' ') { $index }
        })
        $builder = [System.Text.StringBuilder]::new()
        $null = $builder.Append($header)
        $change = 0
        while ($change -lt $changedIndexes.Count) {
            $firstChange = $changedIndexes[$change]
            $lastChange = $firstChange
            while ($change + 1 -lt $changedIndexes.Count -and $changedIndexes[$change + 1] - $lastChange -le 7) {
                $change++
                $lastChange = $changedIndexes[$change]
            }
            $start = [Math]::Max(0, $firstChange - 3)
            $end = [Math]::Min($operations.Count - 1, $lastChange + 3)
            $oldStart = 0
            $newStart = 0
            for ($index = 0; $index -lt $start; $index++) {
                if ($operations[$index].Kind -ne '+') { $oldStart++ }
                if ($operations[$index].Kind -ne '-') { $newStart++ }
            }
            $oldLength = 0
            $newLength = 0
            for ($index = $start; $index -le $end; $index++) {
                if ($operations[$index].Kind -ne '+') { $oldLength++ }
                if ($operations[$index].Kind -ne '-') { $newLength++ }
            }
            $oldCoordinate = if ($oldLength -eq 0) { $oldStart } else { $oldStart + 1 }
            $newCoordinate = if ($newLength -eq 0) { $newStart } else { $newStart + 1 }
            $null = $builder.Append("@@ -$oldCoordinate,$oldLength +$newCoordinate,$newLength @@`n")
            for ($index = $start; $index -le $end; $index++) {
                $operation = $operations[$index]
                $line = if ($operation.Kind -eq '-') { $oldLines[$operation.OldIndex] } elseif ($operation.Kind -eq '+') { $newLines[$operation.NewIndex] } else { $oldLines[$operation.OldIndex] }
                $null = $builder.Append($operation.Kind).Append($line).Append("`n")
                if (($operation.OldIndex -ge 0 -and $operation.OldIndex -eq $oldCount - 1 -and -not $oldHasFinalNewline) -or ($operation.NewIndex -ge 0 -and $operation.NewIndex -eq $newCount - 1 -and -not $newHasFinalNewline)) {
                    $null = $builder.Append('\ No newline at end of file').Append("`n")
                }
            }
            $change++
        }
        $diff = $builder.ToString()
        if ($utf8NoBom.GetByteCount($diff) -gt 65536) {
            return $header + "change=$changeKind`nlarge text diff omitted`n"
        }
        return $diff
    }

    # Copies Source over Destination, backing Destination up first when its content would change.
    function Copy-FileIfChanged {
        [CmdletBinding(SupportsShouldProcess)]
        param(
            [Parameter(Mandatory)]
            [string]$Source,

            [Parameter(Mandatory)]
            [string]$Destination
        )

        $destinationExists = Test-Path -LiteralPath $Destination
        if ($destinationExists -and (Get-FileHash -LiteralPath $Source -ErrorAction Stop).Hash -eq (Get-FileHash -LiteralPath $Destination -ErrorAction Stop).Hash) {
            return
        }
        if (-not $PSCmdlet.ShouldProcess($Destination, 'Write file')) {
            return
        }
        $contentDiff = Get-ContentDiff -Source $Source -Destination $Destination -DestinationExists:$destinationExists
        if ($VerbosePreference -eq 'Continue') {
            $diffLines = $contentDiff.TrimEnd("`n") -split "`n"
            for ($lineIndex = 0; $lineIndex -lt $diffLines.Count; $lineIndex++) {
                $diffLine = $diffLines[$lineIndex]
                if ($lineIndex -ge 2 -and $diffLine.StartsWith('-')) {
                    Write-Host $diffLine -ForegroundColor Red
                } elseif ($lineIndex -ge 2 -and $diffLine.StartsWith('+')) {
                    Write-Host $diffLine -ForegroundColor Green
                } else {
                    Write-Host $diffLine
                }
            }
        }
        try {
            $null = New-Item -ItemType Directory -Path (Split-Path -Path $Destination -Parent) -Force -ErrorAction Stop
            if ($destinationExists) {
                Copy-Item -LiteralPath $Destination -Destination "$Destination.bak.$($runState.Timestamp)" -ErrorAction Stop
            }
            Copy-Item -LiteralPath $Source -Destination $Destination -ErrorAction Stop
            if ($Destination -like '*.sh' -and $PSVersionTable.PSEdition -eq 'Core' -and -not $IsWindows) {
                chmod +x $Destination
            }
        } catch {
            Write-RunLog -Text "error operation=write path=$Destination message=$($_.Exception.Message)`n"
            throw
        }
        $runState.FilesWritten++
        $changeKind = if ($destinationExists) { 'changed' } else { 'new' }
        $backupRecord = if ($destinationExists) { " backup=$Destination.bak.$($runState.Timestamp)" } else { '' }
        Write-RunLog -Text "file destination=$Destination change=$changeKind$backupRecord`n$contentDiff"
    }

    # shortcut: Get-ChildItem -Recurse does not follow directory symlinks in Windows PowerShell 5.1; upgrade if a source tree ever contains one.
    function Copy-FileTree {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$SourceDirectory,

            [Parameter(Mandatory)]
            [string]$DestinationDirectory
        )

        if (-not (Test-Path -LiteralPath $SourceDirectory -PathType Container)) {
            return
        }
        $rootPath = (Resolve-Path -LiteralPath $SourceDirectory -ErrorAction Stop).ProviderPath.TrimEnd('\', '/')
        Get-ChildItem -LiteralPath $rootPath -Recurse -File -Force -ErrorAction Stop |
            Where-Object -FilterScript { $_.Name -notlike '*.bak.*' -and $_.Name -ne '.DS_Store' } |
            ForEach-Object -Process {
                $relativePath = $_.FullName.Substring($rootPath.Length).TrimStart('\', '/')
                Copy-FileIfChanged -Source $_.FullName -Destination (Join-Path -Path $DestinationDirectory -ChildPath $relativePath)
            }
    }

    # Replaces (or appends) the managed block in the canonical AGENTS.md file.
    function Write-ManagedBlock {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$Path,

            [Parameter(Mandatory)]
            [string]$Body
        )

        $block = "<!-- BEGIN gai (managed block; edits here are overwritten) -->`n$Body`n<!-- END gai -->`n"
        if (Test-Path -LiteralPath $Path) {
            $existing = [System.IO.File]::ReadAllText($Path)
            $blockStart = $existing.IndexOf('<!-- BEGIN gai')
            if ($blockStart -ge 0) {
                $blockEnd = $existing.IndexOf('<!-- END gai -->', $blockStart)
                $lineEnd = if ($blockEnd -ge 0) { $existing.IndexOf("`n", $blockEnd) } else { -1 }
                $tail = if ($lineEnd -ge 0) { $existing.Substring($lineEnd + 1) } else { '' }
                $newContent = $existing.Substring(0, $blockStart) + $block + $tail
            } else {
                $newContent = $existing + "`n" + $block
            }
        } else {
            $newContent = $block
        }
        $stagedPath = [System.IO.Path]::GetTempFileName()
        try {
            [System.IO.File]::WriteAllText($stagedPath, $newContent, $utf8NoBom)
            Copy-FileIfChanged -Source $stagedPath -Destination $Path
        } finally {
            Remove-Item -LiteralPath $stagedPath -Force -WhatIf:$false -ErrorAction SilentlyContinue
        }
    }

    # Links a harness instruction file to the canonical AGENTS.md file.
    function Write-AgentLink {
        [CmdletBinding(SupportsShouldProcess)]
        param(
            [Parameter(Mandatory)]
            [string]$Target,

            [Parameter(Mandatory)]
            [string]$Path
        )

        $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if ($item -and $item.LinkType -eq 'SymbolicLink' -and "$($item.Target)" -eq $Target) {
            return
        }
        if (-not $PSCmdlet.ShouldProcess($Path, "Link to $Target")) {
            return
        }
        $null = New-Item -ItemType Directory -Path (Split-Path -Path $Path -Parent) -Force -ErrorAction Stop
        $backup = ''
        if (Test-Path -LiteralPath $Path) {
            $backup = "$Path.bak.$($runState.Timestamp)"
            Copy-Item -LiteralPath $Path -Destination $backup -ErrorAction Stop
        }
        if ($item) {
            Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        }
        try {
            $null = New-Item -ItemType SymbolicLink -Path $Path -Target $Target -ErrorAction Stop
        } catch [System.UnauthorizedAccessException] {
            Copy-FileIfChanged -Source $Target -Destination $Path
            return
        }
        $runState.FilesWritten++
        Write-RunLog -Text "file destination=$Path change=link target=$Target backup=$backup`n"
        if ($VerbosePreference -eq 'Continue') {
            Write-Host "$Path -> $Target"
        }
    }

    # shortcut: a truncated tree fails the source instead of being paged through; upgrade if a source repo outgrows one API response.
    function Save-RepositoryFile {
        [CmdletBinding()]
        param(
            [Parameter(Mandatory)]
            [string]$Repository,

            [Parameter(Mandatory)]
            [scriptblock]$Select,

            [Parameter(Mandatory)]
            [string]$DestinationDirectory
        )

        $tree = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repository/git/trees/HEAD?recursive=1" -Headers @{ Accept = 'application/vnd.github+json' } -ErrorAction Stop
        if ($tree.truncated -ne $false) {
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new("The $Repository tree is truncated."),
                'TreeTruncated',
                [System.Management.Automation.ErrorCategory]::InvalidResult,
                $Repository
            )
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }
        $selected = @($tree.tree |
            Where-Object -Property type -EQ -Value 'blob' |
            ForEach-Object -Process { & $Select $_.path } |
            Where-Object -FilterScript { $_ })
        if ($selected.Count -eq 0) {
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                [System.InvalidOperationException]::new("No files matched in $Repository."),
                'NoFilesMatched',
                [System.Management.Automation.ErrorCategory]::ObjectNotFound,
                $Repository
            )
            $PSCmdlet.ThrowTerminatingError($errorRecord)
        }
        foreach ($file in $selected) {
            Save-RemoteFile -Uri "https://raw.githubusercontent.com/$Repository/HEAD/$($file.SourcePath)" -Path (Join-Path -Path $DestinationDirectory -ChildPath $file.RelativePath)
        }
    }

    # Fetches a source into a temporary directory and writes it to ~/.agents only if every download worked.
    function Install-Source {
        [CmdletBinding()]
        [OutputType([pscustomobject])]
        param(
            [Parameter(Mandatory)]
            [string]$Name,

            [Parameter(Mandatory)]
            [scriptblock]$Fetch
        )

        $stagingPath = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath ([guid]::NewGuid().ToString())
        $writtenBefore = $runState.FilesWritten
        $status = 'Failed'
        $message = ''
        Write-RunLog -Text "source start name=$Name`n"
        try {
            $null = & $Fetch $stagingPath
            Copy-FileTree -SourceDirectory $stagingPath -DestinationDirectory $agentsPath
            $status = if ($WhatIfPreference) { 'WhatIf' } else { 'Installed' }
            Write-RunLog -Text "source success name=$Name`n"
        } catch {
            $message = $_.Exception.Message
            Write-RunLog -Text "source failure name=$Name error=$message`nerror operation=source path=$stagingPath message=$message`n"
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $_.Exception,
                'SourceInstallFailed',
                [System.Management.Automation.ErrorCategory]::NotSpecified,
                $Name
            )
            $PSCmdlet.WriteError($errorRecord)
        } finally {
            Remove-Item -LiteralPath $stagingPath -Recurse -Force -WhatIf:$false -ErrorAction SilentlyContinue
        }
        [pscustomobject]@{
            Source       = $Name
            Status       = $status
            FilesWritten = $runState.FilesWritten - $writtenBefore
            Message      = $message
        }
    }

    $ownBaseUri = 'https://raw.githubusercontent.com/jakehildreth/jakehildreth/HEAD'
    $awesomeBaseUri = 'https://raw.githubusercontent.com/github/awesome-copilot/HEAD'

    $sourceResults = @()
    $sourceResults += Install-Source -Name 'jakehildreth: instructions, hooks, skills' -Fetch {
        param($StagingPath)
        Save-InstructionFile -Uri "$ownBaseUri/.github/copilot-instructions.md" -Path (Join-Path -Path $StagingPath -ChildPath 'instructions/personal.md')
        foreach ($hookFile in 'no-ai-attribution.json', 'no-ai-attribution.sh', 'no-ai-attribution.ps1', 'no-squash-merge.json', 'no-squash-merge.sh', 'no-squash-merge.ps1') {
            Save-RemoteFile -Uri "$ownBaseUri/hooks/$hookFile" -Path (Join-Path -Path $StagingPath -ChildPath "hooks/$hookFile")
        }
        Save-RepositoryFile -Repository 'jakehildreth/jakehildreth' -DestinationDirectory (Join-Path -Path $StagingPath -ChildPath 'skills') -Select {
            param($RepositoryPath)
            if ($RepositoryPath -cmatch '^skills/(conference-talk-summary|new-linkedin-post|talk-developer|writing-voice)/') {
                @{ SourcePath = $RepositoryPath; RelativePath = $RepositoryPath.Substring(7) }
            }
        }
    }

    $sourceResults += Install-Source -Name 'awesome-copilot: instructions, agents, skills' -Fetch {
        param($StagingPath)
        Save-InstructionFile -Uri "$awesomeBaseUri/instructions/powershell.instructions.md" -Path (Join-Path -Path $StagingPath -ChildPath 'instructions/powershell.md')
        Save-InstructionFile -Uri "$awesomeBaseUri/instructions/powershell-pester-6.instructions.md" -Path (Join-Path -Path $StagingPath -ChildPath 'instructions/pester.md')
        Save-InstructionFile -Uri "$awesomeBaseUri/instructions/csharp.instructions.md" -Path (Join-Path -Path $StagingPath -ChildPath 'instructions/csharp.md')
        foreach ($agentFile in 'CSharpExpert.agent.md', 'csharp-dotnet-janitor.agent.md') {
            Save-RemoteFile -Uri "$awesomeBaseUri/agents/$agentFile" -Path (Join-Path -Path $StagingPath -ChildPath "agents/$agentFile")
        }
        foreach ($skillFile in 'pester-migration/SKILL.md', 'pester-migration/references/v3-to-v4.md', 'pester-migration/references/v4-to-v5.md', 'pester-migration/references/v5-to-v6.md', 'csharp-docs/SKILL.md') {
            Save-RemoteFile -Uri "$awesomeBaseUri/skills/$skillFile" -Path (Join-Path -Path $StagingPath -ChildPath "skills/$skillFile")
        }
    }

    $sourceResults += Install-Source -Name 'mattpocock/skills' -Fetch {
        param($StagingPath)
        Save-RepositoryFile -Repository 'mattpocock/skills' -DestinationDirectory (Join-Path -Path $StagingPath -ChildPath 'skills') -Select {
            param($RepositoryPath)
            if ($RepositoryPath -cmatch '^skills/(?:engineering|productivity)/([^/]+/.+)$') {
                @{ SourcePath = $RepositoryPath; RelativePath = $Matches[1] }
            }
        }
    }

    $sourceResults += Install-Source -Name 'DietrichGebert/ponytail' -Fetch {
        param($StagingPath)
        Save-RepositoryFile -Repository 'DietrichGebert/ponytail' -DestinationDirectory (Join-Path -Path $StagingPath -ChildPath 'skills') -Select {
            param($RepositoryPath)
            if ($RepositoryPath -cmatch '^skills/([^/]+/SKILL\.md)$') {
                @{ SourcePath = $RepositoryPath; RelativePath = $Matches[1] }
            }
        }
    }

    # Copy from ~/.agents into each harness directory that already exists.
    $distributeWrittenBefore = $runState.FilesWritten
    $distributeStatus = 'Failed'
    $distributeMessage = ''
    try {
        $instructionsPath = Join-Path -Path $agentsPath -ChildPath 'instructions'
        $claudePath = Join-Path -Path $HOME -ChildPath '.claude'
        $ompPath = Join-Path -Path $HOME -ChildPath '.omp/agent'
        $copilotPath = Join-Path -Path $HOME -ChildPath '.copilot'
        $claudeExists = Test-Path -LiteralPath $claudePath -PathType Container
        $copilotExists = Test-Path -LiteralPath $copilotPath -PathType Container

        foreach ($harnessPath in $claudePath, $ompPath, $copilotPath) {
            if (Test-Path -LiteralPath $harnessPath -PathType Container) {
                Copy-FileTree -SourceDirectory (Join-Path -Path $agentsPath -ChildPath 'skills') -DestinationDirectory (Join-Path -Path $harnessPath -ChildPath 'skills')
            }
        }
        if ($claudeExists) {
            Copy-FileTree -SourceDirectory (Join-Path -Path $agentsPath -ChildPath 'agents') -DestinationDirectory (Join-Path -Path $claudePath -ChildPath 'agents')
        }
        if ($copilotExists) {
            Copy-FileTree -SourceDirectory (Join-Path -Path $agentsPath -ChildPath 'hooks') -DestinationDirectory (Join-Path -Path $copilotPath -ChildPath 'hooks')
        }

        $agentsBody = @'
# Global Agent Instructions

Read `~/.agents/instructions/personal.md` for every task.

Read the other canonical instructions only for relevant work:
- PowerShell code: `~/.agents/instructions/powershell.md`
- Pester tests: `~/.agents/instructions/pester.md`
- C# code: `~/.agents/instructions/csharp.md`

**Email:** jakehildreth@gmail.com (use GitHub noreply 93942157+jakehildreth@users.noreply.github.com for commits when email privacy protection is on)
'@
        $canonicalAgentsPath = Join-Path -Path $HOME -ChildPath 'AGENTS.md'
        Write-ManagedBlock -Path $canonicalAgentsPath -Body $agentsBody
        if (Test-Path -LiteralPath $ompPath -PathType Container) {
            Write-AgentLink -Target $canonicalAgentsPath -Path (Join-Path -Path $ompPath -ChildPath 'AGENTS.md')
        }
        if ($copilotExists) {
            Write-AgentLink -Target $canonicalAgentsPath -Path (Join-Path -Path $copilotPath -ChildPath 'copilot-instructions.md')
        }

        $instructionNames = 'personal', 'powershell', 'pester', 'csharp'

        if ($copilotExists) {
            $applyTo = @{ personal = '**/*'; powershell = '**/*.ps1,**/*.psm1'; pester = '**/*.Tests.ps1'; csharp = '**/*.cs' }
            foreach ($instructionName in $instructionNames) {
                $instructionPath = Join-Path -Path $instructionsPath -ChildPath "$instructionName.md"
                if (-not (Test-Path -LiteralPath $instructionPath)) {
                    continue
                }
                $stagedPath = [System.IO.Path]::GetTempFileName()
                try {
                    $content = "---`napplyTo: '$($applyTo[$instructionName])'`n---`n`n" + [System.IO.File]::ReadAllText($instructionPath)
                    [System.IO.File]::WriteAllText($stagedPath, $content, $utf8NoBom)
                    Copy-FileIfChanged -Source $stagedPath -Destination (Join-Path -Path $copilotPath -ChildPath "instructions/$instructionName.instructions.md")
                } finally {
                    Remove-Item -LiteralPath $stagedPath -Force -WhatIf:$false -ErrorAction SilentlyContinue
                }
            }
        }
        $distributeStatus = if ($WhatIfPreference) { 'WhatIf' } else { 'Installed' }
    } catch {
        $distributeMessage = $_.Exception.Message
        Write-RunLog -Text "error operation=distribute path=$HOME message=$distributeMessage`n"
        $errorRecord = [System.Management.Automation.ErrorRecord]::new(
            $_.Exception,
            'DistributeFailed',
            [System.Management.Automation.ErrorCategory]::NotSpecified,
            $HOME
        )
        $PSCmdlet.WriteError($errorRecord)
    }
    $distributeResult = [pscustomobject]@{
        Source       = 'Harness directories and AGENTS.md'
        Status       = $distributeStatus
        FilesWritten = $runState.FilesWritten - $distributeWrittenBefore
        Message      = $distributeMessage
    }
    $sourceResults
    $distributeResult
    $finalStatus = if (@($sourceResults + $distributeResult | Where-Object Status -EQ 'Failed').Count -gt 0) { 'Failed' } else { 'Succeeded' }
    Write-RunLog -Text ("end={0}`nstatus={1}`nfiles-written={2}`nlogging-warnings={3}`n--- gai run end ---`n" -f [DateTime]::UtcNow.ToString('o'), $finalStatus, $runState.FilesWritten, $runState.LoggingWarnings)
    Write-Verbose -Message "Replaced files are kept as *.bak.$($runState.Timestamp)"
}

