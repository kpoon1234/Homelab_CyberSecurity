# Segmented Cybersecurity Home Lab

A six-VM lab on VirtualBox for practising both attack and defense: an OPNsense firewall
splits the lab into corporate, attacker and isolated vulnerable networks, with an Active
Directory domain, a hardened Linux server, Kali Linux and Metasploitable 2.
Every phase is documented step by step, with the commands used, the expected output and
screenshots as evidence.

**Highlights**

- 3 isolated networks with firewall rules that are verified by scans and firewall logs
- Active Directory domain `homelab.local`: 24 users created from CSV with PowerShell,
  password and lockout policy, advanced audit logging (incl. process command lines, Event 4688)
- Hardened Ubuntu server: key-only SSH, no root login, host firewall allow-list
- 3 known CVEs exploited manually and with Metasploit, plus 4 web attacks on DVWA,
  each written up with root cause and remediation

## Architecture

```mermaid
flowchart TB
    internet((Internet))
    subgraph host["Ubuntu 26.04 host - VirtualBox 7.2"]
        fw["FW01 - OPNsense 26.7<br/>router / firewall"]
        subgraph corp["LAN_CORP 10.10.10.0/24"]
            dc["DC01 - Windows Server 2022<br/>AD DS + DNS - .10"]
            ws["WS01 - Windows 11<br/>domain member - DHCP"]
            srv["SRV01 - Ubuntu 24.04<br/>hardened server - .20"]
        end
        subgraph attack["LAN_ATTACK 10.10.20.0/24"]
            kali["KALI01 - Kali Linux 2026.3<br/>attacker - .10"]
        end
        subgraph vuln["LAN_VULN 10.10.30.0/24 - no internet"]
            msf["VULN01 - Metasploitable 2<br/>target - .10"]
        end
    end
    internet ---|VirtualBox NAT| fw
    fw --- corp
    fw --- attack
    fw --- vuln
```

### Lab inventory

| VM | OS | Role | Network | IP |
|---|---|---|---|---|
| FW01 | OPNsense 26.7 | Router, firewall, DHCP, DNS, NTP | NAT (WAN) + all three LANs | `.1` in each LAN |
| DC01 | Windows Server 2022 (Evaluation) | Domain controller, DNS | LAN_CORP | 10.10.10.10 |
| WS01 | Windows 11 Enterprise (Evaluation) | Domain-joined workstation | LAN_CORP | DHCP |
| SRV01 | Ubuntu Server 24.04 LTS | Hardened Linux server | LAN_CORP | 10.10.10.20 |
| KALI01 | Kali Linux 2026.3 | Attacker | LAN_ATTACK | 10.10.20.10 |
| VULN01 | Metasploitable 2 | Intentionally vulnerable target | LAN_VULN | 10.10.30.10 |

### Network and firewall policy

| From → To | Rule | Why |
|---|---|---|
| LAN_CORP → anywhere | Allow | Normal office network with internet access |
| LAN_ATTACK → LAN_VULN, LAN_CORP | Allow | Attack practice now; Active Directory attacks later |
| LAN_ATTACK → FW01 itself (except DNS) | Block + log | The firewall is managed from LAN_CORP only |
| LAN_ATTACK → internet | Allow (can be switched off) | Tool updates |
| LAN_VULN → anywhere | **Block + log** | The vulnerable target can never reach the internet or the lab |

Defense in depth: SRV01 also runs its own `ufw` firewall and only allows SSH from
LAN_CORP, even though FW01 allows LAN_ATTACK → LAN_CORP.

## Build phases

| Phase | What was built | Documentation |
|---|---|---|
| 0. Preparation | Host setup, VirtualBox and KVM fix, verified installation media | [EN](docs/00-preparation.md) · [TH](docs/00-preparation.th.md) |
| 1. Network and firewall | OPNsense, 3 segmented networks, DHCP, firewall rules, verification tests | [EN](docs/01-network.md) · [TH](docs/01-network.th.md) |
| 2. Active Directory | Domain `homelab.local`, OUs, users from CSV, GPOs, audit policy, domain-joined Windows 11 | [EN](docs/02-active-directory.md) · [TH](docs/02-active-directory.th.md) |
| 3. Linux server and target | Hardened Ubuntu server, lab-wide time source, isolated Metasploitable 2 | [EN](docs/03-targets.md) · [TH](docs/03-targets.th.md) |
| 4. Attacks and write-ups | Static IP for Kali, three-step Nmap reconnaissance, exploitation of VULN01 and DVWA | [EN](docs/04-attacks.md) · [TH](docs/04-attacks.th.md), write-ups below |
| 5. Documentation | This README, final review for sensitive data | this page |

## Attack write-ups

All attacks were run from KALI01 against VULN01 inside the isolated lab. The raw Nmap
output of the reconnaissance is in [`writeups/`](writeups/): host discovery, all TCP
ports, and service versions.

| # | Target | Vulnerability | Result | Write-up |
|---|---|---|---|---|
| 01 | vsftpd 2.3.4 (FTP) | Backdoor in source code, CVE-2011-2523 | Root shell (manual + Metasploit) | [01-vsftpd-backdoor](writeups/01-vsftpd-backdoor.md) |
| 02 | Samba 3.0.20 (SMB) | `username map script` command injection, CVE-2007-2447 | Root command execution (manual), root shell (Metasploit) | [02-samba-usermap](writeups/02-samba-usermap.md) |
| 03 | distccd (TCP/3632) | Unauthenticated command execution, CVE-2004-2687 | Shell as `daemon` (Nmap NSE + Metasploit) | [03-distcc-exec](writeups/03-distcc-exec.md) |
| 04 | DVWA web app | SQL injection, OS command injection, reflected and stored XSS | Password hashes, commands as `www-data`, script execution | [04-dvwa-web](writeups/04-dvwa-web.md) |

Write-ups 01–03 follow the same structure: target, reconnaissance, vulnerability,
exploitation, detection (blue team), root cause and remediation. Write-up 04 covers each
web attack with its cause and remediation.

**Key finding:** every reverse shell from VULN01 failed, while bind shells worked. The
reason was the lab's own egress rule (LAN_VULN → anywhere: block): the target could never
call back to the attacker. This shows how egress filtering stops the callback that most
reverse shells and real malware depend on.

## Skills demonstrated

- **Networking:** network segmentation, firewall rule design and ordering, DHCP and DNS,
  NAT, traffic verification with Nmap and firewall logs
- **Windows / Active Directory:** AD DS, DNS, OUs and groups, Group Policy, password and
  lockout policy, advanced audit policy, Windows Security event analysis (4625 failed logons, 4688 process creation)
- **Linux:** Ubuntu Server administration, SSH hardening, `ufw`, NTP with systemd-timesyncd
- **Offensive security:** reconnaissance, service exploitation with Metasploit and by hand,
  bind vs reverse shells, OWASP Top 10 web attacks
- **Automation:** PowerShell user provisioning from CSV
- **Virtualization:** VirtualBox and `VBoxManage`, internal networks, snapshots
- **Documentation:** reproducible step-by-step guides in English and Thai

## Challenges and solutions

| Problem | Cause | Solution |
|---|---|---|
| VirtualBox VMs would not start (`VERR_VMX_IN_VMX_ROOT_MODE`) | Since Linux 6.12, KVM takes VT-x as soon as its module loads | `options kvm enable_virt_at_load=0` in `/etc/modprobe.d/` |
| No VirtualBox package for Ubuntu 26.04 in Oracle's repository | No `resolute` build published yet | Installed `virtualbox` from Ubuntu's own repository |
| Unofficial Metasploitable download on SourceForge | Anyone can create a SourceForge project | Checked the publisher and verified the SHA1 checksum |
| Kali got no IP address on LAN_ATTACK | OPNsense 26.7 uses Dnsmasq for DHCP; the console did not create a range for that interface | Added a DHCP range per interface |
| Port showed `filtered` with no blocking rule | FW01 silently drops packets to closed ports | Confirmed with the firewall log; `filtered` does not always mean a rule |
| Domain controller had no time source | The forest root PDC emulator had no upstream NTP server | Pointed DC01 to FW01 as NTP source |
| Every reverse shell to Kali failed | LAN_VULN egress rule blocks all outbound traffic | Used bind shells; documented as a defense lesson |

More problems and fixes are listed at the end of each phase document.

## Security and ethics

- All attacks target only machines inside this lab. Nothing outside the lab was scanned
  or attacked.
- Vulnerable machines are connected only to an isolated VirtualBox internal network
  (no NAT, bridged or host-only adapter) and are blocked from the internet by FW01.
- Windows is used only in Microsoft's free evaluation editions.
- The repository contains no real passwords, keys or VM images. The user list in
  [`scripts/users-sample.csv`](scripts/users-sample.csv) uses fictional names and has no passwords.

## Roadmap

- [ ] SIEM: Wazuh on SRV01, collecting Windows Security, `sshd` and `ufw` logs
- [ ] Kerberos auditing (Events 4768, 4769) and an Active Directory attack lab
- [ ] Detection engineering: write and test detection rules for the attacks in this repo
- [ ] Repeat the DVWA attacks at Medium and High security

## Repository structure

```
Homelab_CyberSecurity/
├── docs/          # Step-by-step guide for each phase (English + Thai)
├── scripts/       # PowerShell user provisioning and sample CSV
├── writeups/      # Attack write-ups
└── screenshots/   # Evidence referenced by the docs and write-ups
```

## Host

- Ubuntu 26.04 LTS, Linux kernel 7.0
- VirtualBox 7.2
- 32 GB RAM, all six VMs can run at the same time
