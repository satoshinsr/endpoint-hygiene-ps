# Endpoint snapshot: LAB-WS01

Collected 2026-01-15T09:30:00Z with PowerShell 7.5.4.

| Check | Rows | Flagged | Review |
| --- | --- | --- | --- |
| Local administrators | 4 | 2 | 0 |
| Firewall profiles | 3 | 2 | 0 |
| Listening TCP ports | 6 | 2 | 1 |
| User profiles | 4 | 1 | 1 |

## Local administrators

| Item | Status | Reason |
| --- | --- | --- |
| LAB-WS01\LocalUserA | Flagged | Not a default member and not listed in ExpectedAccount |
| CONTOSO-LAB\Workstation Admins | Flagged | Not a default member and not listed in ExpectedAccount |

## Firewall profiles

| Item | Status | Reason |
| --- | --- | --- |
| Private | Flagged | Inbound traffic is allowed by default |
| Public | Flagged | Profile is off |

## Listening TCP ports

| Item | Status | Reason |
| --- | --- | --- |
| 192.0.2.10 port 1883 (mosquitto) | Flagged | MQTT without TLS port open beyond loopback |
| 0.0.0.0 port 3389 (svchost) | Flagged | Remote Desktop port open beyond loopback |
| :: port 445 (System) | Review | Normal on Windows; confirm the firewall limits who can reach it |

## User profiles

| Item | Status | Reason |
| --- | --- | --- |
| LAB-WS01\LocalUserB at D:\Profiles\LocalUserB | Flagged | Not used for 200 days (threshold 90) |
| (unresolved) at D:\Profiles\LabUserD | Review | No last-use time recorded |
