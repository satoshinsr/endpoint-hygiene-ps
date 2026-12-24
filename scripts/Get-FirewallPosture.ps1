#Requires -Version 5.1

<#
.SYNOPSIS
Reports whether each Windows Firewall profile is on and what it does with unsolicited inbound traffic.

.DESCRIPTION
Reads the Domain, Private and Public profiles from the ActiveStore, which is the policy in force after
Group Policy and local settings are merged. A profile is flagged when it is off or allows inbound traffic
by default. Individual firewall rules are not examined. Read-only.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-FirewallPosture.ps1 | Format-Table Profile, Enabled, DefaultInboundAction, Status

.EXAMPLE
.\Get-FirewallPosture.ps1 -OutputPath .\firewall.json -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'Profile', 'Enabled', 'DefaultInboundAction', 'DefaultOutboundAction', 'LogBlocked', 'Status', 'Reason'

function Save-Report {
    # Writes rows as CSV or JSON. Identical in the four Get-* scripts so each one can be copied and run alone.
    param([object[]] $Rows, [string[]] $Columns, [string] $Path, [switch] $Overwrite)

    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    $extension = [System.IO.Path]::GetExtension($fullPath).ToLowerInvariant()
    if ($extension -notin '.csv', '.json') {
        throw "OutputPath must end in .csv or .json: $Path"
    }
    if (-not [System.IO.Directory]::Exists([System.IO.Path]::GetDirectoryName($fullPath))) {
        throw "The folder for OutputPath does not exist: $Path"
    }
    if ([System.IO.File]::Exists($fullPath) -and -not $Overwrite) {
        throw "OutputPath already exists. Use -Force to replace it: $Path"
    }

    if ($extension -eq '.json') {
        $text = ConvertTo-Json -InputObject @($Rows) -Depth 4
    }
    elseif (@($Rows).Count -eq 0) {
        $text = '"' + ($Columns -join '","') + '"'
    }
    else {
        $text = (@($Rows) | ConvertTo-Csv -NoTypeInformation) -join [Environment]::NewLine
    }
    # Excel needs the byte order mark to read a UTF-8 CSV correctly. JSON parsers prefer none.
    $encoding = New-Object System.Text.UTF8Encoding ($extension -eq '.csv')
    [System.IO.File]::WriteAllText($fullPath, $text + [Environment]::NewLine, $encoding)
}

if (-not (Get-Command -Name Get-NetFirewallProfile -ErrorAction SilentlyContinue)) {
    throw 'Get-NetFirewallProfile is not available. This script needs Windows 8.1, Windows Server 2012 R2 or later.'
}

$rows = @(foreach ($item in @(Get-NetFirewallProfile -PolicyStore ActiveStore)) {
    $enabled = [string] $item.Enabled
    $inbound = [string] $item.DefaultInboundAction

    if ($enabled -eq 'False') {
        $status = 'Flagged'
        $reason = 'Profile is off'
    }
    elseif ($inbound -eq 'Allow') {
        $status = 'Flagged'
        $reason = 'Inbound traffic is allowed by default'
    }
    elseif ($enabled -ne 'True' -or $inbound -ne 'Block') {
        $status = 'Review'
        $reason = "Not explicitly set: Enabled=$enabled, DefaultInboundAction=$inbound"
    }
    else {
        $status = 'OK'
        $reason = 'On, inbound blocked by default'
    }

    [pscustomobject][ordered]@{
        ComputerName          = $env:COMPUTERNAME
        Profile               = [string] $item.Name
        Enabled               = $enabled
        DefaultInboundAction  = $inbound
        DefaultOutboundAction = [string] $item.DefaultOutboundAction
        LogBlocked            = [string] $item.LogBlocked
        Status                = $status
        Reason                = $reason
    }
})

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
