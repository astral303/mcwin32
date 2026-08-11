$pathCases = @(
    [pscustomobject] @{
        Id = 'plain-dir.plain-file'
        DirectoryName = 'plain-dir'
        FileName = 'plain.mctest'
    },
    [pscustomobject] @{
        Id = 'plain-dir.spaced-file'
        DirectoryName = 'plain-dir'
        FileName = 'file name.mctest'
    },
    [pscustomobject] @{
        Id = 'spaced-dir.plain-file'
        DirectoryName = 'dir name'
        FileName = 'plain.mctest'
    },
    [pscustomobject] @{
        Id = 'spaced-dir.spaced-file'
        DirectoryName = 'dir name'
        FileName = 'file name.mctest'
    },
    [pscustomobject] @{
        Id = 'unicode-spaced-dir.unicode-spaced-file'
        DirectoryName = 'café dir'
        FileName = 'résumé file.mctest'
    },
    [pscustomobject] @{
        Id = 'plain-dir.metachar-file'
        DirectoryName = 'plain-dir'
        FileName = "A&B (O'Brien).mctest"
    },
    [pscustomobject] @{
        Id = 'plain-dir.percent-file'
        DirectoryName = 'plain-dir'
        FileName = '100% ready.mctest'
        CommandModes = @('CtrlEnter', 'CtrlShiftEnter')
    }
)

$shellAction = {
    param($Context, $Data)

    if ($Context.ShellMode -ne 'ProfilePowerShell') {
        throw "Scenario '$($Context.ScenarioName)' requires shell mode ProfilePowerShell."
    }

    $workingDirectory = Join-Path $Context.FixtureRoot $Data.DirectoryName
    [void] (New-Item -ItemType Directory -Path $workingDirectory -ErrorAction Stop)
    [IO.File]::WriteAllText(
        (Join-Path $workingDirectory $Data.FileName),
        "MCWIN32-SHELL-SOURCE-$($Data.CaseId)",
        [Text.UTF8Encoding]::new($false)
    )

    $markerPath = Join-Path $Context.ArtifactDirectory 'command.marker'
    $expectedMarker = "MCWIN32-SHELL-$($Data.CommandMode)-$($Data.CaseId)"
    $markerStatement = '[IO.File]::WriteAllText({0},{1})' -f (
        ConvertTo-McPowerShellLiteral -Value $markerPath
    ), (
        ConvertTo-McPowerShellLiteral -Value $expectedMarker
    )

    $childWorkingDirectoryPath = Join-Path $Context.ArtifactDirectory 'child-working-directory.txt'
    $cwdCommand = '[IO.File]::WriteAllText({0},(Get-Location).Path)' -f (
        ConvertTo-McPowerShellLiteral -Value $childWorkingDirectoryPath
    )

    $session = Start-McTerminalSession `
        -Context $Context `
        -WorkingDirectory $workingDirectory
    try {
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $Data.FileName `
            -Timeout $Context.Timeout | Out-Null
        Send-McTerminalKey -Session $session -Key End

        Send-McTerminalText -Session $session -Text $cwdCommand -Submit
        Wait-McTerminalSessionPath `
            -Session $session `
            -Path $childWorkingDirectoryPath `
            -Timeout $Context.Timeout
        $childWorkingDirectory = [IO.File]::ReadAllText($childWorkingDirectoryPath)
        Write-McTerminalEvent -Context $Context -Name 'shell.cwd-observed' -Details @{
            Expected = $workingDirectory
            Actual = $childWorkingDirectory
        }
        Send-McTerminalKey -Session $session -Key Enter
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $Data.FileName `
            -Timeout $Context.Timeout | Out-Null
        Send-McTerminalKey -Session $session -Key End

        if ($Data.CommandMode -in @('CtrlEnter', 'CtrlShiftEnter', 'AltA')) {
            $observedInvocationPath = Join-Path `
                $Context.ArtifactDirectory `
                'command-invocation.txt'
            $commandTemplate = '& {{ param([string] $selectedPath) ' +
                '[IO.File]::WriteAllText({0}, $MyInvocation.Line); ' +
                'if (Test-Path -LiteralPath $selectedPath) {{ {1} }} }} '
            $commandPrefix = $commandTemplate -f (
                ConvertTo-McPowerShellLiteral -Value $observedInvocationPath
            ), $markerStatement

            switch ($Data.CommandMode) {
                'CtrlEnter' {
                    $selectedPath = $Data.FileName
                    $keyName = 'Enter'
                    $keyModifiers = @('Ctrl')
                    $captureName = 'ctrl-enter-draft'
                    $shouldInsertExtraSpace = $true
                }
                'CtrlShiftEnter' {
                    $selectedPath = (Join-Path $workingDirectory $Data.FileName).Replace('\', '/')
                    $keyName = 'Enter'
                    $keyModifiers = @('Ctrl', 'Shift')
                    $captureName = 'ctrl-shift-enter-draft'
                    $shouldInsertExtraSpace = $true
                }
                'AltA' {
                    $selectedPath = $workingDirectory.Replace('\', '/') + '/'
                    $keyName = 'A'
                    $keyModifiers = @('Alt')
                    $captureName = 'alt-a-draft'
                    $shouldInsertExtraSpace = $false
                }
                default {
                    throw "Unsupported inserted-path command mode '$($Data.CommandMode)'."
                }
            }

            $expectedToken = if ($selectedPath -cmatch '^[-A-Za-z0-9_.:/\\]+$') {
                $selectedPath
            }
            else {
                ConvertTo-McPowerShellLiteral -Value $selectedPath
            }
            $expectedDelimiter = if ($shouldInsertExtraSpace) { ' ' } else { '' }
            $expectedInvocation = $commandPrefix + $expectedToken + $expectedDelimiter

            Send-McTerminalText -Session $session -Text $commandPrefix
            Send-McTerminalKey `
                -Session $session `
                -Key $keyName `
                -Modifier $keyModifiers
            $draftText = Save-McTerminalCapture -Session $session -Name $captureName
            if ($Data.CommandMode -eq 'CtrlEnter') {
                $expectedDraftToken = $expectedToken.Replace('%', '%%')
                Assert-McTextContains `
                    -Actual $draftText `
                    -Expected ('} } ' + $expectedDraftToken) `
                    -Because 'Ctrl+Enter should insert the expected relative PowerShell token'
            }

            Send-McTerminalKey -Session $session -Key Enter
            Wait-McTerminalSessionPath `
                -Session $session `
                -Path $observedInvocationPath `
                -Timeout $Context.Timeout
            Assert-McFileContent `
                -Path $observedInvocationPath `
                -Expected $expectedInvocation
        }
        else {
            switch ($Data.CommandMode) {
                'QuotedRelative' {
                    $relativePath = ConvertTo-McPowerShellDoubleQuotedLiteral -Value $Data.FileName
                    $command = "if (Test-Path -LiteralPath $relativePath) { $markerStatement }"
                    Send-McTerminalText -Session $session -Text $command -Submit
                }
                'Absolute' {
                    $absolutePath = ConvertTo-McPowerShellDoubleQuotedLiteral `
                        -Value (Join-Path $workingDirectory $Data.FileName)
                    $command = "if (Test-Path -LiteralPath $absolutePath) { $markerStatement }"
                    Send-McTerminalText -Session $session -Text $command -Submit
                }
                default {
                    throw "Unknown shell command mode '$($Data.CommandMode)'."
                }
            }
        }

        Wait-McTerminalSessionPath `
            -Session $session `
            -Path $markerPath `
            -Timeout $Context.Timeout
        Assert-McFileContent -Path $markerPath -Expected $expectedMarker
        Send-McTerminalKey -Session $session -Key Enter
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $Data.FileName `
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

$commandModes = [ordered] @{
    CtrlEnter = 'ctrl-enter'
    CtrlShiftEnter = 'ctrl-shift-enter'
    QuotedRelative = 'quoted-relative'
    Absolute = 'absolute'
}

foreach ($pathCase in $pathCases) {
    $selectedCommandModes = if ($pathCase.PSObject.Properties.Name -contains 'CommandModes') {
        $pathCase.CommandModes
    }
    else {
        $commandModes.Keys
    }

    foreach ($commandMode in $selectedCommandModes) {
        [pscustomobject] @{
            Name = 'shell.{0}.{1}' -f $commandModes[$commandMode], $pathCase.Id
            Tags = @('shell', 'path-space', 'powershell', $commandModes[$commandMode])
            DisabledByDefault = $false
            Data = [pscustomobject] @{
                CaseId = $pathCase.Id
                DirectoryName = $pathCase.DirectoryName
                FileName = $pathCase.FileName
                CommandMode = $commandMode
            }
            Run = $shellAction
        }
    }
}

$directoryCases = @(
    [pscustomobject] @{
        Id = 'plain-dir'
        DirectoryName = 'plain-dir'
    },
    [pscustomobject] @{
        Id = 'spaced-dir'
        DirectoryName = 'dir name'
    },
    [pscustomobject] @{
        Id = 'unicode-spaced-dir'
        DirectoryName = 'café dir'
    }
)

foreach ($directoryCase in $directoryCases) {
    [pscustomobject] @{
        Name = 'shell.alt-a.{0}' -f $directoryCase.Id
        Tags = @('shell', 'path-space', 'powershell', 'alt-a')
        DisabledByDefault = $false
        Data = [pscustomobject] @{
            CaseId = $directoryCase.Id
            DirectoryName = $directoryCase.DirectoryName
            FileName = 'plain.mctest'
            CommandMode = 'AltA'
        }
        Run = $shellAction
    }
}
