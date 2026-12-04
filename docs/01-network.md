# Phase 1: Network and Firewall (OPNsense)

**English** | [ภาษาไทย](01-network.th.md)

## Goal

Split the lab into three isolated subnets and put one firewall (FW01, OPNsense) in the
middle, so that every packet between subnets, and every packet to the internet, passes
through rules that I control and can log.

- **LAN_CORP**: the "company" network (domain controller, workstation, Linux server)
- **LAN_ATTACK**: the attacker network (Kali)
- **LAN_VULN**: intentionally vulnerable targets. They must **never** reach the internet.

## Topology

```mermaid
flowchart TD
    NET["Internet"] --- HOST["Ubuntu host"]
    HOST --- NAT["VirtualBox NAT<br/>gateway 10.0.2.2"]
    NAT ---|"WAN em0<br/>10.0.2.15 (DHCP)"| FW["FW01 - OPNsense 26.7"]
    FW ---|"em1 10.10.10.1"| CORP["LAN_CORP 10.10.10.0/24<br/>DC01 .10, SRV01 .20, WS01 (DHCP)"]
    FW ---|"em2 10.10.20.1"| ATT["LAN_ATTACK 10.10.20.0/24<br/>KALI01"]
    FW ---|"em3 10.10.30.1"| VULN["LAN_VULN 10.10.30.0/24<br/>VULN01 .10 (static, no internet)"]
```

### IP plan

| Network | Subnet | FW01 interface | Gateway | DHCP range | Internet |
|---|---|---|---|---|---|
| WAN | 10.0.2.0/24 (VirtualBox NAT) | `em0` | 10.0.2.2 | from VirtualBox | Yes |
| LAN_CORP | 10.10.10.0/24 | `em1` (LAN) | 10.10.10.1 | .100 – .200 | Yes |
| LAN_ATTACK | 10.10.20.0/24 | `em2` (OPT1) | 10.10.20.1 | .100 – .200 | Yes (can be switched off) |
| LAN_VULN | 10.10.30.0/24 | `em3` (OPT2) | 10.10.30.1 | none (static only) | **No** |

Static addresses are kept outside the DHCP ranges (for example DC01 `.10`, SRV01 `.20`),
so they never collide with leased addresses.

### Why two NATs?

Traffic from a lab VM to the internet is translated twice:

1. FW01 translates `10.10.x.x` to its WAN address `10.0.2.15`.
2. VirtualBox NAT translates `10.0.2.15` to the host's address.

This is normal for a VirtualBox lab. A side effect is useful: no machine on my home
network can reach the lab VMs directly.

## 1. VirtualBox setup

### VirtualBox network modes used

| Mode | Own internet access? | Used for |
|---|---|---|
| NAT | Yes, through VirtualBox | FW01 NIC1 (WAN) only |
| Internal Network (`intnet`) | No, only through FW01 | Every other VM |
| Bridged / Host-only | – | **Not used** |

Each Internal Network works like a separate virtual switch. A VM on `LAN_VULN` cannot see
a VM on `LAN_CORP` unless FW01 routes and allows the traffic.

> **Safety rule:** vulnerable VMs are only ever attached to the `LAN_VULN` internal
> network. With a NAT adapter they would get their own path to the internet and the
> firewall rules would not apply to them at all.

### FW01 VM

```bash
VBoxManage createvm --name FW01 --ostype FreeBSD_64 --register
VBoxManage modifyvm FW01 --cpus 1 --memory 1024 \
  --nic1 nat \
  --nic2 intnet --intnet2 LAN_CORP \
  --nic3 intnet --intnet3 LAN_ATTACK \
  --nic4 intnet --intnet4 LAN_VULN
VBoxManage createmedium disk --filename ~/Lab/VMs/FW01/FW01.vdi --size 16384 --variant Standard
VBoxManage storagectl FW01 --name SATA --add sata --controller IntelAhci
VBoxManage storageattach FW01 --storagectl SATA --port 0 --device 0 --type hdd \
  --medium ~/Lab/VMs/FW01/FW01.vdi
VBoxManage storageattach FW01 --storagectl SATA --port 1 --device 0 --type dvddrive \
  --medium ~/Lab/ISO/OPNsense-26.7-dvd-amd64.iso
```

The NICs are Intel 82540EM, so FreeBSD names them `em0` to `em3` in NIC order.

### KALI01 (imported early as a test client)

The OPNsense web GUI is only reachable from LAN_CORP, and the host cannot reach an
Internal Network. I needed a VM with a browser inside the lab, so I imported the
prebuilt Kali VM now instead of in Phase 4.

```bash
cd ~/Lab/VMs
7z x ~/Lab/ISO/kali-linux-2026.3-virtualbox-amd64.7z
VBoxManage registervm ~/Lab/VMs/kali-linux-2026.3-virtualbox-amd64/kali-linux-2026.3-virtualbox-amd64.vbox
VBoxManage modifyvm kali-linux-2026.3-virtualbox-amd64 --name KALI01
VBoxManage modifyvm KALI01 --cpus 2 --memory 4096 --nic1 intnet --intnet1 LAN_CORP
```

The prebuilt VM ships with a NAT adapter. I changed it to an Internal Network so that
Kali has **no** direct path to the internet and all its traffic goes through FW01.
The default `kali` password was changed on first login.

Kali was moved between networks to test each subnet, without restarting the VM:

```bash
VBoxManage controlvm KALI01 setlinkstate1 off       # unplug the cable
VBoxManage controlvm KALI01 nic1 intnet LAN_ATTACK  # move to another switch
VBoxManage controlvm KALI01 setlinkstate1 on        # plug in again -> Kali asks for a new DHCP lease
```

After testing, KALI01 stays on `LAN_ATTACK`.

## 2. OPNsense installation (console)

1. Boot from the ISO, log in as `installer` / `opnsense` (installer account of the live ISO only).
2. Choose **Install (UFS)**. UFS uses less RAM than ZFS, which matters with 1 GB.
3. Select disk `ada0` (the 16 GB virtual disk) and confirm the "Last Chance" warning.
4. Set a new root password, finish, power off and remove the ISO:

   ```bash
   VBoxManage storageattach FW01 --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
   ```

5. Boot from disk and log in as `root`.

### Interface assignment (console option 1)

OPNsense's default is LAN = `em0` and WAN = `em1`, which is the opposite of this lab,
so the assignment was done manually:

| Question | Answer |
|---|---|
| Configure LAGGs / VLANs | No |
| WAN | `em0` |
| LAN | `em1` |
| Optional 1 | `em2` |
| Optional 2 | `em3` |

Proof that WAN is correct: `em0` received `10.0.2.15` by DHCP, an address only the
VirtualBox NAT hands out.

### Interface IPs (console option 2)

| Interface | IPv4 | IPv6 | DHCP server |
|---|---|---|---|
| LAN (`em1`) | 10.10.10.1/24 | none | Yes |
| OPT1 (`em2`) | 10.10.20.1/24 | none | Yes |
| OPT2 (`em3`) | 10.10.30.1/24 | none | **No** |

- The LAN interfaces use **static** addresses: FW01 is the gateway, and the gateway
  address must never change.
- "Configure IPv4 via DHCP?" asks whether FW01 should be a DHCP **client** on that
  interface. "Enable the DHCP server?" asks whether FW01 should **hand out** addresses.
  Only WAN is a DHCP client.
- The web GUI stays on HTTPS so the root password is never sent in clear text.

Check from the console: option 7 (Ping host) to `8.8.8.8` and `google.com` both worked.

## 3. Web GUI setup (from KALI01 on LAN_CORP)

1. Open `https://10.10.10.1`. Before accepting the self-signed certificate, compare its
   SHA-256 fingerprint with the one printed on the FW01 console. They matched, so there
   was no man-in-the-middle.
2. **Setup wizard:** hostname `FW01`, domain left as `internal`, DNS servers empty
   (the built-in Unbound resolver resolves names itself), WAN type DHCP with
   "Block RFC1918 private networks" and "Block bogon networks" kept on.
   - The domain is not `homelab.local` on purpose: DC01 will own that domain in Phase 2.
3. **Interface descriptions** (Interfaces → [name] → Description) so rules are readable:
   LAN = `LAN_CORP`, OPT1 = `LAN_ATTACK`, OPT2 = `LAN_VULN`.
4. **Timezone** (System → Settings → General): `Asia/Bangkok`, so firewall logs match
   local time.
5. **Web GUI listen interface** (System → Settings → Administration → Listen
   Interfaces): `LAN_CORP` only. This is a second layer behind the firewall rules.

### DHCP (Dnsmasq)

In OPNsense 26.7 the DHCP service is **Dnsmasq DNS & DHCP**
(Services → Dnsmasq DNS & DHCP → DHCP ranges). Final ranges:

| Interface | Start | End |
|---|---|---|
| LAN_CORP | 10.10.10.100 | 10.10.10.200 |
| LAN_ATTACK | 10.10.20.100 | 10.10.20.200 |

LAN_VULN has no range on purpose. Every host there has a known static address, so an
unknown address in that subnet is an immediate warning sign.

## 4. Firewall rules

Two things to know about OPNsense rules:

1. Rules on an interface filter traffic **entering** FW01 from that network.
   The rules on LAN_ATTACK decide what Kali is allowed to send.
2. Rules are read **top to bottom, first match wins**. Traffic that matches nothing is
   blocked (default deny).

### LAN_CORP

Default rules kept: anti-lockout (web GUI access) and "allow LAN to any".
LAN_CORP can therefore reach the internet and also LAN_ATTACK and LAN_VULN.

This was a deliberate choice: it keeps the lab simple, and SRV01 (the future log server)
can reach the other subnets. A stricter, more realistic option would block
LAN_CORP → LAN_VULN and LAN_CORP → LAN_ATTACK.

### LAN_ATTACK

| # | Action | Protocol | Source | Destination | Port | Log | Description |
|---|---|---|---|---|---|---|---|
| 1 | Pass | TCP/UDP | LAN_ATTACK net | This Firewall | 53 (DNS) | | Allow DNS to FW01 |
| 2 | Block | any | LAN_ATTACK net | This Firewall | any | Yes | Block access to FW01 (GUI, SSH) |
| 3 | Pass | any | LAN_ATTACK net | LAN_VULN net | any | | ATTACK to VULN |
| 4 | Pass | any | LAN_ATTACK net | LAN_CORP net | any | | ATTACK to CORP (AD attack lab) |
| 5 | Pass | any | LAN_ATTACK net | any | any | | ATTACK to internet |

![LAN_ATTACK rules](../screenshots/phase1-fw-rules-lan-attack.webp)

- **Rule 1 before rule 2:** Kali gets FW01 (`10.10.20.1`) as its DNS server from DHCP.
  Without rule 1, rule 2 would also block DNS.
- **Rule 2 uses "This Firewall"**, not a single IP. FW01 listens on all of its addresses
  (`10.10.10.1`, `10.10.20.1`, `10.10.30.1`), and blocking only `10.10.20.1` would let
  Kali reach the GUI through `10.10.10.1`.
- **Rules 3–5 are separate on purpose.** Disabling rule 5 cuts LAN_ATTACK off from the
  internet while Kali can still reach the targets through rules 3 and 4.
- DHCP needs no rule. OPNsense adds DHCP rules automatically when the DHCP server is
  enabled on an interface.
- **Block, not Reject.** Block drops packets silently, so a scanner learns nothing and
  slows down. Reject would answer and confirm that something is there.

### LAN_VULN

| Action | Protocol | Source | Destination | Log | Description |
|---|---|---|---|---|---|
| Block | any | LAN_VULN net | any | Yes | Block all from LAN_VULN (no internet) |

![LAN_VULN rules](../screenshots/phase1-fw-rules-lan-vuln.webp)

Default deny would already block this traffic. The explicit rule exists so that blocked
attempts are **logged**: a compromised target that tries to call home shows up in the
firewall log. It also documents the intent.

Kali can still attack VULN01: the firewall is **stateful**. Kali opens the connection
(allowed by LAN_ATTACK rule 3), FW01 remembers it and lets the replies back. VULN01
itself can never *start* a connection.

### Management interface isolation

The web GUI is reachable only from LAN_CORP, enforced by two layers (rule 2 above and
the listen-interface setting). Even if the GUI had an unknown vulnerability, an attacker
on LAN_ATTACK could not exploit it, because their packets never reach the service.

## 5. Verification

All tests were run from KALI01, moved between the three networks.

| Test | Kali on | Command | Expected | Result |
|---|---|---|---|---|
| DHCP | LAN_CORP | `ip -4 addr show eth0` | 10.10.10.1xx | ✅ 10.10.10.180 |
| Internet | LAN_CORP | `ping -c 3 8.8.8.8` | replies | ✅ |
| GUI reachable | LAN_CORP | `nmap -Pn -p 22,80,443 10.10.10.1` | 443 open | ✅ 80, 443 open |
| DHCP | LAN_ATTACK | `ip -4 addr show eth0` | 10.10.20.1xx | ✅ 10.10.20.180 (after fix, see below) |
| Internet + DNS | LAN_ATTACK | `ping -c 3 8.8.8.8`, `ping -c 3 google.com` | replies | ✅ |
| GUI blocked | LAN_ATTACK | `nmap -Pn -p 22,80,443 10.10.20.1 10.10.10.1` | all filtered | ✅ |
| No gateway | LAN_VULN (static 10.10.30.50) | `ping -c 3 10.10.30.1` | 100% loss | ✅ |
| **No internet** | LAN_VULN | `ping -c 3 8.8.8.8` | 100% loss | ✅ |

`-Pn` skips nmap's host discovery ping, because FW01 does not answer ping from LAN_ATTACK.

### Web GUI: open from LAN_CORP, filtered from LAN_ATTACK

![nmap from LAN_CORP](../screenshots/phase1-test-corp-nmap-open.webp)

![nmap from LAN_ATTACK](../screenshots/phase1-test-attack-nmap-filtered.webp)

How nmap labels a port:

| Reply to nmap's SYN | State | Meaning |
|---|---|---|
| SYN-ACK | open | a service is listening |
| RST | closed | the packet arrived, nothing is listening |
| nothing | filtered | the packet was dropped on the way |

### LAN_VULN has no internet

![ping from LAN_VULN](../screenshots/phase1-test-vuln-no-internet.webp)

### Firewall logs prove that the rules did the blocking

nmap alone cannot tell *why* a port is filtered. The firewall log can: every blocked
packet is listed with the rule that matched.

![Blocked: LAN_ATTACK to FW01](../screenshots/phase1-log-attack-blocked-to-fw01.webp)

![Blocked: LAN_VULN to anywhere](../screenshots/phase1-log-vuln-blocked.webp)

## 6. Problems and fixes

| Problem | Cause | Fix / lesson |
|---|---|---|
| Kali on LAN_ATTACK got no IP (`nmcli` stuck at "getting IP configuration") | In OPNsense 26.7 DHCP is Dnsmasq. Answering "yes" to the DHCP question on the console did not create a DHCP range for OPT1. | Added the range in Services → Dnsmasq DNS & DHCP → DHCP ranges. Lesson: check the DHCP config of every interface, not only LAN. |
| LAN_CORP DHCP range was 10.10.10.41 – 10.10.10.245, not the planned .100 – .200 | Range created during console setup with different values than planned (exact reason not confirmed) | Edited the range to .100 – .200 so documentation and reality match, and space stays free for static hosts. |
| Port 22 showed `filtered` from LAN_CORP, where no rule blocks it | Most likely OPNsense's default `net.inet.tcp.blackhole` setting: FW01 silently drops packets to closed ports instead of answering RST | Lesson: `filtered` does not always mean a firewall rule. Confirm with the firewall log (no block entry for port 22 from LAN_CORP). |
| Setup-wizard pages differed from older guides (no time-server or LAN page) | The 26.7 wizard is shorter | Timezone set afterwards in System → Settings → General. |

## 7. Next steps

- Phase 2: build DC01 and WS01 on LAN_CORP.
- KALI01 stays on LAN_ATTACK. A static address (`10.10.20.10`) is set in Phase 4.
- Apply the pending OPNsense minor update (26.7.x) and take a VM snapshot of FW01.
