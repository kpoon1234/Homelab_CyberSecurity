# Phase 2: Active Directory

**English** | [ภาษาไทย](02-active-directory.th.md)

## Goal

Build a small "company" Active Directory domain on LAN_CORP that looks like a real one:
a domain controller, a domain-joined Windows 11 workstation, departments with users and
groups, a password policy, and audit logging that a SOC analyst could use later.

- **DC01**: Windows Server 2022 domain controller and DNS server for `homelab.local`
- **WS01**: Windows 11 Enterprise workstation joined to the domain
- **Users**: 24 fictional employees in three departments, created from a CSV by a script
- **Logging**: logons, account changes and every new process (with its command line)

## Design

| Item | Value |
|---|---|
| Domain (DNS name) | `homelab.local` |
| NetBIOS name | `HOMELAB` |
| Forest / domain functional level | Windows Server 2016 (`Windows2016Domain`, highest for Server 2022) |
| Domain controller | DC01, `10.10.10.10` (static) |
| Workstation | WS01, DHCP on LAN_CORP, DNS `10.10.10.10` |

```mermaid
flowchart TD
    D["homelab.local"] --- DCOU["OU Domain Controllers<br/>DC01"]
    D --- IT["OU IT<br/>8 users + IT-Staff"]
    D --- HR["OU HR<br/>7 users + HR-Staff"]
    D --- FIN["OU Finance<br/>9 users + Finance-Staff"]
    D --- WKS["OU Workstations<br/>WS01"]
    D --- SRV["OU Servers<br/>(SRV01 later)"]
```

### What DC01 does

| Role | In this lab |
|---|---|
| Directory | Stores users, groups, computers and OUs (`NTDS.dit`) |
| Authentication | Kerberos KDC: checks passwords at logon and issues tickets |
| DNS | Answers for `homelab.local`, including the SRV records clients use to find the DC; forwards other names to FW01 |
| Group Policy | Pushes the password policy and audit settings to every domain computer |
| Time | Domain time source. Kerberos fails if clocks differ by more than 5 minutes |

DHCP and routing stay on FW01.

### Why `homelab.local`

`.local` is not a real internet top-level domain, so the name cannot clash with a real
site and is only known inside the lab. That is also why every domain member must use
DC01 as its DNS server: FW01 and public DNS do not know this zone.

Trade-off: Linux and macOS also use `.local` for mDNS. For a production domain Microsoft
recommends a subdomain of a domain you own (for example `ad.example.com`). For a lab,
`homelab.local` is fine and matches most AD training material.

## 1. VirtualBox setup

### DC01

```bash
VBoxManage createvm --name DC01 --ostype Windows2022_64 --register
VBoxManage modifyvm DC01 --cpus 2 --memory 4096 --vram 128 --firmware efi \
  --graphicscontroller vboxsvga --nic1 intnet --intnet1 LAN_CORP --cableconnected1 on
VBoxManage createmedium disk --filename ~/Lab/VMs/DC01/DC01.vdi --size 40960 --variant Standard
VBoxManage storagectl DC01 --name SATA --add sata --controller IntelAhci
VBoxManage storageattach DC01 --storagectl SATA --port 0 --device 0 --type hdd \
  --medium ~/Lab/VMs/DC01/DC01.vdi
VBoxManage storageattach DC01 --storagectl SATA --port 1 --device 0 --type dvddrive \
  --medium ~/Lab/ISO/SERVER_EVAL_x64FRE_en-us.iso
```

### WS01

Windows 11 needs TPM 2.0 and Secure Boot:

```bash
VBoxManage createvm --name WS01 --ostype Windows11_64 --register
VBoxManage modifyvm WS01 --cpus 2 --memory 4096 --vram 128 --firmware efi \
  --graphicscontroller vboxsvga --tpm-type 2.0 \
  --nic1 intnet --intnet1 LAN_CORP --cableconnected1 on
VBoxManage modifynvram WS01 inituefivarstore
VBoxManage modifynvram WS01 enrollmssignatures
VBoxManage modifynvram WS01 enrollorclpk
VBoxManage modifynvram WS01 secureboot --enable
VBoxManage createmedium disk --filename ~/Lab/VMs/WS01/WS01.vdi --size 65536 --variant Standard
VBoxManage storagectl WS01 --name SATA --add sata --controller IntelAhci
VBoxManage storageattach WS01 --storagectl SATA --port 0 --device 0 --type hdd \
  --medium ~/Lab/VMs/WS01/WS01.vdi
VBoxManage storageattach WS01 --storagectl SATA --port 1 --device 0 --type dvddrive \
  --medium ~/Lab/ISO/<Windows 11 Enterprise Evaluation ISO>.iso
```

The disk is 64 GB, not the 50 GB first planned: 64 GB is the Windows 11 minimum and
the installer checks it. The disk is dynamically allocated, so it still only uses
about 25–30 GB on the host.

### Guest Additions, clipboard and a read-only shared folder (DC01)

Needed to copy the user-creation script into DC01 instead of typing it.
The Guest Additions ISO comes from Ubuntu's `virtualbox-guest-additions-iso` package
(7.2.6, the same version as VirtualBox).

```bash
sudo apt install virtualbox-guest-additions-iso
VBoxManage storageattach DC01 --storagectl SATA --port 1 --device 0 --type dvddrive \
  --medium /usr/share/virtualbox/VBoxGuestAdditions.iso --forceunmount
# inside DC01: D:\VBoxWindowsAdditions.exe, then reboot
VBoxManage controlvm DC01 clipboard mode bidirectional
VBoxManage storageattach DC01 --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
# with DC01 powered off:
VBoxManage sharedfolder add DC01 --name scripts \
  --hostpath ~/Documents/Homelab_CyberSecurity/scripts --readonly --automount
```

- The shared folder is **read-only**: DC01 can read the scripts but cannot write to the host.
- Clipboard and shared folders are never enabled on vulnerable VMs (VULN01). They are a
  path from the VM to the host.

## 2. DC01: install and base configuration

1. Boot the ISO and install **Windows Server 2022 Standard Evaluation (Desktop Experience)**
   (Custom install, the 40 GB disk). Without "Desktop Experience" there is no GUI.
2. Set the local Administrator password (kept in a password manager, never in the repo).

Static IP, DNS, timezone, activation and name (PowerShell as Administrator):

```powershell
Set-NetIPInterface -InterfaceAlias Ethernet -Dhcp Disabled
New-NetIPAddress -InterfaceAlias Ethernet -IPAddress 10.10.10.10 -PrefixLength 24 -DefaultGateway 10.10.10.1
Set-DnsClientServerAddress -InterfaceAlias Ethernet -ServerAddresses 10.10.10.1
Set-TimeZone -Id "SE Asia Standard Time"
slmgr /ato
slmgr /dlv
Rename-Computer -NewName DC01 -Restart
```

- A DC needs a **static** address: every domain member finds it through DNS at that address.
- Before promotion DNS points to FW01, because DC01 has no DNS server yet.
- The evaluation edition must be **activated online within 10 days**, or it shuts down
  regularly. `slmgr /dlv` showed `License Status: Licensed` (180 days).
- The machine is renamed **before** promotion. Renaming a DC later is much harder.

Snapshot: `pre-adds`.

## 3. DC01: promote to domain controller

```powershell
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
Install-ADDSForest -DomainName homelab.local -DomainNetbiosName HOMELAB -InstallDns
```

- The first command only installs the role and tools (ADUC, GPMC, AD PowerShell module).
- The second creates a new forest, installs the DNS server and reboots.
- It asks for the **DSRM password** (Directory Services Restore Mode, used to repair AD).
  It is different from the Administrator password and is stored in a password manager.
- Expected warnings: "Windows NT 4.0 cryptography" and "a delegation for this DNS server
  cannot be created". The second one appears because `.local` has no parent zone. Both
  are normal for a new forest.
- After reboot the local Administrator becomes `HOMELAB\Administrator` (domain admin).

### DNS after promotion

DC01 must use itself for DNS, and forward everything outside `homelab.local` to FW01:

```powershell
Get-DnsClientServerAddress -InterfaceAlias Ethernet -AddressFamily IPv4   # expect 127.0.0.1
Set-DnsClientServerAddress -InterfaceAlias Ethernet -ServerAddresses 127.0.0.1
Get-DnsServerForwarder                                                     # expect 10.10.10.1
Set-DnsServerForwarder -IPAddress 10.10.10.1
```

```
WS01 --DNS query--> DC01 (10.10.10.10)
                      |- name in homelab.local -> DC01 answers itself
                      '- any other name        -> forwarder -> FW01 -> internet
```

### Checks

| Check | Command | Result |
|---|---|---|
| Domain | `Get-ADDomain \| Select DNSRoot, NetBIOSName, DomainMode` | `homelab.local`, `HOMELAB`, `Windows2016Domain` |
| DC | `Get-ADDomainController \| Select HostName, IPv4Address` | `DC01.homelab.local`, `10.10.10.10` |
| Services | `Get-Service ADWS, KDC, Netlogon, DNS` | all Running |
| DC locator record | `Resolve-DnsName -Type SRV _ldap._tcp.dc._msdcs.homelab.local` | `dc01.homelab.local`, port 389 (LDAP), A record `10.10.10.10` |

The SRV record is how every domain member finds a domain controller. If it is missing,
neither domain join nor domain logon works.

Snapshot: `adds-promoted`.

## 4. OUs, groups and users

Script: [`scripts/create-users.ps1`](../scripts/create-users.ps1),
data: [`scripts/users-sample.csv`](../scripts/users-sample.csv) (fictional names, **no passwords**).

| Created | Details |
|---|---|
| 5 OUs | IT, HR, Finance, Workstations, Servers (at the domain root, protected from accidental deletion) |
| 3 security groups | `IT-Staff`, `HR-Staff`, `Finance-Staff` (Global), each in its department OU |
| 24 users | IT 8, HR 7, Finance 9. Login name `first.last`, UPN `first.last@homelab.local` |

How the script works:

1. **Validates the whole CSV first** (columns, empty names, unknown departments, duplicate
   usernames) before it changes anything in AD.
2. **Asks for one initial password at run time** (`Read-Host -AsSecureString`, typed twice)
   and checks it against the domain password policy. The password is never stored in a file.
3. Creates OUs, then groups, then users, and adds each user to its department group.
4. Every user must **change the password at first logon** (`ChangePasswordAtLogon`).
5. **Idempotent**: objects that already exist are skipped, so it is safe to run again.
6. If creating a user fails half-way, it removes that half-created (disabled) account so
   the next run can create it cleanly.

Run on DC01 (copied from the read-only share first, so execution policy does not treat it
as a network script):

```powershell
New-Item -ItemType Directory C:\Lab\scripts -Force
Copy-Item \\VBoxSvr\scripts\* C:\Lab\scripts\
cd C:\Lab\scripts
.\create-users.ps1
```

![OUs and IT users in Active Directory Users and Computers](../screenshots/phase2-aduc-ous-users.webp)

## 5. Group Policy

| GPO | Linked to | Contains |
|---|---|---|
| Default Domain Policy | domain root | password and account lockout policy |
| `Lab - Audit Policy` (new) | domain root | advanced audit policy, command line in event 4688 |

- Password policy for domain accounts only works from a GPO linked at the **domain** level,
  so it stays in the Default Domain Policy.
- Audit settings are in their own GPO, so they can be changed or disabled without touching
  the password policy.
- Both are linked at the domain root, so they apply to DC01 (OU Domain Controllers
  inherits from the domain) and to every workstation and server.

![GPOs linked to homelab.local](../screenshots/phase2-gpmc-linked-gpos.webp)

### Password and lockout policy

Default Domain Policy → Computer Configuration → Policies → Windows Settings →
Security Settings → Account Policies:

| Setting | Value | Default | Why |
|---|---|---|---|
| Enforce password history | 24 | 24 | no reuse of recent passwords |
| Maximum password age | 365 days | 42 | no forced change during the 180-day evaluation |
| Minimum password age | 1 day | 1 | stops cycling back to an old password |
| Minimum password length | 12 | 7 | longer passwords resist guessing and cracking |
| Complexity requirements | Enabled | Enabled | |
| Account lockout threshold | 10 attempts | 0 (off) | stops brute force |
| Lockout duration / reset counter | 30 min / 30 min | – | values suggested by the editor |

The new length applies to passwords set **after** the change. Users created in step 4 still
log on with the initial password once, but their new password must be 12+ characters.

### Advanced audit policy and command-line logging

```powershell
New-GPO -Name "Lab - Audit Policy" -Comment "Advanced audit policy and command line in 4688" |
  New-GPLink -Target (Get-ADDomain).DistinguishedName
Set-GPRegistryValue -Name "Lab - Audit Policy" `
  -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit" `
  -ValueName "ProcessCreationIncludeCmdLine_Enabled" -Type DWord -Value 1
```

The registry value is the GUI setting *Administrative Templates → System → Audit Process
Creation → Include command line in process creation events*.

Advanced Audit Policy Configuration → Audit Policies (set in the GPO editor):

| Category | Subcategory | Success | Failure | Main events | Detects |
|---|---|---|---|---|---|
| Logon/Logoff | Logon | ✔ | ✔ | 4624 / 4625 | logons, failed logons, password guessing and spraying |
| Logon/Logoff | Logoff | ✔ | | 4634 | logoffs |
| Logon/Logoff | Account Lockout | | ✔ | 4625 (locked) | accounts locked by failed logons |
| Logon/Logoff | Special Logon | ✔ | | 4672 | logons with admin privileges |
| Account Management | User Account Management | ✔ | ✔ | 4720, 4722, 4724, 4738 | user created, enabled, password reset, changed |
| Account Management | Security Group Management | ✔ | ✔ | 4728, 4732, 4756 | members added to groups such as Domain Admins |
| Detailed Tracking | Process Creation | ✔ | | 4688 | every new process, with parent and command line |

Kerberos events (4768, 4769) are not enabled yet. They will be added for the AD attack
lab, where Kerberoasting shows up as 4769.

### Checks (DC01)

```powershell
gpupdate /force
Get-ADDefaultDomainPasswordPolicy | Select-Object MinPasswordLength, PasswordHistoryCount, MaxPasswordAge, LockoutThreshold, LockoutDuration
auditpol /get /subcategory:"Logon","Account Lockout","User Account Management","Security Group Management","Process Creation"
gpresult /r /scope computer
```

| Check | Result |
|---|---|
| Password policy | 12 / 24 / 365 days / 10 attempts / 30 min ✅ |
| `auditpol` | Logon, User Account Mgmt, Security Group Mgmt = Success and Failure; Account Lockout = Failure; Process Creation = Success ✅ |
| `gpresult` | Applied: Default Domain Controllers Policy, Default Domain Policy, Lab - Audit Policy ✅ |
| Command line in 4688 | `Process Command Line: "C:\Windows\system32\whoami.exe" /groups` ✅ |
| Failed logon 4625 | `runas /user:HOMELAB\anan.srisuk cmd` with a wrong password logged ✅ |

To find a 4688 event, search by time rather than by count. A DC starts many processes,
and the event can fall outside the newest 50:

```powershell
whoami /groups
Get-WinEvent -FilterHashtable @{LogName='Security'; Id=4688; StartTime=(Get-Date).AddMinutes(-5)} |
  Where-Object Message -match 'whoami' | Select-Object -First 1 | Format-List TimeCreated, Message
```

![Event 4688 with creator process and command line](../screenshots/phase2-event-4688-cmdline.webp)

Why the parent process and command line matter for detection:

| Situation | Parent → child | Normal? |
|---|---|---|
| Admin runs a command | `powershell.exe` → `whoami.exe` | yes |
| Word document with a malicious macro | `winword.exe` → `powershell.exe -enc ...` | **very suspicious** |
| Attacker exploring after a web shell | `w3wp.exe` → `whoami.exe` | **very suspicious** |

### Reading a failed logon (4625)

| Field | Value | Meaning |
|---|---|---|
| Logon Type | 2 | interactive (`runas` counts as interactive); 3 would be network |
| Account For Which Logon Failed | `anan.srisuk` | target account |
| Status | `0xC000006D` | bad user name or authentication information |
| Sub Status | `0xC000006A` | **the user exists, the password is wrong** |

| Sub Status | Meaning | Attack signal |
|---|---|---|
| `0xC000006A` | wrong password for an existing user | many accounts from one source in a short time = password spraying |
| `0xC0000064` | user does not exist | user-name guessing |
| `0xC0000234` | account locked out | lockout policy triggered |
| `0xC0000224` | password must be changed | new account that never logged on |

Snapshot: `gpo-configured`.

## 6. WS01: install and join the domain

### DNS for domain members (FW01)

WS01 gets its address from FW01's DHCP. It must also get **DC01** as its DNS server,
otherwise it cannot find `homelab.local`. In OPNsense:
Services → Dnsmasq DNS & DHCP → DHCP options → add:

| Field | Value |
|---|---|
| Type | Set |
| Option | `dns-server [6]` |
| Interface | `LAN_CORP` only |
| Value | `10.10.10.10` |

LAN_ATTACK keeps FW01 as its DNS server. Hosts with a static address (DC01, later SRV01)
set their DNS server themselves.

### Install Windows 11

1. Boot the ISO, **Install Windows 11**, custom install on the 64 GB disk.
2. In the setup screens choose **Set up for work or school**, then
   **Sign-in options → Domain join instead**. This does not join the domain yet. It skips
   the Microsoft account and creates a local account (`localadmin`) instead.
3. Privacy settings: all off.

### Join the domain

Terminal **(Admin)** on WS01:

```powershell
ipconfig /all                       # DNS Servers: 10.10.10.10
nltest /dsgetdc:homelab.local       # DC: \\DC01.homelab.local, Address: \\10.10.10.10
Set-TimeZone -Id "SE Asia Standard Time"
$cred = Get-Credential HOMELAB\Administrator
Add-Computer -DomainName homelab.local -NewName WS01 `
  -OUPath "OU=Workstations,DC=homelab,DC=local" -Credential $cred -Restart
```

`-NewName` and `-OUPath` rename the computer and place its account directly in the
Workstations OU, so no move is needed afterwards.

### First domain logon

Logon as `HOMELAB\anan.srisuk` with the initial password →
*"The user's password must be changed before signing in"* → new password (12+ characters,
from the new policy) → desktop. This message only appears when the initial password is
correct, so it also proves that the join and the account work.

Why force a change: the initial password is shared by all new users and known by the admin.
After the change, only the user knows their password.

Checks on WS01 as `HOMELAB\anan.srisuk` (normal, non-admin terminal):

| Check | Command | Result |
|---|---|---|
| Identity | `whoami` | `homelab\anan.srisuk` ✅ |
| Group membership | `whoami /groups \| findstr Staff` | `HOMELAB\IT-Staff` ✅ |
| User object and DC | `gpresult /r /scope user` | `CN=Anan Srisuk,OU=IT,DC=homelab,DC=local`, applied from `DC01.homelab.local`, OS `Member Workstation` ✅ |
| Privilege level | `gpresult /r /scope user` | `Medium Mandatory Level` (standard user, not admin) ✅ |

`Applied Group Policy Objects: N/A` in the **user** section is expected: both GPOs only
contain *Computer Configuration* settings, so they appear in the computer section
(`gpresult /r /scope computer`, run as admin), not the user section.

Snapshot (WS01): `domain-joined`.

## 7. Problems and fixes

| Problem | Cause | Fix / lesson |
|---|---|---|
| DC01: "No bootable option" dialog on first boot | "Press any key to boot from CD or DVD" lasts about 5 seconds and was missed; the empty disk was tried next | Reset the VM and press a key at the prompt |
| DC01: UEFI setup menu appeared instead of the installer | A key was pressed before the firmware had finished | Boot Manager → `UEFI VBOX CD-ROM`, then press a key at the prompt |
| SRV record output had no `Port` column | The console window was too narrow and the table was cut | `... \| Format-List` |
| Search for 4688 returned nothing, with no error | `-MaxEvents 50` only reads the newest 50 events; a DC creates many processes | Filter by `StartTime` instead of a count |
| WS01: `Add-Computer` → *Access is denied* | Terminal was not elevated. `localadmin` is filtered by UAC (unlike the built-in RID 500 Administrator on DC01) | Start → **Terminal (Admin)** |
| WS01: `Add-Computer` → *The user name or password is incorrect* | Domain admin credentials were not accepted (exact cause not confirmed) | Entered the credentials again with `Get-Credential`, then the join worked |
| WS01: black screen after starting from a snapshot | The VM stayed in UEFI firmware (no video mode set, CPU looping in firmware code); cause not confirmed | `VBoxManage controlvm WS01 reset`; Windows then booted normally |

## 8. Security notes

- **No secrets in the repo.** Administrator, DSRM, `localadmin` and the initial user
  password are only in a password manager. The CSV has no password column.
- **Shared initial password** is a common real-world weakness. It is reduced by forcing a
  change at first logon. Users that never log on keep it, which will be used later to
  practise and detect password spraying.
- **Built-in Administrator (RID 500)** gets a full admin token without UAC prompts
  (event 4688 shows `TokenElevationTypeDefault (1)`). In production, admins should use a
  separate named admin account.
- **Command-line logging can capture secrets** typed on a command line
  (for example `net user bob Passw0rd! /add`). The Security log is readable by admins only.

## 9. Next steps

- Phase 3: SRV01 (Ubuntu Server 24.04, `10.10.10.20`, OU Servers later) and VULN01
  (Metasploitable 2 on LAN_VULN only).
- Add Kerberos auditing (4768, 4769) before the AD attack lab.
- Check WS01 activation and expiry (`slmgr /dlv`, 90-day evaluation).
