# Phase 4: Reconnaissance and exploitation

**English** | [ภาษาไทย](04-attacks.th.md)

## Goal

Attack the vulnerable target VULN01 from KALI01 the way a real assessment starts:
find the host, find every open port, identify the services, then exploit the weakest ones.
Each exploit is documented in its own write-up with the root cause and the fix.

| Role | VM | Network | IP |
|---|---|---|---|
| Attacker | KALI01 | LAN_ATTACK | `10.10.20.10` (static) |
| Target | VULN01 (Metasploitable 2) | LAN_VULN | `10.10.30.10` |

## 1. KALI01: static IP

Until now Kali used DHCP (for example `10.10.20.181` in Phase 3). For the attacks it gets
a fixed address:

- Exploits that open a reverse shell need the attacker address (`LHOST`). It must not change.
- Firewall logs and target logs always show the same source, so every attack is easy to find.
- The address is outside the DHCP range (`.100` – `.200`), so it never collides with a lease.

On KALI01 (NetworkManager):

```bash
nmcli con show                       # connection name: "Wired connection 1"
sudo nmcli con mod "Wired connection 1" ipv4.method manual \
  ipv4.addresses 10.10.20.10/24 ipv4.gateway 10.10.20.1 ipv4.dns 10.10.20.1
sudo nmcli con up "Wired connection 1"
```

Check:

```bash
nmcli -f ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns con show "Wired connection 1"
```

```
ipv4.method:     manual
ipv4.addresses:  10.10.20.10/24
ipv4.gateway:    10.10.20.1
ipv4.dns:        10.10.20.1
```

The DNS server stays FW01 (`10.10.20.1`). LAN_ATTACK rule 1 allows DNS to the firewall
(see [01-network.md](01-network.md#lan_attack)).

## 2. Reconnaissance

All output files are saved in `~/lab-phase4/` on Kali and copied to the
[`writeups/`](../writeups/) folder of this repository.

```bash
mkdir -p ~/lab-phase4 && cd ~/lab-phase4
```

| Step | Command | Question it answers | Output |
|---|---|---|---|
| 1. Host discovery | `sudo nmap -sn 10.10.30.0/24 -oN recon-hostscan.txt` | Which hosts are alive? | [recon-hostscan.txt](../writeups/recon-hostscan.txt) |
| 2. All TCP ports | `sudo nmap -p- -T4 10.10.30.10 -oN recon-allports.txt` | Which ports are open? | [recon-allports.txt](../writeups/recon-allports.txt) |
| 3. Services | `sudo nmap -sV -sC -p <open ports> 10.10.30.10 -oN recon-services.txt` | Which software and version runs on each port? | [recon-services.txt](../writeups/recon-services.txt) |

Options used:

| Option | Meaning |
|---|---|
| `-sn` | Host discovery only, no port scan |
| `-p-` | All 65,535 TCP ports, not only the 1,000 most common |
| `-T4` | Faster timing; fine on a local lab network |
| `-sV` | Detect the service and its version |
| `-sC` | Run nmap's default scripts (for example anonymous FTP, SMB information) |
| `-oN` | Save the output as a text file |
| `sudo` | As root, nmap sends raw SYN packets (SYN scan) instead of full TCP connections |

Scanning in three steps keeps the slow scan (`-sV -sC`) small: it only runs on ports that
are already known to be open.

### Results

**Step 1:** 256 addresses scanned, **1 host up**: `10.10.30.10`. This matches the design:
LAN_VULN has no DHCP and only one known static host.

**Step 2:** **30 open TCP ports**, the rest closed. 26 are well-known services and 4 are
high ports (`35798`, `39243`, `45169`, `53288`). The high ports were not version-scanned in
this phase. They are probably RPC services that register through `rpcbind` on port 111,
but this was not confirmed.

**Step 3:** versions of the 26 known services. The most important findings:

| Port | Service and version | Why it matters | Covered in |
|---|---|---|---|
| 21 | vsftpd 2.3.4 | Version with a known backdoor | [Write-up 01](../writeups/01-vsftpd-backdoor.md) |
| 139, 445 | Samba 3.0.20-Debian | Version affected by CVE-2007-2447 | [Write-up 02](../writeups/02-samba-usermap.md) |
| 3632 | distccd v1 | Runs jobs from anyone on the network | [Write-up 03](../writeups/03-distcc-exec.md) |
| 80 | Apache 2.2.8 with DVWA and other web apps | Intentionally vulnerable web applications | [Write-up 04](../writeups/04-dvwa-web.md) |
| 1524 | `Metasploitable root shell` | nmap reports a root shell listening on this port | not covered |
| 6667, 6697 | UnrealIRCd | Old IRC server | not covered |
| 5900 | VNC (protocol 3.3) | Remote desktop protected only by a password | not covered |
| 8180 | Apache Tomcat 5.5 | Old application server | not covered |

The other services (Telnet, SMTP, rsh/rexec, NFS, MySQL, PostgreSQL, Java RMI and more) are
also old and exposed. They are outside the scope of this phase.

## 3. Exploitation

| # | Target | Result | Methods | Write-up |
|---|---|---|---|---|
| 01 | vsftpd 2.3.4 | Root shell | netcat by hand, Metasploit | [01-vsftpd-backdoor](../writeups/01-vsftpd-backdoor.md) |
| 02 | Samba 3.0.20 | Root command execution | `smbclient` by hand, Metasploit | [02-samba-usermap](../writeups/02-samba-usermap.md) |
| 03 | distccd | Commands as `daemon` (not root) | nmap NSE script, Metasploit | [03-distcc-exec](../writeups/03-distcc-exec.md) |
| 04 | DVWA (security level Low) | SQL injection, command injection, reflected and stored XSS | Firefox | [04-dvwa-web](../writeups/04-dvwa-web.md) |

DVWA starts at security level **high** (see Phase 3). It was set to **Low** under
**DVWA Security** before the web attacks.

### Main finding: reverse shells do not work from LAN_VULN

Every reverse payload failed, while every bind payload worked:

| Shell type | Who opens the connection | FW01 |
|---|---|---|
| Bind | KALI01 → VULN01 | Allowed (LAN_ATTACK → LAN_VULN) |
| Reverse | VULN01 → KALI01 | **Blocked** (LAN_VULN → any) |

The firewall design from Phase 1 decided which payloads could work. The details are in
[write-up 01](../writeups/01-vsftpd-backdoor.md#5-key-lesson--the-firewall-blocks-reverse-shells).

## 4. Problems and fixes

| Problem | Cause | Fix / lesson |
|---|---|---|
| The first service scan missed ports 53, 6697 and 8787 | The port list for `-sV -sC` was typed by hand | Compared it with `recon-allports.txt` and ran the scan again with all 26 ports. Lesson: build the list from the all-ports result, not from memory |
| Metasploit: *Exploit completed, but no session was created* | The default payloads are reverse shells, and LAN_VULN blocks all outbound traffic | Used bind payloads (`cmd/unix/bind_perl`, `cmd/unix/bind_netcat`) |
| Samba: the injected command did not run with `smbclient -U` | That way of sending the username did not reach the vulnerable code | Used the interactive `logon` command inside `smbclient` |
| Samba: modern `smbclient` does not use SMB1 | Metasploitable only speaks SMB1, which new clients turn off by default | `--option='client min protocol=NT1'` |
| Samba: a manual bind shell closed before `nc` could connect | The shell lives only as long as the short-lived Samba child process | Wrote the output of `id` to a file and downloaded it as proof |

## 5. Security notes

- Every scan and attack came from KALI01 and targeted only `10.10.30.0/24` inside the lab.
- VULN01 cannot reach the internet or the other LANs, so a compromised target cannot be
  used to attack anything else.
- After attacks, VULN01 can be reset to a clean state with the snapshot from Phase 3
  (VM powered off):

  ```bash
  VBoxManage snapshot VULN01 restore "clean-baseline"
  ```

## 6. Next steps

- Repeat the DVWA attacks at security levels Medium and High.
- Phase 5: documentation and publishing.
- Later: Wazuh on SRV01, and detection rules for the attacks in this phase.
