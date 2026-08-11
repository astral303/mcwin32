[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int] $ProcessId,

    [Parameter(Mandatory)]
    [string] $OutputPath,

    [Parameter(Mandatory)]
    [string] $Stage,

    [Parameter(Mandatory)]
    [ValidateRange(1, 500)]
    [int] $ConfiguredColumns,

    [Parameter(Mandatory)]
    [ValidateRange(1, 200)]
    [int] $ConfiguredRows
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$sourcePath = Join-Path $PSScriptRoot 'ConsoleState.cs'
$source = [IO.File]::ReadAllText($sourcePath)
Add-Type -TypeDefinition $source -Language CSharp

[McWin32.TerminalTests.ConsoleState]::Connect([uint32] $ProcessId)
try {
    $state = [McWin32.TerminalTests.ConsoleState]::CaptureCurrent()
    $record = [ordered] @{
        Stage = $Stage
        TerminalKind = 'WindowsTerminal'
        ConfiguredColumns = $ConfiguredColumns
        ConfiguredRows = $ConfiguredRows
        CapturedAtUtc = [DateTime]::UtcNow.ToString('O')
        ScreenBuffer = $state
    }
    [IO.File]::WriteAllText(
        $OutputPath,
        ($record | ConvertTo-Json -Depth 5),
        [Text.UTF8Encoding]::new($false)
    )
}
finally {
    [McWin32.TerminalTests.ConsoleState]::Disconnect()
}
