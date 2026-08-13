$createArchiveFixture = {
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [string] $ArchiveName = 'sample-archive.zip',

        [string] $EntryName = 'inside-archive-marker.txt'
    )

    $entryMarker = "MCWIN32-ZIP-ENTRY-CONTENT:$EntryName"
    $sourceDirectory = Join-Path `
        $Context.ArtifactDirectory `
        ([IO.Path]::GetFileNameWithoutExtension($ArchiveName))
    $archivePath = Join-Path $Context.FixtureRoot $ArchiveName

    [IO.Directory]::CreateDirectory($sourceDirectory) | Out-Null
    [IO.File]::WriteAllText(
        (Join-Path $sourceDirectory $EntryName),
        $entryMarker,
        [Text.UTF8Encoding]::new($false)
    )
    [IO.Compression.ZipFile]::CreateFromDirectory($sourceDirectory, $archivePath)

    return [pscustomobject] @{
        ArchiveName = $ArchiveName
        EntryName = $EntryName
    }
}

$writeMcLauncher = {
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [string[]] $SetupLines,

        [string[]] $ArgumentList = @()
    )

    $mcInvocation = '& {0}' -f (ConvertTo-McPowerShellLiteral -Value $Context.McPath)
    foreach ($argument in $ArgumentList) {
        $mcInvocation += ' ' + (ConvertTo-McPowerShellLiteral -Value $argument)
    }
    $launcherPath = Join-Path $Context.ArtifactDirectory $Name
    $launcherLines = @(
        '$ErrorActionPreference = ''Stop'''
        $SetupLines
        $mcInvocation
        'exit $(if ($null -eq $LASTEXITCODE) { 0 } else { $LASTEXITCODE })'
    )
    [IO.File]::WriteAllText(
        $launcherPath,
        ($launcherLines -join [Environment]::NewLine),
        [Text.UTF8Encoding]::new($false)
    )

    return $launcherPath
}

$newPerlEnabledScenarioContext = {
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [Parameter(Mandatory)]
        [string] $LauncherName,

        [string[]] $McArgumentList = @()
    )

    $perlCommand = Get-Command perl.exe -CommandType Application -ErrorAction Stop
    $perlDirectory = Split-Path $perlCommand.Source -Parent
    $launcherPath = & $writeMcLauncher `
        -Context $Context `
        -Name $LauncherName `
        -SetupLines @(
            ('$env:Path = {0} + '';'' + $env:Path' -f (
                ConvertTo-McPowerShellLiteral -Value $perlDirectory
            ))
        ) `
        -ArgumentList $McArgumentList

    $scenarioContext = $Context.PSObject.Copy()
    $scenarioContext.McPath = $launcherPath
    return $scenarioContext
}.GetNewClosure()

$openArchive = {
    param($Context)

    $fixture = & $createArchiveFixture -Context $Context
    $scenarioContext = & $newPerlEnabledScenarioContext `
        -Context $Context `
        -LauncherName 'launch-mc-with-perl.ps1'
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

$leaveArchivesToHostDirectory = {
    param($Context)

    $hostMarkerName = '000-host-directory-marker.txt'
    [IO.File]::WriteAllText(
        (Join-Path $Context.FixtureRoot $hostMarkerName),
        'MCWIN32-HOST-DIRECTORY',
        [Text.UTF8Encoding]::new($false)
    )

    $shortFixture = & $createArchiveFixture `
        -Context $Context `
        -ArchiveName '86201FJ610.zip' `
        -EntryName 'short-name-archive-entry.txt'
    $longFixture = & $createArchiveFixture `
        -Context $Context `
        -ArchiveName 'Rel_UK.23.16.70_NAFTA_MID_PRODUCTION.SystemOnly.zip' `
        -EntryName 'long-name-archive-entry.txt'
    $archiveCases = @(
        [pscustomobject] @{
            Fixture = $shortFixture
            CaptureName = 'archive-exit-short-name'
            SelectLast = $false
        },
        [pscustomobject] @{
            Fixture = $longFixture
            CaptureName = 'archive-exit-long-name'
            SelectLast = $true
        }
    )

    $scenarioContext = & $newPerlEnabledScenarioContext `
        -Context $Context `
        -LauncherName 'launch-mc-for-archive-round-trip.ps1' `
        -McArgumentList @($Context.FixtureRoot, $Context.ArtifactDirectory)
    $session = Start-McTerminalSession `
        -Context $scenarioContext `
        -WorkingDirectory $Context.FixtureRoot
    try {
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $shortFixture.ArchiveName `
            -Timeout $Context.Timeout `
            -Range Visible | Out-Null

        foreach ($archiveCase in $archiveCases) {
            if ($archiveCase.SelectLast) {
                Send-McTerminalKey -Session $session -Key End
            }
            else {
                Send-McTerminalKey -Session $session -Key Home
                Send-McTerminalKey -Session $session -Key Down
                Send-McTerminalKey -Session $session -Key Down
            }
            Send-McTerminalKey -Session $session -Key Enter

            Wait-McTerminalSessionText `
                -Session $session `
                -Needle $archiveCase.Fixture.EntryName `
                -Timeout $Context.Timeout `
                -Range Visible | Out-Null

            Send-McTerminalKey -Session $session -Key Home
            Send-McTerminalKey -Session $session -Key Enter

            Wait-McTerminalSessionText `
                -Session $session `
                -Needle $hostMarkerName `
                -Timeout $Context.Timeout `
                -Range Visible | Out-Null
            $hostText = Save-McTerminalCapture `
                -Session $session `
                -Name $archiveCase.CaptureName `
                -Range Visible
            Assert-McTextContains `
                -Actual $hostText `
                -Expected $hostMarkerName `
                -Because 'leaving an archive through .. should return to its host directory'
        }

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
        Name = 'archive.exit.returns-to-host-directory'
        Tags = @('archive', 'extfs', 'regression')
        DisabledByDefault = $false
        Run = $leaveArchivesToHostDirectory
    },
    [pscustomobject] @{
        Name = 'archive.missing-perl.clean-error'
        Tags = @('archive', 'error-handling', 'regression')
        DisabledByDefault = $false
        Run = $reportMissingPerlWithoutAssertion
    }
)
