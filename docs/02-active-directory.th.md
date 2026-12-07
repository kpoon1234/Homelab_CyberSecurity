# เฟส 2: Active Directory

[English](02-active-directory.md) | **ภาษาไทย**

## เป้าหมาย

สร้างโดเมน Active Directory ของ "บริษัท" ขนาดเล็กบน LAN_CORP ให้ใกล้เคียงของจริง:
มี domain controller, เครื่อง Windows 11 ที่ join domain แล้ว, แผนกที่มี user และ group,
นโยบายรหัสผ่าน และการบันทึก log ที่นักวิเคราะห์ SOC นำไปใช้ต่อได้

- **DC01**: domain controller และ DNS server ของ `homelab.local` (Windows Server 2022)
- **WS01**: เครื่องพนักงาน Windows 11 Enterprise ที่ join domain แล้ว
- **User**: พนักงานสมมติ 24 คนใน 3 แผนก สร้างจาก CSV ด้วยสคริปต์
- **Log**: การ login, การแก้ไขบัญชี และทุก process ที่ถูกสร้าง (พร้อม command line)

## การออกแบบ

| รายการ | ค่า |
|---|---|
| โดเมน (ชื่อ DNS) | `homelab.local` |
| ชื่อ NetBIOS | `HOMELAB` |
| Forest / domain functional level | Windows Server 2016 (`Windows2016Domain` สูงสุดที่ Server 2022 รองรับ) |
| Domain controller | DC01, `10.10.10.10` (IP คงที่) |
| เครื่องพนักงาน | WS01, ได้ IP จาก DHCP ใน LAN_CORP, DNS เป็น `10.10.10.10` |

```mermaid
flowchart TD
    D["homelab.local"] --- DCOU["OU Domain Controllers<br/>DC01"]
    D --- IT["OU IT<br/>8 users + IT-Staff"]
    D --- HR["OU HR<br/>7 users + HR-Staff"]
    D --- FIN["OU Finance<br/>9 users + Finance-Staff"]
    D --- WKS["OU Workstations<br/>WS01"]
    D --- SRV["OU Servers<br/>(SRV01 later)"]
```

### DC01 ทำหน้าที่อะไร

| หน้าที่ | ใน lab นี้ |
|---|---|
| Directory | เก็บ user, group, computer และ OU (`NTDS.dit`) |
| ยืนยันตัวตน | Kerberos KDC: ตรวจรหัสตอน login และออก ticket |
| DNS | ตอบชื่อใน `homelab.local` รวมถึง SRV record ที่เครื่องอื่นใช้หา DC ชื่ออื่นส่งต่อไปที่ FW01 |
| Group Policy | แจกนโยบายรหัสผ่านและการตั้งค่า audit ให้ทุกเครื่องในโดเมน |
| เวลา | เป็นนาฬิกากลางของโดเมน Kerberos ใช้ไม่ได้ถ้านาฬิกาห่างกันเกิน 5 นาที |

DHCP และการ route ยังอยู่ที่ FW01

### ทำไมใช้ `homelab.local`

`.local` ไม่ใช่ top-level domain จริงบนอินเทอร์เน็ต ชื่อนี้จึงไม่ชนกับเว็บจริง และรู้จักกันแค่ใน lab
เครื่องที่อยู่ในโดเมนทุกเครื่องจึงต้องใช้ DC01 เป็น DNS เพราะ FW01 และ DNS สาธารณะไม่รู้จัก zone นี้

ข้อแลกเปลี่ยน: Linux และ macOS ก็ใช้ `.local` กับ mDNS ด้วย สำหรับโดเมนที่ใช้งานจริง Microsoft แนะนำให้ใช้
subdomain ของโดเมนที่เป็นเจ้าของ (เช่น `ad.example.com`) แต่สำหรับ lab ใช้ `homelab.local` ได้
และตรงกับคู่มือฝึก AD ส่วนใหญ่

## 1. ตั้งค่า VirtualBox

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

Windows 11 ต้องมี TPM 2.0 และ Secure Boot:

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

ดิสก์เป็น 64 GB ไม่ใช่ 50 GB ตามแผนแรก เพราะ Windows 11 ต้องการขั้นต่ำ 64 GB และตัวติดตั้งตรวจข้อนี้
ดิสก์เป็นแบบ dynamic จึงใช้พื้นที่จริงบน host แค่ประมาณ 25–30 GB

### Guest Additions, clipboard และ shared folder แบบอ่านอย่างเดียว (DC01)

ใช้ส่งสคริปต์สร้าง user เข้า DC01 แทนการพิมพ์เอง ไฟล์ ISO ของ Guest Additions มาจากแพ็กเกจ
`virtualbox-guest-additions-iso` ของ Ubuntu (รุ่น 7.2.6 ตรงกับ VirtualBox)

```bash
sudo apt install virtualbox-guest-additions-iso
VBoxManage storageattach DC01 --storagectl SATA --port 1 --device 0 --type dvddrive \
  --medium /usr/share/virtualbox/VBoxGuestAdditions.iso --forceunmount
# ใน DC01: D:\VBoxWindowsAdditions.exe แล้ว reboot
VBoxManage controlvm DC01 clipboard mode bidirectional
VBoxManage storageattach DC01 --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
# ตอนที่ DC01 ปิดอยู่:
VBoxManage sharedfolder add DC01 --name scripts \
  --hostpath ~/Documents/Homelab_CyberSecurity/scripts --readonly --automount
```

- Shared folder เป็นแบบ **read-only**: DC01 อ่านสคริปต์ได้ แต่เขียนกลับมาที่ host ไม่ได้
- ไม่เปิด clipboard และ shared folder ให้เครื่องที่มีช่องโหว่ (VULN01) เด็ดขาด เพราะเป็นช่องทางจาก VM มาถึง host

## 2. DC01: ติดตั้งและตั้งค่าพื้นฐาน

1. บูตจาก ISO แล้วติดตั้ง **Windows Server 2022 Standard Evaluation (Desktop Experience)**
   (Custom install ลงดิสก์ 40 GB) ถ้าไม่เลือก "Desktop Experience" จะไม่มีหน้าจอ GUI
2. ตั้งรหัส Administrator ของเครื่อง (เก็บใน password manager ไม่ใส่ใน repo)

IP คงที่, DNS, timezone, activation และชื่อเครื่อง (PowerShell แบบ Administrator):

```powershell
Set-NetIPInterface -InterfaceAlias Ethernet -Dhcp Disabled
New-NetIPAddress -InterfaceAlias Ethernet -IPAddress 10.10.10.10 -PrefixLength 24 -DefaultGateway 10.10.10.1
Set-DnsClientServerAddress -InterfaceAlias Ethernet -ServerAddresses 10.10.10.1
Set-TimeZone -Id "SE Asia Standard Time"
slmgr /ato
slmgr /dlv
Rename-Computer -NewName DC01 -Restart
```

- DC ต้องมี IP **คงที่** เพราะทุกเครื่องในโดเมนหา DC ผ่าน DNS ที่ IP นี้
- ก่อน promote ให้ DNS ชี้ไปที่ FW01 ก่อน เพราะ DC01 ยังไม่มี DNS server
- รุ่น Evaluation ต้อง **activate ผ่านเน็ตภายใน 10 วัน** ไม่อย่างนั้นจะ shutdown เองเป็นระยะ
  `slmgr /dlv` แสดง `License Status: Licensed` (180 วัน)
- เปลี่ยนชื่อเครื่อง **ก่อน** promote เพราะการเปลี่ยนชื่อ DC ภายหลังยุ่งยากกว่ามาก

Snapshot: `pre-adds`

## 3. DC01: promote เป็น domain controller

```powershell
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools
Install-ADDSForest -DomainName homelab.local -DomainNetbiosName HOMELAB -InstallDns
```

- คำสั่งแรกแค่ติดตั้ง role และเครื่องมือ (ADUC, GPMC, โมดูล AD ของ PowerShell)
- คำสั่งที่สองสร้าง forest ใหม่ ติดตั้ง DNS server แล้ว reboot
- ระหว่างรันจะถาม **รหัส DSRM** (Directory Services Restore Mode ใช้ซ่อม AD) ใช้คนละรหัสกับ
  Administrator และเก็บใน password manager
- มี warning ที่เป็นเรื่องปกติ 2 ข้อ: "Windows NT 4.0 cryptography" และ "a delegation for this DNS server
  cannot be created" ข้อหลังขึ้นเพราะ `.local` ไม่มีโดเมนแม่ ทั้งสองข้อปกติสำหรับ forest ใหม่
- หลัง reboot บัญชี Administrator ของเครื่องจะกลายเป็น `HOMELAB\Administrator` (domain admin)

### DNS หลัง promote

DC01 ต้องใช้ตัวเองเป็น DNS และส่งต่อชื่อที่ไม่ใช่ `homelab.local` ไปที่ FW01:

```powershell
Get-DnsClientServerAddress -InterfaceAlias Ethernet -AddressFamily IPv4   # ควรเป็น 127.0.0.1
Set-DnsClientServerAddress -InterfaceAlias Ethernet -ServerAddresses 127.0.0.1
Get-DnsServerForwarder                                                     # ควรเป็น 10.10.10.1
Set-DnsServerForwarder -IPAddress 10.10.10.1
```

```
WS01 --ถาม DNS--> DC01 (10.10.10.10)
                    |- ชื่อใน homelab.local -> DC01 ตอบเอง
                    '- ชื่ออื่น                -> forwarder -> FW01 -> อินเทอร์เน็ต
```

### การตรวจ

| ตรวจ | คำสั่ง | ผล |
|---|---|---|
| โดเมน | `Get-ADDomain \| Select DNSRoot, NetBIOSName, DomainMode` | `homelab.local`, `HOMELAB`, `Windows2016Domain` |
| DC | `Get-ADDomainController \| Select HostName, IPv4Address` | `DC01.homelab.local`, `10.10.10.10` |
| บริการ | `Get-Service ADWS, KDC, Netlogon, DNS` | ทั้งหมด Running |
| Record สำหรับหา DC | `Resolve-DnsName -Type SRV _ldap._tcp.dc._msdcs.homelab.local` | `dc01.homelab.local`, port 389 (LDAP), A record `10.10.10.10` |

SRV record คือ "ป้ายบอกทาง" ที่ทุกเครื่องในโดเมนใช้หา domain controller ถ้าไม่มี record นี้
ทั้งการ join domain และการ login ด้วยบัญชีโดเมนจะทำไม่ได้

Snapshot: `adds-promoted`

## 4. OU, group และ user

สคริปต์: [`scripts/create-users.ps1`](../scripts/create-users.ps1)
ข้อมูล: [`scripts/users-sample.csv`](../scripts/users-sample.csv) (ชื่อสมมติ **ไม่มีรหัสผ่าน**)

| สิ่งที่สร้าง | รายละเอียด |
|---|---|
| OU 5 อัน | IT, HR, Finance, Workstations, Servers (อยู่ชั้นบนสุดของโดเมน เปิดกันลบโดยไม่ตั้งใจ) |
| Security group 3 อัน | `IT-Staff`, `HR-Staff`, `Finance-Staff` (Global) อยู่ใน OU ของแผนกนั้น |
| User 24 คน | IT 8, HR 7, Finance 9 ชื่อ login แบบ `first.last` และ UPN แบบ `first.last@homelab.local` |

สคริปต์ทำงานอย่างไร:

1. **ตรวจ CSV ทั้งไฟล์ก่อน** (คอลัมน์, ชื่อว่าง, แผนกไม่ถูกต้อง, ชื่อ login ซ้ำ) แล้วค่อยแก้อะไรใน AD
2. **ถามรหัสเริ่มต้น 1 ครั้งตอนรัน** (`Read-Host -AsSecureString` พิมพ์ 2 ครั้ง) และตรวจกับนโยบายรหัสผ่านของโดเมน
   รหัสไม่ถูกบันทึกลงไฟล์ใด ๆ
3. สร้าง OU → group → user และเพิ่ม user เข้า group ของแผนก
4. ทุก user ต้อง **เปลี่ยนรหัสตอน login ครั้งแรก** (`ChangePasswordAtLogon`)
5. **รันซ้ำได้ (idempotent)**: ของที่มีอยู่แล้วจะถูกข้าม
6. ถ้าสร้าง user พลาดกลางทาง สคริปต์จะลบบัญชีที่ค้างครึ่งทาง (disabled) ทิ้ง เพื่อให้รันรอบหน้าสร้างใหม่ได้

รันใน DC01 (copy จาก share แบบอ่านอย่างเดียวมาไว้ในเครื่องก่อน เพื่อไม่ให้ execution policy มองว่าเป็นสคริปต์จากเครือข่าย):

```powershell
New-Item -ItemType Directory C:\Lab\scripts -Force
Copy-Item \\VBoxSvr\scripts\* C:\Lab\scripts\
cd C:\Lab\scripts
.\create-users.ps1
```

![OU และ user ของแผนก IT ใน Active Directory Users and Computers](../screenshots/phase2-aduc-ous-users.webp)

## 5. Group Policy

| GPO | ผูกกับ | มีอะไร |
|---|---|---|
| Default Domain Policy | ระดับโดเมน | นโยบายรหัสผ่านและการล็อกบัญชี |
| `Lab - Audit Policy` (สร้างใหม่) | ระดับโดเมน | Advanced audit policy และ command line ใน event 4688 |

- นโยบายรหัสผ่านของบัญชีโดเมนใช้ได้เฉพาะจาก GPO ที่ผูกกับ**ระดับโดเมน** จึงตั้งไว้ใน Default Domain Policy
- การตั้งค่า audit แยกไว้ใน GPO ของตัวเอง แก้หรือปิดได้โดยไม่กระทบนโยบายรหัสผ่าน
- ทั้งสองผูกกับระดับโดเมน จึงมีผลกับ DC01 (OU Domain Controllers รับค่ามาจากโดเมน) และกับทุก workstation และ server

![GPO ที่ผูกกับ homelab.local](../screenshots/phase2-gpmc-linked-gpos.webp)

### นโยบายรหัสผ่านและการล็อกบัญชี

Default Domain Policy → Computer Configuration → Policies → Windows Settings →
Security Settings → Account Policies:

| Setting | ค่า | ค่าเดิม | เหตุผล |
|---|---|---|---|
| Enforce password history | 24 | 24 | ห้ามใช้รหัสล่าสุดซ้ำ |
| Maximum password age | 365 วัน | 42 | ไม่บังคับเปลี่ยนรหัสตลอดช่วง 180 วันของรุ่น Evaluation |
| Minimum password age | 1 วัน | 1 | กันการเปลี่ยนรัว ๆ เพื่อวนกลับไปใช้รหัสเดิม |
| Minimum password length | 12 | 7 | รหัสยาวยิ่งเดาหรือ crack ยาก |
| Complexity requirements | Enabled | Enabled | |
| Account lockout threshold | 10 ครั้ง | 0 (ปิด) | กันการเดารหัสแบบ brute force |
| Lockout duration / reset counter | 30 นาที / 30 นาที | – | ค่าที่ editor เสนอให้ |

ความยาวขั้นต่ำใหม่มีผลกับรหัสที่ตั้ง**หลัง**เปลี่ยนนโยบาย user จากขั้นที่ 4 ยังใช้รหัสเริ่มต้น login ได้ 1 ครั้ง
แต่รหัสใหม่ต้องยาวอย่างน้อย 12 ตัว

### Advanced audit policy และการบันทึก command line

```powershell
New-GPO -Name "Lab - Audit Policy" -Comment "Advanced audit policy and command line in 4688" |
  New-GPLink -Target (Get-ADDomain).DistinguishedName
Set-GPRegistryValue -Name "Lab - Audit Policy" `
  -Key "HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\System\Audit" `
  -ValueName "ProcessCreationIncludeCmdLine_Enabled" -Type DWord -Value 1
```

ค่า registry นี้คือ setting ใน GUI *Administrative Templates → System → Audit Process
Creation → Include command line in process creation events*

Advanced Audit Policy Configuration → Audit Policies (ตั้งใน GPO editor):

| Category | Subcategory | Success | Failure | Event หลัก | ใช้จับอะไร |
|---|---|---|---|---|---|
| Logon/Logoff | Logon | ✔ | ✔ | 4624 / 4625 | login สำเร็จ, ล้มเหลว, การเดารหัสและ password spraying |
| Logon/Logoff | Logoff | ✔ | | 4634 | ออกจากระบบ |
| Logon/Logoff | Account Lockout | | ✔ | 4625 (ถูกล็อก) | บัญชีถูกล็อกจากใส่รหัสผิด |
| Logon/Logoff | Special Logon | ✔ | | 4672 | login ด้วยสิทธิ์ admin |
| Account Management | User Account Management | ✔ | ✔ | 4720, 4722, 4724, 4738 | สร้าง, เปิดใช้, reset รหัส, แก้ไข user |
| Account Management | Security Group Management | ✔ | ✔ | 4728, 4732, 4756 | เพิ่มคนเข้ากลุ่ม เช่น Domain Admins |
| Detailed Tracking | Process Creation | ✔ | | 4688 | ทุก process ใหม่ พร้อม process แม่และ command line |

ยังไม่ได้เปิด event ของ Kerberos (4768, 4769) จะเพิ่มตอนทำ AD attack lab
ซึ่ง Kerberoasting จะเห็นเป็น 4769

### การตรวจ (DC01)

```powershell
gpupdate /force
Get-ADDefaultDomainPasswordPolicy | Select-Object MinPasswordLength, PasswordHistoryCount, MaxPasswordAge, LockoutThreshold, LockoutDuration
auditpol /get /subcategory:"Logon","Account Lockout","User Account Management","Security Group Management","Process Creation"
gpresult /r /scope computer
```

| ตรวจ | ผล |
|---|---|
| นโยบายรหัสผ่าน | 12 / 24 / 365 วัน / 10 ครั้ง / 30 นาที ✅ |
| `auditpol` | Logon, User Account Mgmt, Security Group Mgmt = Success and Failure; Account Lockout = Failure; Process Creation = Success ✅ |
| `gpresult` | ใช้อยู่: Default Domain Controllers Policy, Default Domain Policy, Lab - Audit Policy ✅ |
| Command line ใน 4688 | `Process Command Line: "C:\Windows\system32\whoami.exe" /groups` ✅ |
| Login ล้มเหลว 4625 | `runas /user:HOMELAB\anan.srisuk cmd` ใส่รหัสผิดแล้วมีบันทึก ✅ |

การค้น event 4688 ให้ค้นตามช่วงเวลา ไม่ใช่ตามจำนวน เพราะ DC สร้าง process ใหม่ตลอดเวลา
event ที่ต้องการอาจไม่อยู่ใน 50 อันล่าสุด:

```powershell
whoami /groups
Get-WinEvent -FilterHashtable @{LogName='Security'; Id=4688; StartTime=(Get-Date).AddMinutes(-5)} |
  Where-Object Message -match 'whoami' | Select-Object -First 1 | Format-List TimeCreated, Message
```

![Event 4688 ที่มี process แม่และ command line](../screenshots/phase2-event-4688-cmdline.webp)

ทำไม process แม่และ command line สำคัญต่อการตรวจจับ:

| สถานการณ์ | process แม่ → ลูก | ปกติไหม |
|---|---|---|
| admin รันคำสั่งเอง | `powershell.exe` → `whoami.exe` | ปกติ |
| เปิดไฟล์ Word ที่มี macro อันตราย | `winword.exe` → `powershell.exe -enc ...` | **น่าสงสัยมาก** |
| ผู้โจมตีสำรวจเครื่องหลังวาง web shell | `w3wp.exe` → `whoami.exe` | **น่าสงสัยมาก** |

### อ่าน event login ล้มเหลว (4625)

| ช่อง | ค่า | ความหมาย |
|---|---|---|
| Logon Type | 2 | interactive (`runas` นับเป็นแบบนี้) ถ้าเป็น 3 คือผ่านเครือข่าย |
| Account For Which Logon Failed | `anan.srisuk` | บัญชีเป้าหมาย |
| Status | `0xC000006D` | ชื่อผู้ใช้หรือข้อมูลยืนยันตัวตนไม่ถูกต้อง |
| Sub Status | `0xC000006A` | **user มีอยู่จริง แต่รหัสผิด** |

| Sub Status | ความหมาย | สัญญาณการโจมตี |
|---|---|---|
| `0xC000006A` | รหัสผิดของ user ที่มีอยู่ | หลายบัญชีจากต้นทางเดียวในเวลาสั้น ๆ = password spraying |
| `0xC0000064` | ไม่มี user ชื่อนี้ | กำลังเดาชื่อผู้ใช้ |
| `0xC0000234` | บัญชีถูกล็อก | lockout policy ทำงาน |
| `0xC0000224` | ต้องเปลี่ยนรหัสก่อน | บัญชีใหม่ที่ยังไม่เคย login |

Snapshot: `gpo-configured`

## 6. WS01: ติดตั้งและ join domain

### DNS สำหรับเครื่องในโดเมน (FW01)

WS01 ได้ IP จาก DHCP ของ FW01 และต้องได้ **DC01** เป็น DNS ด้วย ไม่อย่างนั้นจะหา `homelab.local` ไม่เจอ
ใน OPNsense: Services → Dnsmasq DNS & DHCP → DHCP options → เพิ่ม:

| ช่อง | ค่า |
|---|---|
| Type | Set |
| Option | `dns-server [6]` |
| Interface | `LAN_CORP` เท่านั้น |
| Value | `10.10.10.10` |

LAN_ATTACK ยังใช้ FW01 เป็น DNS เหมือนเดิม เครื่องที่ใช้ IP คงที่ (DC01 และ SRV01 ในอนาคต) ตั้ง DNS เองในเครื่อง

### ติดตั้ง Windows 11

1. บูตจาก ISO เลือก **Install Windows 11** แบบ custom ลงดิสก์ 64 GB
2. ในหน้าตั้งค่าเริ่มต้น เลือก **Set up for work or school** แล้วเลือก
   **Sign-in options → Domain join instead** ตัวเลือกนี้ยังไม่ได้ join domain ให้
   แค่ข้ามบัญชี Microsoft แล้วให้สร้างบัญชี local (`localadmin`) แทน
3. Privacy settings: ปิดทุกข้อ

### Join domain

ใน WS01 เปิด Terminal **(Admin)**:

```powershell
ipconfig /all                       # DNS Servers: 10.10.10.10
nltest /dsgetdc:homelab.local       # DC: \\DC01.homelab.local, Address: \\10.10.10.10
Set-TimeZone -Id "SE Asia Standard Time"
$cred = Get-Credential HOMELAB\Administrator
Add-Computer -DomainName homelab.local -NewName WS01 `
  -OUPath "OU=Workstations,DC=homelab,DC=local" -Credential $cred -Restart
```

`-NewName` และ `-OUPath` เปลี่ยนชื่อเครื่องและใส่บัญชีเครื่องไว้ใน OU Workstations ทันที ไม่ต้องย้ายภายหลัง

### Login ด้วยบัญชีโดเมนครั้งแรก

Login เป็น `HOMELAB\anan.srisuk` ด้วยรหัสเริ่มต้น →
*"The user's password must be changed before signing in"* → ตั้งรหัสใหม่ (อย่างน้อย 12 ตัวตามนโยบายใหม่) → เข้า desktop
ข้อความนี้ขึ้นเฉพาะเมื่อรหัสเริ่มต้นถูกต้อง จึงยืนยันได้ด้วยว่าการ join และบัญชีใช้งานได้

ทำไมต้องบังคับเปลี่ยน: ทุก user ใหม่ใช้รหัสเริ่มต้นเดียวกันและ admin รู้รหัสนั้น
หลังเปลี่ยนแล้ว มีแค่ตัว user เองที่รู้รหัส

ตรวจใน WS01 ในฐานะ `HOMELAB\anan.srisuk` (Terminal แบบธรรมดา ไม่ใช่ admin):

| ตรวจ | คำสั่ง | ผล |
|---|---|---|
| ตัวตน | `whoami` | `homelab\anan.srisuk` ✅ |
| กลุ่ม | `whoami /groups \| findstr Staff` | `HOMELAB\IT-Staff` ✅ |
| Object ของ user และ DC | `gpresult /r /scope user` | `CN=Anan Srisuk,OU=IT,DC=homelab,DC=local` ได้ policy จาก `DC01.homelab.local` และ OS เป็น `Member Workstation` ✅ |
| ระดับสิทธิ์ | `gpresult /r /scope user` | `Medium Mandatory Level` (user ธรรมดา ไม่ใช่ admin) ✅ |

ในส่วน **user** ขึ้น `Applied Group Policy Objects: N/A` เป็นเรื่องปกติ เพราะ GPO ทั้งสองตัวมีแต่ค่าใน
*Computer Configuration* จึงไปแสดงในส่วน computer (`gpresult /r /scope computer` ต้องรันแบบ admin) ไม่ใช่ส่วน user

Snapshot (WS01): `domain-joined`

## 7. ปัญหาที่เจอและวิธีแก้

| ปัญหา | สาเหตุ | วิธีแก้ / บทเรียน |
|---|---|---|
| DC01: ขึ้นกล่อง "No bootable option" ตอนบูตครั้งแรก | ข้อความ "Press any key to boot from CD or DVD" ขึ้นแค่ประมาณ 5 วินาทีและกดไม่ทัน เครื่องจึงไปลองบูตดิสก์ที่ยังว่าง | Reset VM แล้วกดปุ่มตอนข้อความขึ้น |
| DC01: เข้าหน้าตั้งค่า UEFI แทนตัวติดตั้ง | กดปุ่มก่อน firmware โหลดเสร็จ | Boot Manager → `UEFI VBOX CD-ROM` แล้วกดปุ่มตอนข้อความขึ้น |
| ผล SRV record ไม่มีคอลัมน์ `Port` | หน้าต่าง console แคบเกินไป ตารางจึงถูกตัด | ใช้ `... \| Format-List` |
| ค้น 4688 แล้วไม่ได้ผล และไม่มี error | `-MaxEvents 50` อ่านแค่ 50 event ล่าสุด แต่ DC สร้าง process เยอะมาก | ค้นด้วย `StartTime` แทนการจำกัดจำนวน |
| WS01: `Add-Computer` → *Access is denied* | Terminal ไม่ได้เปิดแบบ admin บัญชี `localadmin` โดน UAC จำกัดสิทธิ์ (ต่างจาก Administrator RID 500 ใน DC01) | Start → **Terminal (Admin)** |
| WS01: `Add-Computer` → *The user name or password is incorrect* | DC ไม่รับข้อมูลยืนยันตัวตนของ domain admin (ยังยืนยันสาเหตุไม่ได้) | ใส่ข้อมูลใหม่ด้วย `Get-Credential` แล้ว join ได้ |
| WS01: จอดำหลังเปิดจาก snapshot | VM ค้างอยู่ใน UEFI firmware (ยังไม่ตั้งค่าโหมดภาพ, CPU วนอยู่ในโค้ดของ firmware) ยังยืนยันสาเหตุไม่ได้ | `VBoxManage controlvm WS01 reset` แล้ว Windows บูตได้ตามปกติ |

## 8. ข้อสังเกตด้านความปลอดภัย

- **ไม่มีข้อมูลลับใน repo** รหัสของ Administrator, DSRM, `localadmin` และรหัสเริ่มต้นของ user
  อยู่ใน password manager เท่านั้น ไฟล์ CSV ไม่มีคอลัมน์รหัสผ่าน
- **รหัสเริ่มต้นเดียวกันทุกคน** เป็นจุดอ่อนที่พบบ่อยในองค์กรจริง ลดความเสี่ยงด้วยการบังคับเปลี่ยนตอน login ครั้งแรก
  user ที่ไม่เคย login จะยังใช้รหัสนี้อยู่ ซึ่งจะใช้ฝึกและตรวจจับ password spraying ภายหลัง
- **Administrator ที่ติดมากับระบบ (RID 500)** ได้ token สิทธิ์เต็มโดยไม่มี UAC ถาม
  (event 4688 แสดง `TokenElevationTypeDefault (1)`) ในงานจริงควรใช้บัญชี admin แยกที่มีชื่อเฉพาะ
- **การบันทึก command line อาจเก็บข้อมูลลับไว้ใน log** ถ้ามีคนพิมพ์รหัสลงในคำสั่ง
  (เช่น `net user bob Passw0rd! /add`) Security log อ่านได้เฉพาะ admin

## 9. ขั้นต่อไป

- เฟส 3: SRV01 (Ubuntu Server 24.04, `10.10.10.20` ภายหลังจะอยู่ใน OU Servers) และ VULN01
  (Metasploitable 2 ต่อ LAN_VULN เท่านั้น)
- เพิ่มการ audit Kerberos (4768, 4769) ก่อนทำ AD attack lab
- ตรวจ activation และวันหมดอายุของ WS01 (`slmgr /dlv` รุ่น Evaluation ใช้ได้ 90 วัน)
