# Field guide

For anyone who has to run these scripts, explain them, or change them. The README is the short version.

## What this repo is for

Four questions come up whenever you inherit a Windows machine or prepare one for handover. Who has admin rights? Is the firewall on? What is listening on the network? Whose old profiles are still on the disk?

Windows can answer all of them, but in four different places, with output that needs interpreting. `Get-LocalGroupMember` lists the admins without saying which ones are normal. `Get-NetTCPConnection` gives a process ID where you wanted a name. The scripts here ask the question, add a judgement (`OK`, `Review` or `Flagged`) and give the reason in words.

They stop at reporting. A tool that finds an unexpected admin and removes it will, sooner or later, remove the account somebody needed. The decision stays with a person.

## How it is built

### The files

| Path | Role |
| --- | --- |
| `scripts/Get-LocalAdminAudit.ps1` | Administrators group. `Get-MemberFromAdsi` is the fallback reader |
| `scripts/Get-FirewallPosture.ps1` | Firewall profiles |
| `scripts/Get-OpenPortsSummary.ps1` | Listening TCP ports. `Get-Exposure` classifies the address |
| `scripts/Get-StaleProfilesReport.ps1` | User profiles. `Get-RegistryLastUse` and `Resolve-AccountName` do the lookups |
| `scripts/Export-EndpointSnapshot.ps1` | Runs the other four and writes the bundle |
| `tests/Fixtures.ps1` | Fake versions of the Windows commands, returning invented data |
| `tests/EndpointHygiene.Tests.ps1` | The Pester suite |
| `tests/New-ExampleOutput.ps1` | Rebuilds `examples/` from the fixtures |

All four `Get-*` scripts have the same shape: parameters, a `$columns` list, `Save-Report`, a check that the needed command exists, a loop that builds `$rows`, then the save and the return. Once you have read one, you can find your way round the others.

### Choices, and what was turned down

**Separate scripts instead of a module.** A module would hold `Save-Report` once. It would also have to be installed or copied as a unit, and the usual job is to take one script to one machine. The function is therefore repeated in four files, and the test "keeps Save-Report identical in the four Get scripts" catches a copy that drifts.

**SIDs instead of names.** The admin check looks for `S-1-5-32-544` and the endings `-500` and `-512`. Matching on the word "Administrators" would fail on a French or German install, and would miss a renamed Administrator account.

**The active firewall store.** `Get-NetFirewallProfile` without a store reads local settings. On a machine under Group Policy that can be the wrong answer, so the script passes `-PolicyStore ActiveStore`.

**The registry before `LastUseTime`.** `Win32_UserProfile.LastUseTime` is the obvious field for profile age. It can also be refreshed by software when nobody has signed in, which makes an abandoned profile look current. `Get-RegistryLastUse` reads the load and unload times under `ProfileList` first.

**A `Review` status.** Two states were not enough. Port 445 is open on most Windows machines. Calling it `OK` hides something worth checking, and calling it `Flagged` puts a warning on every report until people stop reading them.

**No profile sizes.** They would be useful next to the age, but measuring them means walking other users' folders, which is slow and needs elevation.

## What happens when you run it

### A single check

Take `.\Get-OpenPortsSummary.ps1 -OutputPath .\ports.csv`.

1. PowerShell checks the parameters. A port outside 1 to 65535 in `-AdditionalPort` stops here.
2. The script sets `$ErrorActionPreference = 'Stop'` and strict mode, so an unexpected error ends the run instead of producing a partial report.
3. It confirms `Get-NetTCPConnection` exists. On Linux or macOS, this is where it stops, with a message saying so.
4. It reads all processes into a table keyed by process ID, then reads the listening sockets.
5. For each socket, `Get-Exposure` decides between `Loopback`, `AllInterfaces` and `SpecificAddress`. The port is then compared with `-AdditionalPort`, `$highRiskPorts` and `$windowsPorts`, in that order. Loopback wins over all three.
6. `ShouldProcess` is asked about the file. With `-WhatIf` it says no and the file is skipped.
7. `Save-Report` checks the extension, the folder and whether the file exists, then writes it.
8. The rows go to the pipeline.

The other three follow the same path with a different middle.

### The snapshot

`Export-EndpointSnapshot.ps1` checks that the target folder exists and never creates it for you. It builds a name from `$env:COMPUTERNAME` and the time, such as `NESR_20261224-141839` on a PC called `NESR`, and asks `ShouldProcess` before anything else. With `-WhatIf`, the checks do not run at all.

It then goes through the `$checks` table, running each script with its own CSV path. Results collect in `$results`, and the Markdown builds up in `$overview` and `$details`. At the end it writes `snapshot.json` and `summary.md`, and returns one object with the folder, the totals and `FailedChecks`.

### When something goes wrong

| Situation | What you see |
| --- | --- |
| Bad `-OutputPath` on a `Get-*` script | An error and no rows. The file is written before the rows are returned |
| Report file already exists | An error, and the old file is kept. Add `-Force` to replace it |
| `Get-LocalGroupMember` fails | A warning, then `Get-MemberFromAdsi` takes over and `Source` reads `ADSI`. If that fails too, the script stops |
| `Get-LocalUser` fails | The admin report has a blank `Enabled` column and a warning. The profile report resolves names by SID, and mentions it only with `-Verbose` |
| A process ends between the two reads | `ProcessName` is `(exited)` |
| A profile's account no longer exists | `AccountName` is `(unresolved)` |
| One check fails inside the snapshot | A warning, the message in that check's `Error` field, and the rest still run |
| Two snapshots started in the same second | The second stops, because the folder already exists |

The snapshot does not set a failing exit code when a check fails. If you schedule it, test `FailedChecks` on the object it returns.

## Running it

From the `scripts` folder on Windows, in PowerShell 5.1:

```powershell
.\Get-LocalAdminAudit.ps1 | Format-Table Name, Status, Reason
New-Item -ItemType Directory -Force .\reports | Out-Null
.\Export-EndpointSnapshot.ps1 -OutputPath .\reports -WhatIf
.\Export-EndpointSnapshot.ps1 -OutputPath .\reports
```

`.gitignore` covers `reports/`, and also folders starting `NESR_`. A snapshot from a PC with another name has a different prefix, so keep those in `reports/`.

Elevation was not needed on the machine used for testing. If script execution is blocked, see the execution policy section in the [README](../README.md).

Look at the output before sending it anywhere. It contains account names, SIDs and profile paths.

## Testing it

Use Windows PowerShell 5.1 and import Pester by version. Windows comes with Pester 3.4.0, which uses an older syntax, and it stays installed beside the new one:

```powershell
$PSVersionTable.PSVersion
Get-Module Pester -ListAvailable | Select-Object Version, ModuleBase
Import-Module Pester -RequiredVersion 6.3.0
Invoke-Pester .\tests
```

Run that from the repo root. If 3.4.0 was already loaded in the window, open a new one. The README has the install command. There are three groups in `tests/EndpointHygiene.Tests.ps1`:

- "Source rules" parses each script. It checks for ASCII text, complete help, and calls only to commands on a fixed read-only list.
- "Checks against synthetic data" loads `tests/Fixtures.ps1`. Its functions share names with the Windows cmdlets, and PowerShell picks a function over a cmdlet, so the scripts read invented data without knowing it.
- "Live run on Windows" reads the real machine and checks only the shape of the result. Skip it with `-ExcludeTagFilter Live`.

## Extending it safely

**To flag another port**, use `-AdditionalPort` for one run. For a permanent change, edit `$highRiskPorts` in `Get-OpenPortsSummary.ps1`.

**To accept a known admin**, pass `-ExpectedAccount`. Editing the script to hard-code a name puts internal account names into source control.

**To add a check:**

1. Copy the smallest script, `Get-FirewallPosture.ps1`, and keep `Save-Report` exactly as it is.
2. Return a `Status` and a `Reason` on every row. The snapshot counts and lists rows by those two columns.
3. Add an entry to `$checks` in `Export-EndpointSnapshot.ps1`, with `Id`, `Title`, `Script`, `Arguments` and `Item`. `Item` is the script block that names a row in `summary.md`.
4. Add a fake for the new data source to `tests/Fixtures.ps1`, then write tests against it.
5. Update the numbers the suite expects: four copies of `Save-Report`, the list of snapshot files, and the flagged and review totals.
6. Run `tests/New-ExampleOutput.ps1` and read the diff in `examples/`.

A new command will fail the "calls only commands on the read-only list" test until you add it to `$allowed`. Treat that as the moment to ask whether it only reads. That test sees PowerShell commands, not .NET method calls, so check those by eye.

Keep the scripts to ASCII. Windows PowerShell 5.1 can misread other characters in a file saved without a byte order mark.

## Limits

The checks are narrow on purpose:

- Admin groups are not expanded. A flagged domain group could hold two people or two hundred.
- The firewall check reads profile defaults and ignores individual rules.
- The port check covers TCP only, and does not know whether the firewall blocks a port.
- Entra ID administrator roles appear as `S-1-12-1-...` SIDs and are flagged until you list them.
- Reports are not redacted.

### What has been tested, and what has not

The full suite of 52 tests passed on one physical Windows 11 Home PC, in Windows PowerShell 5.1, without elevation, with Pester 6.3.0. On Linux with PowerShell 7.5.4, the 46 synthetic tests passed.

These have not been tried:

- PowerShell 7 on Windows. The Linux run covers the logic, not the real Windows commands under version 7.
- Windows 10 and Windows Server.
- Machines joined to a domain or to Entra ID, including any with firewall settings from Group Policy.
- An elevated session.
- A real Administrators group containing a deleted account. The ADSI route was tested by forcing the normal command to fail, and it returned the same members.
- A non-English Windows install. The SID lookup is meant for that case, but nobody has run it there.
