Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Set-McXmlAttribute {
    param(
        [Parameter(Mandatory)]
        [Xml.XmlElement] $Element,

        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    $Element.SetAttribute($Name, $Value)
}

function ConvertTo-McJUnitSeconds {
    param(
        [Parameter(Mandatory)]
        [long] $Milliseconds
    )

    return ($Milliseconds / 1000.0).ToString(
        '0.000000',
        [Globalization.CultureInfo]::InvariantCulture
    )
}

function Add-McJUnitProperty {
    param(
        [Parameter(Mandatory)]
        [Xml.XmlDocument] $Document,

        [Parameter(Mandatory)]
        [Xml.XmlElement] $Properties,

        [Parameter(Mandatory)]
        [string] $Name,

        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Value
    )

    $property = $Document.CreateElement('property')
    Set-McXmlAttribute -Element $property -Name 'name' -Value $Name
    Set-McXmlAttribute -Element $property -Name 'value' -Value $Value
    [void] $Properties.AppendChild($property)
}

function Add-McJUnitCaseProperties {
    param(
        [Parameter(Mandatory)]
        [Xml.XmlDocument] $Document,

        [Parameter(Mandatory)]
        [Xml.XmlElement] $TestCase,

        [Parameter(Mandatory)]
        [object] $Result
    )

    $properties = $Document.CreateElement('properties')
    if ($null -ne $Result.Data) {
        foreach ($property in $Result.Data.PSObject.Properties) {
            $value = if ($null -eq $property.Value) { '' } else { [string] $property.Value }
            Add-McJUnitProperty `
                -Document $Document `
                -Properties $properties `
                -Name "case.$($property.Name)" `
                -Value $value
        }
    }
    if (-not [string]::IsNullOrWhiteSpace($Result.ArtifactDirectory)) {
        Add-McJUnitProperty `
            -Document $Document `
            -Properties $properties `
            -Name 'attachment' `
            -Value $Result.ArtifactDirectory
    }

    if ($properties.ChildNodes.Count -gt 0) {
        [void] $TestCase.AppendChild($properties)
    }
}

function Write-McJUnitReport {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object[]] $Results,

        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [DateTime] $StartedAtUtc,

        [Parameter(Mandatory)]
        [Collections.IDictionary] $SuiteProperties
    )

    $failureCount = @($Results | Where-Object Status -eq 'Failed').Count
    $totalMilliseconds = [long] (
        $Results |
            Measure-Object -Property DurationMilliseconds -Sum
    ).Sum
    $totalSeconds = ConvertTo-McJUnitSeconds -Milliseconds $totalMilliseconds

    $document = [Xml.XmlDocument]::new()
    [void] $document.AppendChild($document.CreateXmlDeclaration('1.0', 'UTF-8', $null))

    $testSuites = $document.CreateElement('testsuites')
    Set-McXmlAttribute -Element $testSuites -Name 'name' -Value 'mcwin32 interactive terminal tests'
    Set-McXmlAttribute -Element $testSuites -Name 'tests' -Value ([string] $Results.Count)
    Set-McXmlAttribute -Element $testSuites -Name 'failures' -Value ([string] $failureCount)
    Set-McXmlAttribute -Element $testSuites -Name 'errors' -Value '0'
    Set-McXmlAttribute -Element $testSuites -Name 'skipped' -Value '0'
    Set-McXmlAttribute -Element $testSuites -Name 'time' -Value $totalSeconds
    Set-McXmlAttribute -Element $testSuites -Name 'timestamp' -Value $StartedAtUtc.ToString('O')
    [void] $document.AppendChild($testSuites)

    $testSuite = $document.CreateElement('testsuite')
    Set-McXmlAttribute -Element $testSuite -Name 'name' -Value 'mcwin32.terminal'
    Set-McXmlAttribute -Element $testSuite -Name 'tests' -Value ([string] $Results.Count)
    Set-McXmlAttribute -Element $testSuite -Name 'failures' -Value ([string] $failureCount)
    Set-McXmlAttribute -Element $testSuite -Name 'errors' -Value '0'
    Set-McXmlAttribute -Element $testSuite -Name 'skipped' -Value '0'
    Set-McXmlAttribute -Element $testSuite -Name 'time' -Value $totalSeconds
    Set-McXmlAttribute -Element $testSuite -Name 'timestamp' -Value $StartedAtUtc.ToString('O')
    [void] $testSuites.AppendChild($testSuite)

    $properties = $document.CreateElement('properties')
    foreach ($propertyName in $SuiteProperties.Keys) {
        $propertyValue = $SuiteProperties[$propertyName]
        Add-McJUnitProperty `
            -Document $document `
            -Properties $properties `
            -Name ([string] $propertyName) `
            -Value $(if ($null -eq $propertyValue) { '' } else { [string] $propertyValue })
    }
    [void] $testSuite.AppendChild($properties)

    foreach ($result in $Results) {
        $testCase = $document.CreateElement('testcase')
        $groupName = ([string] $result.Name).Split('.')[0]
        Set-McXmlAttribute -Element $testCase -Name 'name' -Value $result.Name
        Set-McXmlAttribute `
            -Element $testCase `
            -Name 'classname' `
            -Value "mcwin32.terminal.$groupName"
        Set-McXmlAttribute `
            -Element $testCase `
            -Name 'time' `
            -Value (ConvertTo-McJUnitSeconds -Milliseconds $result.DurationMilliseconds)

        Add-McJUnitCaseProperties -Document $document -TestCase $testCase -Result $result

        if ($result.Status -eq 'Failed') {
            $failureText = [string] $result.Failure
            $message = @($failureText -split '\r?\n' | Where-Object { $_.Trim().Length -gt 0 }) |
                Select-Object -First 1
            $failure = $document.CreateElement('failure')
            Set-McXmlAttribute -Element $failure -Name 'type' -Value 'ScenarioFailure'
            Set-McXmlAttribute -Element $failure -Name 'message' -Value ([string] $message)
            $failure.InnerText = $failureText
            [void] $testCase.AppendChild($failure)
        }

        if (-not [string]::IsNullOrWhiteSpace($result.ArtifactDirectory)) {
            $systemOut = $document.CreateElement('system-out')
            $systemOut.InnerText = "[[ATTACHMENT|$($result.ArtifactDirectory)]]"
            [void] $testCase.AppendChild($systemOut)
        }

        [void] $testSuite.AppendChild($testCase)
    }

    $settings = [Xml.XmlWriterSettings]::new()
    $settings.Encoding = [Text.UTF8Encoding]::new($false)
    $settings.Indent = $true
    $settings.NewLineChars = [Environment]::NewLine
    $writer = [Xml.XmlWriter]::Create($Path, $settings)
    try {
        $document.Save($writer)
    }
    finally {
        $writer.Dispose()
    }
}

Export-ModuleMember -Function 'Write-McJUnitReport'
