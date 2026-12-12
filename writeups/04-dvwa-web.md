# Write-up 04 — DVWA Web Application Attacks (SQLi, Command Injection, XSS)

| | |
|---|---|
| **Target** | DVWA on VULN01 (Metasploitable 2), `http://10.10.30.10/dvwa/` |
| **Attacker** | KALI01, `10.10.20.10`, Firefox |
| **Security level** | Low (then to be repeated at higher levels) |
| **Vulnerabilities** | SQL Injection, OS Command Injection, Cross-Site Scripting (reflected + stored) |
| **Impact** | Database credential theft, remote command execution as `www-data`, script execution in victims' browsers |

> Lab note: everything runs on isolated VirtualBox internal networks on a single host.
> DVWA (Damn Vulnerable Web Application) is intentionally vulnerable software for training.

## 1. Target and setup

Unlike the earlier service exploits (vsftpd, Samba, distcc), these are **web application**
attacks — the most common class in real-world assessments. DVWA was logged into with the
default `admin` / `password` and its security level set to **Low** to study the raw bug
first. All three issues map to the OWASP Top 10 (Injection, XSS).

## 2. SQL Injection

### What it is

The page builds a database query by concatenating user input directly:

```sql
SELECT first_name, last_name FROM users WHERE user_id = '<input>'
```

Injecting SQL syntax into the `User ID` field lets us rewrite the query.

### Steps (entered in the User ID box)

| Input | Result |
|---|---|
| `1` | Normal: returns one user (admin) |
| `1'` | SQL syntax error → confirms the input is injectable |
| `1' OR '1'='1` | Condition always true → returns **every** user |
| `1' UNION SELECT user, password FROM users#` | Dumps **usernames and password hashes** |

The `UNION SELECT` appends our own query to the original; `#` comments out the rest.

### Evidence

![DVWA SQL Injection: the UNION SELECT payload in the URL dumps every user's username and MD5 password hash into the First name / Surname fields](../screenshots/phase4-dvwa-sqli.webp)

All five accounts' password hashes were extracted, e.g.:

```
admin   : 5f4dcc3b5aa765d61d8327deb882cf99   (= "password")
gordonb : e99a18c428cb38d5f260853678922e03   (= "abc123")
1337    : 8d3533d75ae2c3966d7e0d4fcc69216b   (= "charley")
pablo   : 0d107d09f5bbe40cade3de5c71e9e9b7   (= "letmein")
smithy  : 5f4dcc3b5aa765d61d8327deb882cf99   (= "password")
```

These are unsalted **MD5** hashes, trivially reversed with `hashcat -m 0` or an online
lookup — turning a read-only injection into full account takeover.

### Remediation

Use **parameterised queries / prepared statements** (never string concatenation); apply
least-privilege DB accounts; store passwords with a slow salted hash (bcrypt/argon2), not
MD5.

## 3. OS Command Injection

### What it is

The "Ping for FREE" page runs a shell command with user input appended:

```php
ping -c 3 <input>
```

A shell metacharacter (`;`) lets us chain a second command of our own. This is the same
bug class as the Samba usermap injection (write-up 02) — here through a web form, running
as the web server user `www-data`.

### Steps (entered in the IP address box)

| Input | Result |
|---|---|
| `10.10.30.10` | Normal ping output |
| `10.10.30.10; id` | Ping output **plus** `uid=33(www-data)` |
| `10.10.30.10; whoami; uname -a` | Web user and kernel info |
| `10.10.30.10; cat /etc/passwd` | Reads a sensitive system file |

### Evidence

![DVWA Command Execution: the input 10.10.30.10; id runs ping then id, returning uid=33(www-data)](../screenshots/phase4-dvwa-cmdinjection.webp)

The injected `id` returned `uid=33(www-data) gid=33(www-data)` — arbitrary command
execution as the web server user, a foothold that could lead to a full shell and then
privilege escalation.

### Remediation

Never pass user input to a shell. Use a language API for the task (or `escapeshellarg`),
validate input against a strict allowlist (e.g. a valid IP format), and run the web server
with least privilege.

## 4. Cross-Site Scripting (XSS)

### What it is

The application reflects/stores user input into a page **without encoding it**, so an
attacker's `<script>` runs in the victim's browser — enabling session-cookie theft, page
defacement, or phishing.

### Reflected XSS

In the "What's your name?" box:

```html
<script>alert('XSS-reflected')</script>
```

The script executes immediately. `<script>alert(document.cookie)</script>` shows the
`PHPSESSID` session cookie — an attacker who gets a victim to click a crafted link could
steal that session.

![DVWA Reflected XSS: the script payload in the name parameter triggers a JavaScript alert box reading XSS-reflected](../screenshots/phase4-dvwa-xss-reflected.webp)

> Reflected XSS requires tricking the victim into opening a **crafted link**.

### Stored XSS

In the guestbook **Message** field:

```html
<script>alert('XSS-stored')</script>
```

The payload is saved to the database and runs for **everyone** who later views the page —
no link needed, so it is more dangerous than reflected XSS.

![DVWA Stored XSS: the script saved in the guestbook message fires a JavaScript alert reading XSS-stored whenever the page loads](../screenshots/phase4-dvwa-xss-stored.webp)

### Remediation

**Output-encode** all user data for its context (HTML entity encoding), validate input,
set a **Content-Security-Policy**, and mark session cookies `HttpOnly` so script cannot
read them.

## 5. Summary

Three of the most common web vulnerabilities were demonstrated on DVWA at Low security:
SQL Injection (dumping all password hashes), OS Command Injection (code execution as
`www-data`), and XSS (reflected and stored script execution). Each maps to the OWASP Top 10
and was fixed in principle by the same core practice — **never trust user input**: use
parameterised queries, avoid shells, and output-encode. Next step: repeat each at Medium/
High security to see how partial filters can still be bypassed.
