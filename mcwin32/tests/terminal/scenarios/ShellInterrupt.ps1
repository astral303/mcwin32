@(
    [pscustomobject] @{
        Name = 'shell-interrupt.ctrl-c.foreground-process'
        Tags = @('shell', 'interrupt', 'ctrl-c', 'powershell')
        DisabledByDefault = $false
        Run = {
            param($Context)

            if ($Context.ShellMode -ne 'ProfilePowerShell') {
                throw "Scenario '$($Context.ScenarioName)' requires shell mode ProfilePowerShell."
            }

            $visibleFileName = 'ctrl-c-panel-marker.txt'
            [IO.File]::WriteAllText(
                (Join-Path $Context.FixtureRoot $visibleFileName),
                'MCWIN32-CTRL-C-PANEL',
                [Text.UTF8Encoding]::new($false)
            )

            $systemPingPath = Join-Path ([Environment]::GetFolderPath('System')) 'PING.EXE'
            $probeFileName = 'mcwin32-ctrl-c-probe.exe'
            $probePath = Join-Path $Context.FixtureRoot $probeFileName
            Copy-Item -LiteralPath $systemPingPath -Destination $probePath -ErrorAction Stop

            $startedPath = Join-Path $Context.ArtifactDirectory 'probe-started.marker'
            $startedMarker = 'MCWIN32-CTRL-C-PROBE-STARTED'
            $command = '[IO.File]::WriteAllText({0},{1}); & {2} -t 127.0.0.1' -f (
                ConvertTo-McPowerShellLiteral -Value $startedPath
            ), (
                ConvertTo-McPowerShellLiteral -Value $startedMarker
            ), (
                ConvertTo-McPowerShellLiteral -Value $probePath
            )

            $mcProcess = $null
            $probeProcess = $null
            $session = Start-McTerminalSession -Context $Context
            try {
                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null

                $mcRecord = @(
                    Get-CimInstance `
                        -ClassName Win32_Process `
                        -Filter "ParentProcessId = $($session.LauncherProcessId)" `
                        -ErrorAction Stop |
                        Where-Object {
                            $_.ExecutablePath -eq $Context.McPath
                        }
                )
                if ($mcRecord.Count -ne 1) {
                    throw "Expected one test MC process but found $($mcRecord.Count)."
                }
                $mcProcess = Get-Process -Id $mcRecord[0].ProcessId -ErrorAction Stop

                Send-McTerminalText -Session $session -Text $command -Submit
                Wait-McTerminalSessionPath `
                    -Session $session `
                    -Path $startedPath `
                    -Timeout $Context.Timeout

                $probeDeadline = [DateTime]::UtcNow + $Context.Timeout
                do {
                    $probeRecord = @(
                        Get-CimInstance `
                            -ClassName Win32_Process `
                            -Filter "Name = '$probeFileName'" `
                            -ErrorAction Stop |
                            Where-Object {
                                $_.ExecutablePath -eq $probePath
                            }
                    )
                    if ($probeRecord.Count -gt 1) {
                        throw "More than one Ctrl+C probe is running from '$probePath'."
                    }
                    if ($probeRecord.Count -eq 1) {
                        $probeProcess = Get-Process `
                            -Id $probeRecord[0].ProcessId `
                            -ErrorAction Stop
                        break
                    }
                    Start-Sleep -Milliseconds 100
                } while ([DateTime]::UtcNow -lt $probeDeadline)

                if ($null -eq $probeProcess) {
                    throw "Timed out waiting for the foreground Ctrl+C probe '$probePath'."
                }

                Write-McTerminalEvent -Context $Context -Name 'shell-interrupt.probe-started' -Details @{
                    ProcessId = $probeProcess.Id
                    ExecutablePath = $probePath
                }

                Send-McTerminalCtrlC -Session $session
                $probeExited = $probeProcess.WaitForExit(5000)
                Assert-McEqual `
                    -Actual $probeExited `
                    -Expected $true `
                    -Because 'Ctrl+C should stop the foreground native process'

                Wait-McTerminalSessionText `
                    -Session $session `
                    -Needle $visibleFileName `
                    -Timeout $Context.Timeout `
                    -Range Visible | Out-Null
                Assert-McFileContent -Path $startedPath -Expected $startedMarker
                $mcProcess.Refresh()
                Assert-McEqual `
                    -Actual $mcProcess.HasExited `
                    -Expected $false `
                    -Because 'MC should remain alive after interrupting the foreground process'

                Send-McTerminalKey -Session $session -Key F10
                $launcherExitCode = Wait-McTerminalSessionExit `
                    -Session $session `
                    -Timeout $Context.Timeout
                $mcExited = $mcProcess.WaitForExit(5000)
                Assert-McEqual `
                    -Actual $mcExited `
                    -Expected $true `
                    -Because 'F10 should exit MC after Ctrl+C'
                Write-McTerminalEvent -Context $Context -Name 'shell-interrupt.mc-exited' -Details @{
                    ProcessId = $mcProcess.Id
                    McProcessExited = $mcExited
                    LauncherLastExitCode = $launcherExitCode
                }
            }
            finally {
                if ($null -ne $probeProcess) {
                    $currentProbe = Get-Process -Id $probeProcess.Id -ErrorAction SilentlyContinue
                    if ($null -ne $currentProbe -and
                        $currentProbe.StartTime -eq $probeProcess.StartTime) {
                        Stop-Process -InputObject $currentProbe -Force -ErrorAction Stop
                    }
                    $probeProcess.Dispose()
                }
                if ($null -ne $mcProcess) {
                    $mcProcess.Dispose()
                }
                Stop-McTerminalSession -Session $session
            }
        }
    }
)
