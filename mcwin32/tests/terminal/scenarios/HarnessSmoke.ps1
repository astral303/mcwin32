@(
    [pscustomobject] @{
        Name = 'harness.launch-capture-exit'
        Tags = @('harness', 'smoke')
        DisabledByDefault = $false
        Run = {
            param($Context)

            $visibleFileName = 'visible-harness-marker.txt'
            $visibleMarker = 'MCWIN32-HARNESS-VISIBLE'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                $visibleMarker,
                [Text.UTF8Encoding]::new($false)
            )

            $session = Start-McTerminalSession -Context $Context
            try {
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout | Out-Null
                $startupText = Save-McTerminalCapture -Session $session -Name 'startup'
                Assert-McTextContains `
                    -Actual $startupText `
                    -Expected $visibleFileName `
                    -Because 'MC should display the controlled fixture'

                Send-McTerminalKey -Session $session -Key F10
                $exitCode = Wait-McTerminalSessionExit `
                    -Session $session `
                    -Timeout $Context.Timeout
                Assert-McEqual -Actual $exitCode -Expected 0 -Because 'F10 should exit MC cleanly'
            }
            finally {
                Stop-McTerminalSession -Session $session
            }
        }
    },
    [pscustomobject] @{
        Name = 'harness.input-and-marker'
        Tags = @('harness', 'smoke', 'input')
        DisabledByDefault = $false
        Run = {
            param($Context)

            $visibleFileName = 'input-source.txt'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                'MCWIN32-INPUT-SOURCE',
                [Text.UTF8Encoding]::new($false)
            )
            $commandMarkerPath = Join-Path $Context.FixtureRoot 'input-command.marker'
            $expectedMarker = 'MCWIN32-INPUT-PASS'

            $session = Start-McTerminalSession -Context $Context
            try {
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout | Out-Null

                $command = "[IO.File]::WriteAllText('input-command.marker','$expectedMarker')"
                Send-McTerminalText -Session $session -Text $command -Submit
                Wait-McTerminalPath -Path $commandMarkerPath -Timeout $Context.Timeout
                Assert-McFileContent -Path $commandMarkerPath -Expected $expectedMarker

                Send-McTerminalKey -Session $session -Key Enter
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout | Out-Null
                Save-McTerminalCapture -Session $session -Name 'after-command' | Out-Null

                Send-McTerminalKey -Session $session -Key F10
                $exitCode = Wait-McTerminalSessionExit `
                    -Session $session `
                    -Timeout $Context.Timeout
                Assert-McEqual -Actual $exitCode -Expected 0 -Because 'F10 should exit MC cleanly'
            }
            finally {
                Stop-McTerminalSession -Session $session
            }
        }
    },
    [pscustomobject] @{
        Name = 'harness.sequential-sessions'
        Tags = @('harness', 'smoke', 'lifecycle')
        DisabledByDefault = $false
        Run = {
            param($Context)

            $visibleFileName = 'sequential-session-marker.txt'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                'MCWIN32-SEQUENTIAL-SESSIONS',
                [Text.UTF8Encoding]::new($false)
            )

            foreach ($iteration in 1..2) {
                $session = Start-McTerminalSession -Context $Context
                try {
                    Wait-McTerminalSessionText `
                        -Session $session `
                        -Needle $visibleFileName `
                        -Timeout $Context.Timeout | Out-Null

                    Send-McTerminalKey -Session $session -Key F10
                    $exitCode = Wait-McTerminalSessionExit `
                        -Session $session `
                        -Timeout $Context.Timeout
                    Assert-McEqual `
                        -Actual $exitCode `
                        -Expected 0 `
                        -Because "session $iteration should exit cleanly"
                }
                finally {
                    Stop-McTerminalSession -Session $session
                }
            }

            $sessionDirectories = @(
                Get-ChildItem `
                    -LiteralPath $Context.ArtifactDirectory `
                    -Directory `
                    -Filter 'session-*'
            )
            Assert-McEqual `
                -Actual $sessionDirectories.Count `
                -Expected 2 `
                -Because 'each launch should have an isolated artifact directory'
        }
    },
    [pscustomobject] @{
        Name = 'harness.visible-range-scrollback'
        Tags = @('harness', 'smoke', 'capture', 'scrollback')
        DisabledByDefault = $false
        Run = {
            param($Context)

            $visibleFileName = 'visible-range-marker.txt'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                'MCWIN32-VISIBLE-RANGE',
                [Text.UTF8Encoding]::new($false)
            )

            $firstPrelaunchMarker = 'MCWIN32-PRELAUNCH-FIRST'
            $lastPrelaunchMarker = 'MCWIN32-PRELAUNCH-LAST'
            $prelaunchLines = @($firstPrelaunchMarker) + @(
                foreach ($lineNumber in 1..80) {
                    'MCWIN32-PRELAUNCH-{0:D3}' -f $lineNumber
                }
            ) + @($lastPrelaunchMarker)

            $session = Start-McTerminalSession `
                -Context $Context `
                -Columns 100 `
                -Rows 25 `
                -PrelaunchLines $prelaunchLines
            try {
                $serializedPrelaunchLines = [IO.File]::ReadAllText($session.PrelaunchLinesPath)
                Assert-McTextContains `
                    -Actual $serializedPrelaunchLines `
                    -Expected $lastPrelaunchMarker `
                    -Because 'the session artifact should retain the complete seeded output'

                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null

                $documentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'panel-document' `
                    -Range Document
                $visibleText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'panel-visible' `
                    -Range Visible

                Assert-McTextContains `
                    -Actual $documentText `
                    -Expected $firstPrelaunchMarker `
                    -Because 'the document range should retain the beginning of scrollback'
                Assert-McTextContains `
                    -Actual $visibleText `
                    -Expected $visibleFileName `
                    -Because 'the visible range should contain the active MC panel'
                Assert-McTextNotContains `
                    -Actual $visibleText `
                    -Unexpected $firstPrelaunchMarker `
                    -Because 'scrollback should not be reported as visible terminal text'
                Assert-McTextNotContains `
                    -Actual $visibleText `
                    -Unexpected $lastPrelaunchMarker `
                    -Because 'prelaunch output should be outside the active MC viewport'

                Send-McTerminalKey -Session $session -Key O -Modifier Ctrl
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle 'MCWIN32-PRELAUNCH-080' `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Send-McTerminalKey -Session $session -Key O -Modifier Ctrl
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null

                Send-McTerminalKey -Session $session -Key F10
                $exitCode = Wait-McTerminalSessionExit `
                    -Session $session `
                    -Timeout $Context.Timeout
                Assert-McEqual -Actual $exitCode -Expected 0 -Because 'F10 should exit MC cleanly'
            }
            finally {
                Stop-McTerminalSession -Session $session
            }
        }
    },
    [pscustomobject] @{
        Name = 'harness.intentional-failure'
        Tags = @('harness', 'failure-probe')
        DisabledByDefault = $true
        Run = {
            param($Context)

            Assert-McTextContains `
                -Actual 'actual harness value' `
                -Expected 'intentionally missing value' `
                -Because 'the runner must retain useful artifacts for failed assertions'
        }
    }
)
