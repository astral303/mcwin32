$createArchiveFixture = {
    param(
        [Parameter(Mandatory)]
        [object] $Context
    )

    $archiveName = 'sample-archive.zip'
    $entryName = 'inside-archive-marker.txt'
    $entryMarker = 'MCWIN32-ZIP-ENTRY-CONTENT'
    $sourceDirectory = Join-Path $Context.ArtifactDirectory 'archive-source'
    $archivePath = Join-Path $Context.FixtureRoot $archiveName

    [IO.Directory]::CreateDirectory($sourceDirectory) | Out-Null
    [IO.File]::WriteAllText(
        (Join-Path $sourceDirectory $entryName),
        $entryMarker,
        [Text.UTF8Encoding]::new($false)
    )
    [IO.Compression.ZipFile]::CreateFromDirectory($sourceDirectory, $archivePath)

    return [pscustomobject] @{
        ArchiveName = $archiveName
        EntryName = $entryName
    }
}

$writeMcLauncher = {
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [string[]] $SetupLines
    )

    $launcherPath = Join-Path $Context.ArtifactDirectory $Name
    $launcherLines = @(
        '$ErrorActionPreference = ''Stop'''
        $SetupLines
        ('& {0}' -f (ConvertTo-McPowerShellLiteral -Value $Context.McPath))
        'exit $(if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE })'
    )
    [IO.File]::WriteAllText(
        $launcherPath,
        ($launcherLines -join [Environment]::NewLine),
        [Text.UTF8Encoding]::new($false)
    )

    return $launcherPath
}

$openArchive = {
    param($Context)

    $fixture = & $createArchiveFixture -Context $Context
    $perlCommand = Get-Command perl.exe -CommandType Application -ErrorAction Stop
    $perlDirectory = Split-Path $perlCommand.Source -Parent
    $launcherPath = & $writeMcLauncher `
        -Context $Context `
        -Name 'launch-mc-with-perl.ps1' `
        -SetupLines @(
            ('$env:Path = {0} + '';'' + $env:Path' -f (
                ConvertTo-McPowerShellLiteral -Value $perlDirectory
            ))
        )

    $scenarioContext = $Context.PSObject.Copy()
    $scenarioContext.McPath = $launcherPath
    $session = Start-McTerminalSession `
        -Context $scenarioContext `
        -WorkingDirectory $Context.FixtureRoot
    try {
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fixture.ArchiveName `
            -Timeout $Context.Timeout `
            -Range Visible | Out-Null
        Send-McTerminalKey -Session $session -Key End
        Send-McTerminalKey -Session $session -Key Enter

        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fixture.EntryName `
            -Timeout $Context.Timeout `
            -Range Visible | Out-Null
        $archiveText = Save-McTerminalCapture `
            -Session $session `
            -Name 'archive-panel' `
            -Range Visible
        Assert-McTextContains `
            -Actual $archiveText `
            -Expected $fixture.EntryName `
            -Because 'Enter should open the selected ZIP as a virtual filesystem'

        Send-McTerminalKey -Session $session -Key F10
        $exitCode = Wait-McTerminalSessionExit `
            -Session $session `
            -Timeout $Context.Timeout
        Assert-McEqual -Actual $exitCode -Expected 0 -Because 'MC should exit cleanly'
    }
    finally {
        Stop-McTerminalSession -Session $session
    }
}.GetNewClosure()

$reportMissingPerlWithoutAssertion = {
    param($Context)

    $fixture = & $createArchiveFixture -Context $Context
    $launcherPath = & $writeMcLauncher `
        -Context $Context `
        -Name 'launch-mc-without-perl.ps1' `
        -SetupLines @(
            '$env:Path = [Environment]::ExpandEnvironmentVariables(''%SystemRoot%\System32;%SystemRoot%'')'
        )

    $scenarioContext = $Context.PSObject.Copy()
    $scenarioContext.McPath = $launcherPath
    $session = Start-McTerminalSession `
        -Context $scenarioContext `
        -WorkingDirectory $Context.FixtureRoot
    try {
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $fixture.ArchiveName `
            -Timeout $Context.Timeout `
            -Range Visible | Out-Null
        Send-McTerminalKey -Session $session -Key End
        Send-McTerminalKey -Session $session -Key Enter

        Wait-McTerminalSessionText `
            -Session $session `
            -Needle 'Required script interpreter not found in PATH: perl' `
            -Timeout $Context.Timeout `
            -Range Document | Out-Null
        $failureText = Save-McTerminalCapture `
            -Session $session `
            -Name 'missing-perl-error' `
            -Range Document
        Assert-McTextContains `
            -Actual $failureText `
            -Expected 'Required script interpreter not found in PATH: perl' `
            -Because 'a missing archive interpreter should identify the required executable'
        Assert-McTextNotContains `
            -Actual $failureText `
            -Unexpected 'g_error_free' `
            -Because 'replacing an initially empty GError must not trigger a GLib assertion'

        Send-McTerminalKey -Session $session -Key Enter
        Send-McTerminalKey -Session $session -Key F10
        $exitCode = Wait-McTerminalSessionExit `
            -Session $session `
            -Timeout $Context.Timeout
        Assert-McEqual -Actual $exitCode -Expected 0 -Because 'MC should exit cleanly after the error'
    }
    finally {
        Stop-McTerminalSession -Session $session
    }
}.GetNewClosure()

@(
    [pscustomobject] @{
        Name = 'archive.enter.zip'
        Tags = @('archive', 'extfs', 'regression')
        DisabledByDefault = $false
        Run = $openArchive
    },
    [pscustomobject] @{
        Name = 'archive.missing-perl.clean-error'
        Tags = @('archive', 'error-handling', 'regression')
        DisabledByDefault = $false
        Run = $reportMissingPerlWithoutAssertion
    }
)
