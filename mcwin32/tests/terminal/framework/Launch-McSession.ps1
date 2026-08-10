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
    [string] $ShellPath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$previousShell = $env:SHELL
$hadPreviousShell = Test-Path Env:SHELL
$exitCode = 1

try {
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
        StartedAtUtc = [DateTime]::UtcNow.ToString('O')
    }

    [IO.File]::WriteAllText($ProcessIdPath, [string] $PID)
    [IO.File]::WriteAllText(
        $EnvironmentPath,
        ($environment | ConvertTo-Json -Depth 4),
        [Text.UTF8Encoding]::new($false)
    )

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
