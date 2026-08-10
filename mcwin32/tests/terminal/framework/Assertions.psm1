Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Assert-McTextContains {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Actual,

        [Parameter(Mandatory)]
        [string] $Expected,

        [string] $Because = 'the expected terminal state was not reached'
    )

    if (-not $Actual.Contains($Expected)) {
        throw "Expected text '$Expected' because $Because."
    }
}

function Assert-McTextNotContains {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Actual,

        [Parameter(Mandatory)]
        [string] $Unexpected,

        [string] $Because = 'the unexpected terminal state should not be present'
    )

    if ($Actual.Contains($Unexpected)) {
        throw "Did not expect text '$Unexpected' because $Because."
    }
}

function Assert-McEqual {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowNull()]
        [object] $Actual,

        [Parameter(Mandatory)]
        [AllowNull()]
        [object] $Expected,

        [string] $Because = 'the values should match'
    )

    if ($Actual -ne $Expected) {
        throw "Expected '$Expected' but received '$Actual' because $Because."
    }
}

function Assert-McFileContent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $Expected
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Expected file was not created: $Path"
    }

    $actual = [IO.File]::ReadAllText($Path)
    Assert-McEqual -Actual $actual -Expected $Expected -Because "'$Path' should contain the scenario marker"
}

Export-ModuleMember -Function @(
    'Assert-McTextContains',
    'Assert-McTextNotContains',
    'Assert-McEqual',
    'Assert-McFileContent'
)
