#Requires -Version 5.1

<#
.SYNOPSIS
Reports local user profiles that have not been used for a set number of days. Never deletes anything.

.DESCRIPTION
Takes the last use from the profile load and unload times in the ProfileList registry key. Where those
are missing it falls back to LastUseTime from Win32_UserProfile, which other software can refresh. The
LastUseSource column says which one was used.

Loaded profiles are never marked stale. System profiles are skipped. Read-only.

.PARAMETER InactiveDays
A profile is flagged when it was last used at least this many days ago. Default 90.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-StaleProfilesReport.ps1 -InactiveDays 180 | Where-Object Status -eq 'Flagged'

.EXAMPLE
.\Get-StaleProfilesReport.ps1 -OutputPath .\profiles.csv
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateRange(1, 3650)]
    [int] $InactiveDays = 90,
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'AccountName', 'SID', 'LocalPath', 'Loaded', 'LastUseUtc', 'DaysInactive', 'LastUseSource', 'Status', 'Reason'
$profileListKey = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'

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

function Get-RegistryLastUse {
    # Returns the later of the profile load and unload times in UTC, or nothing if neither is recorded.
    param([string] $Sid)

    $key = Get-ItemProperty -LiteralPath "$profileListKey\$Sid" -ErrorAction SilentlyContinue
    if (-not $key) {
        return
    }
    $latest = [long] 0
    foreach ($prefix in 'LocalProfileLoadTime', 'LocalProfileUnloadTime') {
        $high = $key.PSObject.Properties["${prefix}High"]
        $low = $key.PSObject.Properties["${prefix}Low"]
        if ($high -and $low) {
            # DWORDs arrive as signed integers, so mask them before joining the two halves.
            $mask = [long] 4294967295
            $fileTime = (([long] $high.Value -band $mask) * 4294967296) + ([long] $low.Value -band $mask)
            $latest = [Math]::Max($latest, $fileTime)
        }
    }
    if ($latest -gt 0) {
        [DateTime]::FromFileTimeUtc($latest)
    }
}

function Resolve-AccountName {
    param([string] $Sid)

    if ($localNames.ContainsKey($Sid)) {
        return $localNames[$Sid]
    }
    try {
        $identifier = New-Object System.Security.Principal.SecurityIdentifier $Sid
        return $identifier.Translate([System.Security.Principal.NTAccount]).Value
    }
    catch {
        return '(unresolved)'
    }
}

if (-not (Get-Command -Name Get-CimInstance -ErrorAction SilentlyContinue)) {
    throw 'Get-CimInstance is not available. This script needs Windows.'
}

$localNames = @{}
try {
    foreach ($user in @(Get-LocalUser)) {
        $localNames[[string] $user.SID] = "$env:COMPUTERNAME\$($user.Name)"
    }
}
catch {
    Write-Verbose "Could not read local users, names will be resolved by SID. $($_.Exception.Message)"
}

$now = (Get-Date).ToUniversalTime()
$profiles = @(Get-CimInstance -ClassName Win32_UserProfile | Where-Object { -not $_.Special } | Sort-Object -Property LocalPath)
$rows = @(foreach ($item in $profiles) {
    $sid = [string] $item.SID
    $lastUse = Get-RegistryLastUse -Sid $sid
    $lastUseSource = 'ProfileList'
    if (-not $lastUse) {
        $lastUseSource = ''
        if ($item.LastUseTime) {
            $lastUse = ([DateTime] $item.LastUseTime).ToUniversalTime()
            $lastUseSource = 'Win32_UserProfile'
        }
    }

    $days = $null
    $lastUseText = ''
    if ($lastUse) {
        $days = [int] [Math]::Max(0, [Math]::Floor(($now - $lastUse).TotalDays))
        $lastUseText = $lastUse.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
    }

    if ($item.Loaded) {
        $status = 'OK'
        $reason = 'Loaded now'
    }
    elseif ($null -eq $days) {
        $status = 'Review'
        $reason = 'No last-use time recorded'
    }
    elseif ($days -ge $InactiveDays) {
        $status = 'Flagged'
        $reason = "Not used for $days days (threshold $InactiveDays)"
    }
    else {
        $status = 'OK'
        $reason = "Used within the last $InactiveDays days"
    }

    [pscustomobject][ordered]@{
        ComputerName  = $env:COMPUTERNAME
        AccountName   = Resolve-AccountName -Sid $sid
        SID           = $sid
        LocalPath     = [string] $item.LocalPath
        Loaded        = [bool] $item.Loaded
        LastUseUtc    = $lastUseText
        DaysInactive  = $days
        LastUseSource = $lastUseSource
        Status        = $status
        Reason        = $reason
    }
})

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
