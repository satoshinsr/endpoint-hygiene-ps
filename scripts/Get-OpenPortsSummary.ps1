#Requires -Version 5.1

<#
.SYNOPSIS
Lists listening TCP ports with the owning process and flags high-risk ports open beyond loopback.

.DESCRIPTION
A port bound to loopback is OK, because other machines cannot reach it. Beyond loopback, ports on the
high-risk list are Flagged, and ports Windows normally opens itself (135, 139, 445) are marked Review.
Any other port is OK, which means "not on the list", not "safe".

The script reads local socket state. It sends no traffic and does not check whether the firewall blocks
the port. UDP is not covered. Read-only.

.PARAMETER AdditionalPort
Extra TCP ports to flag when they are open beyond loopback.

.PARAMETER OutputPath
Optional report file. The extension picks the format: .csv or .json. Without it, nothing is written to disk.

.PARAMETER Force
Replace OutputPath if it already exists.

.EXAMPLE
.\Get-OpenPortsSummary.ps1 | Where-Object Status -ne 'OK'

.EXAMPLE
.\Get-OpenPortsSummary.ps1 -AdditionalPort 8080, 9200 -OutputPath .\ports.csv
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateRange(1, 65535)]
    [int[]] $AdditionalPort = @(),
    [string] $OutputPath,
    [switch] $Force
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$columns = 'ComputerName', 'LocalAddress', 'LocalPort', 'Exposure', 'ProcessId', 'ProcessName', 'Service', 'Status', 'Reason'

$highRiskPorts = @{
    21    = 'FTP'
    23    = 'Telnet'
    1433  = 'SQL Server'
    1883  = 'MQTT without TLS'
    3306  = 'MySQL'
    3389  = 'Remote Desktop'
    5432  = 'PostgreSQL'
    5900  = 'VNC'
    5985  = 'WinRM over HTTP'
    6379  = 'Redis'
    27017 = 'MongoDB'
}
$windowsPorts = @{
    135 = 'RPC endpoint mapper'
    139 = 'NetBIOS session'
    445 = 'SMB'
}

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

function Get-Exposure {
    param([string] $Address)

    $ip = [System.Net.IPAddress]::Parse($Address.Split('%')[0])
    if ($ip.IsIPv4MappedToIPv6) {
        $ip = $ip.MapToIPv4()
    }
    if ([System.Net.IPAddress]::IsLoopback($ip)) {
        return 'Loopback'
    }
    if ($ip.Equals([System.Net.IPAddress]::Any) -or $ip.Equals([System.Net.IPAddress]::IPv6Any)) {
        return 'AllInterfaces'
    }
    return 'SpecificAddress'
}

if (-not (Get-Command -Name Get-NetTCPConnection -ErrorAction SilentlyContinue)) {
    throw 'Get-NetTCPConnection is not available. This script needs Windows 8.1, Windows Server 2012 R2 or later.'
}

$processNames = @{}
foreach ($process in @(Get-Process)) {
    $processNames[[int] $process.Id] = [string] $process.ProcessName
}

$listeners = @(Get-NetTCPConnection -State Listen | Sort-Object -Property LocalPort, LocalAddress)
$rows = @(foreach ($listener in $listeners) {
    $port = [int] $listener.LocalPort
    $processId = [int] $listener.OwningProcess
    $exposure = Get-Exposure -Address $listener.LocalAddress

    $service = ''
    if ($highRiskPorts.ContainsKey($port)) {
        $service = $highRiskPorts[$port]
    }
    elseif ($windowsPorts.ContainsKey($port)) {
        $service = $windowsPorts[$port]
    }

    $status = 'OK'
    if ($exposure -eq 'Loopback') {
        $reason = 'Loopback only'
    }
    elseif ($AdditionalPort -contains $port) {
        $status = 'Flagged'
        $reason = 'Listed in AdditionalPort and open beyond loopback'
    }
    elseif ($highRiskPorts.ContainsKey($port)) {
        $status = 'Flagged'
        $reason = "$service port open beyond loopback"
    }
    elseif ($windowsPorts.ContainsKey($port)) {
        $status = 'Review'
        $reason = 'Normal on Windows; confirm the firewall limits who can reach it'
    }
    else {
        $reason = 'Not on the high-risk list'
    }

    $processName = '(exited)'
    if ($processNames.ContainsKey($processId)) {
        $processName = $processNames[$processId]
    }

    [pscustomobject][ordered]@{
        ComputerName = $env:COMPUTERNAME
        LocalAddress = [string] $listener.LocalAddress
        LocalPort    = $port
        Exposure     = $exposure
        ProcessId    = $processId
        ProcessName  = $processName
        Service      = $service
        Status       = $status
        Reason       = $reason
    }
})

if ($OutputPath -and $PSCmdlet.ShouldProcess($OutputPath, 'Write report')) {
    Save-Report -Rows $rows -Columns $columns -Path $OutputPath -Overwrite:$Force
}

$rows
