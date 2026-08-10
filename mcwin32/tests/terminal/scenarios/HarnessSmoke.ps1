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
