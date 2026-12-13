# เฟส 0: เตรียมความพร้อม

[English](00-preparation.md) | **ภาษาไทย**

## เป้าหมาย

เตรียมเครื่อง Linux เครื่องเดียวให้เปิด VM ของ Lab ได้ครบทั้ง 6 เครื่องพร้อมกัน โหลดและตรวจไฟล์ติดตั้ง
ทุกไฟล์ และตั้งค่า repository ไม่ให้ไฟล์ image, ไฟล์ VM หรือความลับใด ๆ ถูก commit ขึ้นไปโดยไม่ตั้งใจ

## 1. เครื่องหลัก (host)

| รายการ | ค่า |
|---|---|
| OS | Ubuntu 26.04.1 LTS (`resolute`) |
| Kernel | 7.0 |
| RAM | 32 GB |
| พื้นที่ดิสก์ว่าง | ประมาณ 278 GB บน NVMe |
| Secure Boot | ปิด |
| CPU virtualization | มี VT-x (`kvm-ok` ผ่าน) |

### ตรวจสอบ

```bash
kvm-ok                  # มาจากแพ็กเกจ cpu-checker
mokutil --sb-state
```

ผลที่ควรเห็น:

```
KVM acceleration can be used
SecureBoot disabled
```

เมื่อปิด Secure Boot อยู่ kernel module ของ VirtualBox จะโหลดได้โดยไม่ต้อง sign

### วางแผนทรัพยากร

| VM | vCPU | RAM | Disk (dynamic) |
|---|---|---|---|
| FW01 | 1 | 1 GB | 16 GB |
| DC01 | 2 | 4 GB | 40 GB |
| WS01 | 2 | 4 GB | 64 GB |
| SRV01 | 2 | 2 GB | 25 GB |
| KALI01 | 2 | 4 GB | 40 GB |
| VULN01 | 1 | 1 GB | 8 GB |
| **รวม** | | **16 GB** | |

RAM พอให้เปิด VM ทั้ง 6 เครื่องพร้อมกัน และ host ยังเหลือหน่วยความจำพอใช้เอง
ดิสก์ทุกตัวเป็นแบบ dynamically allocated จึงใช้พื้นที่จริงเท่าที่เขียนข้อมูลลงไปเท่านั้น
Windows 11 ต้องการดิสก์อย่างน้อย 64 GB รวมทั้ง TPM 2.0 และ Secure Boot ภายใน VM

## 2. VirtualBox

### ติดตั้ง

repo ของ Oracle ยังไม่มีแพ็กเกจ VirtualBox สำหรับ Ubuntu 26.04 (`resolute`)
จึงติดตั้งจาก repo ของ Ubuntu เอง:

```bash
sudo apt install virtualbox virtualbox-qt
sudo usermod -aG vboxusers $USER      # จากนั้น log out แล้ว log in ใหม่
VBoxManage setproperty machinefolder ~/Lab/VMs
```

### ตรวจสอบ

```bash
VBoxManage --version
lsmod | grep '^vbox'
id -nG | grep -o vboxusers
VBoxManage list systemproperties | grep 'Default machine folder'
```

ผลที่ควรเห็น: เวอร์ชัน `7.2.x`, module `vboxdrv`, `vboxnetflt` และ `vboxnetadp`,
กลุ่ม `vboxusers` และ machine folder เป็น `~/Lab/VMs`

### แก้ปัญหา VirtualBox ชนกับ KVM

**ปัญหา:** VM เปิดไม่ขึ้น และ VirtualBox แสดง `VERR_VMX_IN_VMX_ROOT_MODE`

**สาเหตุ:** ตั้งแต่ Linux 6.12 module KVM จะเปิด VT-x ทันทีที่ถูกโหลด
VT-x ใช้ได้ทีละ hypervisor เดียว VirtualBox จึงใช้ไม่ได้

**วิธีแก้:** ตั้งให้ KVM เปิด VT-x เฉพาะตอนที่มี VM ของ KVM เริ่มทำงานจริง:

```bash
echo 'options kvm enable_virt_at_load=0' | sudo tee /etc/modprobe.d/kvm-virtualbox.conf
```

reboot เพื่อให้ค่าใหม่มีผล แล้วตรวจ:

```bash
cat /sys/module/kvm/parameters/enable_virt_at_load
```

ผลที่ควรเห็น: `N` ถ้าหลังอัปเดต kernel แล้ว VM เปิดไม่ขึ้น ให้ตรวจค่านี้ก่อน

## 3. ไฟล์ติดตั้ง

ไฟล์ทั้งหมดเก็บไว้นอก repository ที่ `~/Lab/ISO`

| ไฟล์ | ขนาด | ใช้กับ | แหล่งที่มา |
|---|---|---|---|
| ISO ของ Windows Server 2022 Evaluation | 4.7 GB | DC01 | Microsoft Evaluation Center |
| ISO ของ Windows 11 Enterprise Evaluation | 7.7 GB | WS01 | Microsoft Evaluation Center |
| `ubuntu-24.04.3-live-server-amd64.iso` | 3.1 GB | SRV01 | releases.ubuntu.com |
| `OPNsense-26.7-dvd-amd64.iso` | 2.0 GB | FW01 | pkg.opnsense.org |
| `kali-linux-2026.3-virtualbox-amd64.7z` | 3.7 GB | KALI01 (VM สำเร็จรูป) | kali.org |
| `metasploitable-linux-2.0.0.zip` | 826 MB | VULN01 | โปรเจกต์ `metasploitable` บน SourceForge (Rapid7) |

### ตรวจไฟล์ที่โหลดทุกไฟล์

ทุกไฟล์ถูกเทียบกับ checksum ที่ผู้เผยแพร่ให้ไว้ก่อนนำไปใช้ ตัวอย่าง:

```bash
cd ~/Lab/ISO
sha256sum ubuntu-24.04.3-live-server-amd64.iso
```

hash ที่ได้ต้องตรงกับในหน้าดาวน์โหลดทุกตัวอักษร Metasploitable เผยแพร่ hash แบบ SHA1
จึงตรวจด้วย `sha1sum`

checksum ยืนยันว่าไฟล์ไม่เสียหายและไม่ถูกแก้หลังจากผู้เผยแพร่ปล่อยออกมา
แต่จะมีประโยชน์ก็ต่อเมื่อ hash มาจากแหล่ง**ทางการ**เท่านั้น

### เตรียมไฟล์

- **OPNsense** เผยแพร่เป็น `.iso.bz2` แตกไฟล์ด้วย `bunzip2`
- **Kali** เป็น VM ของ VirtualBox ที่ทำไว้แล้ว แตกไฟล์ `.7z` ไว้ที่ `~/Lab/VMs`
  แล้วลงทะเบียนและเปลี่ยนชื่อเป็น KALI01 ในเฟส 1
- **Metasploitable 2** มาเป็น VM ของ VMware แตกเฉพาะดิสก์ `.vmdk` ไว้ที่ `~/Lab/VMs/VULN01/`
  ส่วนตัว VM สร้างใน VirtualBox ในเฟส 3
- เก็บ ISO ของ Windows ไว้หลังติดตั้ง เพราะรุ่น evaluation มีวันหมดอายุ และอาจต้องสร้าง VM ใหม่

## 4. เหตุผลที่เลือก

| เลือก | แทน | เหตุผล |
|---|---|---|
| OPNsense | pfSense CE | pfSense CE ต้องใช้บัญชีและตัวติดตั้งของ Netgate |
| Windows Server 2022 | Server 2025 | คู่มือ AD และ AD attack ส่วนใหญ่เขียนสำหรับ 2019/2022 |
| Ubuntu 24.04 สำหรับ SRV01 | Ubuntu 26.04 | Wazuh และเครื่องมือ SIEM อื่นรองรับ LTS รุ่นก่อนได้ดีกว่า |
| Windows รุ่น Evaluation | license แบบอื่น | ฟรีและถูกกฎหมายสำหรับ Lab |

ข้อจำกัดของรุ่น Evaluation ที่ต้องจำ:

- **Windows Server 2022:** ใช้ได้ 180 วัน และ**ต้อง activate ผ่านอินเทอร์เน็ตภายใน 10 วันแรก**
  ไม่อย่างนั้นเครื่องจะ shutdown เอง DC01 จึงต้องออกเน็ตผ่าน FW01 ได้ตั้งแต่เริ่ม
- **Windows 11 Enterprise:** ใช้ได้ 90 วัน

## 5. Repository

repository เก็บเฉพาะเอกสาร สคริปต์ และภาพหน้าจอ ไฟล์ `.gitignore` กันทุกอย่างที่ห้ามเผยแพร่:

| Pattern | กันอะไร |
|---|---|
| `*.iso` `*.bz2` `*.7z` `*.zip` | ไฟล์ติดตั้งและไฟล์บีบอัด |
| `*.vdi` `*.vmdk` `*.vhd` `*.vhdx` `*.ova` `*.ovf` `*.sav` `*.nvram` | ดิสก์ VM, ไฟล์ export และ saved state |
| `.env` `secrets/` `*.kdbx` | ความลับและฐานข้อมูลรหัสผ่าน |

รหัสผ่านของ Lab เก็บใน password manager เท่านั้น ไม่อยู่ใน repository

## 6. ปัญหาที่เจอและวิธีแก้

| ปัญหา | สาเหตุ | วิธีแก้ / บทเรียน |
|---|---|---|
| VirtualBox: `VERR_VMX_IN_VMX_ROOT_MODE` | ตั้งแต่ Linux 6.12 KVM จอง VT-x ตอนโหลด module | `options kvm enable_virt_at_load=0` ใน `/etc/modprobe.d/` |
| repo ของ Oracle ไม่มีแพ็กเกจ VirtualBox สำหรับ Ubuntu 26.04 | ยังไม่มีชุดสำหรับ `resolute` | ติดตั้ง `virtualbox` จาก repo ของ Ubuntu |
| mirror ของ OPNsense ใช้ไม่ได้ (Cloudflare Error 1033) | mirror ของบุคคลภายนอกล่ม | โหลดจาก `pkg.opnsense.org/releases/26.7/` |
| เกือบโหลด Metasploitable ปลอม | SourceForge ให้ใครก็สร้างโปรเจกต์ได้ โปรเจกต์ชื่อ `metasploitable2` **ไม่ใช่**ของทางการ | ตรวจผู้เผยแพร่ (โปรเจกต์ทางการคือ `metasploitable` โดย `rapid7user`) และตรวจ hash SHA1 |

**บทเรียน:** กับเครื่องมือ security และ image ที่ตั้งใจให้มีช่องโหว่ ต้องตรวจว่า**ใครเป็นผู้เผยแพร่**
ก่อนโหลด ไม่ใช่ดูแค่ชื่อไฟล์

## 7. ขั้นต่อไป

- เฟส 1: สร้าง FW01 (OPNsense) และเครือข่ายภายในทั้ง 3 วง:
  [01-network.th.md](01-network.th.md)
