Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes

function Find-McTerminalWindow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Title,

        [Parameter(Mandatory)]
        [TimeSpan] $Timeout
    )

    $deadline = [DateTime]::UtcNow + $Timeout
    $titleCondition = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::NameProperty,
        $Title
    )

    while ([DateTime]::UtcNow -lt $deadline) {
        $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
            [System.Windows.Automation.TreeScope]::Children,
            [System.Windows.Automation.Condition]::TrueCondition
        )

        foreach ($window in $windows) {
            try {
                if ($window.Current.ClassName -ne 'CASCADIA_HOSTING_WINDOW_CLASS') {
                    continue
                }

                if ($window.Current.Name -eq $Title) {
                    return $window
                }

                $titleElement = $window.FindFirst(
                    [System.Windows.Automation.TreeScope]::Descendants,
                    $titleCondition
                )
                if ($null -ne $titleElement) {
                    return $window
                }
            }
            catch {
                # Windows can destroy a candidate window while UI Automation is reading it.
            }
        }

        Start-Sleep -Milliseconds 100
    }

    throw "Timed out waiting for Windows Terminal window '$Title'."
}

function Find-McTerminalControl {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Window
    )

    $classCondition = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ClassNameProperty,
        'TermControl'
    )
    $terminal = $Window.FindFirst(
        [System.Windows.Automation.TreeScope]::Descendants,
        $classCondition
    )
    if ($null -eq $terminal) {
        throw 'Windows Terminal did not expose a TermControl automation element.'
    }

    return $terminal
}

function Get-McTerminalText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Terminal,

        [ValidateSet('Document', 'Visible')]
        [string] $Range = 'Document'
    )

    $patternObject = $null
    if (-not $Terminal.TryGetCurrentPattern(
        [System.Windows.Automation.TextPattern]::Pattern,
        [ref] $patternObject
    )) {
        throw 'Windows Terminal TermControl does not expose TextPattern.'
    }

    $textPattern = [System.Windows.Automation.TextPattern] $patternObject
    if ($Range -eq 'Document') {
        return $textPattern.DocumentRange.GetText(-1)
    }

    $visibleRanges = @($textPattern.GetVisibleRanges())
    return ($visibleRanges | ForEach-Object { $_.GetText(-1) }) -join [Environment]::NewLine
}

function Wait-McTerminalText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Terminal,

        [Parameter(Mandatory)]
        [string] $Needle,

        [Parameter(Mandatory)]
        [TimeSpan] $Timeout,

        [ValidateSet('Document', 'Visible')]
        [string] $Range = 'Document'
    )

    $deadline = [DateTime]::UtcNow + $Timeout
    $lastText = ''
    $lastCaptureError = $null

    while ([DateTime]::UtcNow -lt $deadline) {
        try {
            $lastText = Get-McTerminalText -Terminal $Terminal -Range $Range
            $lastCaptureError = $null
            if ($lastText.Contains($Needle)) {
                return $lastText
            }
        }
        catch {
            $lastCaptureError = $_
        }

        Start-Sleep -Milliseconds 100
    }

    if ($null -ne $lastCaptureError) {
        throw "Timed out waiting for terminal text '$Needle'. Last capture error: $lastCaptureError"
    }

    throw "Timed out waiting for terminal text '$Needle'. Last text:`n$lastText"
}

function Save-McTerminalText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $ArtifactDirectory,

        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text
    )

    $safeName = $Name -replace '[^A-Za-z0-9._-]', '-'
    $path = Join-Path $ArtifactDirectory "$safeName.txt"
    [IO.File]::WriteAllText($path, $Text, [Text.UTF8Encoding]::new($false))
    return $path
}

function Close-McTerminalWindow {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object] $Window
    )

    $patternObject = $null
    if (-not $Window.TryGetCurrentPattern(
        [System.Windows.Automation.WindowPattern]::Pattern,
        [ref] $patternObject
    )) {
        throw 'Windows Terminal window does not expose WindowPattern.'
    }

    $windowPattern = [System.Windows.Automation.WindowPattern] $patternObject
    $windowPattern.Close()
}

Export-ModuleMember -Function @(
    'Find-McTerminalWindow',
    'Find-McTerminalControl',
    'Get-McTerminalText',
    'Wait-McTerminalText',
    'Save-McTerminalText',
    'Close-McTerminalWindow'
)
