# เฟส 1: เครือข่ายและไฟร์วอลล์ (OPNsense)

[English](01-network.md) | **ภาษาไทย**

## เป้าหมาย

แบ่ง lab เป็น 3 เครือข่ายย่อยที่แยกจากกัน แล้ววางไฟร์วอลล์ 1 ตัว (FW01 ใช้ OPNsense) ไว้ตรงกลาง
ทุก packet ที่วิ่งข้ามเครือข่าย และทุก packet ที่ออกอินเทอร์เน็ต ต้องผ่านกฎที่เราควบคุมและบันทึก log ได้

- **LAN_CORP**: เครือข่าย "บริษัท" (domain controller, เครื่องพนักงาน, Linux server)
- **LAN_ATTACK**: เครือข่ายของผู้โจมตี (Kali)
- **LAN_VULN**: เครื่องเป้าหมายที่จงใจให้มีช่องโหว่ **ห้าม**ออกอินเทอร์เน็ตเด็ดขาด

## ผังเครือข่าย

```mermaid
flowchart TD
    NET["Internet"] --- HOST["Ubuntu host"]
    HOST --- NAT["VirtualBox NAT<br/>gateway 10.0.2.2"]
    NAT ---|"WAN em0<br/>10.0.2.15 (DHCP)"| FW["FW01 - OPNsense 26.7"]
    FW ---|"em1 10.10.10.1"| CORP["LAN_CORP 10.10.10.0/24<br/>DC01 .10, SRV01 .20, WS01 (DHCP)"]
    FW ---|"em2 10.10.20.1"| ATT["LAN_ATTACK 10.10.20.0/24<br/>KALI01"]
    FW ---|"em3 10.10.30.1"| VULN["LAN_VULN 10.10.30.0/24<br/>VULN01 .10 (static, no internet)"]
```

### แผน IP

| เครือข่าย | Subnet | ขาของ FW01 | Gateway | ช่วง DHCP | อินเทอร์เน็ต |
|---|---|---|---|---|---|
| WAN | 10.0.2.0/24 (VirtualBox NAT) | `em0` | 10.0.2.2 | ได้จาก VirtualBox | มี |
| LAN_CORP | 10.10.10.0/24 | `em1` (LAN) | 10.10.10.1 | .100 – .200 | มี |
| LAN_ATTACK | 10.10.20.0/24 | `em2` (OPT1) | 10.10.20.1 | .100 – .200 | มี (ปิดได้) |
| LAN_VULN | 10.10.30.0/24 | `em3` (OPT2) | 10.10.30.1 | ไม่มี (static เท่านั้น) | **ไม่มี** |

IP แบบ static อยู่นอกช่วง DHCP เสมอ (เช่น DC01 `.10`, SRV01 `.20`) จึงไม่ชนกับ IP ที่แจกอัตโนมัติ

### ทำไมต้องผ่าน NAT 2 ครั้ง

traffic จาก VM ใน lab ไปอินเทอร์เน็ตถูกแปลง IP 2 ครั้ง:

1. FW01 แปลง `10.10.x.x` เป็น IP ขา WAN ของตัวเอง (`10.0.2.15`)
2. NAT ของ VirtualBox แปลง `10.0.2.15` เป็น IP ของเครื่องหลัก

นี่เป็นเรื่องปกติของ lab บน VirtualBox และมีผลดีด้วย: เครื่องอื่นในเครือข่ายบ้านเข้าถึง VM ใน lab โดยตรงไม่ได้

## 1. ตั้งค่า VirtualBox

### โหมดเครือข่ายของ VirtualBox ที่ใช้

| โหมด | ออกเน็ตเองได้ไหม | ใช้กับ |
|---|---|---|
| NAT | ได้ ผ่าน VirtualBox | NIC1 ของ FW01 (WAN) เท่านั้น |
| Internal Network (`intnet`) | ไม่ได้ ต้องผ่าน FW01 | VM อื่นทุกเครื่อง |
| Bridged / Host-only | – | **ไม่ใช้** |

Internal Network แต่ละวงทำงานเหมือน switch เสมือนแยกกัน VM ที่อยู่ `LAN_VULN` มองไม่เห็น VM ที่อยู่
`LAN_CORP` ยกเว้น FW01 จะส่งต่อและอนุญาต traffic นั้น

> **กฎความปลอดภัย:** VM ที่มีช่องโหว่ต้องต่อกับ Internal Network `LAN_VULN` เท่านั้น
> ถ้าต่อ NAT มันจะมีทางออกเน็ตของตัวเอง และกฎไฟร์วอลล์จะไม่มีผลกับมันเลย

### VM FW01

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

การ์ดแลนเป็นรุ่น Intel 82540EM ซึ่ง FreeBSD เรียกว่า `em0` ถึง `em3` ตามลำดับ NIC

### KALI01 (นำเข้าก่อนกำหนดเพื่อใช้เป็นเครื่องทดสอบ)

หน้าเว็บ OPNsense เข้าได้จาก LAN_CORP เท่านั้น และเครื่องหลักเข้าถึง Internal Network ไม่ได้
จึงต้องมี VM ที่มี browser อยู่ใน lab ผมเลยนำ Kali แบบ prebuilt เข้ามาตอนนี้ แทนที่จะรอเฟส 4

```bash
cd ~/Lab/VMs
7z x ~/Lab/ISO/kali-linux-2026.3-virtualbox-amd64.7z
VBoxManage registervm ~/Lab/VMs/kali-linux-2026.3-virtualbox-amd64/kali-linux-2026.3-virtualbox-amd64.vbox
VBoxManage modifyvm kali-linux-2026.3-virtualbox-amd64 --name KALI01
VBoxManage modifyvm KALI01 --cpus 2 --memory 4096 --nic1 intnet --intnet1 LAN_CORP
```

VM แบบ prebuilt มาพร้อม NIC แบบ NAT ผมเปลี่ยนเป็น Internal Network เพื่อให้ Kali **ไม่มี**
ทางออกเน็ตของตัวเอง และ traffic ทั้งหมดต้องผ่าน FW01 รหัสผ่าน default ของ user `kali` ถูกเปลี่ยนตั้งแต่ login ครั้งแรก

ย้าย Kali ไปทดสอบทีละเครือข่ายได้โดยไม่ต้องปิด VM:

```bash
VBoxManage controlvm KALI01 setlinkstate1 off       # ถอดสาย
VBoxManage controlvm KALI01 nic1 intnet LAN_ATTACK  # ย้ายไป switch อื่น
VBoxManage controlvm KALI01 setlinkstate1 on        # เสียบสายกลับ -> Kali ขอ DHCP ใหม่เอง
```

หลังทดสอบเสร็จ KALI01 อยู่ที่ `LAN_ATTACK` ถาวร

## 2. ติดตั้ง OPNsense (ผ่าน console)

1. บูตจาก ISO แล้ว login ด้วย `installer` / `opnsense` (เป็นบัญชีของตัวติดตั้งบนแผ่น ISO เท่านั้น)
2. เลือก **Install (UFS)** เพราะ UFS ใช้ RAM น้อยกว่า ZFS ซึ่งสำคัญเมื่อมี RAM แค่ 1 GB
3. เลือก disk `ada0` (virtual disk 16 GB) แล้วยืนยันคำเตือน "Last Chance"
4. ตั้งรหัสผ่าน root ใหม่ ติดตั้งให้เสร็จ ปิดเครื่อง แล้วถอด ISO:

   ```bash
   VBoxManage storageattach FW01 --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
   ```

5. บูตจาก disk แล้ว login ด้วย `root`

### กำหนด interface (เมนู console ข้อ 1)

ค่า default ของ OPNsense คือ LAN = `em0` และ WAN = `em1` ซึ่งกลับกับ lab นี้ จึงต้องกำหนดเอง:

| คำถาม | คำตอบ |
|---|---|
| ตั้ง LAGG / VLAN | ไม่ |
| WAN | `em0` |
| LAN | `em1` |
| Optional 1 | `em2` |
| Optional 2 | `em3` |

หลักฐานว่า WAN ถูกต้อง: `em0` ได้ IP `10.0.2.15` จาก DHCP ซึ่งเป็น IP ที่ NAT ของ VirtualBox เท่านั้นที่แจกให้

### ตั้ง IP ของแต่ละขา (เมนู console ข้อ 2)

| Interface | IPv4 | IPv6 | DHCP server |
|---|---|---|---|
| LAN (`em1`) | 10.10.10.1/24 | ไม่ใช้ | เปิด |
| OPT1 (`em2`) | 10.10.20.1/24 | ไม่ใช้ | เปิด |
| OPT2 (`em3`) | 10.10.30.1/24 | ไม่ใช้ | **ไม่เปิด** |

- ขา LAN ใช้ IP แบบ **static** เพราะ FW01 เป็น gateway และ IP ของ gateway ต้องไม่เปลี่ยน
- คำถาม "Configure IPv4 via DHCP?" ถามว่าจะให้ FW01 เป็น **ผู้ขอ IP** (DHCP client) บนขานั้นไหม
  ส่วน "Enable the DHCP server?" ถามว่าจะให้ FW01 **แจก IP** ให้เครื่องอื่นไหม มีแค่ขา WAN ที่เป็น DHCP client
- หน้าเว็บยังใช้ HTTPS รหัสผ่าน root จึงไม่ถูกส่งแบบข้อความธรรมดาที่ดักอ่านได้

ตรวจจาก console: เมนูข้อ 7 (Ping host) ไปที่ `8.8.8.8` และ `google.com` ผ่านทั้งคู่

## 3. ตั้งค่าผ่านหน้าเว็บ (จาก KALI01 ใน LAN_CORP)

1. เปิด `https://10.10.10.1` ก่อนยอมรับใบรับรองแบบ self-signed ให้เทียบ SHA-256 fingerprint
   กับค่าที่แสดงบน console ของ FW01 ค่าตรงกัน จึงมั่นใจได้ว่าไม่มีใครปลอมตัวคั่นกลาง (man-in-the-middle)
2. **Setup wizard:** hostname `FW01`, domain คงไว้เป็น `internal`, ช่อง DNS server ปล่อยว่าง
   (Unbound ที่อยู่ในตัว OPNsense ค้นหา DNS เองได้), WAN ใช้ DHCP และเปิด
   "Block RFC1918 private networks" กับ "Block bogon networks" ไว้ตามเดิม
   - จงใจไม่ใช้ domain `homelab.local` เพราะ DC01 จะเป็นผู้ดูแลโดเมนนี้ในเฟส 2
3. **ตั้งชื่อ interface** (Interfaces → [ชื่อ] → Description) ให้อ่านกฎง่าย:
   LAN = `LAN_CORP`, OPT1 = `LAN_ATTACK`, OPT2 = `LAN_VULN`
4. **Timezone** (System → Settings → General): `Asia/Bangkok` ให้เวลาใน log ตรงกับเวลาไทย
5. **ให้หน้าเว็บฟังเฉพาะขาเดียว** (System → Settings → Administration → Listen Interfaces):
   เลือก `LAN_CORP` อย่างเดียว เป็นชั้นป้องกันที่ 2 ต่อจากกฎไฟร์วอลล์

### DHCP (Dnsmasq)

ใน OPNsense 26.7 บริการ DHCP คือ **Dnsmasq DNS & DHCP**
(Services → Dnsmasq DNS & DHCP → DHCP ranges) ช่วงที่ใช้จริง:

| Interface | เริ่ม | สิ้นสุด |
|---|---|---|
| LAN_CORP | 10.10.10.100 | 10.10.10.200 |
| LAN_ATTACK | 10.10.20.100 | 10.10.20.200 |

LAN_VULN จงใจไม่มีช่วงแจก IP ทุกเครื่องในวงนี้มี static IP ที่รู้จักอยู่แล้ว
ถ้าเห็น IP แปลก ๆ ในวงนี้ แปลว่ามีอะไรผิดปกติทันที

## 4. กฎไฟร์วอลล์

หลัก 2 ข้อของกฎใน OPNsense:

1. กฎบน interface ไหน คุมเฉพาะ traffic ที่ **วิ่งเข้า** FW01 จากวงนั้น
   เช่น กฎบน LAN_ATTACK เป็นตัวกำหนดว่า Kali ส่งอะไรออกไปได้บ้าง
2. อ่านกฎ **จากบนลงล่าง กฎแรกที่ตรงจะถูกใช้** ถ้าไม่ตรงกฎไหนเลย จะถูกบล็อก (default deny)

### LAN_CORP

คงกฎ default ไว้: anti-lockout (กันล็อกตัวเองออกจากหน้าเว็บ) และ "allow LAN to any"
LAN_CORP จึงออกอินเทอร์เน็ตได้ และเข้าถึง LAN_ATTACK กับ LAN_VULN ได้ด้วย

นี่เป็นการตัดสินใจโดยตั้งใจ: lab จะเรียบง่าย และ SRV01 (log server ในอนาคต) เข้าถึงวงอื่นได้
ทางเลือกที่เข้มงวดและใกล้ความจริงกว่าคือบล็อก LAN_CORP → LAN_VULN และ LAN_CORP → LAN_ATTACK

### LAN_ATTACK

| # | Action | Protocol | Source | Destination | Port | Log | Description |
|---|---|---|---|---|---|---|---|
| 1 | Pass | TCP/UDP | LAN_ATTACK net | This Firewall | 53 (DNS) | | Allow DNS to FW01 |
| 2 | Block | any | LAN_ATTACK net | This Firewall | any | ใช่ | Block access to FW01 (GUI, SSH) |
| 3 | Pass | any | LAN_ATTACK net | LAN_VULN net | any | | ATTACK to VULN |
| 4 | Pass | any | LAN_ATTACK net | LAN_CORP net | any | | ATTACK to CORP (AD attack lab) |
| 5 | Pass | any | LAN_ATTACK net | any | any | | ATTACK to internet |

![กฎของ LAN_ATTACK](../screenshots/phase1-fw-rules-lan-attack.webp)

- **กฎ 1 ต้องอยู่เหนือกฎ 2:** Kali ได้ DNS server เป็น FW01 (`10.10.20.1`) จาก DHCP
  ถ้าไม่มีกฎ 1 กฎ 2 จะบล็อก DNS ไปด้วย
- **กฎ 2 ใช้ "This Firewall"** ไม่ใช่ IP ตัวเดียว เพราะ FW01 รับการเชื่อมต่อบนทุก IP ของตัวเอง
  (`10.10.10.1`, `10.10.20.1`, `10.10.30.1`) ถ้าบล็อกแค่ `10.10.20.1` Kali จะเข้าหน้าเว็บผ่าน `10.10.10.1` แทนได้
- **กฎ 3–5 แยกกันโดยตั้งใจ** ปิด (disable) กฎ 5 อย่างเดียวก็ตัด LAN_ATTACK ออกจากอินเทอร์เน็ตได้
  ขณะที่ Kali ยังโจมตีเป้าหมายได้ผ่านกฎ 3 และ 4
- DHCP ไม่ต้องสร้างกฎ OPNsense สร้างกฎ DHCP ให้อัตโนมัติเมื่อเปิด DHCP server บน interface นั้น
- **ใช้ Block ไม่ใช้ Reject** Block ทิ้ง packet เงียบ ๆ ผู้สแกนจึงไม่ได้ข้อมูลอะไรและสแกนได้ช้าลง
  ส่วน Reject จะตอบกลับ ซึ่งเท่ากับยืนยันว่ามีอุปกรณ์อยู่ตรงนั้น

### LAN_VULN

| Action | Protocol | Source | Destination | Log | Description |
|---|---|---|---|---|---|
| Block | any | LAN_VULN net | any | ใช่ | Block all from LAN_VULN (no internet) |

![กฎของ LAN_VULN](../screenshots/phase1-fw-rules-lan-vuln.webp)

default deny ก็บล็อก traffic นี้อยู่แล้ว แต่สร้างกฎนี้ไว้เพื่อให้มี **log**:
ถ้าเครื่องเป้าหมายถูกเจาะแล้วพยายามติดต่อออกไปข้างนอก จะเห็นใน firewall log ทันที และยังเป็นการบันทึกเจตนาไว้ในกฎด้วย

Kali ยังโจมตี VULN01 ได้ เพราะไฟร์วอลล์เป็นแบบ **stateful** (จำการเชื่อมต่อได้):
Kali เป็นฝ่ายเริ่มเชื่อมต่อ (ผ่านกฎ 3 ของ LAN_ATTACK) FW01 จำการเชื่อมต่อนั้นไว้และปล่อยคำตอบกลับมา
แต่ VULN01 **เริ่ม**เชื่อมต่อไปไหนเองไม่ได้เลย

### แยกหน้าจัดการไฟร์วอลล์ (management interface isolation)

หน้าเว็บของ FW01 เข้าได้จาก LAN_CORP เท่านั้น ป้องกันด้วย 2 ชั้น (กฎ 2 ด้านบน และการตั้ง Listen Interfaces)
ถึงหน้าเว็บจะมีช่องโหว่ที่ยังไม่มีใครรู้ ผู้โจมตีใน LAN_ATTACK ก็ใช้ช่องโหว่นั้นไม่ได้ เพราะ packet ไปไม่ถึงตัวบริการ

## 5. การทดสอบ

ทดสอบทั้งหมดจาก KALI01 โดยย้ายไปทีละเครือข่าย

| ทดสอบ | Kali อยู่ที่ | คำสั่ง | ที่คาดไว้ | ผล |
|---|---|---|---|---|
| DHCP | LAN_CORP | `ip -4 addr show eth0` | 10.10.10.1xx | ✅ 10.10.10.180 |
| อินเทอร์เน็ต | LAN_CORP | `ping -c 3 8.8.8.8` | ได้ reply | ✅ |
| เข้าหน้าเว็บได้ | LAN_CORP | `nmap -Pn -p 22,80,443 10.10.10.1` | 443 open | ✅ 80, 443 open |
| DHCP | LAN_ATTACK | `ip -4 addr show eth0` | 10.10.20.1xx | ✅ 10.10.20.180 (หลังแก้ ดูหัวข้อ 6) |
| อินเทอร์เน็ต + DNS | LAN_ATTACK | `ping -c 3 8.8.8.8`, `ping -c 3 google.com` | ได้ reply | ✅ |
| เข้าหน้าเว็บไม่ได้ | LAN_ATTACK | `nmap -Pn -p 22,80,443 10.10.20.1 10.10.10.1` | filtered ทุกพอร์ต | ✅ |
| คุยกับ gateway ไม่ได้ | LAN_VULN (static 10.10.30.50) | `ping -c 3 10.10.30.1` | 100% loss | ✅ |
| **ออกเน็ตไม่ได้** | LAN_VULN | `ping -c 3 8.8.8.8` | 100% loss | ✅ |

`-Pn` สั่งให้ nmap ข้ามขั้นตอน ping หาเครื่องก่อนสแกน เพราะ FW01 ไม่ตอบ ping จาก LAN_ATTACK

### หน้าเว็บ: open จาก LAN_CORP แต่ filtered จาก LAN_ATTACK

![nmap จาก LAN_CORP](../screenshots/phase1-test-corp-nmap-open.webp)

![nmap จาก LAN_ATTACK](../screenshots/phase1-test-attack-nmap-filtered.webp)

nmap ตัดสินสถานะพอร์ตอย่างไร:

| สิ่งที่ตอบกลับมาเมื่อ nmap ส่ง SYN | สถานะ | ความหมาย |
|---|---|---|
| SYN-ACK | open | มีบริการรอรับอยู่ |
| RST | closed | packet ถึงเครื่องแล้ว แต่ไม่มีบริการรอรับ |
| ไม่มีอะไรตอบ | filtered | packet ถูกทิ้งระหว่างทาง |

### LAN_VULN ออกเน็ตไม่ได้

![ping จาก LAN_VULN](../screenshots/phase1-test-vuln-no-internet.webp)

### firewall log พิสูจน์ว่ากฎเป็นตัวบล็อก

ดูจาก nmap อย่างเดียวบอกไม่ได้ว่าพอร์ต filtered เพราะ *อะไร* แต่ firewall log บอกได้:
ทุก packet ที่ถูกบล็อกจะแสดงพร้อมชื่อกฎที่ตรง

![ถูกบล็อก: LAN_ATTACK ไป FW01](../screenshots/phase1-log-attack-blocked-to-fw01.webp)

![ถูกบล็อก: LAN_VULN ไปทุกที่](../screenshots/phase1-log-vuln-blocked.webp)

## 6. ปัญหาที่เจอและวิธีแก้

| ปัญหา | สาเหตุ | วิธีแก้ / บทเรียน |
|---|---|---|
| Kali ใน LAN_ATTACK ไม่ได้ IP (`nmcli` ค้างที่ "getting IP configuration") | ใน OPNsense 26.7 ตัวแจก IP คือ Dnsmasq การตอบ "yes" เรื่อง DHCP ที่ console ไม่ได้สร้างช่วงแจก IP ให้ OPT1 | เพิ่มช่วงที่ Services → Dnsmasq DNS & DHCP → DHCP ranges บทเรียน: ตรวจการตั้ง DHCP ของทุก interface ไม่ใช่แค่ LAN |
| ช่วง DHCP ของ LAN_CORP เป็น 10.10.10.41 – 10.10.10.245 ไม่ใช่ .100 – .200 ตามแผน | ช่วงถูกสร้างตอนตั้งค่าที่ console ด้วยค่าที่ต่างจากแผน (ยังยืนยันสาเหตุแน่ชัดไม่ได้) | แก้เป็น .100 – .200 ให้เอกสารตรงกับของจริง และเหลือที่ว่างไว้ให้เครื่อง static |
| พอร์ต 22 ขึ้น `filtered` จาก LAN_CORP ทั้งที่ไม่มีกฎบล็อก | น่าจะเป็นค่า default `net.inet.tcp.blackhole` ของ OPNsense: FW01 ทิ้ง packet ที่มาหาพอร์ตที่ปิดอยู่เงียบ ๆ แทนที่จะตอบ RST | บทเรียน: `filtered` ไม่ได้แปลว่ากฎไฟร์วอลล์บล็อกเสมอไป ต้องยืนยันด้วย firewall log (ไม่มีแถว block ของพอร์ต 22 จาก LAN_CORP) |
| หน้า setup wizard ไม่ตรงกับคู่มือรุ่นเก่า (ไม่มีหน้า time server และหน้า LAN) | wizard ของ 26.7 สั้นลง | ตั้ง timezone ทีหลังที่ System → Settings → General |

## 7. ขั้นต่อไป

- เฟส 2: สร้าง DC01 และ WS01 ใน LAN_CORP
- KALI01 อยู่ที่ LAN_ATTACK ถาวร จะตั้ง static IP (`10.10.20.10`) ในเฟส 4
- อัปเดต OPNsense รุ่นย่อย (26.7.x) ที่ค้างอยู่ แล้วถ่าย snapshot ของ FW01
