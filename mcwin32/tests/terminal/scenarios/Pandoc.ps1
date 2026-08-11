$pandocAction = {
    param($Context, $Data)

    if ($Context.ShellMode -ne 'ProfilePowerShell') {
        throw "Scenario '$($Context.ScenarioName)' requires shell mode ProfilePowerShell."
    }

    $pandocCommand = Get-Command pandoc -CommandType Application -ErrorAction Stop |
        Select-Object -First 1
    Write-McTerminalEvent -Context $Context -Name 'pandoc.resolved' -Details @{
        Path = $pandocCommand.Source
    }

    $workingDirectory = Join-Path $Context.FixtureRoot 'pandoc dir'
    [void] (New-Item -ItemType Directory -Path $workingDirectory -ErrorAction Stop)
    $fileName = 'input file.html'
    $commandOutputPath = Join-Path $Context.ArtifactDirectory 'pandoc-output.txt'
    $marker = 'MCWIN32-PANDOC-PATH-MARKER'
    $filterMarker = 'MCWIN32-PANDOC-FILTER'
    $html = '<!doctype html><html><body><p>{0}</p></body></html>' -f $marker
    [IO.File]::WriteAllText(
        (Join-Path $workingDirectory $fileName),
        $html,
        [Text.UTF8Encoding]::new($false)
    )

    $configDirectory = Join-Path $Context.ProfileRoot '.config\Midnight Commander'
    [void] (New-Item -ItemType Directory -Path $configDirectory -Force)
    $extensionRules = @'
[mc.ext.ini]
Version=4.0

[pandoc-html-path-test]
Regex=\.html$
View=%view{ascii} echo MCWIN32-PANDOC-FILTER; pandoc --from=html --to=plain %f
'@
    [IO.File]::WriteAllText(
        (Join-Path $configDirectory 'mc.ext.ini'),
        $extensionRules,
        [Text.UTF8Encoding]::new($false)
    )

    $session = Start-McTerminalSession `
        -Context $Context `
        -WorkingDirectory $workingDirectory
    try {
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fileName `
            -Timeout $Context.Timeout | Out-Null
        Send-McTerminalKey -Session $session -Key End

        $commandOutputLiteral = ConvertTo-McPowerShellDoubleQuotedLiteral `
            -Value $commandOutputPath
        $pandocCommandLine = 'pandoc "input file.html" --from=html --to=plain --output={0}' -f (
            $commandOutputLiteral
        )
        Send-McTerminalText `
            -Session $session `
            -Text $pandocCommandLine `
            -Submit
        Wait-McTerminalSessionPath `
            -Session $session `
            -Path $commandOutputPath `
            -Timeout $Context.Timeout
        $commandOutput = [IO.File]::ReadAllText($commandOutputPath)
        Assert-McTextContains `
            -Actual $commandOutput `
            -Expected $marker `
            -Because 'pandoc should read the manually quoted relative HTML path'
        Save-McTerminalCapture -Session $session -Name 'pandoc-command-return' | Out-Null

        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fileName `
            -Timeout $Context.Timeout | Out-Null
        Send-McTerminalKey -Session $session -Key End
        Send-McTerminalKey -Session $session -Key F3
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $filterMarker `
            -Timeout $Context.Timeout | Out-Null
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $marker `
            -Timeout $Context.Timeout | Out-Null
        $viewerText = Save-McTerminalCapture -Session $session -Name 'pandoc-viewer'
        Assert-McTextContains `
            -Actual $viewerText `
            -Expected $marker `
            -Because 'normal F3 should pass the spaced HTML path to pandoc'
        Assert-McTextContains `
            -Actual $viewerText `
            -Expected $filterMarker `
            -Because 'normal F3 should use the controlled pandoc extension rule'

        Send-McTerminalKey -Session $session -Key Escape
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

[pscustomobject] @{
    Name = 'pandoc.html.spaced-dir.spaced-file'
    Tags = @('pandoc', 'manual', 'external-tool', 'path-space')
    DisabledByDefault = $true
    Data = [pscustomobject] @{
        DirectoryName = 'pandoc dir'
        FileName = 'input file.html'
        Command = 'pandoc "input file.html" --from=html --to=plain --output=<artifact path>'
        ViewCommand = 'echo MCWIN32-PANDOC-FILTER; pandoc --from=html --to=plain %f'
    }
    Run = $pandocAction
}
