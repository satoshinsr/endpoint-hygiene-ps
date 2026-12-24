#Requires -Version 5.1

<#
.SYNOPSIS
Regenerates examples/ from the synthetic data in Fixtures.ps1. Reads nothing from this machine.

.EXAMPLE
.\tests\New-ExampleOutput.ps1
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param()

$ErrorActionPreference = 'Stop'
$savedName = $env:COMPUTERNAME
$scripts = Join-Path -Path $PSScriptRoot -ChildPath '../scripts'
$examples = Join-Path -Path $PSScriptRoot -ChildPath '../examples'
try {
    . (Join-Path -Path $PSScriptRoot -ChildPath 'Fixtures.ps1')
    $target = Join-Path -Path $examples -ChildPath 'LAB-WS01_20260115-093000'
    if ($PSCmdlet.ShouldProcess($target, 'Regenerate example snapshot')) {
        if (Test-Path -LiteralPath $target) {
            Remove-Item -LiteralPath $target -Recurse
        }
        & (Join-Path -Path $scripts -ChildPath 'Export-EndpointSnapshot.ps1') -OutputPath $examples
    }
}
finally {
    $env:COMPUTERNAME = $savedName
}
