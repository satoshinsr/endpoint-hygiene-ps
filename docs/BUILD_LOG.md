# Build log

## 2026-12-24: first release

### Decisions

- `Flagged` and `Review` are separate. SMB on port 445 is open on most Windows machines, so flagging it every time would teach people to ignore the column.
- Each `Get-*` script carries its own copy of `Save-Report`. A shared module would be tidier, but then the scripts could not be copied to a machine one at a time.
- The snapshot script has no option to email or upload its output.
- No profile sizes in the stale profile report. Measuring them means walking every user's folder, which is slow and needs elevation.

### What was tested

| Where | What ran | Result |
| --- | --- | --- |
| PowerShell 7.5.4 on Linux, Pester 5.7.1 | Full suite, invented data | 46 passed, 6 live tests skipped |
| Windows PowerShell 5.1.26100 on Windows 11 Home, not elevated, Pester 5.7.1 | Full suite | 51 passed, 1 failed (explained below) |
| Same Windows machine | The 6 live tests alone | 6 passed |
| Windows PowerShell 5.1.26100 on Windows 11 Home, Pester 6.3.0 | Full suite, after that fix | 52 passed |
| PSScriptAnalyzer 1.24.0 | `scripts/`, default rules plus 5.1 and 7.0 compatibility rules | No findings |

### Problems found by testing

- `Get-Help` showed nothing for any script. A `#Requires` line directly above the help block stops PowerShell recognising it. A blank line between them fixed it.
- The Windows failure was in the test file. The invented computer name `LAB-WS01` was still set when the live tests started, so the ADSI lookup went to a machine that does not exist. The name is now restored first.

### Not tested

- PowerShell 7 on Windows
- Windows Server, domain-joined and Entra ID joined machines
- An Administrators group containing a deleted account. The ADSI fallback was tested by forcing `Get-LocalGroupMember` to fail, and it returned the same members.
