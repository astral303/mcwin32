@(
    [pscustomobject] @{
        Name = 'console.ctrl-o.latest-output-visible'
        Tags = @('console', 'ctrl-o', 'scrollback', 'powershell')
        DisabledByDefault = $false
        Run = {
            param($Context)

            if ($Context.ShellMode -ne 'ProfilePowerShell') {
                throw "Scenario '$($Context.ScenarioName)' requires shell mode ProfilePowerShell."
            }

            $visibleFileName = 'console-output-fixture.txt'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                'MCWIN32-CONSOLE-OUTPUT-FIXTURE',
                [Text.UTF8Encoding]::new($false)
            )

            $firstOutputMarker = 'MCWIN32-OUTPUT-LINE-1'
            $secondOutputMarker = 'MCWIN32-OUTPUT-LINE-2'
            $completionMarker = 'MCWIN32-OUTPUT-COMPLETE'
            $completionPath = Join-Path $Context.ArtifactDirectory 'output-complete.marker'
            $releasePath = Join-Path $Context.ArtifactDirectory 'release-output-command.marker'
            $outputScriptPath = Join-Path $Context.FixtureRoot 'emit-console-output.ps1'
            $outputScriptLines = @(
                '$ErrorActionPreference = ''Stop'''
                "[Console]::Out.WriteLine('$firstOutputMarker')"
                "[Console]::Out.WriteLine('$secondOutputMarker')"
                ('[IO.File]::WriteAllText({0}, {1})' -f (
                    ConvertTo-McPowerShellLiteral -Value $completionPath
                ), (
                    ConvertTo-McPowerShellLiteral -Value $completionMarker
                ))
                ('while (-not (Test-Path -LiteralPath {0})) {{ Start-Sleep -Milliseconds 50 }}' -f (
                    ConvertTo-McPowerShellLiteral -Value $releasePath
                ))
            )
            [IO.File]::WriteAllText(
                $outputScriptPath,
                ($outputScriptLines -join [Environment]::NewLine),
                [Text.UTF8Encoding]::new($false)
            )

            $lastPrelaunchMarker = 'MCWIN32-PRELAUNCH-LAST'
            $prelaunchLines = @(
                foreach ($lineNumber in 1..100) {
                    'MCWIN32-PRELAUNCH-{0:D3}' -f $lineNumber
                }
            ) + @($lastPrelaunchMarker)
            $prelaunchSyncMarker = 'MCWIN32-PRELAUNCH-100'

            $session = Start-McTerminalSession `
                -Context $Context `
                -Columns 120 `
                -Rows 40 `
                -PrelaunchLines $prelaunchLines `
                -CaptureConsoleState
            try {
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Save-McConsoleState -Session $session -Name 'panels-initial' | Out-Null

                Send-McTerminalKey -Session $session -Key O -Modifier Ctrl
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $prelaunchSyncMarker `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Save-McConsoleState -Session $session -Name 'initial-user-screen' | Out-Null
                $initialDocumentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'initial-user-screen-document' `
                    -Range Document
                $initialVisibleText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'initial-user-screen-visible' `
                    -Range Visible
                $startupNotice = 'Running under a windows terminal, enabling 256/true-color support'
                Write-McTerminalEvent -Context $Context -Name 'console.startup-notice-observed' -Details @{
                    InDocument = $initialDocumentText.Contains($startupNotice)
                    InVisibleRange = $initialVisibleText.Contains($startupNotice)
                }

                Send-McTerminalKey -Session $session -Key O -Modifier Ctrl
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null

                $command = '& {0}' -f (ConvertTo-McPowerShellLiteral -Value $outputScriptPath)
                Send-McTerminalText -Session $session -Text $command -Submit
                Wait-McTerminalSessionPath `
                    -Session $session `
                    -Path $completionPath `
                    -Timeout $Context.Timeout
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $secondOutputMarker `
                    -Timeout $Context.Timeout `
                    -Range Document | Out-Null
                Save-McConsoleState `
                    -Session $session `
                    -Name 'command-output-before-panel' | Out-Null
                $commandDocumentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'command-output-document' `
                    -Range Document
                $commandVisibleText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'command-output-visible' `
                    -Range Visible

                [IO.File]::WriteAllText(
                    $releasePath,
                    'MCWIN32-RELEASE-OUTPUT-COMMAND',
                    [Text.UTF8Encoding]::new($false)
                )
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Save-McConsoleState -Session $session -Name 'post-command-panels' | Out-Null

                Send-McTerminalKey -Session $session -Key O -Modifier Ctrl
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $firstOutputMarker `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Save-McConsoleState `
                    -Session $session `
                    -Name 'post-command-user-screen' | Out-Null
                $liveDocumentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'post-command-user-screen-document' `
                    -Range Document
                $liveVisibleText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'post-command-user-screen-visible' `
                    -Range Visible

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
                $exitMarker = "MCWIN32-SESSION-EXIT:$exitCode"
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $exitMarker `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Save-McConsoleState -Session $session -Name 'post-exit' | Out-Null
                $postExitDocumentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'post-exit-document' `
                    -Range Document
                $postExitVisibleText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'post-exit-visible' `
                    -Range Visible
                Write-McTerminalEvent -Context $Context -Name 'console.output-markers-observed' -Details @{
                    LiveDocumentLine1 = $liveDocumentText.Contains($firstOutputMarker)
                    LiveDocumentLine2 = $liveDocumentText.Contains($secondOutputMarker)
                    LiveVisibleLine1 = $liveVisibleText.Contains($firstOutputMarker)
                    LiveVisibleLine2 = $liveVisibleText.Contains($secondOutputMarker)
                    PostExitDocumentLine1 = $postExitDocumentText.Contains($firstOutputMarker)
                    PostExitDocumentLine2 = $postExitDocumentText.Contains($secondOutputMarker)
                    PostExitVisibleLine1 = $postExitVisibleText.Contains($firstOutputMarker)
                    PostExitVisibleLine2 = $postExitVisibleText.Contains($secondOutputMarker)
                }

                Assert-McFileContent -Path $completionPath -Expected $completionMarker
                Assert-McEqual -Actual $exitCode -Expected 0 -Because 'MC should exit cleanly'
                Assert-McTextContains `
                    -Actual $commandDocumentText `
                    -Expected $secondOutputMarker `
                    -Because 'the command screen should emit both controlled output lines'
                Assert-McTextContains `
                    -Actual $commandVisibleText `
                    -Expected $secondOutputMarker `
                    -Because 'the controlled output should be visible before MC repaints'
                Assert-McTextContains `
                    -Actual $initialDocumentText `
                    -Expected $lastPrelaunchMarker `
                    -Because 'Ctrl+O should restore the final seeded line into the terminal document'
                Assert-McTextContains `
                    -Actual $liveDocumentText `
                    -Expected $firstOutputMarker `
                    -Because 'the first command-output line should be restored while MC is running'
                Assert-McTextContains `
                    -Actual $liveVisibleText `
                    -Expected $firstOutputMarker `
                    -Because 'the first command-output line should be visible in the Ctrl+O screen'
                Assert-McTextContains `
                    -Actual $liveVisibleText `
                    -Expected $secondOutputMarker `
                    -Because 'the newest command-output line should be visible in the Ctrl+O screen'
                Assert-McTextContains `
                    -Actual $postExitVisibleText `
                    -Expected $firstOutputMarker `
                    -Because 'the first command-output line should remain visible after exit'
                Assert-McTextContains `
                    -Actual $postExitVisibleText `
                    -Expected $secondOutputMarker `
                    -Because 'the second command-output line should remain visible after exit'

                foreach ($capture in @(
                    [pscustomobject] @{ Name = 'live visible range'; Text = $liveVisibleText },
                    [pscustomobject] @{ Name = 'post-exit document'; Text = $postExitDocumentText },
                    [pscustomobject] @{ Name = 'post-exit visible range'; Text = $postExitVisibleText }
                )) {
                    $firstIndex = $capture.Text.IndexOf(
                        $firstOutputMarker,
                        [StringComparison]::Ordinal
                    )
                    $secondIndex = $capture.Text.IndexOf(
                        $secondOutputMarker,
                        [StringComparison]::Ordinal
                    )
                    Assert-McEqual `
                        -Actual ($firstIndex -lt $secondIndex) `
                        -Expected $true `
                        -Because "$($capture.Name) should retain output-marker order"

                    foreach ($marker in @($firstOutputMarker, $secondOutputMarker)) {
                        $occurrenceCount = [regex]::Matches(
                            $capture.Text,
                            [regex]::Escape($marker)
                        ).Count
                        Assert-McEqual `
                            -Actual $occurrenceCount `
                            -Expected 1 `
                            -Because "$($capture.Name) should contain '$marker' exactly once"
                    }
                }
            }
            finally {
                Stop-McTerminalSession -Session $session
            }
        }
    },
    [pscustomobject] @{
        Name = 'console.launch.oldest-line-reachable'
        Tags = @('console', 'launch', 'scrollback', 'powershell')
        DisabledByDefault = $false
        Run = {
            param($Context)

            $visibleFileName = 'oldest-line-fixture.txt'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                'MCWIN32-OLDEST-LINE-FIXTURE',
                [Text.UTF8Encoding]::new($false)
            )

            $historyMarker = 'MCWIN32-PRELAUNCH-HISTORY-LINE'
            $oldestMarker = 'MCWIN32-OLDEST-SAVED-LINE'
            $secondOmittedMarker = 'MCWIN32-PRELAUNCH-FILLER-01'
            $lastMarker = 'MCWIN32-LAST-PRELAUNCH-LINE'
            $prelaunchLines = @($historyMarker, $oldestMarker) + @(
                foreach ($lineNumber in 1..21) {
                    'MCWIN32-PRELAUNCH-FILLER-{0:D2}' -f $lineNumber
                }
            ) + @($lastMarker)

            $session = Start-McTerminalSession `
                -Context $Context `
                -Columns 100 `
                -Rows 25 `
                -PrelaunchLines $prelaunchLines `
                -PauseBeforeMcLaunch
            try {
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $oldestMarker `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                $beforeLaunchText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'before-launch-visible' `
                    -Range Visible

                Resume-McTerminalSession -Session $session
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null

                Send-McTerminalKey -Session $session -Key O -Modifier Ctrl
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $lastMarker `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                $afterLaunchDocumentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'after-launch-document' `
                    -Range Document

                Assert-McTextContains `
                    -Actual $beforeLaunchText `
                    -Expected $oldestMarker `
                    -Because 'the oldest marker should begin in the visible terminal window'
                Assert-McTextContains `
                    -Actual $afterLaunchDocumentText `
                    -Expected $historyMarker `
                    -Because 'the preceding line should remain in native terminal scrollback'
                Assert-McTextContains `
                    -Actual $afterLaunchDocumentText `
                    -Expected $oldestMarker `
                    -Because 'MC should publish the oldest omitted saved line to terminal scrollback'
                Assert-McTextContains `
                    -Actual $afterLaunchDocumentText `
                    -Expected $secondOmittedMarker `
                    -Because 'MC should publish every row displaced by command-view overlays'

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
                $exitMarker = "MCWIN32-SESSION-EXIT:$exitCode"
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $exitMarker `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                $postExitDocumentText = Save-McTerminalCapture `
                    -Session $session `
                    -Name 'post-exit-document' `
                    -Range Document
                Assert-McEqual -Actual $exitCode -Expected 0 -Because 'F10 should exit MC cleanly'

                foreach ($capture in @(
                    [pscustomobject] @{
                        Name = 'Ctrl+O document'
                        Text = $afterLaunchDocumentText
                    },
                    [pscustomobject] @{
                        Name = 'post-exit document'
                        Text = $postExitDocumentText
                    }
                )) {
                    foreach ($marker in @(
                        $historyMarker,
                        $oldestMarker,
                        $secondOmittedMarker,
                        $lastMarker
                    )) {
                        $occurrenceCount = [regex]::Matches(
                            $capture.Text,
                            [regex]::Escape($marker)
                        ).Count
                        Assert-McEqual `
                            -Actual $occurrenceCount `
                            -Expected 1 `
                            -Because "$($capture.Name) should contain '$marker' exactly once"
                    }
                }
            }
            finally {
                Stop-McTerminalSession -Session $session
            }
        }
    }
)
