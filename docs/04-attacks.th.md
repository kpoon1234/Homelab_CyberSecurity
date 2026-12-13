# เฟส 4: การสำรวจเป้าหมายและการโจมตี

[English](04-attacks.md) | **ภาษาไทย**

## เป้าหมาย

โจมตีเครื่องเป้าหมาย VULN01 จาก KALI01 ตามขั้นตอนเดียวกับการทดสอบเจาะระบบจริง:
หาเครื่อง หาพอร์ตที่เปิดทั้งหมด ระบุ service แล้วโจมตีจุดที่อ่อนที่สุด
การโจมตีแต่ละช่องโหว่บันทึกไว้ใน write-up แยก พร้อมสาเหตุและวิธีแก้

| บทบาท | VM | เครือข่าย | IP |
|---|---|---|---|
| ผู้โจมตี | KALI01 | LAN_ATTACK | `10.10.20.10` (static) |
| เป้าหมาย | VULN01 (Metasploitable 2) | LAN_VULN | `10.10.30.10` |

## 1. KALI01: ตั้ง IP คงที่

ก่อนหน้านี้ Kali ใช้ DHCP (เช่น `10.10.20.181` ในเฟส 3) สำหรับการโจมตีจึงตั้ง IP คงที่:

- exploit ที่เปิด reverse shell ต้องรู้ IP ของผู้โจมตี (`LHOST`) ซึ่งต้องไม่เปลี่ยน
- firewall log และ log ของเป้าหมายจะแสดงต้นทางเดิมเสมอ หาการโจมตีแต่ละครั้งได้ง่าย
- IP อยู่นอกช่วง DHCP (`.100` – `.200`) จึงไม่ชนกับ IP ที่แจกไป

บน KALI01 (NetworkManager):

```bash
nmcli con show                       # ชื่อ connection: "Wired connection 1"
sudo nmcli con mod "Wired connection 1" ipv4.method manual \
  ipv4.addresses 10.10.20.10/24 ipv4.gateway 10.10.20.1 ipv4.dns 10.10.20.1
sudo nmcli con up "Wired connection 1"
```

ตรวจสอบ:

```bash
nmcli -f ipv4.method,ipv4.addresses,ipv4.gateway,ipv4.dns con show "Wired connection 1"
```

```
ipv4.method:     manual
ipv4.addresses:  10.10.20.10/24
ipv4.gateway:    10.10.20.1
ipv4.dns:        10.10.20.1
```

DNS ยังชี้ไปที่ FW01 (`10.10.20.1`) เพราะกฎข้อ 1 ของ LAN_ATTACK อนุญาต DNS ไปที่ไฟร์วอลล์
(ดู [01-network.th.md](01-network.th.md#lan_attack))

## 2. การสำรวจเป้าหมาย (Reconnaissance)

ไฟล์ผลลัพธ์ทั้งหมดเก็บไว้ที่ `~/lab-phase4/` ใน Kali และคัดลอกมาไว้ในโฟลเดอร์
[`writeups/`](../writeups/) ของ repository นี้

```bash
mkdir -p ~/lab-phase4 && cd ~/lab-phase4
```

| ขั้น | คำสั่ง | ตอบคำถามว่า | ไฟล์ผลลัพธ์ |
|---|---|---|---|
| 1. หาเครื่อง | `sudo nmap -sn 10.10.30.0/24 -oN recon-hostscan.txt` | เครื่องไหนเปิดอยู่ | [recon-hostscan.txt](../writeups/recon-hostscan.txt) |
| 2. พอร์ต TCP ทั้งหมด | `sudo nmap -p- -T4 10.10.30.10 -oN recon-allports.txt` | พอร์ตไหนเปิดอยู่ | [recon-allports.txt](../writeups/recon-allports.txt) |
| 3. Service | `sudo nmap -sV -sC -p <open ports> 10.10.30.10 -oN recon-services.txt` | แต่ละพอร์ตรันโปรแกรมอะไร เวอร์ชันไหน | [recon-services.txt](../writeups/recon-services.txt) |

ความหมายของ option:

| Option | ความหมาย |
|---|---|
| `-sn` | หาเครื่องอย่างเดียว ไม่ scan พอร์ต |
| `-p-` | scan ครบ 65,535 พอร์ต TCP ไม่ใช่แค่ 1,000 พอร์ตที่พบบ่อย |
| `-T4` | ตั้งจังหวะให้เร็วขึ้น ใช้ได้กับเครือข่ายใน Lab |
| `-sV` | ระบุ service และเวอร์ชัน |
| `-sC` | รันสคริปต์ default ของ nmap (เช่น ตรวจ anonymous FTP, ข้อมูล SMB) |
| `-oN` | บันทึกผลเป็นไฟล์ข้อความ |
| `sudo` | เมื่อรันเป็น root nmap จะส่ง SYN packet ตรง ๆ (SYN scan) แทนการเปิด TCP connection เต็มรูปแบบ |

การแบ่ง scan เป็น 3 ขั้นทำให้ scan ที่ช้า (`-sV -sC`) มีขนาดเล็ก เพราะรันเฉพาะพอร์ตที่รู้แล้วว่าเปิดอยู่

### ผลลัพธ์

**ขั้น 1:** scan 256 address เจอ **1 เครื่องที่เปิดอยู่** คือ `10.10.30.10` ตรงกับที่ออกแบบไว้:
LAN_VULN ไม่มี DHCP และมีเครื่อง static ที่รู้จักเพียงเครื่องเดียว

**ขั้น 2:** เจอ **พอร์ต TCP เปิด 30 พอร์ต** ที่เหลือปิด เป็น service ที่รู้จัก 26 พอร์ต และพอร์ตเลขสูง 4 พอร์ต
(`35798`, `39243`, `45169`, `53288`) พอร์ตเลขสูงยังไม่ได้ scan เวอร์ชันในเฟสนี้
น่าจะเป็น service แบบ RPC ที่ลงทะเบียนผ่าน `rpcbind` ที่พอร์ต 111 แต่ยังไม่ได้ยืนยัน

**ขั้น 3:** เวอร์ชันของ service ที่รู้จักทั้ง 26 พอร์ต จุดที่สำคัญที่สุด:

| พอร์ต | Service และเวอร์ชัน | ทำไมสำคัญ | อยู่ใน |
|---|---|---|---|
| 21 | vsftpd 2.3.4 | เวอร์ชันที่มี backdoor ที่รู้จักกันดี | [Write-up 01](../writeups/01-vsftpd-backdoor.md) |
| 139, 445 | Samba 3.0.20-Debian | เวอร์ชันที่โดน CVE-2007-2447 | [Write-up 02](../writeups/02-samba-usermap.md) |
| 3632 | distccd v1 | รับงานจากใครก็ได้ในเครือข่าย | [Write-up 03](../writeups/03-distcc-exec.md) |
| 80 | Apache 2.2.8 พร้อม DVWA และเว็บแอปอื่น | เว็บแอปที่ตั้งใจให้มีช่องโหว่ | [Write-up 04](../writeups/04-dvwa-web.md) |
| 1524 | `Metasploitable root shell` | nmap รายงานว่ามี root shell รออยู่ที่พอร์ตนี้ | ไม่ได้ทำ |
| 6667, 6697 | UnrealIRCd | IRC server รุ่นเก่า | ไม่ได้ทำ |
| 5900 | VNC (protocol 3.3) | remote desktop ที่ป้องกันด้วยรหัสผ่านอย่างเดียว | ไม่ได้ทำ |
| 8180 | Apache Tomcat 5.5 | application server รุ่นเก่า | ไม่ได้ทำ |

service อื่น (Telnet, SMTP, rsh/rexec, NFS, MySQL, PostgreSQL, Java RMI และอื่น ๆ)
ก็เก่าและเปิดให้เข้าถึงได้เช่นกัน แต่อยู่นอกขอบเขตของเฟสนี้

## 3. การโจมตี (Exploitation)

| # | เป้าหมาย | ผลลัพธ์ | วิธี | Write-up |
|---|---|---|---|---|
| 01 | vsftpd 2.3.4 | Root shell | netcat ด้วยมือ, Metasploit | [01-vsftpd-backdoor](../writeups/01-vsftpd-backdoor.md) |
| 02 | Samba 3.0.20 | รันคำสั่งในฐานะ root | `smbclient` ด้วยมือ, Metasploit | [02-samba-usermap](../writeups/02-samba-usermap.md) |
| 03 | distccd | รันคำสั่งในฐานะ `daemon` (ไม่ใช่ root) | สคริปต์ NSE ของ nmap, Metasploit | [03-distcc-exec](../writeups/03-distcc-exec.md) |
| 04 | DVWA (security level Low) | SQL injection, command injection, XSS แบบ reflected และ stored | Firefox | [04-dvwa-web](../writeups/04-dvwa-web.md) |

DVWA เริ่มต้นที่ security level **high** (ดูเฟส 3) จึงเปลี่ยนเป็น **Low** ที่เมนู
**DVWA Security** ก่อนโจมตีเว็บ

### ข้อค้นพบหลัก: reverse shell ใช้ไม่ได้จาก LAN_VULN

payload แบบ reverse ล้มเหลวทุกครั้ง ส่วนแบบ bind ใช้ได้ทุกครั้ง:

| ชนิด shell | ใครเป็นฝ่ายเปิด connection | FW01 |
|---|---|---|
| Bind | KALI01 → VULN01 | อนุญาต (LAN_ATTACK → LAN_VULN) |
| Reverse | VULN01 → KALI01 | **บล็อก** (LAN_VULN → any) |

การออกแบบไฟร์วอลล์ในเฟส 1 เป็นตัวกำหนดว่า payload แบบไหนใช้ได้ รายละเอียดอยู่ใน
[write-up 01](../writeups/01-vsftpd-backdoor.md#5-key-lesson--the-firewall-blocks-reverse-shells)

## 4. ปัญหาที่เจอและวิธีแก้

| ปัญหา | สาเหตุ | วิธีแก้ / บทเรียน |
|---|---|---|
| scan service รอบแรกตกพอร์ต 53, 6697 และ 8787 | พิมพ์รายการพอร์ตให้ `-sV -sC` เอง | เทียบกับ `recon-allports.txt` แล้ว scan ใหม่ให้ครบ 26 พอร์ต บทเรียน: สร้างรายการพอร์ตจากผล scan ทั้งหมด ไม่ใช่จากความจำ |
| Metasploit: *Exploit completed, but no session was created* | payload default เป็น reverse shell และ LAN_VULN บล็อกทราฟฟิกขาออกทั้งหมด | ใช้ payload แบบ bind (`cmd/unix/bind_perl`, `cmd/unix/bind_netcat`) |
| Samba: คำสั่งที่แทรกไม่ทำงานเมื่อใช้ `smbclient -U` | การส่ง username วิธีนี้ไปไม่ถึงโค้ดส่วนที่มีช่องโหว่ | ใช้คำสั่ง `logon` แบบ interactive ใน `smbclient` |
| Samba: `smbclient` รุ่นใหม่ไม่ใช้ SMB1 | Metasploitable รองรับแค่ SMB1 ซึ่ง client รุ่นใหม่ปิดไว้เป็นค่า default | `--option='client min protocol=NT1'` |
| Samba: bind shell ที่ทำด้วยมือปิดไปก่อน `nc` จะต่อได้ | shell อยู่ได้แค่ช่วงสั้น ๆ ตามอายุของ process ลูกของ Samba | เขียนผลของ `id` ลงไฟล์แล้วโหลดไฟล์มาเป็นหลักฐาน |

## 5. ข้อควรระวังด้านความปลอดภัย

- ทุกการ scan และการโจมตีมาจาก KALI01 และมีเป้าหมายแค่ `10.10.30.0/24` ภายใน Lab
- VULN01 ออกอินเทอร์เน็ตหรือไปวงอื่นไม่ได้ เครื่องเป้าหมายที่ถูกยึดจึงใช้โจมตีที่อื่นต่อไม่ได้
- หลังโจมตี คืนสภาพ VULN01 ได้ด้วย snapshot จากเฟส 3 (ต้องปิด VM ก่อน):

  ```bash
  VBoxManage snapshot VULN01 restore "clean-baseline"
  ```

## 6. ขั้นต่อไป

- ทำการโจมตี DVWA ซ้ำที่ security level Medium และ High
- เฟส 5: จัดทำเอกสารและเผยแพร่
- ภายหลัง: Wazuh บน SRV01 และกฎตรวจจับการโจมตีในเฟสนี้
