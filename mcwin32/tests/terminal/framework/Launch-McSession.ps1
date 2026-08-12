[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $McPath,

    [Parameter(Mandatory)]
    [string] $WorkingDirectory,

    [Parameter(Mandatory)]
    [string] $ProfileRoot,

    [Parameter(Mandatory)]
    [string] $ProcessIdPath,

    [Parameter(Mandatory)]
    [string] $ExitCodePath,

    [Parameter(Mandatory)]
    [string] $EnvironmentPath,

    [Parameter(Mandatory)]
    [ValidateSet('ProfilePowerShell', 'Unset', 'Cmd')]
    [string] $ShellMode,

    [AllowEmptyString()]
    [string] $ShellPath = '',

    [AllowEmptyString()]
    [string] $PrelaunchLinesPath = '',

    [Parameter(Mandatory)]
    [ValidateRange(1, 500)]
    [int] $ConfiguredColumns,

    [Parameter(Mandatory)]
    [ValidateRange(1, 200)]
    [int] $ConfiguredRows,

    [AllowEmptyString()]
    [string] $InitialConsoleStatePath = '',

    [AllowEmptyString()]
    [string] $LaunchReadyPath = '',

    [AllowEmptyString()]
    [string] $LaunchReleasePath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Read-McPrelaunchLines {
    param(
        [AllowEmptyString()]
        [string] $Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return @()
    }

    $resolvedPath = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).Path
    $serializedLines = [IO.File]::ReadAllText($resolvedPath)
    $lines = @($serializedLines | ConvertFrom-Json -ErrorAction Stop)
    foreach ($line in $lines) {
        if ($line -isnot [string]) {
            throw "Prelaunch output must contain only strings: '$resolvedPath'."
        }
    }

    return [string[]] $lines
}

function Save-McInitialConsoleState {
    param(
        [AllowEmptyString()]
        [string] $Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return
    }

    $sourcePath = Join-Path $PSScriptRoot 'ConsoleState.cs'
    $source = [IO.File]::ReadAllText($sourcePath)
    Add-Type -TypeDefinition $source -Language CSharp

    $state = [McWin32.TerminalTests.ConsoleState]::CaptureCurrent()
    $record = [ordered] @{
        Stage = 'before-mc-start'
        TerminalKind = 'WindowsTerminal'
        ConfiguredColumns = $ConfiguredColumns
        ConfiguredRows = $ConfiguredRows
        CapturedAtUtc = [DateTime]::UtcNow.ToString('O')
        ScreenBuffer = $state
    }
    [IO.File]::WriteAllText(
        $Path,
        ($record | ConvertTo-Json -Depth 5),
        [Text.UTF8Encoding]::new($false)
    )
}

function Wait-McLaunchRelease {
    if ([string]::IsNullOrWhiteSpace($LaunchReadyPath) -and
        [string]::IsNullOrWhiteSpace($LaunchReleasePath)) {
        return
    }
    if ([string]::IsNullOrWhiteSpace($LaunchReadyPath) -or
        [string]::IsNullOrWhiteSpace($LaunchReleasePath)) {
        throw 'LaunchReadyPath and LaunchReleasePath must be supplied together.'
    }

    [IO.File]::WriteAllText($LaunchReadyPath, 'MCWIN32-LAUNCH-READY')
    while (-not (Test-Path -LiteralPath $LaunchReleasePath -PathType Leaf)) {
        Start-Sleep -Milliseconds 50
    }
}

$previousShell = $env:SHELL
$hadPreviousShell = Test-Path Env:SHELL
$exitCode = 1

try {
    $prelaunchLines = @(Read-McPrelaunchLines -Path $PrelaunchLinesPath)
    $env:MC_PROFILE_ROOT = $ProfileRoot
    switch ($ShellMode) {
        'Unset' {
            Remove-Item Env:SHELL -ErrorAction SilentlyContinue
        }
        default {
            if ([string]::IsNullOrWhiteSpace($ShellPath)) {
                throw "Shell mode '$ShellMode' requires an exact shell path."
            }
            $env:SHELL = $ShellPath
        }
    }

    Set-Location -LiteralPath $WorkingDirectory

    $hostPath = (Get-Process -Id $PID -ErrorAction Stop).Path
    $environment = [ordered] @{
        ProcessId = $PID
        HostPath = $hostPath
        McPath = $McPath
        WorkingDirectory = (Get-Location).Path
        ProfileRoot = $ProfileRoot
        ShellMode = $ShellMode
        Shell = if (Test-Path Env:SHELL) { $env:SHELL } else { $null }
        ComSpec = $env:ComSpec
        PrelaunchLinesPath = if ($prelaunchLines.Count -gt 0) {
            (Resolve-Path -LiteralPath $PrelaunchLinesPath -ErrorAction Stop).Path
        } else {
            $null
        }
        PrelaunchLineCount = $prelaunchLines.Count
        InitialConsoleStatePath = if ([string]::IsNullOrWhiteSpace($InitialConsoleStatePath)) {
            $null
        } else {
            $InitialConsoleStatePath
        }
        LaunchReadyPath = if ([string]::IsNullOrWhiteSpace($LaunchReadyPath)) {
            $null
        } else {
            $LaunchReadyPath
        }
        LaunchReleasePath = if ([string]::IsNullOrWhiteSpace($LaunchReleasePath)) {
            $null
        } else {
            $LaunchReleasePath
        }
        StartedAtUtc = [DateTime]::UtcNow.ToString('O')
    }

    [IO.File]::WriteAllText($ProcessIdPath, [string] $PID)
    [IO.File]::WriteAllText(
        $EnvironmentPath,
        ($environment | ConvertTo-Json -Depth 4),
        [Text.UTF8Encoding]::new($false)
    )

    foreach ($line in $prelaunchLines) {
        [Console]::Out.WriteLine($line)
    }
    if ($prelaunchLines.Count -gt 0) {
        [Console]::Out.Flush()
    }
    Save-McInitialConsoleState -Path $InitialConsoleStatePath
    Wait-McLaunchRelease

    & $McPath
    $exitCode = if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE }
}
catch {
    $errorPath = Join-Path (Split-Path -Parent $ExitCodePath) 'launcher-error.txt'
    [IO.File]::WriteAllText(
        $errorPath,
        ($_ | Out-String),
        [Text.UTF8Encoding]::new($false)
    )
    $exitCode = 1
}
finally {
    [IO.File]::WriteAllText($ExitCodePath, [string] $exitCode)
    Write-Output "MCWIN32-SESSION-EXIT:$exitCode"

    if ($hadPreviousShell) {
        $env:SHELL = $previousShell
    }
    else {
        Remove-Item Env:SHELL -ErrorAction SilentlyContinue
    }
}
