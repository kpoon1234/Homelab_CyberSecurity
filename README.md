# Homelab_CyberSecurity

A segmented home lab for practicing attack and defense: firewall, Active Directory,
Linux server, Kali Linux and intentionally vulnerable targets, running on VirtualBox
on an Ubuntu 26.04 host.

## Lab architecture

One OPNsense firewall (FW01) connects three isolated VirtualBox internal networks.
Details, firewall rules and test results: [docs/01-network.md](docs/01-network.md)
([ภาษาไทย](docs/01-network.th.md)).

| Network | Subnet | Internet | Purpose |
|---|---|---|---|
| LAN_CORP | 10.10.10.0/24 | Yes | Domain controller, workstation, Linux server |
| LAN_ATTACK | 10.10.20.0/24 | Yes (can be switched off) | Kali Linux |
| LAN_VULN | 10.10.30.0/24 | **No** | Intentionally vulnerable targets |

## Host
- Ubuntu 26.04 LTS, kernel 7.0
- VirtualBox 7.2 (KVM set to `enable_virt_at_load=0` to avoid VT-x conflicts)
- 32 GB RAM

## Build log
- [x] Phase 0: Preparation
- [x] Phase 1: Network and firewall (OPNsense): [docs/01-network.md](docs/01-network.md)
- [x] Phase 2: Active Directory (`homelab.local`, users from CSV, GPO and audit logging): [docs/02-active-directory.md](docs/02-active-directory.md)
- [x] Phase 3: Linux server and vulnerable target (hardened Ubuntu SRV01, isolated Metasploitable 2): [docs/03-targets.md](docs/03-targets.md)
- [x] Phase 4: Attacks and write-ups (3 service exploits + DVWA web attacks against Metasploitable 2):
  - [vsftpd 2.3.4 backdoor (CVE-2011-2523)](writeups/01-vsftpd-backdoor.md)
  - [Samba usermap_script (CVE-2007-2447)](writeups/02-samba-usermap.md)
  - [distcc daemon command execution (CVE-2004-2687)](writeups/03-distcc-exec.md)
  - [DVWA web attacks: SQLi, command injection, XSS](writeups/04-dvwa-web.md)
- [ ] Phase 5: Documentation
