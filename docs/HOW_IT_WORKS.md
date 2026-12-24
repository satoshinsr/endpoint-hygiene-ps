# How it works

Each `Get-*` script reads one Windows data source, builds one row per item, and returns the rows. If `-OutputPath` is set, `Save-Report` writes them to a file. That function is copied into all four scripts so that any one of them can be taken to a machine alone. A test fails if the copies differ.

## Local administrators

`Get-LocalAdminAudit.ps1` asks `Get-LocalGroupMember` for the group with SID `S-1-5-32-544`. The SID is the same on every Windows install, while the group's name depends on the display language.

Two members are expected without being listed: the local account whose SID ends in `-500`, and a group whose SID ends in `-512` (Domain Admins). Matching the SID still works when the account has been renamed. A domain's own Administrator also ends in `-500`, so the script checks that the account belongs to this computer.

A bare name in `-ExpectedAccount` matches local accounts only. Otherwise, accepting a local `helpdesk` account would also accept `helpdesk` from any domain.

`Get-LocalGroupMember` can throw when the group contains an account that has since been deleted. That is a case an audit should catch, so `Get-MemberFromAdsi` then reads the group through the older ADSI interface. The `Source` column shows which route was used. Nested groups are listed as groups and not expanded.

## Firewall

`Get-FirewallPosture.ps1` calls `Get-NetFirewallProfile -PolicyStore ActiveStore`. The default store shows local settings only, which can disagree with what Group Policy enforces. The active store is the combined result.

## Listening ports

`Get-OpenPortsSummary.ps1` joins `Get-NetTCPConnection -State Listen` to `Get-Process` on the process ID. `Get-Exposure` sorts each address into `Loopback`, `AllInterfaces` or `SpecificAddress`, and only the last two can be flagged.

The port lists are the two tables near the top of the script. Ports 135, 139 and 445 are `Review` because Windows opens them itself. Many services share the process name `svchost`, and the script does not split them out.

## Stale profiles

`LastUseTime` in `Win32_UserProfile` is known to move when nobody has signed in, because other software touches the profile. `Get-StaleProfilesReport.ps1` prefers the load and unload times under the `ProfileList` registry key and takes the later one. Each is stored as two 32-bit halves, joined in `Get-RegistryLastUse`.

When neither is there, the script falls back to `LastUseTime`, and `LastUseSource` says so. Without any date the row is `Review`. A loaded profile is always `OK`.

## Snapshot

`Export-EndpointSnapshot.ps1` runs the other four from its own folder and gives each a CSV path. It then writes `snapshot.json` and `summary.md`. An error in one check is stored in that check's `Error` field and counted in `FailedChecks`, and the remaining checks run.

## How read-only is enforced

The test suite parses every script and compares the commands it calls with a fixed list. That list contains no `Set-`, `Remove-`, `Stop-` or `Disable-` command, so adding one fails the tests. The files are written through .NET calls, which that test does not cover: `WriteAllText` in `Save-Report` and `Write-TextFile`, and `CreateDirectory` in the snapshot script. All of them run only after `ShouldProcess` agrees, which is how `-WhatIf` stops them.
