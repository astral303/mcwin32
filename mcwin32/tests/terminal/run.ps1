[CmdletBinding()]
param(
    [string[]] $Name = @(),

    [string[]] $Tag = @(),

    [ValidateSet('Debug', 'Release')]
    [string] $BuildType = 'Debug',

    [AllowEmptyString()]
    [string] $McPath = '',

    [ValidateSet('ProfilePowerShell', 'Unset', 'Cmd')]
    [string] $ShellMode = 'ProfilePowerShell',

    [AllowEmptyString()]
    [string] $ShellPath = '',

    [ValidateRange(5, 600)]
    [int] $TimeoutSeconds = 30,

    [AllowEmptyString()]
    [string] $ArtifactRoot = '',

    [switch] $List,

    [switch] $KeepArtifacts
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($PSVersionTable.PSVersion.Major -lt 7) {
    throw 'The interactive terminal suite requires PowerShell 7 or later.'
}

$frameworkRoot = Join-Path $PSScriptRoot 'framework'
Import-Module (Join-Path $frameworkRoot 'Assertions.psm1') -Force
Import-Module (Join-Path $frameworkRoot 'JUnit.psm1') -Force
Import-Module (Join-Path $frameworkRoot 'McTerminalHarness.psm1') -Force

function Get-McTerminalScenarios {
    $scenarioRoot = Join-Path $PSScriptRoot 'scenarios'
    $scenarioFiles = @(Get-ChildItem -LiteralPath $scenarioRoot -Filter '*.ps1' -File | Sort-Object Name)
    if ($scenarioFiles.Count -eq 0) {
        throw "No terminal scenarios were found under '$scenarioRoot'."
    }

    $scenarios = @(
        foreach ($scenarioFile in $scenarioFiles) {
            @(& $scenarioFile.FullName)
        }
    )

    $knownNames = [Collections.Generic.HashSet[string]]::new(
        [StringComparer]::OrdinalIgnoreCase
    )
    foreach ($scenario in $scenarios) {
        foreach ($propertyName in @('Name', 'Tags', 'Run')) {
            if ($scenario.PSObject.Properties.Name -notcontains $propertyName) {
                throw "Scenario from '$scenarioRoot' is missing required property '$propertyName'."
            }
        }

        if (-not $knownNames.Add([string] $scenario.Name)) {
            throw "Terminal scenario name is duplicated: '$($scenario.Name)'."
        }
    }

    return $scenarios
}

function Test-McScenarioNameMatch {
    param(
        [Parameter(Mandatory)]
        [string] $ScenarioName,

        [Parameter(Mandatory)]
        [string[]] $Patterns
    )

    foreach ($pattern in $Patterns) {
        if ($ScenarioName -like $pattern) {
            return $true
        }
    }
    return $false
}

function Expand-McTerminalSelectionPattern {
    param(
        [string[]] $Value = @()
    )

    return @(
        foreach ($entry in @($Value)) {
            foreach ($part in $entry.Split(',')) {
                $pattern = $part.Trim()
                if (-not [string]::IsNullOrWhiteSpace($pattern)) {
                    $pattern
                }
            }
        }
    )
}

function Get-McWindowsTerminalVersion {
    param(
        [Parameter(Mandatory)]
        [object] $Command
    )

    $package = Get-AppxPackage `
        -Name Microsoft.WindowsTerminal `
        -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if ($null -ne $package -and $null -ne $package.Version) {
        return $package.Version.ToString()
    }

    $fileVersion = $Command.FileVersionInfo.FileVersion
    if (-not [string]::IsNullOrWhiteSpace($fileVersion)) {
        return $fileVersion
    }

    return 'unknown'
}

function Select-McTerminalScenarios {
    param(
        [Parameter(Mandatory)]
        [object[]] $Scenarios
    )

    return @(
        foreach ($scenario in $Scenarios) {
            $isExplicitlySelected = $Name.Count -gt 0 -and
                (Test-McScenarioNameMatch -ScenarioName $scenario.Name -Patterns $Name)
            $isDisabled = $scenario.PSObject.Properties.Name -contains 'DisabledByDefault' -and
                [bool] $scenario.DisabledByDefault

            if ($Name.Count -gt 0 -and -not $isExplicitlySelected) {
                continue
            }
            if ($Name.Count -eq 0 -and $isDisabled) {
                continue
            }
            if ($Tag.Count -gt 0 -and @($scenario.Tags | Where-Object { $_ -in $Tag }).Count -eq 0) {
                continue
            }

            $scenario
        }
    )
}

function Remove-McSuccessfulScenarioArtifacts {
    param(
        [Parameter(Mandatory)]
        [string] $ScenarioDirectory,

        [Parameter(Mandatory)]
        [string] $RunRoot
    )

    $scenarioItem = Get-Item -LiteralPath $ScenarioDirectory -Force -ErrorAction Stop
    $scenarioFullPath = [IO.Path]::GetFullPath($scenarioItem.FullName)
    $runFullPath = [IO.Path]::GetFullPath($RunRoot).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    $runPrefix = $runFullPath + [IO.Path]::DirectorySeparatorChar

    if (-not $scenarioFullPath.StartsWith($runPrefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove scenario artifacts outside run root '$runFullPath': $scenarioFullPath"
    }

    $items = @($scenarioItem) + @(Get-ChildItem -LiteralPath $scenarioFullPath -Recurse -Force)
    $reparsePoints = @($items | Where-Object {
        ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0
    })
    if ($reparsePoints.Count -gt 0) {
        throw "Refusing to remove scenario artifacts containing a reparse point: $scenarioFullPath"
    }

    Remove-Item -LiteralPath $scenarioFullPath -Recurse -Force -ErrorAction Stop
}

$Name = @(Expand-McTerminalSelectionPattern -Value $Name)
$Tag = @(Expand-McTerminalSelectionPattern -Value $Tag)
$allScenarios = @(Get-McTerminalScenarios)
$selectedScenarios = @(Select-McTerminalScenarios -Scenarios $allScenarios)

if ($List) {
    $allScenarios |
        Select-Object Name, @{ Name = 'Tags'; Expression = { $_.Tags -join ',' } }, DisabledByDefault |
        Format-Table -AutoSize
    return
}

if ($selectedScenarios.Count -eq 0) {
    throw 'No terminal scenarios matched the requested name and tag filters.'
}

$componentRoot = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..\..')).Path
if ([string]::IsNullOrWhiteSpace($McPath)) {
    $buildDirectory = $BuildType.ToLowerInvariant()
    $McPath = Join-Path $componentRoot "bin.vs170\$buildDirectory\mc.exe"
}
$McPath = (Resolve-Path -LiteralPath $McPath -ErrorAction Stop).Path

$wtCommand = Get-Command wt.exe -CommandType Application -ErrorAction Stop |
    Select-Object -First 1
$pwshPath = (Get-Process -Id $PID -ErrorAction Stop).Path
$resolvedShellPath = Resolve-McTerminalShellPath -ShellMode $ShellMode -ShellPath $ShellPath
$osDescription = [Runtime.InteropServices.RuntimeInformation]::OSDescription
$osArchitecture = [Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
$powerShellVersion = $PSVersionTable.PSVersion.ToString()
$windowsTerminalVersion = Get-McWindowsTerminalVersion -Command $wtCommand

if ([string]::IsNullOrWhiteSpace($ArtifactRoot)) {
    $ArtifactRoot = Join-Path ([IO.Path]::GetTempPath()) 'mcwin32-terminal-tests'
}
$ArtifactRoot = [IO.Path]::GetFullPath($ArtifactRoot)
[void] (New-Item -ItemType Directory -Path $ArtifactRoot -Force)

$runId = '{0}-{1}-{2}' -f (
    [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ'),
    $PID,
    [guid]::NewGuid().ToString('N').Substring(0, 8)
)
$runStartedAtUtc = [DateTime]::UtcNow
$runRoot = Join-Path $ArtifactRoot $runId
[void] (New-Item -ItemType Directory -Path $runRoot -ErrorAction Stop)

$mutex = [Threading.Mutex]::new($false, 'Local\mcwin32-terminal-tests')
$lockTaken = $false
$results = [Collections.Generic.List[object]]::new()
$failedCount = 0

try {
    try {
        $lockTaken = $mutex.WaitOne([TimeSpan]::FromSeconds(5))
    }
    catch [Threading.AbandonedMutexException] {
        $lockTaken = $true
    }
    if (-not $lockTaken) {
        throw 'Another interactive mcwin32 terminal test run owns the desktop-test lock.'
    }

    foreach ($scenario in $selectedScenarios) {
        $scenarioData = if ($scenario.PSObject.Properties.Name -contains 'Data') {
            $scenario.Data
        } else {
            $null
        }
        $safeScenarioName = $scenario.Name -replace '[^A-Za-z0-9._-]', '-'
        $scenarioDirectory = Join-Path $runRoot $safeScenarioName
        $profileRoot = Join-Path $scenarioDirectory 'profile'
        $fixtureRoot = Join-Path $scenarioDirectory 'fixture'
        [void] (New-Item -ItemType Directory -Path $profileRoot -Force)
        [void] (New-Item -ItemType Directory -Path $fixtureRoot -Force)

        $context = [pscustomobject] @{
            ScenarioName = $scenario.Name
            ArtifactDirectory = $scenarioDirectory
            EventLogPath = Join-Path $scenarioDirectory 'events.jsonl'
            ProfileRoot = $profileRoot
            FixtureRoot = $fixtureRoot
            McPath = $McPath
            WtPath = $wtCommand.Source
            PwshPath = $pwshPath
            ShellMode = $ShellMode
            ShellPath = $resolvedShellPath
            Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
            Sessions = [Collections.ArrayList]::new()
        }

        $contextRecord = [ordered] @{
            Scenario = $scenario.Name
            Tags = @($scenario.Tags)
            Data = $scenarioData
            McPath = $McPath
            BuildType = $BuildType
            OsDescription = $osDescription
            OsArchitecture = $osArchitecture
            PowerShellVersion = $powerShellVersion
            PowerShellPath = $pwshPath
            WindowsTerminalVersion = $windowsTerminalVersion
            WindowsTerminalPath = $wtCommand.Source
            ShellMode = $ShellMode
            ShellPath = if ($ShellMode -eq 'Unset') { $null } else { $resolvedShellPath }
            ArtifactDirectory = $scenarioDirectory
            StartedAtUtc = [DateTime]::UtcNow.ToString('O')
        }
        [IO.File]::WriteAllText(
            (Join-Path $scenarioDirectory 'context.json'),
            ($contextRecord | ConvertTo-Json -Depth 5),
            [Text.UTF8Encoding]::new($false)
        )

        $stopwatch = [Diagnostics.Stopwatch]::StartNew()
        $status = 'Passed'
        $failureMessage = $null
        Write-Host "RUN  $($scenario.Name)"
        Write-McTerminalEvent -Context $context -Name 'scenario.started'

        try {
            $scenarioAction = $scenario.Run
            & $scenarioAction $context $scenarioData
        }
        catch {
            $status = 'Failed'
            $failureMessage = $_ | Out-String
            $failedCount++
            [IO.File]::WriteAllText(
                (Join-Path $scenarioDirectory 'failure.txt'),
                $failureMessage,
                [Text.UTF8Encoding]::new($false)
            )
        }
        finally {
            Stop-McTerminalSessions -Context $context
            $stopwatch.Stop()
        }

        $result = [pscustomobject] @{
            Name = $scenario.Name
            Data = $scenarioData
            Status = $status
            DurationMilliseconds = $stopwatch.ElapsedMilliseconds
            Failure = $failureMessage
            ArtifactDirectory = if ($status -eq 'Failed' -or $KeepArtifacts) {
                $scenarioDirectory
            } else {
                $null
            }
        }
        $results.Add($result)

        if ($status -eq 'Passed') {
            Write-Host "PASS $($scenario.Name) ($($stopwatch.ElapsedMilliseconds) ms)"
            if (-not $KeepArtifacts) {
                Remove-McSuccessfulScenarioArtifacts `
                    -ScenarioDirectory $scenarioDirectory `
                    -RunRoot $runRoot
            }
        }
        else {
            Write-Host "FAIL $($scenario.Name) ($($stopwatch.ElapsedMilliseconds) ms)" -ForegroundColor Red
            Write-Host "     Artifacts: $scenarioDirectory"
            Write-Host "     $($failureMessage.Trim())"
        }
    }

    $resultsPath = Join-Path $runRoot 'results.json'
    [IO.File]::WriteAllText(
        $resultsPath,
        (ConvertTo-Json -InputObject ($results.ToArray()) -Depth 6),
        [Text.UTF8Encoding]::new($false)
    )
    $junitPath = Join-Path $runRoot 'junit.xml'
    Write-McJUnitReport `
        -Results $results.ToArray() `
        -Path $junitPath `
        -StartedAtUtc $runStartedAtUtc `
        -SuiteProperties ([ordered] @{
            BuildType = $BuildType
            McPath = $McPath
            OsDescription = $osDescription
            OsArchitecture = $osArchitecture
            PowerShellVersion = $powerShellVersion
            PowerShellPath = $pwshPath
            WindowsTerminalVersion = $windowsTerminalVersion
            WindowsTerminalPath = $wtCommand.Source
            ShellMode = $ShellMode
            ShellPath = if ($ShellMode -eq 'Unset') { $null } else { $resolvedShellPath }
        })
    Write-Host "Results: $resultsPath"
    Write-Host "JUnit:  $junitPath"
}
finally {
    if ($lockTaken) {
        $mutex.ReleaseMutex()
    }
    $mutex.Dispose()
}

if ($failedCount -gt 0) {
    exit 1
}
