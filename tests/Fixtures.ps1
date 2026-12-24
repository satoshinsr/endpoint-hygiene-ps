# Synthetic stand-ins for the Windows commands the scripts read from. Dot-source this file, then run a
# script from the same scope: PowerShell resolves these functions before the real cmdlets.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Replacing the cmdlets is the purpose of this file.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'Parameters mirror the real cmdlets.')]
param()

$env:COMPUTERNAME = 'LAB-WS01'
$labSid = 'S-1-5-21-1000000001-1000000002-1000000003'
$domainSid = 'S-1-5-21-2000000001-2000000002-2000000003'
$fixedNow = [DateTime]::new(2026, 1, 15, 9, 30, 0, [DateTimeKind]::Utc)

function Get-Date { $fixedNow }

function Get-LocalGroupMember {
    param([string] $SID)
    if ($SID -ne 'S-1-5-32-544') { throw "Unexpected group $SID" }
    [pscustomobject]@{ Name = 'LAB-WS01\Administrator'; ObjectClass = 'User'; SID = "$labSid-500" }
    [pscustomobject]@{ Name = 'LAB-WS01\LocalUserA'; ObjectClass = 'User'; SID = "$labSid-1001" }
    [pscustomobject]@{ Name = 'CONTOSO-LAB\Domain Admins'; ObjectClass = 'Group'; SID = "$domainSid-512" }
    [pscustomobject]@{ Name = 'CONTOSO-LAB\Workstation Admins'; ObjectClass = 'Group'; SID = "$domainSid-1120" }
}

function Get-LocalUser {
    [pscustomobject]@{ Name = 'Administrator'; SID = "$labSid-500"; Enabled = $false }
    [pscustomobject]@{ Name = 'LocalUserA'; SID = "$labSid-1001"; Enabled = $true }
    [pscustomobject]@{ Name = 'LocalUserB'; SID = "$labSid-1002"; Enabled = $true }
}

function Get-NetFirewallProfile {
    param([string] $PolicyStore)
    if ($PolicyStore -ne 'ActiveStore') { throw 'Expected the ActiveStore' }
    [pscustomobject]@{ Name = 'Domain'; Enabled = 'True'; DefaultInboundAction = 'Block'; DefaultOutboundAction = 'Allow'; LogBlocked = 'False' }
    [pscustomobject]@{ Name = 'Private'; Enabled = 'True'; DefaultInboundAction = 'Allow'; DefaultOutboundAction = 'Allow'; LogBlocked = 'False' }
    [pscustomobject]@{ Name = 'Public'; Enabled = 'False'; DefaultInboundAction = 'Block'; DefaultOutboundAction = 'Allow'; LogBlocked = 'False' }
}

function Get-Process {
    [pscustomobject]@{ Id = 4; ProcessName = 'System' }
    [pscustomobject]@{ Id = 1100; ProcessName = 'svchost' }
    [pscustomobject]@{ Id = 2200; ProcessName = 'mosquitto' }
    [pscustomobject]@{ Id = 3300; ProcessName = 'postgres' }
}

function Get-NetTCPConnection {
    param([string] $State)
    if ($State -ne 'Listen') { throw 'Expected listening sockets only' }
    [pscustomobject]@{ LocalAddress = '::'; LocalPort = 445; OwningProcess = 4 }
    [pscustomobject]@{ LocalAddress = '0.0.0.0'; LocalPort = 3389; OwningProcess = 1100 }
    [pscustomobject]@{ LocalAddress = '192.0.2.10'; LocalPort = 1883; OwningProcess = 2200 }
    [pscustomobject]@{ LocalAddress = '127.0.0.1'; LocalPort = 5432; OwningProcess = 3300 }
    [pscustomobject]@{ LocalAddress = '::1'; LocalPort = 5432; OwningProcess = 3300 }
    [pscustomobject]@{ LocalAddress = '0.0.0.0'; LocalPort = 8080; OwningProcess = 9999 }
}

function Get-CimInstance {
    param([string] $ClassName)
    if ($ClassName -ne 'Win32_UserProfile') { throw "Unexpected class $ClassName" }
    $users = 'D:\Profiles'
    [pscustomobject]@{ SID = 'S-1-5-18'; LocalPath = 'C:\Windows\system32\config\systemprofile'; Special = $true; Loaded = $true; LastUseTime = $fixedNow }
    [pscustomobject]@{ SID = "$labSid-1001"; LocalPath = "$users\LocalUserA"; Special = $false; Loaded = $true; LastUseTime = $fixedNow }
    # Win32_UserProfile says "yesterday", ProfileList says 200 days ago. The registry value must win.
    [pscustomobject]@{ SID = "$labSid-1002"; LocalPath = "$users\LocalUserB"; Special = $false; Loaded = $false; LastUseTime = $fixedNow.AddDays(-1) }
    [pscustomobject]@{ SID = "$domainSid-1201"; LocalPath = "$users\LabUserC"; Special = $false; Loaded = $false; LastUseTime = $fixedNow.AddDays(-30) }
    [pscustomobject]@{ SID = "$domainSid-1202"; LocalPath = "$users\LabUserD"; Special = $false; Loaded = $false; LastUseTime = $null }
}

function Get-ItemProperty {
    [CmdletBinding()]
    param([string] $LiteralPath)
    if ($LiteralPath -notlike "*\ProfileList\$labSid-1002") { return }
    $bytes = [BitConverter]::GetBytes($fixedNow.AddDays(-200).ToFileTimeUtc())
    [pscustomobject]@{
        LocalProfileLoadTimeLow    = [BitConverter]::ToInt32($bytes, 0)
        LocalProfileLoadTimeHigh   = [BitConverter]::ToInt32($bytes, 4)
        LocalProfileUnloadTimeLow  = 0
        LocalProfileUnloadTimeHigh = 0
    }
}
