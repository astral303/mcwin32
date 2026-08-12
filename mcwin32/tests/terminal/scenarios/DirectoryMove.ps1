$startDirectoryLockProcess = {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [Parameter(Mandatory)]
        [string] $Directory
    )

    $holderScriptPath = Join-Path $Context.FixtureRoot 'hold-directory-open.ps1'
    $readyPath = Join-Path $Context.FixtureRoot 'directory-lock-ready.txt'
    $holderScript = @'
param(
    [Parameter(Mandatory)]
    [string] $Directory,

    [Parameter(Mandatory)]
    [string] $ReadyPath
)

$ErrorActionPreference = 'Stop'
[Environment]::CurrentDirectory = $Directory
[IO.File]::WriteAllText($ReadyPath, [string] $PID, [Text.UTF8Encoding]::new($false))
[Threading.Thread]::Sleep([Threading.Timeout]::Infinite)
'@
    [IO.File]::WriteAllText(
        $holderScriptPath,
        $holderScript,
        [Text.UTF8Encoding]::new($false)
    )

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $Context.PwshPath
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    foreach ($argument in @(
        '-NoLogo',
        '-NoProfile',
        '-File', $holderScriptPath,
        '-Directory', $Directory,
        '-ReadyPath', $readyPath
    )) {
        [void] $startInfo.ArgumentList.Add($argument)
    }

    $holderProcess = [Diagnostics.Process]::Start($startInfo)
    if ($null -eq $holderProcess) {
        throw 'Failed to start the directory-lock holder.'
    }

    try {
        Wait-McTerminalPath -Path $readyPath -Timeout $Context.Timeout
        return $holderProcess
    }
    catch {
        if (-not $holderProcess.HasExited) {
            $holderProcess.Kill()
            $holderProcess.WaitForExit()
        }
        $holderProcess.Dispose()
        throw
    }
}

$stopDirectoryLockProcess = {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [Diagnostics.Process] $Process
    )

    if ($null -eq $Process) {
        return
    }

    try {
        if (-not $Process.HasExited) {
            $Process.Kill()
            $Process.WaitForExit()
        }
    }
    finally {
        $Process.Dispose()
    }
}

$invokeDirectoryMoveInput = {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [string] $CurrentName,

        [Parameter(Mandatory)]
        [string] $NewName
    )

    $helperPath = Join-Path $PSScriptRoot '..\framework\Send-ConsoleInput.ps1'
    $openDialogActions = @(
        [pscustomobject] @{
            Kind = 'Key'
            VirtualKey = 0x28
            UnicodeCharacter = 0
            ControlKeyState = 0
        },
        [pscustomobject] @{
            Kind = 'Key'
            VirtualKey = 0x75
            UnicodeCharacter = 0
            ControlKeyState = 0x0010
        }
    )
    $openDialogActionsPath = Join-Path $Session.ArtifactDirectory 'open-move-dialog.json'
    [IO.File]::WriteAllText(
        $openDialogActionsPath,
        ($openDialogActions | ConvertTo-Json),
        [Text.UTF8Encoding]::new($false)
    )
    & $Session.Context.PwshPath `
        -NoLogo `
        -NoProfile `
        -File $helperPath `
        -ProcessId $Session.LauncherProcessId `
        -ActionsPath $openDialogActionsPath
    if ($LASTEXITCODE -ne 0) {
        throw "Move-dialog input helper failed with exit code $LASTEXITCODE."
    }

    Wait-McTerminalSessionText `
        -Session $Session `
        -Needle 'Using shell patterns' `
        -Timeout $Session.Context.Timeout `
        -Range Visible | Out-Null

    $renameActions = [Collections.Generic.List[object]]::new()
    $renameActions.Add([pscustomobject] @{
        Kind = 'Key'
        VirtualKey = 0x23
        UnicodeCharacter = 0
        ControlKeyState = 0
    })
    for ($index = 0; $index -lt $CurrentName.Length; $index++) {
        $renameActions.Add([pscustomobject] @{
            Kind = 'Key'
            VirtualKey = 0x08
            UnicodeCharacter = 0x08
            ControlKeyState = 0
        })
    }
    $renameActions.Add([pscustomobject] @{
        Kind = 'Text'
        Text = $NewName
    })
    $renameActions.Add([pscustomobject] @{
        Kind = 'Key'
        VirtualKey = 0x0D
        UnicodeCharacter = 0x0D
        ControlKeyState = 0
    })

    $renameActionsPath = Join-Path $Session.ArtifactDirectory 'submit-move.json'
    [IO.File]::WriteAllText(
        $renameActionsPath,
        ($renameActions.ToArray() | ConvertTo-Json),
        [Text.UTF8Encoding]::new($false)
    )
    & $Session.Context.PwshPath `
        -NoLogo `
        -NoProfile `
        -File $helperPath `
        -ProcessId $Session.LauncherProcessId `
        -ActionsPath $renameActionsPath
    if ($LASTEXITCODE -ne 0) {
        throw "Rename input helper failed with exit code $LASTEXITCODE."
    }
}

$moveDirectory = {
    param($Context, $Data)

    $sourceParent = Join-Path $Context.FixtureRoot 'source-parent'
    $destinationParent = Join-Path $Context.FixtureRoot 'destination-parent'
    $sourceDirectory = Join-Path $sourceParent $Data.DirectoryName
    $renamedDirectory = Join-Path $sourceParent $Data.RenamedName
    [IO.Directory]::CreateDirectory($sourceDirectory) | Out-Null
    [IO.Directory]::CreateDirectory($destinationParent) | Out-Null
    [IO.File]::WriteAllText(
        (Join-Path $sourceDirectory 'nested-file.txt'),
        'MCWIN32-DIRECTORY-MOVE-REGRESSION',
        [Text.UTF8Encoding]::new($false)
    )

    $launcherPath = Join-Path $Context.FixtureRoot 'launch-mc.ps1'
    $launcherLines = @(
        '$ErrorActionPreference = ''Stop'''
        ('& {0} {1} {2}' -f (
            ConvertTo-McPowerShellLiteral -Value $Context.McPath
        ), (
            ConvertTo-McPowerShellLiteral -Value $sourceParent
        ), (
            ConvertTo-McPowerShellLiteral -Value $destinationParent
        ))
        'exit $(if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE })'
    )
    [IO.File]::WriteAllText(
        $launcherPath,
        ($launcherLines -join [Environment]::NewLine),
        [Text.UTF8Encoding]::new($false)
    )

    $holderProcess = $null
    $session = $null
    try {
        if ($Data.LockDirectory) {
            $holderProcess = & $startDirectoryLockProcess `
                -Context $Context `
                -Directory $sourceDirectory
        }

        $scenarioContext = $Context.PSObject.Copy()
        $scenarioContext.McPath = $launcherPath
        $session = Start-McTerminalSession `
            -Context $scenarioContext `
            -WorkingDirectory $Context.FixtureRoot

        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $Data.DirectoryName `
            -Timeout $Context.Timeout `
            -Range Visible | Out-Null
        & $invokeDirectoryMoveInput `
            -Session $session `
            -CurrentName $Data.DirectoryName `
            -NewName $Data.RenamedName

        if ($Data.LockDirectory) {
            Wait-McTerminalSessionText `
                -Session $session `
                -Needle 'Source or destination is in use' `
                -Timeout $Context.Timeout `
                -Range Visible | Out-Null
            $errorText = Save-McTerminalCapture `
                -Session $session `
                -Name 'directory-in-use-error' `
                -Range Visible
            Assert-McTextNotContains `
                -Actual $errorText `
                -Unexpected 'No such file or directory' `
                -Because 'a sharing violation should not be reported as a missing path'
            Assert-McEqual `
                -Actual (Test-Path -LiteralPath $sourceDirectory -PathType Container) `
                -Expected $true `
                -Because 'the locked source directory should remain in place'
            Assert-McEqual `
                -Actual (Test-Path -LiteralPath $renamedDirectory) `
                -Expected $false `
                -Because 'the failed rename should not create the target directory'

            Send-McTerminalKey -Session $session -Key Enter
            Wait-McTerminalSessionText `
                -Session $session `
                -Needle $Data.DirectoryName `
                -Timeout $Context.Timeout `
                -Range Visible | Out-Null
        }
        else {
            Wait-McTerminalSessionText `
                -Session $session `
                -Needle $Data.RenamedName `
                -Timeout $Context.Timeout `
                -Range Visible | Out-Null
            Assert-McEqual `
                -Actual (Test-Path -LiteralPath $sourceDirectory) `
                -Expected $false `
                -Because 'the source directory should be removed after the rename'
            Assert-McEqual `
                -Actual (Test-Path -LiteralPath (Join-Path $renamedDirectory 'nested-file.txt')) `
                -Expected $true `
                -Because 'the renamed directory should retain its nested file'
        }

        Send-McTerminalKey -Session $session -Key F10
        $exitCode = Wait-McTerminalSessionExit `
            -Session $session `
            -Timeout $Context.Timeout
        Assert-McEqual -Actual $exitCode -Expected 0 -Because 'MC should exit cleanly'
    }
    finally {
        if ($null -ne $session) {
            Stop-McTerminalSession -Session $session
        }
        & $stopDirectoryLockProcess -Process $holderProcess
    }
}.GetNewClosure()

@(
    [pscustomobject] @{
        Name = 'directory-move.locked.spaced-name'
        Tags = @('directory-move', 'locking', 'path-space', 'regression')
        DisabledByDefault = $false
        Data = [pscustomobject] @{
            DirectoryName = '2017 Service Manual HTML'
            RenamedName = 'Forester 2017 Service Manual HTML'
            LockDirectory = $true
        }
        Run = $moveDirectory
    },
    [pscustomobject] @{
        Name = 'directory-move.rename.spaced-name'
        Tags = @('directory-move', 'path-space', 'control')
        DisabledByDefault = $true
        Data = [pscustomobject] @{
            DirectoryName = '2017 Service Manual HTML'
            RenamedName = 'Forester 2017 Service Manual HTML'
            LockDirectory = $false
        }
        Run = $moveDirectory
    }
)
