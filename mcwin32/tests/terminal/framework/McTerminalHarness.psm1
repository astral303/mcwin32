Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$captureModulePath = Join-Path $PSScriptRoot 'Capture.psm1'
Import-Module $captureModulePath -Force

$script:VirtualKeys = @{
    A = 0x41
    Backspace = 0x08
    Down = 0x28
    End = 0x23
    Enter = 0x0D
    Escape = 0x1B
    F3 = 0x72
    F10 = 0x79
    F13 = 0x7C
    Home = 0x24
    O = 0x4F
}

$script:ControlKeyStates = @{
    Alt = 0x0002
    Ctrl = 0x0008
    Shift = 0x0010
}

function Write-McTerminalEvent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [Parameter(Mandatory)]
        [string] $Name,

        [hashtable] $Details = @{}
    )

    $entry = [ordered] @{
        TimestampUtc = [DateTime]::UtcNow.ToString('O')
        Scenario = $Context.ScenarioName
        Event = $Name
        Details = $Details
    }
    $line = $entry | ConvertTo-Json -Compress -Depth 8
    [IO.File]::AppendAllText(
        $Context.EventLogPath,
        $line + [Environment]::NewLine,
        [Text.UTF8Encoding]::new($false)
    )
}

function Resolve-McTerminalShellPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('ProfilePowerShell', 'Unset', 'Cmd')]
        [string] $ShellMode,

        [AllowEmptyString()]
        [string] $ShellPath = ''
    )

    if ($ShellMode -eq 'Unset') {
        if (-not [string]::IsNullOrWhiteSpace($ShellPath)) {
            throw '-ShellPath cannot be used with shell mode Unset.'
        }
        return ''
    }

    if (-not [string]::IsNullOrWhiteSpace($ShellPath)) {
        $resolvedOverride = Resolve-Path -LiteralPath $ShellPath -ErrorAction Stop
        return $resolvedOverride.Path
    }

    if ($ShellMode -eq 'Cmd') {
        $commandShell = [Environment]::GetEnvironmentVariable('ComSpec', 'Process')
        if ([string]::IsNullOrWhiteSpace($commandShell)) {
            throw 'ComSpec is not defined for the current process.'
        }
        return (Resolve-Path -LiteralPath $commandShell -ErrorAction Stop).Path
    }

    return (Get-Process -Id $PID -ErrorAction Stop).Path
}

function Wait-McTerminalPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [TimeSpan] $Timeout
    )

    $deadline = [DateTime]::UtcNow + $Timeout
    while ([DateTime]::UtcNow -lt $deadline) {
        if (Test-Path -LiteralPath $Path -PathType Leaf) {
            return
        }
        Start-Sleep -Milliseconds 100
    }

    throw "Timed out waiting for file '$Path'."
}

function Resolve-McTerminalWorkingDirectory {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [AllowEmptyString()]
        [string] $WorkingDirectory = ''
    )

    $candidate = if ([string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        $Context.FixtureRoot
    } else {
        $WorkingDirectory
    }
    $directory = Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
    if (-not $directory.PSIsContainer) {
        throw "Terminal working directory is not a directory: '$candidate'."
    }

    $fixtureRoot = [IO.Path]::GetFullPath($Context.FixtureRoot).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    $resolvedDirectory = [IO.Path]::GetFullPath($directory.FullName).TrimEnd(
        [IO.Path]::DirectorySeparatorChar,
        [IO.Path]::AltDirectorySeparatorChar
    )
    $fixturePrefix = $fixtureRoot + [IO.Path]::DirectorySeparatorChar
    $isFixtureRoot = $resolvedDirectory.Equals(
        $fixtureRoot,
        [StringComparison]::OrdinalIgnoreCase
    )
    $isFixtureChild = $resolvedDirectory.StartsWith(
        $fixturePrefix,
        [StringComparison]::OrdinalIgnoreCase
    )
    if (-not $isFixtureRoot -and -not $isFixtureChild) {
        throw "Terminal working directory must be inside fixture root '$fixtureRoot': '$resolvedDirectory'."
    }

    return $resolvedDirectory
}

function Invoke-McArgumentListProcess {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $FilePath,

        [Parameter(Mandatory)]
        [string[]] $ArgumentList,

        [switch] $CreateNoWindow
    )

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $FilePath
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $CreateNoWindow
    foreach ($argument in $ArgumentList) {
        [void] $startInfo.ArgumentList.Add($argument)
    }

    $process = [Diagnostics.Process]::Start($startInfo)
    if ($null -eq $process) {
        throw "Failed to start '$FilePath'."
    }

    try {
        $process.WaitForExit()
        return $process.ExitCode
    }
    finally {
        $process.Dispose()
    }
}

function Start-McTerminalSession {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Context,

        [AllowEmptyString()]
        [string] $WorkingDirectory = '',

        [ValidateRange(40, 500)]
        [int] $Columns = 120,

        [ValidateRange(15, 200)]
        [int] $Rows = 40,

        [AllowEmptyCollection()]
        [string[]] $PrelaunchLines = @(),

        [switch] $CaptureConsoleState,

        [switch] $PauseBeforeMcLaunch
    )

    $WorkingDirectory = Resolve-McTerminalWorkingDirectory `
        -Context $Context `
        -WorkingDirectory $WorkingDirectory
    $sessionId = [guid]::NewGuid().ToString('N')
    $windowTitle = "mcwin32-test-$PID-$sessionId"
    $sessionDirectory = Join-Path $Context.ArtifactDirectory "session-$sessionId"
    [void] (New-Item -ItemType Directory -Path $sessionDirectory -ErrorAction Stop)
    $processIdPath = Join-Path $sessionDirectory 'console-process-id.txt'
    $exitCodePath = Join-Path $sessionDirectory 'mc-exit-code.txt'
    $environmentPath = Join-Path $sessionDirectory 'launch-environment.json'
    $prelaunchLinesPath = Join-Path $sessionDirectory 'prelaunch-lines.json'
    $initialConsoleStatePath = Join-Path $sessionDirectory 'before-mc-start-console-state.json'
    $launchReadyPath = Join-Path $sessionDirectory 'mc-launch-ready.marker'
    $launchReleasePath = Join-Path $sessionDirectory 'mc-launch-release.marker'
    $launcherPath = Join-Path $PSScriptRoot 'Launch-McSession.ps1'

    if ($PrelaunchLines.Count -gt 0) {
        [IO.File]::WriteAllText(
            $prelaunchLinesPath,
            (ConvertTo-Json -InputObject ([string[]] $PrelaunchLines)),
            [Text.UTF8Encoding]::new($false)
        )
    }

    $arguments = @(
        '--window', 'new',
        '--size', "$Columns,$Rows",
        'new-tab',
        '--title', $windowTitle,
        $Context.PwshPath,
        '-NoLogo',
        '-NoProfile',
        '-NoExit',
        '-File', $launcherPath,
        '-McPath', $Context.McPath,
        '-WorkingDirectory', $WorkingDirectory,
        '-ProfileRoot', $Context.ProfileRoot,
        '-ProcessIdPath', $processIdPath,
        '-ExitCodePath', $exitCodePath,
        '-EnvironmentPath', $environmentPath,
        '-ShellMode', $Context.ShellMode,
        '-ConfiguredColumns', [string] $Columns,
        '-ConfiguredRows', [string] $Rows
    )
    if ($Context.ShellMode -ne 'Unset') {
        $arguments += @('-ShellPath', $Context.ShellPath)
    }
    if ($PrelaunchLines.Count -gt 0) {
        $arguments += @('-PrelaunchLinesPath', $prelaunchLinesPath)
    }
    if ($CaptureConsoleState) {
        $arguments += @('-InitialConsoleStatePath', $initialConsoleStatePath)
    }
    if ($PauseBeforeMcLaunch) {
        $arguments += @(
            '-LaunchReadyPath', $launchReadyPath,
            '-LaunchReleasePath', $launchReleasePath
        )
    }

    Write-McTerminalEvent -Context $Context -Name 'session.launching' -Details @{
        WindowTitle = $windowTitle
        McPath = $Context.McPath
        ShellMode = $Context.ShellMode
        ShellPath = $Context.ShellPath
        WorkingDirectory = $WorkingDirectory
        PrelaunchLineCount = $PrelaunchLines.Count
        CaptureConsoleState = [bool] $CaptureConsoleState
        PauseBeforeMcLaunch = [bool] $PauseBeforeMcLaunch
    }

    $terminalExitCode = Invoke-McArgumentListProcess `
        -FilePath $Context.WtPath `
        -ArgumentList $arguments
    if ($terminalExitCode -ne 0) {
        throw "wt.exe failed with exit code $terminalExitCode."
    }

    $window = $null
    $terminal = $null
    try {
        $window = Find-McTerminalWindow -Title $windowTitle -Timeout $Context.Timeout
        $terminal = Find-McTerminalControl -Window $window
        Wait-McTerminalPath -Path $processIdPath -Timeout $Context.Timeout
        if ($CaptureConsoleState) {
            Wait-McTerminalPath -Path $initialConsoleStatePath -Timeout $Context.Timeout
        }
        if ($PauseBeforeMcLaunch) {
            Wait-McTerminalPath -Path $launchReadyPath -Timeout $Context.Timeout
        }

        $launcherProcessId = 0
        $serializedProcessId = [IO.File]::ReadAllText($processIdPath).Trim()
        if (-not [int]::TryParse($serializedProcessId, [ref] $launcherProcessId)) {
            throw "Launcher wrote an invalid process id: '$serializedProcessId'."
        }

        $launcherProcess = Get-Process -Id $launcherProcessId -ErrorAction Stop
        $session = [pscustomobject] @{
            Context = $Context
            ArtifactDirectory = $sessionDirectory
            WorkingDirectory = $WorkingDirectory
            WindowTitle = $windowTitle
            Window = $window
            Terminal = $terminal
            LauncherProcessId = $launcherProcessId
            LauncherStartTime = $launcherProcess.StartTime
            ExitCodePath = $exitCodePath
            EnvironmentPath = $environmentPath
            Columns = $Columns
            Rows = $Rows
            InitialConsoleStatePath = if ($CaptureConsoleState) {
                $initialConsoleStatePath
            } else {
                $null
            }
            PrelaunchLinesPath = if ($PrelaunchLines.Count -gt 0) {
                $prelaunchLinesPath
            } else {
                $null
            }
            LaunchReleasePath = if ($PauseBeforeMcLaunch) {
                $launchReleasePath
            } else {
                $null
            }
        }

        [void] $Context.Sessions.Add($session)
        Write-McTerminalEvent -Context $Context -Name 'session.started' -Details @{
            LauncherProcessId = $launcherProcessId
            PrelaunchLineCount = $PrelaunchLines.Count
            CaptureConsoleState = [bool] $CaptureConsoleState
            PauseBeforeMcLaunch = [bool] $PauseBeforeMcLaunch
        }
        return $session
    }
    catch {
        if ($null -ne $terminal) {
            foreach ($range in @('Document', 'Visible')) {
                try {
                    $startupFailureText = Get-McTerminalText `
                        -Terminal $terminal `
                        -Range $range
                    Save-McTerminalText `
                        -ArtifactDirectory $sessionDirectory `
                        -Name "startup-failure-$($range.ToLowerInvariant())" `
                        -Text $startupFailureText | Out-Null
                }
                catch {
                    Write-Warning "Failed to capture the partially started test window's $range range: $_"
                }
            }
        }
        if ($null -ne $window) {
            try {
                Close-McTerminalWindow -Window $window
            }
            catch {
                Write-Warning "Failed to close a partially started test window: $_"
            }
        }
        throw
    }
}

function Resume-McTerminalSession {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session
    )

    if ([string]::IsNullOrWhiteSpace($Session.LaunchReleasePath)) {
        throw 'The terminal session was not paused before MC launch.'
    }

    [IO.File]::WriteAllText($Session.LaunchReleasePath, 'MCWIN32-LAUNCH-RELEASE')
    Write-McTerminalEvent -Context $Session.Context -Name 'session.launch-resumed'
}

function Invoke-McConsoleInput {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [object[]] $Actions
    )

    if ($Actions.Count -eq 0) {
        throw 'At least one console input action is required.'
    }

    $actionId = [guid]::NewGuid().ToString('N')
    $actionsPath = Join-Path $Session.ArtifactDirectory "input-$actionId.json"
    [IO.File]::WriteAllText(
        $actionsPath,
        ($Actions | ConvertTo-Json -Depth 5),
        [Text.UTF8Encoding]::new($false)
    )

    $helperPath = Join-Path $PSScriptRoot 'Send-ConsoleInput.ps1'
    $helperArguments = @(
        '-NoLogo',
        '-NoProfile',
        '-File', $helperPath,
        '-ProcessId', [string] $Session.LauncherProcessId,
        '-ActionsPath', $actionsPath
    )
    $helperExitCode = Invoke-McArgumentListProcess `
        -FilePath $Session.Context.PwshPath `
        -ArgumentList $helperArguments `
        -CreateNoWindow
    if ($helperExitCode -ne 0) {
        throw "Console input helper failed with exit code $helperExitCode."
    }

    Write-McTerminalEvent -Context $Session.Context -Name 'input.sent' -Details @{
        ActionCount = $Actions.Count
        ActionsPath = $actionsPath
    }
}

function Get-McKeyAction {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [ValidateSet('A', 'Backspace', 'Down', 'End', 'Enter', 'Escape', 'F3', 'F10', 'F13', 'Home', 'O')]
        [string] $Key,

        [ValidateSet('Alt', 'Ctrl', 'Shift')]
        [string[]] $Modifier = @()
    )

    $controlKeyState = 0
    foreach ($name in $Modifier) {
        $controlKeyState = $controlKeyState -bor $script:ControlKeyStates[$name]
    }

    $unicodeCharacter = switch ($Key) {
        'A' { 0x61 }
        'Backspace' { 0x08 }
        'Enter' { 0x0D }
        'Escape' { 0x1B }
        'O' { 0x6F }
        default { 0 }
    }
    $isControlLetter = 'Ctrl' -in $Modifier -and
        $unicodeCharacter -ge 0x61 -and
        $unicodeCharacter -le 0x7A
    if ($isControlLetter) {
        $unicodeCharacter = $unicodeCharacter -band 0x1F
    }

    return [pscustomobject] @{
        Kind = 'Key'
        VirtualKey = $script:VirtualKeys[$Key]
        UnicodeCharacter = $unicodeCharacter
        ControlKeyState = $controlKeyState
    }
}

function Send-McTerminalText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text,

        [switch] $Submit
    )

    $actions = [Collections.Generic.List[object]]::new()
    if ($Text.Length -gt 0) {
        $actions.Add([pscustomobject] @{ Kind = 'Text'; Text = $Text })
    }
    if ($Submit) {
        $actions.Add((Get-McKeyAction -Key Enter))
    }

    Invoke-McConsoleInput -Session $Session -Actions $actions.ToArray()
}

function Send-McTerminalKey {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [ValidateSet('A', 'Backspace', 'Down', 'End', 'Enter', 'Escape', 'F3', 'F10', 'F13', 'Home', 'O')]
        [string] $Key,

        [ValidateSet('Alt', 'Ctrl', 'Shift')]
        [string[]] $Modifier = @()
    )

    $action = Get-McKeyAction -Key $Key -Modifier $Modifier
    Invoke-McConsoleInput -Session $Session -Actions @($action)
}

function Send-McTerminalCtrlC {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session
    )

    $action = [pscustomobject] @{ Kind = 'CtrlC' }
    Invoke-McConsoleInput -Session $Session -Actions @($action)
}

function Save-McTerminalCapture {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [string] $Name,

        [ValidateSet('Document', 'Visible')]
        [string] $Range = 'Document'
    )

    $text = Get-McTerminalText -Terminal $Session.Terminal -Range $Range
    $path = Save-McTerminalText `
        -ArtifactDirectory $Session.ArtifactDirectory `
        -Name $Name `
        -Text $text
    Write-McTerminalEvent -Context $Session.Context -Name 'capture.saved' -Details @{
        Name = $Name
        Path = $path
        Range = $Range
    }
    return $text
}

function Save-McConsoleState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [string] $Name
    )

    $safeName = $Name -replace '[^A-Za-z0-9._-]', '-'
    $statePath = Join-Path $Session.ArtifactDirectory "$safeName-console-state.json"
    $helperPath = Join-Path $PSScriptRoot 'Capture-ConsoleState.ps1'
    $helperArguments = @(
        '-NoLogo',
        '-NoProfile',
        '-File', $helperPath,
        '-ProcessId', [string] $Session.LauncherProcessId,
        '-OutputPath', $statePath,
        '-Stage', $Name,
        '-ConfiguredColumns', [string] $Session.Columns,
        '-ConfiguredRows', [string] $Session.Rows
    )
    $helperExitCode = Invoke-McArgumentListProcess `
        -FilePath $Session.Context.PwshPath `
        -ArgumentList $helperArguments `
        -CreateNoWindow
    if ($helperExitCode -ne 0) {
        throw "Console-state helper failed with exit code $helperExitCode."
    }

    $state = [IO.File]::ReadAllText($statePath) | ConvertFrom-Json
    Write-McTerminalEvent -Context $Session.Context -Name 'console.state-captured' -Details @{
        Name = $Name
        Path = $statePath
        BufferColumns = $state.ScreenBuffer.BufferColumns
        BufferRows = $state.ScreenBuffer.BufferRows
        CursorX = $state.ScreenBuffer.CursorX
        CursorY = $state.ScreenBuffer.CursorY
        WindowLeft = $state.ScreenBuffer.WindowLeft
        WindowTop = $state.ScreenBuffer.WindowTop
        WindowRight = $state.ScreenBuffer.WindowRight
        WindowBottom = $state.ScreenBuffer.WindowBottom
    }
    return $state
}

function Save-McTerminalDiagnosticCapture {
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [string] $Reason
    )

    $captureName = '{0}-{1}' -f $Reason, [guid]::NewGuid().ToString('N').Substring(0, 8)
    foreach ($range in @('Document', 'Visible')) {
        try {
            Save-McTerminalCapture `
                -Session $Session `
                -Name "$captureName-$($range.ToLowerInvariant())" `
                -Range $range | Out-Null
        }
        catch {
            Write-McTerminalEvent `
                -Context $Session.Context `
                -Name 'capture.diagnostic-failed' `
                -Details @{
                    Reason = $Reason
                    Range = $range
                    Error = $_.Exception.Message
                }
        }
    }
}

function Wait-McTerminalSessionText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [string] $Needle,

        [Parameter(Mandatory)]
        [TimeSpan] $Timeout,

        [ValidateSet('Document', 'Visible')]
        [string] $Range = 'Document'
    )

    try {
        return Wait-McTerminalText `
            -Terminal $Session.Terminal `
            -Needle $Needle `
            -Timeout $Timeout `
            -Range $Range
    }
    catch {
        Save-McTerminalDiagnosticCapture -Session $Session -Reason 'text-wait-timeout'
        throw
    }
}

function Wait-McTerminalSessionPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [TimeSpan] $Timeout
    )

    try {
        Wait-McTerminalPath -Path $Path -Timeout $Timeout
    }
    catch {
        Save-McTerminalDiagnosticCapture -Session $Session -Reason 'path-wait-timeout'
        throw
    }
}

function Wait-McTerminalSessionExit {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session,

        [Parameter(Mandatory)]
        [TimeSpan] $Timeout
    )

    Wait-McTerminalPath -Path $Session.ExitCodePath -Timeout $Timeout
    $serializedExitCode = [IO.File]::ReadAllText($Session.ExitCodePath).Trim()
    $exitCode = 0
    if (-not [int]::TryParse($serializedExitCode, [ref] $exitCode)) {
        throw "Launcher wrote an invalid MC exit code: '$serializedExitCode'."
    }

    Write-McTerminalEvent -Context $Session.Context -Name 'session.mc-exited' -Details @{
        ExitCode = $exitCode
    }
    return $exitCode
}

function Stop-McTerminalSession {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Session
    )

    try {
        Close-McTerminalWindow -Window $Session.Window
    }
    catch {
        Write-McTerminalEvent -Context $Session.Context -Name 'session.window-close-failed' -Details @{
            Error = $_.Exception.Message
        }
    }

    $deadline = [DateTime]::UtcNow + [TimeSpan]::FromSeconds(5)
    do {
        $launcherProcess = Get-Process -Id $Session.LauncherProcessId -ErrorAction SilentlyContinue
        if ($null -eq $launcherProcess) {
            break
        }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)

    if ($null -ne $launcherProcess -and $launcherProcess.StartTime -eq $Session.LauncherStartTime) {
        Stop-Process -InputObject $launcherProcess -Force -ErrorAction Stop
    }

    [void] $Session.Context.Sessions.Remove($Session)
    Write-McTerminalEvent -Context $Session.Context -Name 'session.stopped'
}

function Stop-McTerminalSessions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Context
    )

    $sessions = @($Context.Sessions)
    foreach ($session in $sessions) {
        try {
            Stop-McTerminalSession -Session $session
        }
        catch {
            Write-McTerminalEvent -Context $Context -Name 'session.cleanup-failed' -Details @{
                Error = $_.Exception.Message
            }
        }
    }
}

function ConvertTo-McPowerShellLiteral {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    return "'$($Value.Replace("'", "''"))'"
}

function ConvertTo-McPowerShellDoubleQuotedLiteral {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    $escapedValue = $Value.Replace('`', '``').Replace('$', '`$').Replace('"', '`"')
    return '"' + $escapedValue + '"'
}

Export-ModuleMember -Function @(
    'Write-McTerminalEvent',
    'Resolve-McTerminalShellPath',
    'Wait-McTerminalPath',
    'Start-McTerminalSession',
    'Resume-McTerminalSession',
    'Send-McTerminalText',
    'Send-McTerminalKey',
    'Send-McTerminalCtrlC',
    'Save-McTerminalCapture',
    'Save-McConsoleState',
    'Wait-McTerminalSessionText',
    'Wait-McTerminalSessionPath',
    'Wait-McTerminalSessionExit',
    'Stop-McTerminalSession',
    'Stop-McTerminalSessions',
    'ConvertTo-McPowerShellLiteral',
    'ConvertTo-McPowerShellDoubleQuotedLiteral'
)
