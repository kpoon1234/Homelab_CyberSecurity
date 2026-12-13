# Phase 0: Preparation

**English** | [ภาษาไทย](00-preparation.th.md)

## Goal

Prepare one Linux host so it can run all six lab VMs at the same time, download and verify
every installation image, and set up the repository so that no image, VM file or secret
can be committed by mistake.

## 1. Host

| Item | Value |
|---|---|
| OS | Ubuntu 26.04.1 LTS (`resolute`) |
| Kernel | 7.0 |
| RAM | 32 GB |
| Free disk | about 278 GB on NVMe |
| Secure Boot | Off |
| CPU virtualization | VT-x available (`kvm-ok` passes) |

### Checks

```bash
kvm-ok                  # from the cpu-checker package
mokutil --sb-state
```

Expected output:

```
KVM acceleration can be used
SecureBoot disabled
```

With Secure Boot off, the VirtualBox kernel modules load without having to be signed.

### Resource plan

| VM | vCPU | RAM | Disk (dynamic) |
|---|---|---|---|
| FW01 | 1 | 1 GB | 16 GB |
| DC01 | 2 | 4 GB | 40 GB |
| WS01 | 2 | 4 GB | 64 GB |
| SRV01 | 2 | 2 GB | 25 GB |
| KALI01 | 2 | 4 GB | 40 GB |
| VULN01 | 1 | 1 GB | 8 GB |
| **Total** | | **16 GB** | |

All six VMs fit in RAM at the same time and the host keeps enough memory for itself.
All disks are dynamically allocated, so they only use the space that is actually written.
Windows 11 needs at least 64 GB of disk, TPM 2.0 and Secure Boot inside the VM.

## 2. VirtualBox

### Install

Oracle's VirtualBox repository has no packages for Ubuntu 26.04 (`resolute`) yet, so
VirtualBox comes from Ubuntu's own repository:

```bash
sudo apt install virtualbox virtualbox-qt
sudo usermod -aG vboxusers $USER      # log out and in again afterwards
VBoxManage setproperty machinefolder ~/Lab/VMs
```

### Checks

```bash
VBoxManage --version
lsmod | grep '^vbox'
id -nG | grep -o vboxusers
VBoxManage list systemproperties | grep 'Default machine folder'
```

Expected: version `7.2.x`, the modules `vboxdrv`, `vboxnetflt` and `vboxnetadp`, the
group `vboxusers`, and the machine folder `~/Lab/VMs`.

### Fix: VirtualBox and KVM conflict

**Problem:** VMs would not start and VirtualBox showed `VERR_VMX_IN_VMX_ROOT_MODE`.

**Cause:** since Linux 6.12, the KVM module turns on VT-x as soon as it is loaded. Only one
hypervisor can own VT-x at a time, so VirtualBox could not use it.

**Fix:** tell KVM to turn on VT-x only when a KVM VM actually starts:

```bash
echo 'options kvm enable_virt_at_load=0' | sudo tee /etc/modprobe.d/kvm-virtualbox.conf
```

Reboot so the option is applied, then check:

```bash
cat /sys/module/kvm/parameters/enable_virt_at_load
```

Expected: `N`. If VMs stop starting after a kernel update, check this value first.

## 3. Installation media

All files are kept outside the repository in `~/Lab/ISO`.

| File | Size | Used for | Source |
|---|---|---|---|
| Windows Server 2022 Evaluation ISO | 4.7 GB | DC01 | Microsoft Evaluation Center |
| Windows 11 Enterprise Evaluation ISO | 7.7 GB | WS01 | Microsoft Evaluation Center |
| `ubuntu-24.04.3-live-server-amd64.iso` | 3.1 GB | SRV01 | releases.ubuntu.com |
| `OPNsense-26.7-dvd-amd64.iso` | 2.0 GB | FW01 | pkg.opnsense.org |
| `kali-linux-2026.3-virtualbox-amd64.7z` | 3.7 GB | KALI01 (pre-built VM) | kali.org |
| `metasploitable-linux-2.0.0.zip` | 826 MB | VULN01 | SourceForge project `metasploitable` (Rapid7) |

### Verify every download

Every file was compared with the checksum that its publisher provides, before it was
used. Example:

```bash
cd ~/Lab/ISO
sha256sum ubuntu-24.04.3-live-server-amd64.iso
```

The printed hash must be exactly the same as the one on the download page. Metasploitable
is published with a SHA1 hash, so it is checked with `sha1sum`.

A checksum proves that the file was not corrupted or changed after the publisher released
it. It only helps if the hash comes from the **official** source.

### Preparing the files

- **OPNsense** is published as `.iso.bz2`; it was unpacked with `bunzip2`.
- **Kali** is a ready-made VirtualBox VM; the `.7z` was unpacked into `~/Lab/VMs`. It is
  registered and renamed to KALI01 in Phase 1.
- **Metasploitable 2** ships as a VMware VM; only the `.vmdk` disk was unpacked, into
  `~/Lab/VMs/VULN01/`. The VM itself is created in VirtualBox in Phase 3.
- The Windows ISOs are kept after installation: evaluation editions expire, and the VMs
  may have to be rebuilt.

## 4. Design decisions

| Choice | Instead of | Why |
|---|---|---|
| OPNsense | pfSense CE | pfSense CE needs a Netgate account and installer |
| Windows Server 2022 | Server 2025 | Most AD and AD attack guides are written for 2019/2022 |
| Ubuntu 24.04 for SRV01 | Ubuntu 26.04 | Wazuh and other SIEM tools support the older LTS better |
| Windows Evaluation editions | Any other licence | Free and legal for a lab |

Evaluation limits to remember:

- **Windows Server 2022:** 180 days. It must be **activated online within the first 10
  days**, or it shuts itself down. This is why DC01 needs internet access through
  FW01 from the start.
- **Windows 11 Enterprise:** 90 days.

## 5. Repository

The repository holds only documentation, scripts and screenshots. A `.gitignore` blocks
everything that must never be published:

| Pattern | Blocks |
|---|---|
| `*.iso` `*.bz2` `*.7z` `*.zip` | installation media and archives |
| `*.vdi` `*.vmdk` `*.vhd` `*.vhdx` `*.ova` `*.ovf` `*.sav` `*.nvram` | VM disks, exports and saved state |
| `.env` `secrets/` `*.kdbx` | secrets and password databases |

Lab passwords are stored only in a password manager, never in the repository.

## 6. Problems and fixes

| Problem | Cause | Fix / lesson |
|---|---|---|
| VirtualBox: `VERR_VMX_IN_VMX_ROOT_MODE` | Since Linux 6.12, KVM takes VT-x when its module loads | `options kvm enable_virt_at_load=0` in `/etc/modprobe.d/` |
| No VirtualBox package for Ubuntu 26.04 in Oracle's repository | No `resolute` build published yet | Installed `virtualbox` from Ubuntu's repository |
| OPNsense mirror failed (Cloudflare Error 1033) | A third-party mirror was down | Downloaded from `pkg.opnsense.org/releases/26.7/` |
| Almost downloaded a fake Metasploitable | Anyone can create a SourceForge project; a project named `metasploitable2` is **not** the official one | Checked the publisher (the official project is `metasploitable`, by `rapid7user`) and verified the SHA1 hash |

**Lesson:** for security tools and intentionally vulnerable images, check **who
published** a file before downloading it, not only the file name.

## 7. Next steps

- Phase 1: build FW01 (OPNsense) and the three internal networks:
  [01-network.md](01-network.md).
