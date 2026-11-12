---
id: logging-in-with-ldap
title: "Logging in with LDAP"
summary: "Users from the directory on another machine: the lab's CA fetched, checked by its fingerprint and trusted, SSSD's LDAP domain in `/etc/sssd/sssd.conf`, the lookups NSS sends it through `sss` in `/etc/nsswitch.conf`, the searches and binds it sends `slapd` over StartTLS, a login with `su` through `pam_sss`, homes made on the first login by `pam_mkhomedir` and `mkhomedir_helper`, a password changed with `passwd`, a server that requires TLS with `olcSecurity`, and logins from SSSD's cache while the server is down."
minutes: 60
objectives:
  - Give a machine the CA that signed the directory's certificate, checked by its fingerprint, with `update-ca-certificates`
  - Configure SSSD with an LDAP domain in `/etc/sssd/sssd.conf`, and say what each line does
  - Look directory users and groups up with `getent` and `id`, from one source with `getent -s`, and clear SSSD's cache with `sss_cache`
  - Read the searches and binds SSSD sends the server, over StartTLS
  - Log in as a directory user through `pam_sss`, make homes with `pam_mkhomedir` and `mkhomedir_helper`, and change a directory password with `passwd`
  - Make `slapd` require TLS with `olcSecurity`, and log in from SSSD's cache while the server is down
sources:
  - title: "LPI 210.2: PAM authentication"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#210.2_PAM_authentication_.28weight:_3.29
  - title: "sssd.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sssd.conf.5.html
  - title: "sssd-ldap(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sssd-ldap.5.html
  - title: "pam_sss(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/pam_sss.8.html
  - title: "pam_mkhomedir(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/pam_mkhomedir.8.html
  - title: "nsswitch.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/nsswitch.conf.5.html
  - title: "sssd-simple(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sssd-simple.5.html
  - title: "RFC 2307: An Approach for Using LDAP as a Network Information Service"
    url: https://www.rfc-editor.org/rfc/rfc2307
resources:
  - title: "SSSD documentation"
    url: https://sssd.io/docs/introduction.html
    kind: docs
    note: "SSSD's own pages: its responders, providers and caches, and guides for LDAP, Kerberos and Active Directory domains."
  - title: "sss_cache(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sss_cache.8.html
    kind: reference
    note: "`-E` for every entry, `-u` and `-g` for one user or group."
  - title: "sssctl(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sssctl.8.html
    kind: reference
    note: "`config-check`, `user-checks` for a user's PAM actions, and the cache and log commands."
  - title: "pam-auth-update(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/pam-auth-update.8.html
    kind: reference
    note: "The profiles in `/usr/share/pam-configs` that build Debian's and Ubuntu's `/etc/pam.d/common-*`."
  - title: "mkhomedir_helper(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/mkhomedir_helper.8.html
    kind: reference
    note: "The helper `pam_mkhomedir` runs: user, umask, skeleton directory and the home's mode."
---

## A machine with no directory users

The directory on `lab1` has `kim`, `alex` and `sam`. `lab2` has none of them: no line for them in `/etc/passwd`, and nothing that asks the directory. Make the directory on `lab1`, with its certificate for StartTLS:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ldap-lab tls
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ldap-lab

$ id kim
id: ‘kim’: no such user

$ grep -E '^(passwd|group|shadow):' /etc/nsswitch.conf
passwd:         files sss
group:          files sss
shadow:         files sss

$ systemctl is-active sssd
inactive

$ ls /usr/share/pam-configs
mkhomedir  pwquality  sss  sss-smart-card-optional  sss-smart-card-required  systemd  unix

$ grep -n pam_sss /etc/pam.d/common-auth
18:auth	[success=1 default=ignore]	pam_sss.so use_first_pass
```

- `id` asks the name service switch, as *Users and groups* in [[users-and-permissions]] showed, and **`sss`** is already on its `passwd`, `group` and `shadow` lines, after `files`: installing SSSD's NSS module, `libnss-sss`, put it there. Nothing answers yet: **`sssd`**, the daemon behind it, is not running.
- PAM's side came the same way. On Debian and Ubuntu, `/etc/pam.d/common-auth` and the other `common-*` files are built by `pam-auth-update` from the profiles in **`/usr/share/pam-configs`**, and installing `libpam-sss` added the profile `sss`, which put **`pam_sss`** after `pam_unix`.
- **`use_first_pass`** makes `pam_sss` take the password `pam_unix` already asked for, and not ask again; `[success=1 default=ignore]` skips the next line, the `pam_deny` that ends the stack for a password nobody accepted.
- The figure in *LDAP concepts* draws the whole path: a program, NSS and PAM, `sssd`, and `slapd` on `lab1`.

## The CA, from lab1

SSSD uses StartTLS by default, and checks the server's certificate, which the lab's CA signed. `lab2` must trust that CA first. Put it where `lab2` can fetch it, on `lab1`'s web server:

```console runnable node=1
$ sudo cp /srv/ca/root/ca.crt /var/www/html/lab-root-ca.crt

$ sudo systemctl start apache2

$ openssl x509 -noout -fingerprint -sha256 -in /srv/ca/root/ca.crt
sha256 Fingerprint=AF:65:4C:7A:D1:F0:ED:44:E8:6F:A1:11:1E:30:23:7D:52:D7:45:13:51:5F:E7:F1:1F:39:1F:4F:26:6D:DB:A6
```

```console runnable node=2
$ curl -sS -o /tmp/lab-root-ca.crt http://ldap.lab.test/lab-root-ca.crt

$ openssl x509 -noout -subject -fingerprint -sha256 -in /tmp/lab-root-ca.crt
subject=O=Lab, CN=Lab Root CA
sha256 Fingerprint=AF:65:4C:7A:D1:F0:ED:44:E8:6F:A1:11:1E:30:23:7D:52:D7:45:13:51:5F:E7:F1:1F:39:1F:4F:26:6D:DB:A6

$ sudo cp /tmp/lab-root-ca.crt /usr/local/share/ca-certificates/

$ sudo update-ca-certificates
Updating certificates in /etc/ssl/certs...
rehash: warning: skipping ca-certificates.crt, it does not contain exactly one certificate or CRL
1 added, 0 removed; done.
Running hooks in /etc/ca-certificates/update.d...
done.

$ ldapwhoami -x -ZZ -H ldap://ldap.lab.test
anonymous
```

- The file came over plain HTTP, and anyone on the way could have swapped it for their own CA. The **SHA-256 fingerprints** match, compared by eye with the one `lab1` printed: in real life, that comparison goes over another channel, a person, a ticket or a signed package.
- `update-ca-certificates` adds every `.crt` in `/usr/local/share/ca-certificates` to the system's store, as *Trust stores* in [[tls-and-certificates]] did; the `rehash` warning is about the bundle, which holds every CA, and is harmless. OpenLDAP's library reads that store when `ldap.conf` names no `TLS_CACERT`, and `ldapwhoami -ZZ` now gets **`anonymous`**, over TLS.

## SSSD's configuration

SSSD reads **`/etc/sssd/sssd.conf`**, an INI file with a section for the daemon and one for each domain, a source of users:

```console runnable node=2
$ sudo tee /etc/sssd/sssd.conf >/dev/null <<'EOF'
> [sssd]
> services = nss, pam
> domains = lab
>
> [domain/lab]
> id_provider = ldap
> auth_provider = ldap
> ldap_uri = ldap://ldap.lab.test
> ldap_search_base = dc=lab,dc=test
> cache_credentials = true
> EOF

$ sudo systemctl start sssd
Job for sssd.service failed because the control process exited with error code.
See "systemctl status sssd.service" and "journalctl -xeu sssd.service" for details.

$ sudo journalctl -u sssd -o cat --no-pager | head -n 5
Starting sssd.service - System Security Services Daemon...
[sssd] [access_check_file] (0x0020): Unexpected access to '/etc/sssd/sssd.conf' by other users
Can't read config: 'File ownership and permissions check failed'
Failed to read configuration: 'File ownership and permissions check failed'
Make sure configuration is readable by the user used to run service and doesn't have public rwx bits set.
```

`tee` made the file with mode 644, readable by every user, and `sssd` refuses it, **`File ownership and permissions check failed`**: the file may hold a bind password. Make it root's alone, mode 600:

```console runnable node=2
$ sudo chmod 600 /etc/sssd/sssd.conf

$ sudo systemctl start sssd

$ systemctl is-active sssd
active

$ sudo sssctl config-check
Issues identified by validators: 0

Messages generated during configuration merging: 0

Used configuration snippet files: 0
```

- **`[sssd]`**: `services` names the *responders* to start, **`nss`** for lookups and **`pam`** for logins, and `domains` the domains to use, in order.
- **`[domain/lab]`**: **`id_provider = ldap`** finds users and groups in LDAP, and **`auth_provider = ldap`** checks passwords there, by binding as the user's DN.
- **`ldap_uri`** is the server, several in a list for failover, and **`ldap_search_base`** where users and groups are searched for, the whole tree here.
- **`cache_credentials = true`** keeps a hash of each password that logs in, for logins while the server is down.
- What is not written takes its default: **`ldap_id_use_start_tls = true`**, so every connection starts TLS; **`ldap_tls_reqcert = demand`**, so a certificate that fails to verify ends it; **`ldap_schema = rfc2307`**, groups as `posixGroup` entries with `memberUid`; and **`enumerate = false`**.
- `sssctl config-check` reads the file as `sssd` will, and finds nothing wrong.

## Looking users up

```console runnable node=2
$ getent passwd kim
kim:*:10001:10000:Kim Lee:/home/kim:/bin/bash

$ id sam
uid=10003(sam) gid=10000(team) groups=10000(team),10001(ops)

$ getent group team ops helpdesk; echo "exit $?"
team:*:10000:kim,sam,alex
ops:*:10001:sam
exit 2

$ getent passwd | grep -c kim
0

$ getent -s files passwd kim; echo "exit $?"
exit 2

$ getent -s sss passwd kim
kim:*:10001:10000:Kim Lee:/home/kim:/bin/bash

$ getent shadow kim; echo "exit $?"
exit 2
```

- `kim` is a user of `lab2` now, from the directory's `posixAccount` entry: **`*`** for the password, since no hash is handed out, `uidNumber`, `gidNumber`, `gecos` from `cn`, `homeDirectory` and `loginShell`.
- `id sam` finds `sam`'s groups by searching for `posixGroup` entries with `memberUid: sam`: `team` and `ops`. **`helpdesk`** is missing: a `groupOfNames` lists members by DN and has no `gidNumber`, so it is not a Unix group. `ldap_schema = rfc2307bis` reads `member` DNs, from groups that also have `posixGroup`.
- **`getent passwd`** without a name lists the users in `/etc/passwd`, and none from SSSD: with `enumerate = false`, SSSD answers for names it is asked about, and does not fetch whole directories that may hold a hundred thousand users.
- **`getent -s`** asks one source: `files` does not know `kim`, `sss` does.
- **`shadow`** has nothing for `kim`: password ages, if any, come through PAM, not NSS.

SSSD keeps what it finds in its cache, in `/var/lib/sss/db`, for 90 minutes by default, `entry_cache_timeout`. After the directory changes, the cache must be told:

```console runnable node=1
$ printf 'dn: uid=sam,ou=people,dc=lab,dc=test\nchangetype: modify\nreplace: loginShell\nloginShell: /bin/sh\n' | ldapmodify -x -H ldap://localhost -D cn=admin,dc=lab,dc=test -w secret
modifying entry "uid=sam,ou=people,dc=lab,dc=test"
```

```console runnable node=2
$ getent passwd sam
sam:*:10003:10000:Sam Reyes:/home/sam:/bin/bash

$ sudo sss_cache -u sam

$ getent passwd sam
sam:*:10003:10000:Sam Reyes:/home/sam:/bin/sh
```

The first answer is the cached one, with `/bin/bash`. **`sss_cache -u sam`** marks `sam`'s entry out of date, and the next lookup asks the server; `sss_cache -E` does it for every entry.

## What SSSD asks the server

Turn `slapd`'s stats logging on, as *An LDAP server* did, and give SSSD a fresh connection by restarting it:

```console runnable node=1
$ sudo ldapmodify -Q -Y EXTERNAL -H ldapi:/// <<'EOF'
> dn: cn=config
> changetype: modify
> replace: olcLogLevel
> olcLogLevel: stats
> EOF
modifying entry "cn=config"
```

```console runnable node=2
$ sudo systemctl restart sssd

$ id alex
uid=10002(alex) gid=10000(team) groups=10000(team)
```

```console runnable node=1
$ sudo journalctl -u slapd -o cat --no-pager | grep -E 'ACCEPT|EXT oid|SRCH base' | tail -n 8
conn=1008 fd=13 ACCEPT from IP=10.200.2.2:55710 (IP=0.0.0.0:389)
conn=1008 op=0 EXT oid=1.3.6.1.4.1.1466.20037
conn=1008 op=1 SRCH base="" scope=0 deref=0 filter="(objectClass=*)"
conn=1008 op=2 SRCH base="dc=lab,dc=test" scope=2 deref=0 filter="(&(uid=alex)(objectClass=posixAccount)(uid=*)(&(uidNumber=*)(!(uidNumber=0))))"
conn=1008 op=3 SRCH base="dc=lab,dc=test" scope=2 deref=0 filter="(&(uid=alex)(objectClass=posixAccount)(&(uidNumber=*)(!(uidNumber=0))))"
conn=1008 op=4 SRCH base="dc=lab,dc=test" scope=2 deref=0 filter="(&(memberUid=alex)(objectClass=posixGroup)(cn=*)(&(gidNumber=*)(!(gidNumber=0))))"
```

- **`ACCEPT from IP=10.200.2.2`** is `lab2`'s new connection, and its first operation is **`EXT oid=1.3.6.1.4.1.1466.20037`**, StartTLS. Everything after it is encrypted.
- `SRCH base=""` reads the root DSE, as `ldapsearch -s base -b ''` did in *LDAP concepts*, for what the server supports.
- Then the lookups `id alex` made: the user, `(&(uid=alex)(objectClass=posixAccount)…)`, and the groups with `memberUid=alex`. **`(!(uidNumber=0))`** in each filter keeps a directory from handing out a second root.
- `team`, `alex`'s primary group, is not searched for: SSSD had it in its cache from the lookups before, and the cache, a file, outlives a restart.
- SSSD searches anonymously here, since the access rules let anyone read; `ldap_default_bind_dn` and `ldap_default_authtok` give it an account of its own on a directory that does not.

## Logging in

`su` asks PAM, which tries `pam_unix`, finds no `kim` in `/etc/shadow`, and passes the password to `pam_sss`. SSSD binds to the directory as `kim`'s DN with it. `-c` runs one command as `kim`, as a login with `-`:

```console runnable node=2
$ su - kim -c 'id; pwd'
Password:
su: warning: cannot change directory to /home/kim: No such file or directory
Ubuntu 26.04 LTS

uid=10001(kim) gid=10000(team) groups=10000(team)
/home/learner
```

- The login works, and **`cannot change directory to /home/kim`**: the directory says where `kim`'s home is, and nothing made it on this machine.
- The login's profile printed the lab's banner, and the command ran with `kim`'s UID, `10001`, and group `team`, in the directory `su` started from, `/home/learner`.

**`pam_mkhomedir`** makes a home on the first login, copying `/etc/skel`. It has a profile for `pam-auth-update`, off by default; `--enable` turns it on, and `DEBIAN_FRONTEND=noninteractive` stops `debconf` from asking:

```console runnable node=2
$ cat /usr/share/pam-configs/mkhomedir
Name: Create home directory on login
Default: no
Priority: 0
Session-Type: Additional
Session-Interactive-Only: yes
Session:
	optional			pam_mkhomedir.so

$ sudo DEBIAN_FRONTEND=noninteractive pam-auth-update --enable mkhomedir

$ grep -n -e pam_sss -e pam_mkhomedir /etc/pam.d/common-session
29:session	optional			pam_sss.so
31:session	optional			pam_mkhomedir.so
```

- **`Session-Interactive-Only: yes`** puts the module in `common-session` and not in `common-session-noninteractive`, which services such as `cron` use.
- `pam-auth-update` writes the `common-*` files again from every enabled profile. Edited by hand, they are overwritten by the next package that runs it.

The second login makes the home, and in it, `kim` changes their password with `passwd`, which `pam_sss` sends to the directory as Password Modify, after a bind with the current one:

```console runnable node=2
$ su - kim -c passwd
Password:
Ubuntu 26.04 LTS

Current Password:
New password:
Retype new password:
passwd: password updated successfully

$ ls -ld /home/kim
drwxr-x--- 2 kim team 100 Nov  1 05:39 /home/kim

$ ldapwhoami -x -ZZ -H ldap://ldap.lab.test -D uid=kim,ou=people,dc=lab,dc=test -w Kim-new-pass-26
dn:uid=kim,ou=people,dc=lab,dc=test
```

- No warning this time: `pam_mkhomedir` made `/home/kim` when the session opened, from `/etc/skel`, `kim`'s and `team`'s, mode **`750`**, from `HOME_MODE` in `/etc/login.defs`.
- `passwd` asks for the **`Current Password:`**, which is `pam_sss`'s prompt, then the new one twice, and the directory has it: the bind with `Kim-new-pass-26` works.

**`mkhomedir_helper`** is the program `pam_mkhomedir` runs, and makes a home without a login. Its arguments after the user are a umask, a skeleton directory and the home's mode:

```console runnable node=2
$ sudo mkhomedir_helper alex

$ sudo mkhomedir_helper sam 0027

$ ls -ld /home/alex /home/sam
drwxr-xr-x 2 alex team 100 Nov  1 05:39 /home/alex
drwxr-x--- 2 sam  team 100 Nov  1 05:39 /home/sam
```

Without a umask, the helper uses `022`, and `alex`'s home is open to every user, **`755`**; `pam_mkhomedir` passes the mode from `login.defs`, and `0027` gives `750` here.

## Requiring TLS

SSSD starts TLS, and `ldapsearch` does when asked; the server still answers anyone in clear. **`olcSecurity`** on `cn=config` sets the **security strength factor**, `ssf`, every operation must have: roughly the key size of the connection's encryption, `0` in clear, `256` with this TLS, and `71` over `ldapi:///`, so `64` leaves root's own connection working:

```console runnable node=1
$ printf 'dn: cn=config\nchangetype: modify\nreplace: olcSecurity\nolcSecurity: ssf=64\n' | sudo ldapmodify -Q -Y EXTERNAL -H ldapi:///
modifying entry "cn=config"
```

```console runnable node=2
$ ldapsearch -x -LLL -H ldap://ldap.lab.test -b dc=lab,dc=test '(uid=kim)' dn
Confidentiality required (13)
Additional information: confidentiality required

$ ldapsearch -x -ZZ -LLL -H ldap://ldap.lab.test -b dc=lab,dc=test '(uid=kim)' dn
dn: uid=kim,ou=people,dc=lab,dc=test

$ sudo sss_cache -E

$ getent passwd alex
alex:*:10002:10000:Alex Moss:/home/alex:/bin/bash
```

- In clear: **`Confidentiality required (13)`**. With `-ZZ`, the search works, and so does SSSD.
- StartTLS itself is allowed in clear, or no client could start it.

## When the server is down

`alex` logs in once while the server is up. Then stop `slapd`, and log in as `alex` and as `sam`:

```console runnable node=2
$ su - alex -c id
Password:
Ubuntu 26.04 LTS

uid=10002(alex) gid=10000(team) groups=10000(team)
```

```console runnable node=1
$ sudo systemctl stop slapd
```

```console runnable node=2
$ su - alex -c id
Password:
Ubuntu 26.04 LTS

uid=10002(alex) gid=10000(team) groups=10000(team)

$ su - sam -c id
Password:
su: Authentication failure

$ sudo grep -m 1 -o 'Could not get account info.*' /var/log/sssd/sssd_pam.log
Could not get account info [1432158212]: SSSD is offline

$ getent passwd sam
sam:*:10003:10000:Sam Reyes:/home/sam:/bin/sh
```

- SSSD could not reach the server, and went **offline**, as its PAM responder's log says. `cache_credentials` kept a hash of `alex`'s password when it worked, and `alex` logs in against that.
- `sam` never logged in on `lab2`, so there is no hash to check against: **`Authentication failure`**, though the password is right.
- `getent` still knows `sam`: lookups come from the cache while offline, however old the entries are. SSSD tries the server again every so often, and goes back online on its own.

## Leaving

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **`sssd.conf` readable by others.** `sssd` will not start with it; the file must be root's, mode 600, since it may hold `ldap_default_authtok`, a bind password.
- **`ldap_tls_reqcert = never` to get past a certificate error.** SSSD then talks to any server that answers, and gives it every password typed; give it the CA, in the system's store or with `ldap_tls_cacert`.
- **`ldap_auth_disable_tls_never_use_in_production = true`.** The name says it: passwords cross the network in clear. Fix TLS instead.
- **Waiting for `getent passwd` to list the directory.** With `enumerate = false`, it lists only local users; ask for a name, `getent passwd kim`.
- **A change in the directory that a machine does not see.** SSSD answers from its cache for 90 minutes; `sss_cache -u USER`, `-g GROUP` or `-E` makes it ask again.
- **`sss` before `files` in `nsswitch.conf`.** Every lookup of a local user, root's too, waits on the network first; keep `files` first.
- **Editing `/etc/pam.d/common-*` by hand on Ubuntu.** `pam-auth-update` writes them again from its profiles and drops the edit; enable a profile instead.
- **Directory UIDs that local ones also use.** `uidNumber: 1000` in the directory is `learner` on the machine, two names for one owner; keep the directory's IDs in a range of their own, and `min_id` in the domain makes SSSD ignore the rest.
```

```quiz
id: ll-nss
question: "`/etc/sssd/sssd.conf` is right and `sssd` runs, but `getent passwd kim` prints nothing. Which line of `/etc/nsswitch.conf` should be checked?"
options:
  - text: "`passwd:`, which must name `sss`"
    correct: true
  - "`hosts:`, which must name `ldap`"
  - "`shadow:`, which must name `files` first"
  - "None: `getent` asks SSSD directly"
explain: "NSS asks the sources on the database's line in order, and only `sss` reaches SSSD; `getent -s sss passwd kim` tests that source alone."
```

```quiz
id: ll-providers
question: "In `[domain/lab]`, what do `id_provider = ldap` and `auth_provider = ldap` each do?"
options:
  - text: "The first finds users and groups in LDAP, and the second checks their passwords by binding to it"
    correct: true
  - "The first binds as the admin, and the second as the user"
  - "The first is for NSS, and the second makes homes"
  - "Both name the server, the second as a backup"
explain: "Each kind of work has its provider, and they can differ: users from LDAP, passwords checked by Kerberos, say. The server is `ldap_uri`."
```

```quiz
id: ll-enumerate
question: "On a machine with SSSD, `getent passwd kim` finds `kim`, and `getent passwd` lists no directory users. Why?"
options:
  - text: "`enumerate` is false by default, so SSSD answers for names it is asked about and never lists the directory"
    correct: true
  - "`getent passwd` reads `/etc/passwd` and never asks NSS"
  - "The cache has expired"
  - "Anonymous users may not list the directory"
explain: "Listing every user of a large directory is slow for the server and for every machine; `enumerate = true` turns it on for small ones."
```

```quiz
id: ll-cache
question: "An admin changed `sam`'s `loginShell` in the directory, and `getent passwd sam` on a client still prints the old one. What makes the client ask the server again?"
options:
  - text: "`sudo sss_cache -u sam`"
    correct: true
  - "`sudo systemctl reload nscd`"
  - "`getent -s files passwd sam`"
  - "Nothing: the cache holds entries until `sssd` restarts"
explain: "`sss_cache` marks entries out of date: `-u` a user, `-g` a group, `-E` all of them. Otherwise they last `entry_cache_timeout`, 90 minutes by default."
```

```quiz
id: ll-starttls
question: "`sssd.conf` has `ldap_uri = ldap://ldap.lab.test` and no other TLS option, and the client does not trust the CA that signed the server's certificate. What happens?"
options:
  - text: "StartTLS fails on the certificate, and SSSD goes offline: no lookups or logins from the server"
    correct: true
  - "SSSD talks to the server in clear, since the URI is `ldap://`"
  - "SSSD accepts the certificate, since `ldap_tls_reqcert` is `allow`"
  - "SSSD falls back to `ldaps://`"
explain: "`ldap_id_use_start_tls` and `ldap_tls_reqcert = demand` are the defaults. The client needs the CA, in the system's store or in `ldap_tls_cacert`."
```

```quiz
id: ll-mkhomedir
question: "On Ubuntu, how does a home get made for every directory user on their first login?"
options:
  - text: "`sudo pam-auth-update --enable mkhomedir`, which adds `pam_mkhomedir` to `common-session`"
    correct: true
  - "`create_homedir = true` in `sssd.conf`"
  - "`useradd -m` for each user"
  - "`CREATE_HOME yes` in `/etc/login.defs`"
explain: "`pam_mkhomedir` copies `/etc/skel` when a session opens for a user without a home; its profile is off by default. `mkhomedir_helper USER` does it without a login."
```

```quiz
id: ll-ssf
question: "`cn=config` has `olcSecurity: ssf=64`. What does `ldapsearch -x -H ldap://ldap.lab.test …`, without `-Z`, get?"
options:
  - text: "`Confidentiality required (13)`"
    correct: true
  - "Its entries, since a search needs no password"
  - "`Invalid credentials (49)`"
  - "No answer: the server closes plain connections"
explain: "Every operation must have the strength set, and a plain connection has `0`; only StartTLS itself is allowed, so that a client can start it."
```

```quiz
id: ll-offline
question: "`slapd` is down. `kim` logged in on the client yesterday, and `alex` never did. With `cache_credentials = true`, who can log in with their password?"
options:
  - text: "`kim` only"
    correct: true
  - "Both, since SSSD has both in its cache after a lookup"
  - "Neither: a password needs the server"
  - "`alex` only"
explain: "SSSD keeps a hash of a password that worked; a lookup caches the user, never a password, which only the server had."
```

```task
id: ll-sssd
title: Logins from the directory
goal: |
  On `lab1`, the directory takes encrypted connections only, with `olcSecurity: ssf=64`, and the lab's root CA is `/srv/ca/root/ca.crt`. Give `lab1` itself the directory's users: configure SSSD with a domain `lab` that finds users and checks passwords at `ldap://ldap.lab.test`, under `dc=lab,dc=test`, and start it, so that `sam`, password `Sam-dir-26`, is a user with their groups. Leave `olcSecurity` as it is.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ldap-lab tls; printf "dn: cn=config\nchangetype: modify\nreplace: olcSecurity\nolcSecurity: ssf=64\n" | ldapmodify -Q -Y EXTERNAL -H ldapi:///' >/dev/null 2>&1
hints:
  - '`/etc/sssd/sssd.conf`, with `[sssd]` naming `services = nss, pam` and `domains = lab`, and `[domain/lab]` with `id_provider`, `auth_provider`, `ldap_uri` and `ldap_search_base`.'
  - 'StartTLS is the default; `ldap_tls_cacert` names the CA.'
  - 'The file must be root''s, mode 600, or `sssd` will not start.'
checks:
  - name: sam is a user of lab1
    run: |
      lab run 'for i in 1 2 3 4 5 6 7 8 9 10; do getent passwd sam && break; sleep 1; done'
    expect: "sam:*:10003:10000:Sam Reyes:/home/sam:/bin/bash"
  - name: sam's groups are team and ops
    run: |
      lab run 'id -Gn sam'
    expect: "team ops"
  - name: sam's password works through PAM
    run: |
      lab run 'printf "Sam-dir-26\n" | sssctl user-checks sam -a auth -s login 2>&1 | grep -o "pam_authenticate for user \[sam\]: .*"'
    expect: "pam_authenticate for user [sam]: Success"
  - name: the server still requires TLS
    run: |
      lab run 'ldapsearch -Q -LLL -Y EXTERNAL -H ldapi:/// -b cn=config -s base olcSecurity | sed -n "s/^olcSecurity: //p"'
    expect: "ssf=64"
solution: |
  lab run 'printf "%s\n" "[sssd]" "services = nss, pam" "domains = lab" "" "[domain/lab]" "id_provider = ldap" "auth_provider = ldap" "ldap_uri = ldap://ldap.lab.test" "ldap_search_base = dc=lab,dc=test" "ldap_tls_cacert = /srv/ca/root/ca.crt" "cache_credentials = true" > /etc/sssd/sssd.conf && chmod 600 /etc/sssd/sssd.conf && systemctl restart sssd'
```

```task
id: ll-access
title: Only ops logs in
goal: |
  SSSD on `lab1` gives the machine the directory's users. Let only the members of the directory's group `ops` log in through it: everyone else from the directory is refused at login, and is still a user that `getent` finds.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ldap-lab tls; printf "%s\n" "[sssd]" "services = nss, pam" "domains = lab" "" "[domain/lab]" "id_provider = ldap" "auth_provider = ldap" "ldap_uri = ldap://ldap.lab.test" "ldap_search_base = dc=lab,dc=test" "ldap_tls_cacert = /srv/ca/root/ca.crt" "cache_credentials = true" > /etc/sssd/sssd.conf; chmod 600 /etc/sssd/sssd.conf; systemctl restart sssd' >/dev/null 2>&1
hints:
  - 'An `access_provider` in `[domain/lab]` decides who may log in, in PAM''s account step.'
  - '`access_provider = simple`, with `simple_allow_groups`; then restart `sssd`.'
  - '`sssctl user-checks USER -a acct -s login` tests the account step.'
checks:
  - name: sam, in ops, may log in
    run: |
      lab run 'sssctl user-checks sam -a acct -s login 2>&1 | grep "^pam_acct_mgmt: "'
    expect: "pam_acct_mgmt: Success"
  - name: kim, not in ops, is refused
    run: |
      lab run 'sssctl user-checks kim -a acct -s login 2>&1 | grep "^pam_acct_mgmt: "'
    expect: "pam_acct_mgmt: Permission denied"
  - name: kim is still a user
    run: |
      lab run 'getent passwd kim'
    expect: "kim:*:10001:10000:Kim Lee:/home/kim:/bin/bash"
solution: |
  lab run 'sed -i "/^\[domain\/lab\]/a access_provider = simple\nsimple_allow_groups = ops" /etc/sssd/sssd.conf && systemctl restart sssd'
```

```task
id: ll-home
title: Homes for directory users
goal: |
  SSSD on `lab1` gives the machine the directory's users, and none of them has a home. Make every directory user's home on their first login, from `/etc/skel` and with the system's `HOME_MODE`; and make `alex`'s home now, without a login.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ldap-lab tls; printf "%s\n" "[sssd]" "services = nss, pam" "domains = lab" "" "[domain/lab]" "id_provider = ldap" "auth_provider = ldap" "ldap_uri = ldap://ldap.lab.test" "ldap_search_base = dc=lab,dc=test" "ldap_tls_cacert = /srv/ca/root/ca.crt" "cache_credentials = true" > /etc/sssd/sssd.conf; chmod 600 /etc/sssd/sssd.conf; systemctl restart sssd' >/dev/null 2>&1
hints:
  - '`pam_mkhomedir` has a profile for `pam-auth-update`; `DEBIAN_FRONTEND=noninteractive` keeps it from asking.'
  - '`mkhomedir_helper USER` makes one home now.'
checks:
  - name: pam_mkhomedir is in common-session
    run: |
      lab run 'grep -c pam_mkhomedir /etc/pam.d/common-session'
    expect: "1"
  - name: a session for sam makes sam's home, mode 750
    run: |
      lab run 'sssctl user-checks sam -a open -s login >/dev/null 2>&1; stat -c "%U %G %a" /home/sam'
    expect: "sam team 750"
  - name: alex has a home from /etc/skel
    run: |
      lab run 'stat -c "%U %G" /home/alex && test -f /home/alex/.profile && echo skel'
    expect: |
      alex team
      skel
solution: |
  lab run 'DEBIAN_FRONTEND=noninteractive pam-auth-update --enable mkhomedir && mkhomedir_helper alex'
```
