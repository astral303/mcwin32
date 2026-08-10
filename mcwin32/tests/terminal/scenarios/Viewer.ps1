$pathCases = @(
    [pscustomobject] @{
        Id = 'plain-dir.plain-file'
        DirectoryName = 'plain-dir'
        FileName = 'plain.mctest'
        FileMarker = 'MCWIN32-FILE-PLAIN-DIR-PLAIN-FILE'
    },
    [pscustomobject] @{
        Id = 'plain-dir.spaced-file'
        DirectoryName = 'plain-dir'
        FileName = 'file name.mctest'
        FileMarker = 'MCWIN32-FILE-PLAIN-DIR-SPACED-FILE'
    },
    [pscustomobject] @{
        Id = 'spaced-dir.plain-file'
        DirectoryName = 'dir name'
        FileName = 'plain.mctest'
        FileMarker = 'MCWIN32-FILE-SPACED-DIR-PLAIN-FILE'
    },
    [pscustomobject] @{
        Id = 'spaced-dir.spaced-file'
        DirectoryName = 'dir name'
        FileName = 'file name.mctest'
        FileMarker = 'MCWIN32-FILE-SPACED-DIR-SPACED-FILE'
    },
    [pscustomobject] @{
        Id = 'unicode-spaced-dir.unicode-spaced-file'
        DirectoryName = 'café dir'
        FileName = 'résumé file.mctest'
        FileMarker = 'MCWIN32-FILE-UNICODE-SPACED-PATH'
        DisabledViewModes = @('Filtered')
    }
)

$viewerAction = {
    param($Context, $Data)

    $workingDirectory = Join-Path $Context.FixtureRoot $Data.DirectoryName
    [void] (New-Item -ItemType Directory -Path $workingDirectory -ErrorAction Stop)
    [IO.File]::WriteAllText(
        (Join-Path $workingDirectory $Data.FileName),
        $Data.FileMarker,
        [Text.UTF8Encoding]::new($false)
    )

    $configDirectory = Join-Path $Context.ProfileRoot '.config\Midnight Commander'
    [void] (New-Item -ItemType Directory -Path $configDirectory -Force)
    $extensionRules = @'
[mc.ext.ini]
Version=4.0

[path-space-test]
Regex=\.mctest$
View=%view{ascii} echo MCWIN32-FILTER; pwd; echo "$MC_EXT_CURRENTDIR"; cat %f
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
            -Needle $Data.FileName `
            -Timeout $Context.Timeout | Out-Null
        Send-McTerminalKey -Session $session -Key End

        $viewerKey = if ($Data.ViewMode -eq 'Raw') { 'F13' } else { 'F3' }
        Send-McTerminalKey -Session $session -Key $viewerKey

        if ($Data.ViewMode -eq 'Filtered') {
            Wait-McTerminalSessionText `
                -Session $session `
                -Needle 'MCWIN32-FILTER' `
                -Timeout $Context.Timeout | Out-Null
        }
        Wait-McTerminalSessionText `
            -Session $session `
            -Needle $Data.FileMarker `
            -Timeout $Context.Timeout | Out-Null

        $viewerText = Save-McTerminalCapture -Session $session -Name 'viewer'
        Assert-McTextContains `
            -Actual $viewerText `
            -Expected $Data.FileMarker `
            -Because "$($Data.ViewMode) F3 should display the selected file"
        if ($Data.ViewMode -eq 'Raw') {
            Assert-McTextNotContains `
                -Actual $viewerText `
                -Unexpected 'MCWIN32-FILTER' `
                -Because 'raw F3 should bypass extension filters'
        }
        else {
            Assert-McTextContains `
                -Actual $viewerText `
                -Expected 'MCWIN32-FILTER' `
                -Because 'normal F3 should use the controlled extension rule'
        }

        Send-McTerminalKey -Session $session -Key Escape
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

foreach ($pathCase in $pathCases) {
    foreach ($viewMode in @('Raw', 'Filtered')) {
        $isDisabled = $pathCase.PSObject.Properties.Name -contains 'DisabledViewModes' -and
            $viewMode -in $pathCase.DisabledViewModes
        $scenarioTags = @('viewer', 'path-space', $viewMode.ToLowerInvariant())
        if ($pathCase.Id.StartsWith('unicode-', [StringComparison]::Ordinal)) {
            $scenarioTags += 'unicode'
        }
        if ($isDisabled) {
            $scenarioTags += 'known-failure'
        }

        [pscustomobject] @{
            Name = 'viewer.{0}.{1}' -f $viewMode.ToLowerInvariant(), $pathCase.Id
            Tags = $scenarioTags
            DisabledByDefault = $isDisabled
            Data = [pscustomobject] @{
                CaseId = $pathCase.Id
                DirectoryName = $pathCase.DirectoryName
                FileName = $pathCase.FileName
                FileMarker = $pathCase.FileMarker
                ViewMode = $viewMode
            }
            Run = $viewerAction
        }
    }
}
