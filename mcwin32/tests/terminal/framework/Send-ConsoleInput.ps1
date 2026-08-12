[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int] $ProcessId,

    [Parameter(Mandatory)]
    [string] $ActionsPath,

    [ValidateRange(0, 1000)]
    [int] $TextDelayMilliseconds = 5
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$sourcePath = Join-Path $PSScriptRoot 'ConsoleInput.cs'
$source = [IO.File]::ReadAllText($sourcePath)
Add-Type -TypeDefinition $source -Language CSharp

$serializedActions = [IO.File]::ReadAllText($ActionsPath)
$actions = @(ConvertFrom-Json -InputObject $serializedActions)
if ($actions.Count -eq 0) {
    throw "Input action file contains no actions: $ActionsPath"
}

[McWin32.TerminalTests.ConsoleInput]::Connect([uint32] $ProcessId)
try {
    foreach ($action in $actions) {
        switch ($action.Kind) {
            'Text' {
                [McWin32.TerminalTests.ConsoleInput]::SendText(
                    [string] $action.Text,
                    $TextDelayMilliseconds
                )
            }
            'Key' {
                [McWin32.TerminalTests.ConsoleInput]::SendKey(
                    [uint16] $action.VirtualKey,
                    [char] ([uint16] $action.UnicodeCharacter),
                    [uint32] $action.ControlKeyState
                )
            }
            'CtrlC' {
                [McWin32.TerminalTests.ConsoleInput]::SendCtrlC()
            }
            default {
                throw "Unknown console input action kind '$($action.Kind)'."
            }
        }
    }
}
finally {
    [McWin32.TerminalTests.ConsoleInput]::Disconnect()
}
