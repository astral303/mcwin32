$cmdControlAction = {
    param($Context, $Data)

    if ($Context.ShellMode -ne $Data.RequiredShellMode) {
        throw "Scenario '$($Context.ScenarioName)' requires shell mode $($Data.RequiredShellMode)."
    }

    $workingDirectory = Join-Path $Context.FixtureRoot 'cmd dir'
    [void] (New-Item -ItemType Directory -Path $workingDirectory -ErrorAction Stop)
    $fileName = 'file name.mctest'
    [IO.File]::WriteAllText(
        (Join-Path $workingDirectory $fileName),
        'MCWIN32-CMD-SOURCE',
        [Text.UTF8Encoding]::new($false)
    )

    $markerPath = Join-Path $Context.ArtifactDirectory 'cmd-backend.marker'
    $quotedMarkerPath = '"' + $markerPath + '"'
    $command = 'if exist "{0}" (echo %ComSpec%>{1})' -f $fileName, $quotedMarkerPath

    $session = Start-McTerminalSession `
        -Context $Context `
        -WorkingDirectory $workingDirectory
    try {
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fileName `
            -Timeout $Context.Timeout | Out-Null

        Send-McTerminalText -Session $session -Text $command -Submit
        Wait-McTerminalSessionPath `
            -Session $session `
            -Path $markerPath `
            -Timeout $Context.Timeout

        $actualBackend = [IO.File]::ReadAllText($markerPath).Trim()
        $expectedBackend = (Resolve-Path -LiteralPath $env:ComSpec -ErrorAction Stop).Path
        Write-McTerminalEvent -Context $Context -Name 'shell.backend-observed' -Details @{
            Expected = $expectedBackend
            Actual = $actualBackend
            RequestedMode = $Context.ShellMode
        }
        Assert-McEqual `
            -Actual $actualBackend `
            -Expected $expectedBackend `
            -Because 'the quoted filename command should run through cmd.exe'

        Send-McTerminalKey -Session $session -Key Enter
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fileName `
            -Timeout $Context.Timeout | Out-Null
        Send-McTerminalKey -Session $session -Key F10
        $exitCode = Wait-McTerminalSessionExit `
            -Session $session `
            -Timeout $Context.Timeout
        Assert-McEqual -Actual $exitCode -Expected 0 -Because 'MC should exit cleanly'
    }
    finally {
        Stop-McTerminalSession -Session $session
    }
}

@(
    [pscustomobject] @{
        Name = 'shell.cmd.quoted-relative-spaced-file'
        Tags = @('shell', 'control', 'cmd', 'path-space')
        DisabledByDefault = $true
        Data = [pscustomobject] @{
            RequiredShellMode = 'Cmd'
        }
        Run = $cmdControlAction
    },
    [pscustomobject] @{
        Name = 'shell.unset.default-cmd'
        Tags = @('shell', 'control', 'unset')
        DisabledByDefault = $true
        Data = [pscustomobject] @{
            RequiredShellMode = 'Unset'
        }
        Run = $cmdControlAction
    }
)
