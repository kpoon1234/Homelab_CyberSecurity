# Phase 3: Linux server and vulnerable target

**English** | [ภาษาไทย](03-targets.th.md)

## Goal

Add the last two machines of the lab:

- **SRV01**: an Ubuntu Server on LAN_CORP, hardened like a real server
  (SSH keys only, no root login, host firewall). Later it becomes the log server (Wazuh).
- **VULN01**: Metasploitable 2, an intentionally vulnerable Linux, on LAN_VULN only.
  It is the target for the attacks in phase 4.

Then prove from Kali that the firewall design works: Kali can reach the target,
but cannot reach SSH on SRV01.

## Design

| VM | OS | Network | IP | vCPU / RAM | Disk |
|---|---|---|---|---|---|
| SRV01 | Ubuntu Server 24.04.3 LTS | LAN_CORP | `10.10.10.20` (static) | 2 / 2 GB | 25 GB dynamic, LVM |
| VULN01 | Metasploitable 2 (Ubuntu 8.04) | LAN_VULN **only** | `10.10.30.10` (static) | 1 / 1 GB | 8 GB (existing VMDK) |

Ubuntu 24.04 is used instead of 26.04 because Wazuh and most SIEM tools support the
older LTS release better.

### Who can reach what

```mermaid
flowchart LR
    WS01["WS01<br/>10.10.10.x"] -- "SSH (key only)" --> SRV01["SRV01<br/>10.10.10.20"]
    KALI["KALI01<br/>10.10.20.x"] -- "any" --> VULN01["VULN01<br/>10.10.30.10"]
    KALI -. "SSH blocked by ufw" .-> SRV01
    VULN01 -. "everything blocked by FW01" .-> NET(("Internet / other LANs"))
```

| From → To | Result | Enforced by |
|---|---|---|
| WS01 → SRV01 SSH | Allowed, key only | ufw on SRV01 + sshd settings |
| KALI01 → SRV01 SSH | **Blocked** | ufw on SRV01 (FW01 allows LAN_ATTACK → LAN_CORP) |
| KALI01 → VULN01 | Allowed | FW01 rule LAN_ATTACK → LAN_VULN |
| VULN01 → anywhere | **Blocked** | FW01 rule on LAN_VULN (block + log) |

## 1. VirtualBox setup

### SRV01

```bash
VBoxManage createvm --name SRV01 --ostype Ubuntu_64 --register
VBoxManage modifyvm SRV01 --cpus 2 --memory 2048 --vram 16 --graphicscontroller vmsvga \
  --nic1 intnet --intnet1 LAN_CORP --cableconnected1 on
VBoxManage createmedium disk --filename ~/Lab/VMs/SRV01/SRV01.vdi --size 25600 --variant Standard
VBoxManage storagectl SRV01 --name SATA --add sata --controller IntelAhci
VBoxManage storageattach SRV01 --storagectl SATA --port 0 --device 0 --type hdd \
  --medium ~/Lab/VMs/SRV01/SRV01.vdi
VBoxManage storageattach SRV01 --storagectl SATA --port 1 --device 0 --type dvddrive \
  --medium ~/Lab/ISO/ubuntu-24.04.3-live-server-amd64.iso
```

### VULN01

Metasploitable 2 comes as a VMware VM in a zip
(from the official `metasploitable` project on SourceForge, see phase 0).
Only the disk (`.vmdk`) is needed; VirtualBox can use it directly.

```bash
VBoxManage createvm --name VULN01 --ostype Ubuntu --register
VBoxManage modifyvm VULN01 --nic1 intnet --intnet1 LAN_VULN --cableconnected1 on \
  --nic2 none --nic3 none --nic4 none
VBoxManage modifyvm VULN01 --cpus 1 --memory 1024 --vram 16 --graphicscontroller vboxvga \
  --clipboard-mode disabled --drag-and-drop disabled
unzip -j -q ~/Lab/ISO/metasploitable-linux-2.0.0.zip \
  'Metasploitable2-Linux/Metasploitable.vmdk' -d ~/Lab/VMs/VULN01/
VBoxManage storagectl VULN01 --name IDE --add ide --controller PIIX4
VBoxManage storageattach VULN01 --storagectl IDE --port 0 --device 0 --type hdd \
  --medium ~/Lab/VMs/VULN01/Metasploitable.vmdk
```

- OS type is **Ubuntu (32-bit)**: Metasploitable 2 is based on Ubuntu 8.04 i386.
- The disk is on an **IDE** controller, like the original VMware VM. The old kernel
  finds it there without changes.
- The network card is the default Intel PRO/1000 MT (`82540EM`), which the old kernel supports.

### Isolation check (all VMs)

Run after creating or changing any network card:

```bash
for v in FW01 KALI01 DC01 WS01 SRV01 VULN01; do printf '%-7s ' $v
  VBoxManage showvminfo $v --machinereadable | grep -E '^(nic[1-4]|intnet[1-4])=' | grep -v '"none"' | tr '\n' ' '; echo; done
VBoxManage showvminfo VULN01 --machinereadable | grep -E '^nic[1-4]=' | grep -qiE 'nat|bridged|hostonly' \
  && echo "VULN01 FAIL" || echo "VULN01 OK: no NAT/bridged/host-only"
```

Result:

```
FW01    nic1="nat" intnet2="LAN_CORP" nic2="intnet" intnet3="LAN_ATTACK" nic3="intnet" intnet4="LAN_VULN" nic4="intnet"
KALI01  intnet1="LAN_ATTACK" nic1="intnet"
DC01    intnet1="LAN_CORP" nic1="intnet"
WS01    intnet1="LAN_CORP" nic1="intnet"
SRV01   intnet1="LAN_CORP" nic1="intnet"
VULN01  intnet1="LAN_VULN" nic1="intnet"
VULN01 OK: no NAT/bridged/host-only
```

VULN01 also has no clipboard, no drag and drop and no shared folder.

## 2. SRV01: install Ubuntu Server

| Installer page | Choice |
|---|---|
| Language / keyboard | English / English (US) |
| Type of install | Ubuntu Server (not minimized) |
| Network | `enp0s3` → Edit IPv4 → Manual (see below) |
| Storage | Use an entire disk, **Set up this disk as an LVM group**, no LUKS encryption |
| Profile | Server name `srv01`, user `labadmin` |
| Ubuntu Pro | Skip |
| SSH | **Install OpenSSH server** |
| Featured snaps | None |

Static IP during install:

| Field | Value |
|---|---|
| Subnet | `10.10.10.0/24` |
| Address | `10.10.10.20` |
| Gateway | `10.10.10.1` (FW01) |
| Name servers | `10.10.10.10` (DC01) |
| Search domains | `homelab.local` |

DC01 is the DNS server so that SRV01 can resolve domain names such as `dc01.homelab.local`.
DC01 forwards other names to FW01.

Storage notes:

- **LVM** makes it easy to grow the root volume later (for example for Wazuh logs).
- **No LUKS**: an encrypted disk needs a passphrase at every boot. This VM holds no real data.
- The guided layout can give `ubuntu-lv` only part of the volume group. Check
  `ubuntu-lv` in the summary and set it to the maximum size. Here `/` ended up at 23 GB.
  If it is too small after install: `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`.

### Removing the ISO

At *Please remove the installation medium, then press ENTER*, eject the ISO on the host
before pressing Enter:

```bash
VBoxManage storageattach SRV01 --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
```

The boot order of a new VirtualBox VM is floppy → **DVD** → disk. With the ISO still in
the drive, the VM boots the installer again instead of the installed system.

## 3. SRV01: base configuration

### Network and DNS checks

```bash
ip -4 addr show enp0s3                                   # inet 10.10.10.20/24
ip route                                                 # default via 10.10.10.1
resolvectl status enp0s3 | grep -E 'DNS Servers|DNS Domain'   # 10.10.10.10, homelab.local
ping -c 3 dc01.homelab.local                             # DC01 answers for the domain
ping -c 3 ubuntu.com                                     # DC01 forwards to FW01, internet works
df -h /                                                  # 23G
```

### Time

SRV01 uses FW01 as its NTP server, the same source as DC01:

```bash
sudo timedatectl set-timezone Asia/Bangkok
sudo mkdir -p /etc/systemd/timesyncd.conf.d
printf '[Time]\nNTP=10.10.10.1\n' | sudo tee /etc/systemd/timesyncd.conf.d/lab.conf
sudo systemctl restart systemd-timesyncd
timedatectl timesync-status | grep -E 'Server|Packet count'
timedatectl | grep synchronized          # System clock synchronized: yes
```

### Updates

```bash
sudo apt update && sudo apt full-upgrade -y
[ -f /var/run/reboot-required ] && sudo reboot
```

## 4. Time source for the whole lab

While preparing SRV01, DC01 turned out to have no time source:

```
PS> w32tm /resync /force
The computer did not resync because no time data was available
```

DC01 is the first DC of the forest, so it is the **PDC emulator**: the top of the domain
time hierarchy. Domain members take their time from it, but by default it has no
upstream source. OPNsense runs an NTP server, so FW01 became the source:

```powershell
w32tm /stripchart /computer:10.10.10.1 /samples:3 /dataonly   # FW01 answers, offset about 0.9 s
w32tm /config /manualpeerlist:"10.10.10.1,0x8" /syncfromflags:manual /reliable:yes /update
Restart-Service w32time
# wait about a minute until "w32tm /query /peers" shows State: Active
w32tm /resync /force
w32tm /query /source                                          # 10.10.10.1,0x8
```

Time chain in the lab:

```
Internet → FW01 (OPNsense NTP) → DC01 (PDC emulator) → WS01 and other domain members
                               → SRV01 (systemd-timesyncd)
```

Correct time matters because Kerberos fails when clocks differ by more than 5 minutes,
and a SIEM orders events from different machines by their timestamps.

## 5. SRV01: hardening

Three layers, done in this order. Each one still protects the server if another fails
(defense in depth).

| Layer | Before | After | Stops |
|---|---|---|---|
| SSH keys | Password logon | Key logon; private key on WS01, protected by a passphrase | Password guessing |
| sshd settings | Any user, including root, with a password | `labadmin` only, keys only, 3 tries per connection | Brute force, direct root logon |
| ufw | Every host FW01 lets through can connect | SSH from `10.10.10.0/24` only, everything else dropped and logged | Kali on LAN_ATTACK |

### SSH key (on WS01)

WS01 is the admin workstation. The host cannot reach LAN_CORP, and an admin key does
not belong on the attacker machine (Kali).

As `HOMELAB\anan.srisuk`, in a normal (not elevated) terminal:

```powershell
ssh-keygen -t ed25519 -C "anan.srisuk@ws01"
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh labadmin@10.10.10.20 "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
ssh labadmin@10.10.10.20      # asks for the key passphrase, not the labadmin password
```

`sshd` ignores `authorized_keys` if other users can write to it, so the permissions
(`700` for `~/.ssh`, `600` for the file) are required.

### sshd settings (on SRV01)

Only after the key logon works:

```bash
sudo tee /etc/ssh/sshd_config.d/10-hardening.conf > /dev/null <<'EOF'
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
AllowUsers labadmin
MaxAuthTries 3
EOF
sudo sshd -t && sudo systemctl restart ssh
sudo sshd -T | grep -E '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication|allowusers|maxauthtries)'
```

- `sshd -t` checks the syntax first, so a typo does not stop the SSH service.
- `sshd -T` prints the settings that are really in use.
- The file name starts with `10-` on purpose. `sshd` reads `sshd_config.d/*.conf` in
  name order and **the first value wins**. Ubuntu can add `50-cloud-init.conf` with
  `PasswordAuthentication yes`; `10-hardening.conf` is read before it.

Test from WS01: `ssh -o PubkeyAuthentication=no labadmin@10.10.10.20` must fail with
`Permission denied (publickey).`

### ufw (on SRV01)

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from 10.10.10.0/24 to any port 22 proto tcp comment 'SSH from LAN_CORP'
sudo ufw logging on
sudo ufw enable
sudo ufw status verbose
```

The SSH session from WS01 stays connected when ufw is enabled, because WS01 is in
`10.10.10.0/24` and the allow rule exists before `ufw enable`.

FW01 allows LAN_ATTACK → LAN_CORP on purpose (for the AD attack lab later), so without
ufw Kali could reach SSH on SRV01.

![ufw status, blocked SSH from Kali in the ufw log, and the active sshd settings](../screenshots/phase3-srv01-ufw-sshd.webp)

## 6. VULN01: static IP

LAN_VULN has no DHCP. On the VULN01 console (`msfadmin` / `msfadmin`), edit
`/etc/network/interfaces` with `sudo nano`. Only the `eth0` part changes; the `lo`
(loopback) part stays:

```
auto eth0
iface eth0 inet static
    address 10.10.30.10
    netmask 255.255.255.0
    gateway 10.10.30.1
```

```bash
sudo /etc/init.d/networking restart
ifconfig eth0        # inet addr:10.10.30.10  Mask:255.255.255.0
route -n             # default gateway 10.10.30.1
```

**Why a gateway on a network without internet:** replies to Kali (`10.10.20.x`) must go
back through FW01. FW01 is stateful, so it lets replies to Kali's connections through,
but it blocks every connection that VULN01 starts itself.

Isolation check from VULN01 (both must fail, `100% packet loss`):

```bash
ping -c 3 10.10.30.1     # even FW01 itself is blocked
ping -c 3 8.8.8.8
```

The weak `msfadmin` password is kept on purpose: it is one of the vulnerabilities for phase 4.

## 7. Tests from Kali

| Test | Command | Result |
|---|---|---|
| Kali → VULN01 | `ping -c 3 10.10.30.10` | `0% packet loss`, `ttl=63` |
| Web apps on VULN01 | `curl -s http://10.10.30.10/ \| grep -oiE 'dvwa\|mutillidae\|phpmyadmin\|twiki\|webdav' \| sort -fu` | DVWA, Mutillidae, phpMyAdmin, TWiki, WebDAV |
| DVWA login | Firefox → `http://10.10.30.10/dvwa/` | Logged in as `admin` |
| Kali → SRV01 SSH | `nmap -Pn -p 22 10.10.10.20` | `22/tcp filtered` |

- `ttl=63`: Linux sends with TTL 64. One less means the packet crossed one router (FW01).
- `filtered`: no answer at all, the packet was dropped by a firewall.
  `-Pn` is needed because ufw also drops ping, so nmap would think the host is down.

![ping, curl and nmap from Kali](../screenshots/phase3-kali-reachability-tests.webp)

![DVWA on VULN01, opened from Kali](../screenshots/phase3-kali-dvwa-login.webp)

The same nmap scan is visible on SRV01 (see the ufw screenshot above):

```
[UFW BLOCK] IN=enp0s3 ... SRC=10.10.20.181 DST=10.10.10.20 ... PROTO=TCP SPT=45526 DPT=22 ... SYN
```

`SRC` is Kali, `DPT=22` is SSH and `SYN` is the first packet of a new TCP connection.
This kind of log is what Wazuh will collect later.

Notes for phase 4:

- DVWA starts at security level **high**. Change it under **DVWA Security** to practise Low and Medium.
- Some Mutillidae pages may show `Table 'metasploit.accounts' doesn't exist`, a known
  configuration issue in Metasploitable 2. To be fixed when Mutillidae is used.

## 8. Snapshots

Taken with the VMs powered off (disk only, no RAM state):

| VM | Snapshot | Contents |
|---|---|---|
| SRV01 | `clean-baseline` | Ubuntu 24.04, `10.10.10.20`, SSH keys only, ufw, NTP from FW01 |
| VULN01 | `clean-baseline` | Metasploitable 2, `10.10.30.10`, LAN_VULN only |
| KALI01 | `clean-baseline` | Kali 2026.3 on LAN_ATTACK (DHCP), timezone Asia/Bangkok |
| WS01 | `ssh-client-ready` | Guest Additions, clipboard, SSH key for SRV01 (after `domain-joined`) |

To reset a target after an attack (VM powered off):

```bash
VBoxManage snapshot VULN01 restore "clean-baseline"
```

## 9. Problems and fixes

| Problem | Cause | Fix / lesson |
|---|---|---|
| DC01: `w32tm /resync` → *no time data was available* | DC01 is the PDC emulator of the forest root and had no upstream time source | Use FW01 as NTP source: `w32tm /config /manualpeerlist:"10.10.10.1,0x8" /syncfromflags:manual /reliable:yes /update` |
| Same message again right after the fix | `resync` ran directly after `Restart-Service w32time`, before the service had contacted FW01 | Wait until `w32tm /query /peers` shows `State: Active`, then resync |
| SRV01: `System clock synchronized: no` | Default NTP server (`ntp.ubuntu.com`) not used successfully; exact cause not checked | `NTP=10.10.10.1` in `/etc/systemd/timesyncd.conf.d/lab.conf` |
| Eject ISO → `VERR_PDM_MEDIA_LOCKED` | The guest locks the DVD tray while the installer is still using it | Wait for the *remove the installation medium* prompt (or use `--forceunmount` at that point) |
| Risk of booting the installer again | Default boot order is floppy → DVD → disk | Remove the ISO before the reboot |
| WS01: black screen after resuming from saved state | Windows was running (CPU in the kernel address range, not stuck in UEFI like in phase 2); the display was off | Send input (key, Host+Del). `reset` only as a last resort |
| WS01: no copy and paste with the host | Guest Additions were never installed and clipboard mode was `disabled` | Install Guest Additions, `VBoxManage controlvm WS01 clipboard mode bidirectional` |
| WS01: Guest Additions setup → *You need administrator rights* | Double-click as a standard domain user; the installer exits without a UAC prompt | Right-click → **Run as administrator**, credentials `.\localadmin` |
| SRV01: no copy and paste on the console | Shared clipboard needs a graphical desktop in the guest; Ubuntu Server has only a text console | Work over SSH from WS01: host → WS01 clipboard → SSH session |
| Kali timestamps in `-0500` | Kali timezone was not Asia/Bangkok | `sudo timedatectl set-timezone Asia/Bangkok` |

## 10. Security notes

- **No secrets in the repo.** The `labadmin` password and the SSH key passphrase are only
  in a password manager. The private key stays on WS01.
- **VULN01 is isolated three ways:** only an internal network adapter (no NAT, bridged or
  host-only), a block-all rule on FW01, and no clipboard, drag and drop or shared folder.
- **Host firewall even inside a "trusted" LAN:** FW01 trusts LAN_ATTACK → LAN_CORP;
  ufw on SRV01 does not.
- **Default passwords on purpose:** `msfadmin/msfadmin` and DVWA `admin/password` are
  part of the target and must never be reachable from outside the lab.

## 11. Next steps

- Phase 4: static IP for Kali (`10.10.20.10`), `nmap -sV -sC` of LAN_VULN, exploit at least
  three services on VULN01 (vsftpd 2.3.4, Samba usermap_script, distcc), and DVWA
  (SQL injection, command injection, XSS), with a write-up for each.
- Later: SRV01 becomes the Wazuh server; collect the ufw, sshd and Windows Security logs.
