#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0.0' }

BeforeDiscovery {
    $scriptFiles = Get-ChildItem -Path (Join-Path $PSScriptRoot '../scripts') -Filter '*.ps1' |
        ForEach-Object { @{ Name = $_.Name; Path = $_.FullName } }
    $onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
}

BeforeAll {
    $scripts = (Resolve-Path (Join-Path $PSScriptRoot '../scripts')).Path
    $savedName = $env:COMPUTERNAME
}

Describe 'Source rules: <Name>' -ForEach $scriptFiles {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref] $tokens, [ref] $parseErrors)
    }

    It 'parses, and is plain ASCII so Windows PowerShell 5.1 reads it correctly' {
        $parseErrors | Should -BeNullOrEmpty
        [IO.File]::ReadAllText($Path) | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'calls only commands on the read-only list' {
        $allowed = 'Get-Command', 'Get-LocalGroupMember', 'Get-LocalUser', 'Get-NetFirewallProfile', 'Get-NetTCPConnection',
            'Get-Process', 'Get-CimInstance', 'Get-ItemProperty', 'Get-Date', 'ConvertTo-Json', 'ConvertTo-Csv', 'New-Object',
            'Where-Object', 'ForEach-Object', 'Sort-Object', 'Measure-Object', 'Join-Path', 'Set-StrictMode',
            'Write-Warning', 'Write-Verbose'
        $functions = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true).Name
        $calls = $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.CommandAst] }, $true)
        $names = $calls | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ } | Sort-Object -Unique
        $names | Where-Object { $_ -notin $allowed -and $_ -notin $functions } | Should -BeNullOrEmpty

        # A call with no literal name is allowed only where the snapshot script runs its sibling scripts.
        $dynamic = @($calls | Where-Object { -not $_.GetCommandName() })
        $dynamic.Count | Should -Be ([int] ($Name -eq 'Export-EndpointSnapshot.ps1'))
    }

    It 'supports -WhatIf and documents every parameter' {
        $command = Get-Command $Path
        $command.Parameters.Keys | Should -Contain 'WhatIf'
        $command.Parameters.Keys | Should -Contain 'OutputPath'
        $help = $ast.GetHelpContent()
        $help.Synopsis | Should -Not -BeNullOrEmpty
        $help.Examples.Count | Should -BeGreaterThan 0
        foreach ($parameter in $ast.ParamBlock.Parameters.Name.VariablePath.UserPath) {
            $help.Parameters.Keys | Should -Contain $parameter.ToUpperInvariant()
        }
    }
}

Describe 'Checks against synthetic data' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'Fixtures.ps1')
    }

    AfterAll {
        # The live tests below need the real name back.
        $env:COMPUTERNAME = $savedName
    }

    Context 'Get-LocalAdminAudit' {
        It 'accepts default members and flags the rest' {
            $rows = @(& "$scripts/Get-LocalAdminAudit.ps1")
            $rows.Count | Should -Be 4
            ($rows | Where-Object Status -EQ 'Flagged').Name | Should -Be 'LAB-WS01\LocalUserA', 'CONTOSO-LAB\Workstation Admins'
        }

        It 'reports whether a local account is enabled' {
            $rows = @(& "$scripts/Get-LocalAdminAudit.ps1")
            $rows.Enabled | Should -Be 'False', 'True', '', ''
        }

        It 'accepts names and SIDs given in ExpectedAccount' {
            $rows = @(& "$scripts/Get-LocalAdminAudit.ps1" -ExpectedAccount 'LocalUserA', "$domainSid-1120")
            $rows | Where-Object Status -EQ 'Flagged' | Should -BeNullOrEmpty
        }

        It 'does not let a bare name match a domain account' {
            $rows = @(& "$scripts/Get-LocalAdminAudit.ps1" -ExpectedAccount 'Workstation Admins')
            ($rows | Where-Object Name -EQ 'CONTOSO-LAB\Workstation Admins').Status | Should -Be 'Flagged'
        }

        It 'flags a domain Administrator (RID 500) and an unresolved SID' {
            function Get-LocalGroupMember {
                [pscustomobject]@{ Name = 'CONTOSO-LAB\Administrator'; ObjectClass = 'User'; SID = "$domainSid-500" }
                [pscustomobject]@{ Name = "$domainSid-1999"; ObjectClass = 'User'; SID = "$domainSid-1999" }
            }
            $rows = @(& "$scripts/Get-LocalAdminAudit.ps1")
            $rows.Status | Should -Be 'Flagged', 'Flagged'
            $rows[1].Reason | Should -Match 'does not resolve'
        }
    }

    Context 'Get-FirewallPosture' {
        It 'flags a profile that is off or allows inbound by default' {
            $rows = @(& "$scripts/Get-FirewallPosture.ps1")
            $rows.Profile | Should -Be 'Domain', 'Private', 'Public'
            $rows.Status | Should -Be 'OK', 'Flagged', 'Flagged'
        }

        It 'asks for review when a setting is NotConfigured' {
            function Get-NetFirewallProfile {
                [pscustomobject]@{ Name = 'Domain'; Enabled = 'True'; DefaultInboundAction = 'NotConfigured'; DefaultOutboundAction = 'Allow'; LogBlocked = 'False' }
            }
            (& "$scripts/Get-FirewallPosture.ps1").Status | Should -Be 'Review'
        }
    }

    Context 'Get-OpenPortsSummary' {
        BeforeAll {
            $rows = @(& "$scripts/Get-OpenPortsSummary.ps1")
        }

        It 'flags high-risk ports only when they are open beyond loopback' {
            ($rows | Where-Object Status -EQ 'Flagged').LocalPort | Should -Be 1883, 3389
            ($rows | Where-Object LocalPort -EQ 5432).Status | Should -Be 'OK', 'OK'
        }

        It 'marks standard Windows ports for review' {
            ($rows | Where-Object LocalPort -EQ 445).Status | Should -Be 'Review'
        }

        It 'maps processes and copes with one that has exited' {
            ($rows | Where-Object LocalPort -EQ 1883).ProcessName | Should -Be 'mosquitto'
            ($rows | Where-Object LocalPort -EQ 8080).ProcessName | Should -Be '(exited)'
        }

        It 'flags ports given in AdditionalPort' {
            $extra = @(& "$scripts/Get-OpenPortsSummary.ps1" -AdditionalPort 8080)
            ($extra | Where-Object LocalPort -EQ 8080).Status | Should -Be 'Flagged'
        }

        It 'classifies <Address> as <Expected>' -ForEach @(
            @{ Address = '127.0.0.53'; Expected = 'Loopback' }
            @{ Address = '::ffff:127.0.0.1'; Expected = 'Loopback' }
            @{ Address = 'fe80::1%12'; Expected = 'SpecificAddress' }
            @{ Address = '::'; Expected = 'AllInterfaces' }
        ) {
            function Get-NetTCPConnection { [pscustomobject]@{ LocalAddress = $Address; LocalPort = 23; OwningProcess = 4 } }
            (& "$scripts/Get-OpenPortsSummary.ps1").Exposure | Should -Be $Expected
        }
    }

    Context 'Get-StaleProfilesReport' {
        It 'skips system profiles and prefers the registry time' {
            $rows = @(& "$scripts/Get-StaleProfilesReport.ps1")
            $rows.Count | Should -Be 4
            $stale = $rows | Where-Object Status -EQ 'Flagged'
            $stale.AccountName | Should -Be 'LAB-WS01\LocalUserB'
            $stale.DaysInactive | Should -Be 200
            $stale.LastUseSource | Should -Be 'ProfileList'
        }

        It 'falls back to Win32_UserProfile, and asks for review with no date at all' {
            $rows = @(& "$scripts/Get-StaleProfilesReport.ps1")
            ($rows | Where-Object LocalPath -Like '*LabUserC').LastUseSource | Should -Be 'Win32_UserProfile'
            ($rows | Where-Object LocalPath -Like '*LabUserD').Status | Should -Be 'Review'
        }

        It 'flags on the threshold day and not one day before it' {
            (& "$scripts/Get-StaleProfilesReport.ps1" -InactiveDays 30 | Where-Object LocalPath -Like '*LabUserC').Status | Should -Be 'Flagged'
            (& "$scripts/Get-StaleProfilesReport.ps1" -InactiveDays 31 | Where-Object LocalPath -Like '*LabUserC').Status | Should -Be 'OK'
        }

        It 'never marks a loaded profile stale' {
            function Get-CimInstance { [pscustomobject]@{ SID = "$labSid-1001"; LocalPath = 'D:\Profiles\A'; Special = $false; Loaded = $true; LastUseTime = $fixedNow.AddDays(-400) } }
            (& "$scripts/Get-StaleProfilesReport.ps1").Status | Should -Be 'OK'
        }
    }

    Context 'Report files' {
        It 'writes <Script> rows to CSV and JSON' -ForEach @(
            @{ Script = 'Get-LocalAdminAudit.ps1' }
            @{ Script = 'Get-FirewallPosture.ps1' }
            @{ Script = 'Get-OpenPortsSummary.ps1' }
            @{ Script = 'Get-StaleProfilesReport.ps1' }
        ) {
            $csv = Join-Path $TestDrive "$Script.csv"
            $json = Join-Path $TestDrive "$Script.json"
            $rows = @(& "$scripts/$Script" -OutputPath $csv)
            $null = & "$scripts/$Script" -OutputPath $json
            @(Import-Csv -LiteralPath $csv).Count | Should -Be $rows.Count
            $parsed = Get-Content -Raw -LiteralPath $json | ConvertFrom-Json
            @($parsed).Count | Should -Be $rows.Count
            @($parsed)[0].PSObject.Properties.Name | Should -Be $rows[0].PSObject.Properties.Name
        }

        It 'writes nothing with -WhatIf' {
            $file = Join-Path $TestDrive 'whatif.csv'
            $null = & "$scripts/Get-FirewallPosture.ps1" -OutputPath $file -WhatIf
            Test-Path -LiteralPath $file | Should -BeFalse
        }

        It 'refuses to replace a file unless -Force is given' {
            $file = Join-Path $TestDrive 'exists.csv'
            Set-Content -LiteralPath $file -Value 'keep'
            { & "$scripts/Get-FirewallPosture.ps1" -OutputPath $file } | Should -Throw '*already exists*'
            Get-Content -LiteralPath $file | Should -Be 'keep'
            $null = & "$scripts/Get-FirewallPosture.ps1" -OutputPath $file -Force
            @(Import-Csv -LiteralPath $file).Count | Should -Be 3
        }

        It 'rejects other file types' {
            { & "$scripts/Get-FirewallPosture.ps1" -OutputPath (Join-Path $TestDrive 'a.txt') } | Should -Throw '*csv or .json*'
        }

        It 'writes a header row or an empty JSON array when there are no results' {
            function Get-NetTCPConnection { }
            $csv = Join-Path $TestDrive 'empty.csv'
            $json = Join-Path $TestDrive 'empty.json'
            $null = & "$scripts/Get-OpenPortsSummary.ps1" -OutputPath $csv
            $null = & "$scripts/Get-OpenPortsSummary.ps1" -OutputPath $json
            Get-Content -LiteralPath $csv | Should -Match '^"ComputerName","LocalAddress"'
            (Get-Content -Raw -LiteralPath $json) -replace '\s' | Should -Be '[]'
        }

        It 'keeps Save-Report identical in the four Get scripts' {
            $copies = Get-ChildItem -Path $scripts -Filter 'Get-*.ps1' | ForEach-Object {
                $tree = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref] $null, [ref] $null)
                $tree.Find({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'Save-Report' }, $true).Extent.Text
            }
            @($copies).Count | Should -Be 4
            @($copies | Sort-Object -Unique).Count | Should -Be 1
        }
    }

    Context 'Export-EndpointSnapshot' {
        It 'writes the bundle and counts the findings' {
            $result = & "$scripts/Export-EndpointSnapshot.ps1" -OutputPath $TestDrive
            Split-Path -Leaf $result.Folder | Should -Match '^LAB-WS01_\d{8}-\d{6}$'
            (Get-ChildItem -LiteralPath $result.Folder).Name | Sort-Object |
                Should -Be 'firewall.csv', 'local-admins.csv', 'open-ports.csv', 'snapshot.json', 'stale-profiles.csv', 'summary.md'
            $result.Flagged | Should -Be 7
            $result.Review | Should -Be 2
            $result.FailedChecks | Should -Be 0
            $json = Get-Content -Raw -LiteralPath (Join-Path $result.Folder 'snapshot.json') | ConvertFrom-Json
            @($json.Checks.'local-admins'.Rows).Count | Should -Be 4
            @($json.Checks.'open-ports'.Rows)[0].LocalPort | Should -Be 445
        }

        It 'records a failed check and still runs the others' {
            function Get-NetFirewallProfile { throw 'synthetic failure' }
            $folder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'partial')).FullName
            $result = & "$scripts/Export-EndpointSnapshot.ps1" -OutputPath $folder -WarningAction SilentlyContinue
            $result.FailedChecks | Should -Be 1
            $result.Flagged | Should -Be 5
            $json = Get-Content -Raw -LiteralPath (Join-Path $result.Folder 'snapshot.json') | ConvertFrom-Json
            $json.Checks.firewall.Error | Should -Match 'synthetic failure'
        }

        It 'creates nothing with -WhatIf' {
            $folder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'dry')).FullName
            & "$scripts/Export-EndpointSnapshot.ps1" -OutputPath $folder -WhatIf | Should -BeNullOrEmpty
            Get-ChildItem -LiteralPath $folder | Should -BeNullOrEmpty
        }
    }
}

# These read the real machine. They check shape only and print no account names.
Describe 'Live run on Windows' -Tag 'Live' -Skip:(-not $onWindows) {
    It 'reads the Administrators group' {
        @(& "$scripts/Get-LocalAdminAudit.ps1" -WarningAction SilentlyContinue).Count | Should -BeGreaterThan 0
    }

    It 'gets the same members through the ADSI fallback' {
        $direct = @(& "$scripts/Get-LocalAdminAudit.ps1" -WarningAction SilentlyContinue).SID | Sort-Object
        function Get-LocalGroupMember { throw 'forced fallback' }
        $fallback = @(& "$scripts/Get-LocalAdminAudit.ps1" -WarningAction SilentlyContinue)
        $fallback[0].Source | Should -Be 'ADSI'
        (($fallback.SID | Sort-Object) -join ',') -eq ($direct -join ',') | Should -BeTrue
    }

    It 'reads three firewall profiles' {
        @(& "$scripts/Get-FirewallPosture.ps1").Profile | Sort-Object | Should -Be 'Domain', 'Private', 'Public'
    }

    It 'reads listening ports' {
        @(& "$scripts/Get-OpenPortsSummary.ps1").Count | Should -BeGreaterThan 0
    }

    It 'finds the profile that is loaded now' {
        @(& "$scripts/Get-StaleProfilesReport.ps1" | Where-Object Loaded).Count | Should -BeGreaterThan 0
    }

    It 'exports a snapshot with no failed checks' {
        (& "$scripts/Export-EndpointSnapshot.ps1" -OutputPath $TestDrive -WarningAction SilentlyContinue).FailedChecks | Should -Be 0
    }
}
