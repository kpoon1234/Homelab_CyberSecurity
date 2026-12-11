# เฟส 3: Linux server และเครื่องเป้าหมาย

[English](03-targets.md) | **ภาษาไทย**

## เป้าหมาย

เพิ่มเครื่องสองเครื่องสุดท้ายของ Lab:

- **SRV01**: Ubuntu Server ใน LAN_CORP ทำ hardening แบบ server จริง
  (login ด้วย SSH key เท่านั้น, ห้าม root login, มีไฟร์วอลล์ในเครื่อง) ภายหลังจะใช้เป็น log server (Wazuh)
- **VULN01**: Metasploitable 2 ซึ่งเป็น Linux ที่ตั้งใจให้มีช่องโหว่ อยู่ใน LAN_VULN **เท่านั้น**
  เป็นเป้าหมายของการโจมตีในเฟส 4

จากนั้นพิสูจน์จาก Kali ว่าการออกแบบไฟร์วอลล์ทำงานจริง: Kali เข้าเครื่องเป้าหมายได้
แต่เข้า SSH ของ SRV01 ไม่ได้

## การออกแบบ

| VM | OS | เครือข่าย | IP | vCPU / RAM | ดิสก์ |
|---|---|---|---|---|---|
| SRV01 | Ubuntu Server 24.04.3 LTS | LAN_CORP | `10.10.10.20` (คงที่) | 2 / 2 GB | 25 GB แบบ dynamic, LVM |
| VULN01 | Metasploitable 2 (Ubuntu 8.04) | LAN_VULN **เท่านั้น** | `10.10.30.10` (คงที่) | 1 / 1 GB | 8 GB (VMDK ที่มากับไฟล์) |

ใช้ Ubuntu 24.04 แทน 26.04 เพราะ Wazuh และเครื่องมือ SIEM ส่วนใหญ่รองรับ LTS รุ่นก่อนได้ดีกว่า

### ใครเข้าถึงอะไรได้บ้าง

```mermaid
flowchart LR
    WS01["WS01<br/>10.10.10.x"] -- "SSH (key เท่านั้น)" --> SRV01["SRV01<br/>10.10.10.20"]
    KALI["KALI01<br/>10.10.20.x"] -- "ทุกอย่าง" --> VULN01["VULN01<br/>10.10.30.10"]
    KALI -. "SSH ถูก ufw บล็อก" .-> SRV01
    VULN01 -. "FW01 บล็อกทุกอย่าง" .-> NET(("อินเทอร์เน็ต / วงอื่น"))
```

| จาก → ไป | ผล | ควบคุมโดย |
|---|---|---|
| WS01 → SSH ของ SRV01 | ได้ ด้วย key เท่านั้น | ufw บน SRV01 + การตั้งค่า sshd |
| KALI01 → SSH ของ SRV01 | **ถูกบล็อก** | ufw บน SRV01 (FW01 ปล่อย LAN_ATTACK → LAN_CORP) |
| KALI01 → VULN01 | ได้ | กฎ LAN_ATTACK → LAN_VULN ของ FW01 |
| VULN01 → ที่ใดก็ตาม | **ถูกบล็อก** | กฎของ LAN_VULN บน FW01 (block + log) |

## 1. ตั้งค่า VirtualBox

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

Metasploitable 2 มาเป็น VM ของ VMware ในไฟล์ zip
(จากโปรเจกต์ทางการ `metasploitable` บน SourceForge ดูเฟส 0)
ใช้แค่ไฟล์ดิสก์ (`.vmdk`) เพราะ VirtualBox ใช้ไฟล์นี้ได้โดยตรง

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

- OS type เป็น **Ubuntu (32-bit)** เพราะ Metasploitable 2 สร้างจาก Ubuntu 8.04 แบบ i386
- ดิสก์ต่อกับ controller แบบ **IDE** เหมือน VM ต้นฉบับของ VMware kernel รุ่นเก่าจึงหาดิสก์เจอโดยไม่ต้องแก้อะไร
- การ์ดเครือข่ายเป็น Intel PRO/1000 MT (`82540EM`) ซึ่งเป็นค่า default และ kernel รุ่นเก่ารองรับ

### ตรวจการแยกเครือข่าย (ทุก VM)

รันทุกครั้งหลังสร้างหรือแก้การ์ดเครือข่าย:

```bash
for v in FW01 KALI01 DC01 WS01 SRV01 VULN01; do printf '%-7s ' $v
  VBoxManage showvminfo $v --machinereadable | grep -E '^(nic[1-4]|intnet[1-4])=' | grep -v '"none"' | tr '\n' ' '; echo; done
VBoxManage showvminfo VULN01 --machinereadable | grep -E '^nic[1-4]=' | grep -qiE 'nat|bridged|hostonly' \
  && echo "VULN01 FAIL" || echo "VULN01 OK: no NAT/bridged/host-only"
```

ผลที่ได้:

```
FW01    nic1="nat" intnet2="LAN_CORP" nic2="intnet" intnet3="LAN_ATTACK" nic3="intnet" intnet4="LAN_VULN" nic4="intnet"
KALI01  intnet1="LAN_ATTACK" nic1="intnet"
DC01    intnet1="LAN_CORP" nic1="intnet"
WS01    intnet1="LAN_CORP" nic1="intnet"
SRV01   intnet1="LAN_CORP" nic1="intnet"
VULN01  intnet1="LAN_VULN" nic1="intnet"
VULN01 OK: no NAT/bridged/host-only
```

VULN01 ยังไม่มี clipboard, drag and drop และ shared folder ด้วย

## 2. SRV01: ติดตั้ง Ubuntu Server

| หน้าของตัวติดตั้ง | เลือก |
|---|---|
| Language / keyboard | English / English (US) |
| Type of install | Ubuntu Server (ไม่ใช่ minimized) |
| Network | `enp0s3` → Edit IPv4 → Manual (ดูด้านล่าง) |
| Storage | Use an entire disk, **Set up this disk as an LVM group**, ไม่เข้ารหัส LUKS |
| Profile | Server name `srv01`, user `labadmin` |
| Ubuntu Pro | Skip |
| SSH | **Install OpenSSH server** |
| Featured snaps | ไม่เลือก |

ตั้ง IP คงที่ตั้งแต่ตอนติดตั้ง:

| ช่อง | ค่า |
|---|---|
| Subnet | `10.10.10.0/24` |
| Address | `10.10.10.20` |
| Gateway | `10.10.10.1` (FW01) |
| Name servers | `10.10.10.10` (DC01) |
| Search domains | `homelab.local` |

ใช้ DC01 เป็น DNS เพื่อให้ SRV01 หาชื่อในโดเมนได้ เช่น `dc01.homelab.local`
ส่วนชื่ออื่น DC01 จะส่งต่อไปถาม FW01

เรื่อง storage:

- **LVM** ทำให้ขยายพื้นที่ภายหลังได้ง่าย เช่น ตอนเก็บ log ของ Wazuh
- **ไม่ใช้ LUKS** เพราะดิสก์ที่เข้ารหัสต้องพิมพ์ passphrase ทุกครั้งที่บูต และ VM นี้ไม่มีข้อมูลจริง
- การแบ่งแบบอัตโนมัติอาจให้ `ubuntu-lv` แค่บางส่วนของ volume group ให้ตรวจ `ubuntu-lv`
  ในหน้าสรุปและตั้งเป็นขนาดสูงสุด ในเครื่องนี้ `/` ได้ 23 GB
  ถ้าหลังติดตั้งแล้วยังเล็กอยู่ ใช้ `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`

### ถอด ISO

เมื่อขึ้น *Please remove the installation medium, then press ENTER* ให้ถอด ISO บน host ก่อนกด Enter:

```bash
VBoxManage storageattach SRV01 --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive
```

ลำดับการบูตของ VM ใหม่ใน VirtualBox คือ floppy → **DVD** → ดิสก์ ถ้า ISO ยังอยู่ในไดรฟ์
VM จะบูตเข้าตัวติดตั้งอีกรอบ แทนที่จะเข้าระบบที่ติดตั้งแล้ว

## 3. SRV01: ตั้งค่าพื้นฐาน

### ตรวจเครือข่ายและ DNS

```bash
ip -4 addr show enp0s3                                   # inet 10.10.10.20/24
ip route                                                 # default via 10.10.10.1
resolvectl status enp0s3 | grep -E 'DNS Servers|DNS Domain'   # 10.10.10.10, homelab.local
ping -c 3 dc01.homelab.local                             # DC01 ตอบชื่อในโดเมนได้
ping -c 3 ubuntu.com                                     # DC01 ส่งต่อไป FW01 และออกเน็ตได้
df -h /                                                  # 23G
```

### เวลา

SRV01 ใช้ FW01 เป็น NTP server เหมือน DC01:

```bash
sudo timedatectl set-timezone Asia/Bangkok
sudo mkdir -p /etc/systemd/timesyncd.conf.d
printf '[Time]\nNTP=10.10.10.1\n' | sudo tee /etc/systemd/timesyncd.conf.d/lab.conf
sudo systemctl restart systemd-timesyncd
timedatectl timesync-status | grep -E 'Server|Packet count'
timedatectl | grep synchronized          # System clock synchronized: yes
```

### อัปเดต

```bash
sudo apt update && sudo apt full-upgrade -y
[ -f /var/run/reboot-required ] && sudo reboot
```

## 4. แหล่งเวลาของทั้ง Lab

ระหว่างเตรียม SRV01 พบว่า DC01 ไม่มีแหล่งเวลา:

```
PS> w32tm /resync /force
The computer did not resync because no time data was available
```

DC01 เป็น DC ตัวแรกของ forest จึงเป็น **PDC emulator** ซึ่งอยู่บนสุดของลำดับเวลาในโดเมน
เครื่องในโดเมนเอาเวลาจาก DC01 แต่ค่า default ของ DC01 ไม่มีแหล่งเวลาให้ดึงมา
OPNsense มีบริการ NTP อยู่แล้ว จึงใช้ FW01 เป็นแหล่งเวลา:

```powershell
w32tm /stripchart /computer:10.10.10.1 /samples:3 /dataonly   # FW01 ตอบ เวลาต่างกันประมาณ 0.9 วินาที
w32tm /config /manualpeerlist:"10.10.10.1,0x8" /syncfromflags:manual /reliable:yes /update
Restart-Service w32time
# รอประมาณ 1 นาที จน "w32tm /query /peers" แสดง State: Active
w32tm /resync /force
w32tm /query /source                                          # 10.10.10.1,0x8
```

ลำดับเวลาใน Lab:

```
อินเทอร์เน็ต → FW01 (NTP ของ OPNsense) → DC01 (PDC emulator) → WS01 และเครื่องอื่นในโดเมน
                                      → SRV01 (systemd-timesyncd)
```

เวลาต้องตรงกัน เพราะ Kerberos ใช้งานไม่ได้ถ้าเวลาของเครื่องต่างกันเกิน 5 นาที
และ SIEM เรียงเหตุการณ์จากหลายเครื่องตามเวลาที่บันทึกไว้

## 5. SRV01: hardening

ป้องกัน 3 ชั้น ทำตามลำดับนี้ ถ้าชั้นใดชั้นหนึ่งพลาด ชั้นอื่นยังป้องกันอยู่ (defense in depth)

| ชั้น | ก่อนทำ | หลังทำ | ป้องกันอะไร |
|---|---|---|---|
| SSH key | login ด้วยรหัสผ่าน | login ด้วย key โดย key ลับอยู่ใน WS01 และล็อกด้วย passphrase | การเดารหัสผ่าน |
| ตั้งค่า sshd | ทุก user รวม root ใช้รหัสผ่านได้ | เฉพาะ `labadmin`, ใช้ key เท่านั้น, ลองได้ 3 ครั้งต่อการเชื่อมต่อ | brute force และการ login เป็น root โดยตรง |
| ufw | ทุกเครื่องที่ FW01 ปล่อยผ่านเชื่อมต่อได้ | รับ SSH จาก `10.10.10.0/24` เท่านั้น นอกนั้นทิ้งและบันทึก log | Kali ใน LAN_ATTACK |

### SSH key (บน WS01)

WS01 เป็นเครื่องของผู้ดูแลระบบ host เข้า LAN_CORP ไม่ได้ และไม่ควรเก็บ key ของผู้ดูแลไว้ในเครื่องของผู้โจมตี (Kali)

login เป็น `HOMELAB\anan.srisuk` แล้วใช้ Terminal แบบธรรมดา (ไม่ใช่ Admin):

```powershell
ssh-keygen -t ed25519 -C "anan.srisuk@ws01"
type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh labadmin@10.10.10.20 "mkdir -p ~/.ssh && chmod 700 ~/.ssh && cat >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
ssh labadmin@10.10.10.20      # ถาม passphrase ของ key ไม่ใช่รหัสของ labadmin
```

`sshd` จะไม่ใช้ไฟล์ `authorized_keys` ถ้าคนอื่นแก้ไขได้ จึงต้องตั้งสิทธิ์
(`700` สำหรับ `~/.ssh` และ `600` สำหรับไฟล์)

### ตั้งค่า sshd (บน SRV01)

ทำหลังจาก login ด้วย key ได้แล้วเท่านั้น:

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

- `sshd -t` ตรวจไฟล์ตั้งค่าก่อน ถ้าพิมพ์ผิด บริการ SSH จะไม่ล่ม
- `sshd -T` แสดงค่าที่ใช้งานจริง
- ชื่อไฟล์ขึ้นต้นด้วย `10-` โดยตั้งใจ `sshd` อ่าน `sshd_config.d/*.conf` เรียงตามชื่อ
  และ**ใช้ค่าแรกที่เจอ** Ubuntu อาจมีไฟล์ `50-cloud-init.conf` ที่ตั้ง `PasswordAuthentication yes`
  ไฟล์ `10-hardening.conf` ถูกอ่านก่อน ค่าของเราจึงชนะ

ทดสอบจาก WS01: `ssh -o PubkeyAuthentication=no labadmin@10.10.10.20` ต้องขึ้น
`Permission denied (publickey).`

### ufw (บน SRV01)

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from 10.10.10.0/24 to any port 22 proto tcp comment 'SSH from LAN_CORP'
sudo ufw logging on
sudo ufw enable
sudo ufw status verbose
```

session SSH จาก WS01 ไม่หลุดตอนเปิด ufw เพราะ WS01 อยู่ใน `10.10.10.0/24`
และกฎอนุญาตถูกสร้างไว้ก่อน `ufw enable`

FW01 ปล่อย LAN_ATTACK → LAN_CORP โดยตั้งใจ (สำหรับ AD attack lab ภายหลัง)
ถ้าไม่มี ufw Kali จะเข้า SSH ของ SRV01 ได้

![สถานะ ufw, log ที่บล็อก SSH จาก Kali และค่า sshd ที่ใช้งานจริง](../screenshots/phase3-srv01-ufw-sshd.webp)

## 6. VULN01: ตั้ง IP คงที่

LAN_VULN ไม่มี DHCP ที่หน้าจอของ VULN01 (`msfadmin` / `msfadmin`) แก้ไฟล์
`/etc/network/interfaces` ด้วย `sudo nano` แก้เฉพาะส่วนของ `eth0` ส่วนของ `lo` (loopback) ไม่ต้องแตะ:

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

**ทำไมต้องมี gateway ทั้งที่วงนี้ไม่มีอินเทอร์เน็ต:** คำตอบที่ส่งกลับไปหา Kali (`10.10.20.x`) ต้องผ่าน FW01
FW01 เป็น stateful firewall จึงปล่อยคำตอบของการเชื่อมต่อที่ Kali เริ่มให้ผ่าน
แต่บล็อกทุกการเชื่อมต่อที่ VULN01 เริ่มเอง

ตรวจการกักจาก VULN01 (ต้องไม่ผ่านทั้งคู่ `100% packet loss`):

```bash
ping -c 3 10.10.30.1     # แม้แต่ FW01 เองก็ถูกบล็อก
ping -c 3 8.8.8.8
```

รหัสอ่อน `msfadmin` คงไว้โดยตั้งใจ เพราะเป็นช่องโหว่หนึ่งที่จะฝึกในเฟส 4

## 7. ทดสอบจาก Kali

| ทดสอบ | คำสั่ง | ผล |
|---|---|---|
| Kali → VULN01 | `ping -c 3 10.10.30.10` | `0% packet loss`, `ttl=63` |
| เว็บแอปใน VULN01 | `curl -s http://10.10.30.10/ \| grep -oiE 'dvwa\|mutillidae\|phpmyadmin\|twiki\|webdav' \| sort -fu` | DVWA, Mutillidae, phpMyAdmin, TWiki, WebDAV |
| login DVWA | Firefox → `http://10.10.30.10/dvwa/` | เข้าเป็น `admin` ได้ |
| Kali → SSH ของ SRV01 | `nmap -Pn -p 22 10.10.10.20` | `22/tcp filtered` |

- `ttl=63`: Linux ส่ง packet ด้วย TTL 64 ลดลงหนึ่งแปลว่าผ่าน router มา 1 ตัว (FW01)
- `filtered`: ไม่มีคำตอบเลย เพราะไฟร์วอลล์ทิ้ง packet ไป
  ต้องใส่ `-Pn` เพราะ ufw ทิ้ง ping ด้วย ถ้าไม่ใส่ nmap จะคิดว่าเครื่องปิดอยู่

![ping, curl และ nmap จาก Kali](../screenshots/phase3-kali-reachability-tests.webp)

![DVWA บน VULN01 เปิดจาก Kali](../screenshots/phase3-kali-dvwa-login.webp)

การสแกนเดียวกันนี้เห็นได้บน SRV01 (ดูภาพของ ufw ด้านบน):

```
[UFW BLOCK] IN=enp0s3 ... SRC=10.10.20.181 DST=10.10.10.20 ... PROTO=TCP SPT=45526 DPT=22 ... SYN
```

`SRC` คือ Kali, `DPT=22` คือ SSH และ `SYN` คือ packet แรกของการเปิดการเชื่อมต่อ TCP
log แบบนี้คือสิ่งที่ Wazuh จะเก็บไปในภายหลัง

ข้อควรรู้สำหรับเฟส 4:

- DVWA เริ่มที่ระดับความปลอดภัย **high** ให้เปลี่ยนที่เมนู **DVWA Security** เพื่อฝึกระดับ Low และ Medium
- บางหน้าของ Mutillidae อาจขึ้น `Table 'metasploit.accounts' doesn't exist`
  เป็นปัญหาการตั้งค่าที่รู้กันของ Metasploitable 2 จะแก้ตอนใช้งาน Mutillidae

## 8. Snapshot

ถ่ายตอนปิดเครื่อง (เก็บแค่ดิสก์ ไม่มีสถานะ RAM):

| VM | Snapshot | สิ่งที่อยู่ในนั้น |
|---|---|---|
| SRV01 | `clean-baseline` | Ubuntu 24.04, `10.10.10.20`, SSH key เท่านั้น, ufw, NTP จาก FW01 |
| VULN01 | `clean-baseline` | Metasploitable 2, `10.10.30.10`, LAN_VULN เท่านั้น |
| KALI01 | `clean-baseline` | Kali 2026.3 ใน LAN_ATTACK (DHCP), timezone Asia/Bangkok |
| WS01 | `ssh-client-ready` | Guest Additions, clipboard, SSH key สำหรับ SRV01 (ต่อจาก `domain-joined`) |

ย้อนเครื่องเป้าหมายกลับหลังโจมตี (ปิด VM ก่อน):

```bash
VBoxManage snapshot VULN01 restore "clean-baseline"
```

## 9. ปัญหาที่เจอและวิธีแก้

| ปัญหา | สาเหตุ | วิธีแก้ / บทเรียน |
|---|---|---|
| DC01: `w32tm /resync` → *no time data was available* | DC01 เป็น PDC emulator ของ forest และไม่มีแหล่งเวลาให้ดึงมา | ใช้ FW01 เป็น NTP: `w32tm /config /manualpeerlist:"10.10.10.1,0x8" /syncfromflags:manual /reliable:yes /update` |
| ขึ้นข้อความเดิมอีกหลังแก้ | รัน `resync` ต่อจาก `Restart-Service w32time` ทันที บริการยังไม่ทันติดต่อ FW01 | รอจน `w32tm /query /peers` แสดง `State: Active` แล้วค่อย resync |
| SRV01: `System clock synchronized: no` | ใช้ NTP server ค่า default (`ntp.ubuntu.com`) ไม่สำเร็จ ยังไม่ได้ตรวจสาเหตุแน่ชัด | ตั้ง `NTP=10.10.10.1` ใน `/etc/systemd/timesyncd.conf.d/lab.conf` |
| ถอด ISO → `VERR_PDM_MEDIA_LOCKED` | ระบบใน VM ล็อกถาด DVD ไว้ระหว่างที่ตัวติดตั้งยังใช้แผ่นอยู่ | รอหน้า *remove the installation medium* (หรือใช้ `--forceunmount` ตอนนั้น) |
| เสี่ยงบูตเข้าตัวติดตั้งซ้ำ | ลำดับการบูต default คือ floppy → DVD → ดิสก์ | ถอด ISO ก่อน reboot |
| WS01: จอดำหลังกลับจากสถานะ saved | Windows ทำงานอยู่ (CPU อยู่ในส่วน kernel ไม่ได้ค้างใน UEFI แบบเฟส 2) แต่จอถูกปิด | ส่งการกดปุ่ม (คีย์บอร์ด หรือ Host+Del) ใช้ `reset` เป็นทางสุดท้ายเท่านั้น |
| WS01: copy/paste กับ host ไม่ได้ | ยังไม่ได้ติดตั้ง Guest Additions และ clipboard เป็น `disabled` | ติดตั้ง Guest Additions และ `VBoxManage controlvm WS01 clipboard mode bidirectional` |
| WS01: ตัวติดตั้ง Guest Additions → *You need administrator rights* | ดับเบิลคลิกด้วย user ธรรมดาของโดเมน ตัวติดตั้งปิดตัวเองโดยไม่เรียก UAC | คลิกขวา → **Run as administrator** แล้วใส่ `.\localadmin` |
| SRV01: copy/paste ที่หน้าจอ VM ไม่ได้ | shared clipboard ต้องมี desktop แบบกราฟิกใน VM แต่ Ubuntu Server มีแค่หน้าจอข้อความ | ทำงานผ่าน SSH จาก WS01: host → clipboard ของ WS01 → session SSH |
| เวลาใน Kali เป็น `-0500` | timezone ของ Kali ไม่ใช่ Asia/Bangkok | `sudo timedatectl set-timezone Asia/Bangkok` |

## 10. ข้อควรระวังด้านความปลอดภัย

- **ไม่มีความลับใน repo** รหัสของ `labadmin` และ passphrase ของ SSH key อยู่ใน password manager เท่านั้น
  key ลับอยู่ใน WS01 เครื่องเดียว
- **VULN01 ถูกแยกไว้ 3 ชั้น:** มีแค่การ์ดแบบ internal network (ไม่มี NAT, bridged หรือ host-only),
  กฎบล็อกทุกอย่างบน FW01 และไม่มี clipboard, drag and drop หรือ shared folder
- **มีไฟร์วอลล์ในเครื่องแม้อยู่ในวงที่ "ไว้ใจ":** FW01 ไว้ใจ LAN_ATTACK → LAN_CORP แต่ ufw บน SRV01 ไม่ไว้ใจ
- **รหัส default คงไว้โดยตั้งใจ:** `msfadmin/msfadmin` และ `admin/password` ของ DVWA เป็นส่วนหนึ่งของเป้าหมาย
  และต้องไม่มีทางเข้าถึงได้จากนอก Lab

## 11. ขั้นถัดไป

- เฟส 4: ตั้ง IP คงที่ให้ Kali (`10.10.20.10`), สแกน LAN_VULN ด้วย `nmap -sV -sC`, โจมตีบริการใน VULN01
  อย่างน้อย 3 ตัว (vsftpd 2.3.4, Samba usermap_script, distcc) และ DVWA
  (SQL injection, command injection, XSS) พร้อม write-up ทุกช่องโหว่
- ภายหลัง: ใช้ SRV01 เป็น Wazuh server เก็บ log ของ ufw, sshd และ Windows Security
