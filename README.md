# endpoint-hygiene-ps

Five PowerShell scripts that answer routine questions about a Windows machine: who is a local admin, is the firewall on, what is listening, and which user profiles are no longer used. They report and stop there. None of them changes a setting, account, rule or profile.

| Script | What it reports | What it flags |
| --- | --- | --- |
| `Get-LocalAdminAudit.ps1` | Members of the local Administrators group | Anyone other than the built-in Administrator, Domain Admins and accounts you list |
| `Get-FirewallPosture.ps1` | Domain, Private and Public firewall profiles | A profile that is off or allows inbound by default |
| `Get-OpenPortsSummary.ps1` | Listening TCP ports and the process behind each | High-risk ports open beyond loopback |
| `Get-StaleProfilesReport.ps1` | User profiles and when they were last used | Profiles unused for `-InactiveDays` (default 90) |
| `Export-EndpointSnapshot.ps1` | All four, in one timestamped folder | The same, listed in a Markdown summary |

## Running them

You need Windows PowerShell 5.1 or PowerShell 7, on Windows 10, Windows 11, or Windows Server 2016 or later. There are no modules to install.

```powershell
git clone https://github.com/satoshinsr/endpoint-hygiene-ps.git
cd endpoint-hygiene-ps\scripts

.\Get-LocalAdminAudit.ps1 | Format-Table Name, Status, Reason
.\Get-OpenPortsSummary.ps1 | Where-Object Status -ne 'OK'
.\Get-StaleProfilesReport.ps1 -InactiveDays 180 -OutputPath .\profiles.csv
.\Export-EndpointSnapshot.ps1 -OutputPath . -ExpectedAccount 'CONTOSO-LAB\Workstation Admins'
```

`Get-Help .\Get-LocalAdminAudit.ps1 -Full` lists the parameters.

## Shared conventions

Every row has a `Status`. `OK` means the check found nothing to raise, `Flagged` means someone should look at it, and `Review` means the script cannot decide for you. The `Reason` column says why.

The `Get-*` scripts return objects and write nothing unless you pass `-OutputPath`, whose extension chooses `.csv` or `.json`. An existing file is left alone unless you add `-Force`. `Export-EndpointSnapshot.ps1` takes a folder instead. That folder must already exist, or the script stops with `OutputPath must be an existing folder`.

Inside it, the snapshot gets its own folder, named `<COMPUTER>_<yyyyMMdd-HHmmss>`. The first part is the name of the PC. On one called `NESR` you get `NESR_20261224-141839`.

`-WhatIf` works on all five and stops the report file being written. The `Get-*` scripts still read and return their rows. The snapshot script only names the folder it would create:

```powershell
New-Item -ItemType Directory -Force .\reports | Out-Null
.\Export-EndpointSnapshot.ps1 -OutputPath .\reports -WhatIf
.\Export-EndpointSnapshot.ps1 -OutputPath .\reports
```

## Execution policy

If Windows refuses to run the scripts, check the policy with `Get-ExecutionPolicy -List`. To allow them in the current window only:

```powershell
Set-ExecutionPolicy -Scope Process -ExecutionPolicy RemoteSigned
```

Files from a downloaded zip also carry a web mark that `RemoteSigned` blocks. Read the scripts, then run `Unblock-File .\*.ps1`. A policy set by Group Policy overrides both steps, so on a managed machine ask whoever owns it. The scripts are not signed.

## What they do not touch

The scripts only query the machine they run on. They contain no Microsoft Graph, Entra ID, Exchange or Intune calls, ask for no credentials, and load no cloud modules. Querying a Microsoft 365 tenant needs its administrator to consent to specific permissions, and that is a separate decision from checking a workstation, so tenant checks are out of scope here.

Windows may contact a domain controller when it turns a domain SID into a name.

## Reading the results

- An open port is not necessarily a reachable one. The port script does not evaluate firewall rules.
- The firewall script checks profile defaults. A profile can pass and still have a rule that allows too much.
- A stale profile is a prompt to ask the owner. Files in it may still matter.
- Entra ID joined machines have extra administrators that appear as `S-1-12-1-...` SIDs. They are flagged until you list them in `-ExpectedAccount`.

Reports contain the computer name, account names, SIDs, profile paths and process names. Treat them as internal. `.gitignore` keeps them out of this repo.

## Examples and tests

[`examples/LAB-WS01_20260115-093000/`](examples/LAB-WS01_20260115-093000/summary.md) is a full snapshot made from invented data. `tests/New-ExampleOutput.ps1` regenerates it.

The tests need Pester 5 or newer. Windows ships with 3.4.0, which can't run them. Install 6.3.0 once:

```powershell
Install-Module Pester -RequiredVersion 6.3.0 -Scope CurrentUser -SkipPublisherCheck
```

Then, from the repository root in a new Windows PowerShell 5.1 window:

```powershell
Import-Module Pester -RequiredVersion 6.3.0
Invoke-Pester .\tests
```

Naming the version stops PowerShell from picking up 3.4.0 by mistake.

There are 52 tests. 46 use invented data and run on any OS. The other 6 read the machine they run on, change nothing, and are skipped outside Windows. To leave them out, add `-ExcludeTagFilter Live`.

The scripts have run on real Windows 11 under Windows PowerShell 5.1. On PowerShell 7 they have been tested only on Linux with invented data, not on Windows. Domain-joined, Entra ID joined and Windows Server machines have not been tested.

The [field guide](docs/FIELD_GUIDE.md) walks through the whole repo: design, runtime behaviour, failures and how to extend it. [How it works](docs/HOW_IT_WORKS.md) covers the data sources and their limits. [The build log](docs/BUILD_LOG.md) records decisions and test runs.

## Licence

MIT. See [LICENSE](LICENSE).
