#Requires -Version 5.1

<#
.SYNOPSIS
Runs the four checks and writes a timestamped folder of CSV, JSON and Markdown.

.DESCRIPTION
Creates <OutputPath>\<COMPUTER>_<yyyyMMdd-HHmmss>\ holding one CSV per check, snapshot.json with every
result, and summary.md listing what needs attention. If a check fails, the error is recorded in the
snapshot and the other checks still run.

The only change it makes is creating that folder and its files. The other four scripts must be in the
same folder as this one. The output names accounts and software on the machine, so store it accordingly.

.PARAMETER OutputPath
Existing folder to create the snapshot in. Default is the current folder.

.PARAMETER InactiveDays
Passed to Get-StaleProfilesReport.ps1. Default 90.

.PARAMETER ExpectedAccount
Passed to Get-LocalAdminAudit.ps1.

.PARAMETER AdditionalPort
Passed to Get-OpenPortsSummary.ps1.

.EXAMPLE
.\Export-EndpointSnapshot.ps1 -OutputPath .\reports -InactiveDays 120

.EXAMPLE
.\Export-EndpointSnapshot.ps1 -OutputPath .\reports -WhatIf

Shows the folder it would create. The checks do not run.
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string] $OutputPath = '.',
    [ValidateRange(1, 3650)]
    [int] $InactiveDays = 90,
    [string[]] $ExpectedAccount = @(),
    [ValidateRange(1, 65535)]
    [int[]] $AdditionalPort = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-TextFile {
    param([string] $Path, [string] $Text)
    [System.IO.File]::WriteAllText($Path, $Text, (New-Object System.Text.UTF8Encoding $false))
}

function Format-Cell {
    param([string] $Text)
    ($Text -replace '\r?\n', ' ').Replace('|', '\|')
}

$root = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if (-not [System.IO.Directory]::Exists($root)) {
    throw "OutputPath must be an existing folder: $OutputPath"
}

$started = Get-Date
$stamp = $started.ToString('yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture)
$folder = Join-Path -Path $root -ChildPath "$($env:COMPUTERNAME)_$stamp"
if ([System.IO.Directory]::Exists($folder)) {
    throw "Snapshot folder already exists: $folder"
}
if (-not $PSCmdlet.ShouldProcess($folder, 'Run the four checks and write a snapshot')) {
    return
}

$checks = @(
    @{ Id = 'local-admins'; Title = 'Local administrators'; Script = 'Get-LocalAdminAudit.ps1'
        Arguments = @{ ExpectedAccount = $ExpectedAccount }; Item = { $_.Name } }
    @{ Id = 'firewall'; Title = 'Firewall profiles'; Script = 'Get-FirewallPosture.ps1'
        Arguments = @{}; Item = { $_.Profile } }
    @{ Id = 'open-ports'; Title = 'Listening TCP ports'; Script = 'Get-OpenPortsSummary.ps1'
        Arguments = @{ AdditionalPort = $AdditionalPort }; Item = { "$($_.LocalAddress) port $($_.LocalPort) ($($_.ProcessName))" } }
    @{ Id = 'stale-profiles'; Title = 'User profiles'; Script = 'Get-StaleProfilesReport.ps1'
        Arguments = @{ InactiveDays = $InactiveDays }; Item = { "$($_.AccountName) at $($_.LocalPath)" } }
)

[void] [System.IO.Directory]::CreateDirectory($folder)

$results = [ordered]@{}
$overview = New-Object System.Collections.Generic.List[string]
$details = New-Object System.Collections.Generic.List[string]
$failed = 0

foreach ($check in $checks) {
    $rows = @()
    $errorText = $null
    $arguments = $check.Arguments
    try {
        $csvPath = Join-Path -Path $folder -ChildPath "$($check.Id).csv"
        $rows = @(& (Join-Path -Path $PSScriptRoot -ChildPath $check.Script) @arguments -OutputPath $csvPath -Confirm:$false)
    }
    catch {
        $failed++
        $errorText = $_.Exception.Message
        Write-Warning "$($check.Script) failed: $errorText"
    }

    $flagged = @($rows | Where-Object { $_.Status -eq 'Flagged' })
    $review = @($rows | Where-Object { $_.Status -eq 'Review' })
    $results[$check.Id] = [ordered]@{
        Script  = $check.Script
        Error   = $errorText
        Total   = $rows.Count
        Flagged = $flagged.Count
        Review  = $review.Count
        Rows    = $rows
    }

    $details.Add('')
    $details.Add("## $($check.Title)")
    $details.Add('')
    if ($errorText) {
        $overview.Add("| $($check.Title) | failed | | |")
        $details.Add("The check failed: $(Format-Cell $errorText)")
        continue
    }
    $overview.Add("| $($check.Title) | $($rows.Count) | $($flagged.Count) | $($review.Count) |")
    $attention = @($flagged) + @($review)
    if ($attention.Count -eq 0) {
        $details.Add('Nothing flagged.')
        continue
    }
    $details.Add('| Item | Status | Reason |')
    $details.Add('| --- | --- | --- |')
    foreach ($row in $attention) {
        $item = $row | ForEach-Object -Process $check.Item
        $details.Add("| $(Format-Cell $item) | $($row.Status) | $(Format-Cell $row.Reason) |")
    }
}

$timeText = $started.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
$snapshot = [ordered]@{
    ComputerName      = $env:COMPUTERNAME
    CollectedUtc      = $timeText
    PowerShellVersion = $PSVersionTable.PSVersion.ToString()
    InactiveDays      = $InactiveDays
    Checks            = $results
}
Write-TextFile -Path (Join-Path -Path $folder -ChildPath 'snapshot.json') -Text ((ConvertTo-Json -InputObject $snapshot -Depth 6) + [Environment]::NewLine)

$summary = @(
    "# Endpoint snapshot: $env:COMPUTERNAME"
    ''
    "Collected $timeText with PowerShell $($PSVersionTable.PSVersion)."
    ''
    '| Check | Rows | Flagged | Review |'
    '| --- | --- | --- | --- |'
) + $overview.ToArray() + $details.ToArray()
Write-TextFile -Path (Join-Path -Path $folder -ChildPath 'summary.md') -Text (($summary -join [Environment]::NewLine) + [Environment]::NewLine)

[pscustomobject][ordered]@{
    Folder       = $folder
    Flagged      = ($results.Values | ForEach-Object { $_.Flagged } | Measure-Object -Sum).Sum
    Review       = ($results.Values | ForEach-Object { $_.Review } | Measure-Object -Sum).Sum
    FailedChecks = $failed
}
