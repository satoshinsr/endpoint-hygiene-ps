#Requires -Version 5.1

<#
.SYNOPSIS
Lists members of the local Administrators group and flags the ones you did not expect.

.DESCRIPTION
Finds the group by its well-known SID (S-1-5-32-544), so it also works where the group name is translated.
The built-in local Administrator (RID 500) and Domain Admins (RID 512) are expected by default.
Everything else is flagged unless it is named in -ExpectedAccount.

If Get-LocalGroupMember fails, which it does when the group holds a deleted account, the script reads the
group through ADSI instead. Read-only: no account or group is changed.

.PARAMETER ExpectedAccount
Extra accounts to accept, as 'DOMAIN\Name', 'COMPUTER\Name' or a SID. A bare name matches a local account only.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-LocalAdminAudit.ps1 | Format-Table Name, Status, Reason

.EXAMPLE
.\Get-LocalAdminAudit.ps1 -ExpectedAccount 'CONTOSO-LAB\Workstation Admins' -OutputPath .\admins.csv
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string[]] $ExpectedAccount = @(),
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$administratorsSid = 'S-1-5-32-544'
$columns = 'ComputerName', 'Name', 'ObjectClass', 'SID', 'Enabled', 'Source', 'Status', 'Reason'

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

function Get-MemberFromAdsi {
    $sid = New-Object System.Security.Principal.SecurityIdentifier $administratorsSid
    $groupName = $sid.Translate([System.Security.Principal.NTAccount]).Value.Split('\')[-1]
    $group = New-Object System.DirectoryServices.DirectoryEntry "WinNT://$env:COMPUTERNAME/$groupName,group"

    foreach ($member in @($group.Invoke('Members'))) {
        $entry = New-Object System.DirectoryServices.DirectoryEntry $member
        $memberSid = (New-Object System.Security.Principal.SecurityIdentifier ([byte[]] $entry.Properties['objectSid'].Value), 0)
        try {
            $name = $memberSid.Translate([System.Security.Principal.NTAccount]).Value
        }
        catch {
            $name = $memberSid.Value
        }
        [pscustomobject]@{ Name = $name; ObjectClass = [string] $entry.SchemaClassName; SID = $memberSid.Value }
    }
}

if (-not (Get-Command -Name Get-LocalGroupMember -ErrorAction SilentlyContinue)) {
    throw 'Get-LocalGroupMember is not available. This script needs Windows 10, Windows Server 2016 or later.'
}

$source = 'Get-LocalGroupMember'
try {
    $members = @(Get-LocalGroupMember -SID $administratorsSid)
}
catch {
    Write-Warning "Get-LocalGroupMember failed, reading the group through ADSI. $($_.Exception.Message)"
    $source = 'ADSI'
    $members = @(Get-MemberFromAdsi)
}

$enabledBySid = @{}
try {
    foreach ($user in @(Get-LocalUser)) {
        $enabledBySid[[string] $user.SID] = [string] $user.Enabled
    }
}
catch {
    Write-Warning "Could not read local users, so the Enabled column is blank. $($_.Exception.Message)"
}

$rows = @(foreach ($member in $members) {
    $name = [string] $member.Name
    $sid = [string] $member.SID
    $isLocal = $name -like "$env:COMPUTERNAME\*"
    $shortName = $name.Split('\')[-1]

    $status = 'OK'
    if ($isLocal -and $sid -like 'S-1-5-21-*-500') {
        $reason = 'Built-in local Administrator'
    }
    elseif ($sid -like 'S-1-5-21-*-512') {
        $reason = 'Domain Admins'
    }
    elseif ($ExpectedAccount -contains $name -or $ExpectedAccount -contains $sid -or
        ($isLocal -and $ExpectedAccount -contains $shortName)) {
        $reason = 'Listed in ExpectedAccount'
    }
    elseif ($name -like 'S-1-*') {
        $status = 'Flagged'
        $reason = 'SID does not resolve to an account; it may be deleted or its directory unreachable'
    }
    else {
        $status = 'Flagged'
        $reason = 'Not a default member and not listed in ExpectedAccount'
    }

    [pscustomobject][ordered]@{
        ComputerName = $env:COMPUTERNAME
        Name         = $name
        ObjectClass  = [string] $member.ObjectClass
        SID          = $sid
        Enabled      = [string] $enabledBySid[$sid]
        Source       = $source
        Status       = $status
        Reason       = $reason
    }
})

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
