---
id: ftp-and-sftp
title: "FTP and SFTP"
summary: "lab1 serves files over FTP and lab2 fetches them: the control and data connections, active and passive mode caught in a capture, vsftpd with local users in a chroot and an anonymous area, Pure-FTPd and the options its Debian wrapper builds from one file each, where ProFTPD fits, and an account that may only use SFTP, locked in a directory of its own by OpenSSH."
minutes: 60
objectives:
  - Say how FTP's control and data connections work, and tell active from passive mode in a packet capture
  - Run vsftpd with local users locked in their home directories and an anonymous, read-only area, from `vsftpd.conf`
  - Run Pure-FTPd, set it up through `/etc/pure-ftpd/conf`, and read the command-line options it runs with
  - Say where ProFTPD fits, and why FTP's passwords and files cross the network in the clear
  - Set up an account that may only use SFTP, chrooted with OpenSSH's `ChrootDirectory` and `internal-sftp`
sources:
  - title: "RFC 959: File Transfer Protocol (FTP)"
    url: https://www.rfc-editor.org/rfc/rfc959
  - title: "RFC 2428: FTP Extensions for IPv6 and NATs"
    url: https://www.rfc-editor.org/rfc/rfc2428
  - title: "RFC 4217: Securing FTP with TLS"
    url: https://www.rfc-editor.org/rfc/rfc4217
  - title: "vsftpd.conf(5)"
    url: https://manpages.debian.org/unstable/vsftpd/vsftpd.conf.5.en.html
  - title: "pure-ftpd(8)"
    url: https://manpages.debian.org/unstable/pure-ftpd-common/pure-ftpd.8.en.html
  - title: "pure-ftpd-wrapper(8)"
    url: https://manpages.debian.org/unstable/pure-ftpd-common/pure-ftpd-wrapper.8.en.html
  - title: "sshd_config(5)"
    url: https://man.openbsd.org/sshd_config
  - title: "sftp-server(8)"
    url: https://man.openbsd.org/sftp-server
  - title: "sftp(1)"
    url: https://man.openbsd.org/sftp
  - title: "SSH File Transfer Protocol, draft-ietf-secsh-filexfer-02"
    url: https://datatracker.ietf.org/doc/html/draft-ietf-secsh-filexfer-02
resources:
  - title: "vsftpd"
    url: https://security.appspot.com/vsftpd.html
    kind: tool
    note: "vsftpd's home page, by its author: why it was written, its security record, and the full list of its settings."
  - title: "Pure-FTPd documentation"
    url: https://www.pureftpd.org/project/pure-ftpd/doc/
    kind: docs
    note: "Every option of `pure-ftpd`, with virtual users in PureDB, TLS and the upload script."
  - title: "ProFTPD documentation"
    url: https://github.com/proftpd/proftpd/tree/master/doc
    kind: docs
    note: "ProFTPD's directives and how-tos, in its source tree: the Apache-like `proftpd.conf`, its modules, and `mod_sftp`."
---

## Two connections

**FTP**, the File Transfer Protocol, is older than the web: RFC 959, from 1985, is its last full rewrite. A client opens a **control connection** to the server's TCP port **21** and sends commands as lines of text, `USER`, `PASS`, `CWD`, `LIST`, `RETR` to fetch a file, `STOR` to send one, and the server answers each with a three-digit **reply code** and a message: `2xx` done, `3xx` go on, `4xx` failed for now, `5xx` failed. Every listing and every file then goes over a **data connection** of its own, opened for it and closed after it, and who opens it is the **mode**:

- **Active**: the client listens on a port, sends `PORT`, or `EPRT` for IPv6, with its address and that port, and the server connects to it, from its own port 20.
- **Passive**: the client sends `PASV`, or `EPSV`, the server listens on a port and says which, and the client connects to it.

Active mode makes the server connect to the client, which a firewall or NAT in front of the client stops, so clients use passive mode now, and the server's firewall has to open the range of ports it listens on. Everything goes in the clear: the password in `PASS`, and every file. **FTPS**, RFC 4217, wraps both connections in TLS. **SFTP** is another protocol altogether, a subsystem of SSH with nothing of FTP in it but the job, and is the end of this lesson.

## vsftpd

**vsftpd**, the very secure FTP daemon, is Ubuntu's FTP server, and lab1 has it, not started. On node 1, it starts, now and at every boot:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ systemctl is-enabled vsftpd
disabled

$ sudo systemctl enable --now vsftpd
Synchronizing state of vsftpd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable vsftpd
Created symlink '/etc/systemd/system/multi-user.target.wants/vsftpd.service' → '/usr/lib/systemd/system/vsftpd.service'.

$ sudo ss -Hltnp 'sport = :21'
LISTEN             0                  32                             *:21                          *:*              users:(("vsftpd",pid=244,fd=3))

$ grep -Ev '^\s*(#|$)' /etc/vsftpd.conf
listen=NO
listen_ipv6=YES
anonymous_enable=NO
local_enable=YES
dirmessage_enable=YES
use_localtime=YES
xferlog_enable=YES
connect_from_port_20=YES
secure_chroot_dir=/var/run/vsftpd/empty
pam_service_name=vsftpd
rsa_cert_file=/etc/ssl/certs/ssl-cert-snakeoil.pem
rsa_private_key_file=/etc/ssl/private/ssl-cert-snakeoil.key
ssl_enable=NO
```

`*:21` is every address, IPv4 and IPv6. **`/etc/vsftpd.conf`** is `setting=value` lines, with no spaces around the `=`:

| Setting | What it does |
|---|---|
| `listen=NO`, `listen_ipv6=YES` | vsftpd runs as a daemon of its own, listening on IPv6, which takes IPv4 too |
| `anonymous_enable=NO` | No anonymous logins |
| `local_enable=YES` | The machine's own users may log in, with their passwords, through PAM's `vsftpd` service |
| `dirmessage_enable=YES` | Show a directory's `.message` file when a client goes into it |
| `use_localtime=YES` | List times in the server's time zone, not UTC |
| `xferlog_enable=YES` | Log every transfer, to `/var/log/vsftpd.log` |
| `connect_from_port_20=YES` | Open active-mode data connections from port 20 |
| `secure_chroot_dir` | An empty directory vsftpd locks its own unprivileged parts in |
| `rsa_cert_file`, `rsa_private_key_file`, `ssl_enable=NO` | The certificate for FTPS, which is off |

What is not there is off: **`write_enable`** is `NO`, so no user may change anything.

## Local users

On node 1, a user to log in as. `chpasswd` sets the password from standard input:

```console runnable node=1
$ sudo useradd -m alex 2>/dev/null

$ echo 'alex:Blue-river7' | sudo chpasswd 2>/dev/null

$ echo 'From lab1.' | sudo -u alex tee /home/alex/notes.txt
From lab1.
```

`2>/dev/null` hides the `sss_cache` lines *Samba* explained. On node 2, lab2's FTP client is **`ftp`**, tnftp, which reads its commands from standard input as well as from a prompt: **`-n`** leaves the login to the `user` command, and **`-v`** prints every reply from the server:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ printf '%s\n' 'user alex Blue-river7' 'pwd' 'ls' 'get notes.txt /tmp/notes.txt' 'put /etc/hostname up.txt' 'bye' | ftp -n -v 10.200.1.2
Connected to 10.200.1.2.
220 (vsFTPd 3.0.5)
331 Please specify the password.
230 Login successful.
Remote system type is UNIX.
Using binary mode to transfer files.
Remote directory: /home/alex
229 Entering Extended Passive Mode (|||51860|)
150 Here comes the directory listing.
-rw-rw-r--    1 1001     1001           11 Nov 01 01:55 notes.txt
226 Directory send OK.
local: /tmp/notes.txt remote: notes.txt
229 Entering Extended Passive Mode (|||32129|)
150 Opening BINARY mode data connection for notes.txt (11 bytes).
100% |*******************************************************************************************************************|    11      976.56 KiB/s    00:00 ETA
226 Transfer complete.
11 bytes received in 00:00 (89.51 KiB/s)
local: /etc/hostname remote: up.txt
229 Entering Extended Passive Mode (|||50562|)
550 Permission denied.
221 Goodbye.
```

`220` is the server's greeting, `331` asks for the password and `230` lets `alex` in, in their home directory. Each `ls` and `get` opened a data connection: `229 Entering Extended Passive Mode` is the server's answer to `EPSV`, with the port it listens on, a different one each time, which the client connected to. The `put` got `550 Permission denied`: `write_enable` is off. On node 1, writes go on, and so does the chroot, **`chroot_local_user`**, which locks each user in their home directory, so `/` is their home and the rest of the machine is out of reach:

```console runnable node=1
$ printf '%s\n' write_enable=YES chroot_local_user=YES | sudo tee -a /etc/vsftpd.conf
write_enable=YES
chroot_local_user=YES

$ sudo systemctl restart vsftpd
```

On node 2:

```console runnable node=2
$ printf '%s\n' 'user alex Blue-river7' 'pwd' 'bye' | ftp -n -v 10.200.1.2
Connected to 10.200.1.2.
220 (vsFTPd 3.0.5)
331 Please specify the password.
500 OOPS: vsftpd: refusing to run with writable root inside chroot()
Login failed.
421 Service not available, remote server has closed connection.
Unable to determine remote directory
```

vsftpd refuses a chroot the user can write in: a user who can write in their own `/` can put an `/etc` of their own there and trick a program that runs in the chroot into reading it. There are two ways out: a home directory the user cannot write in, with a directory inside it they can, which is the safer; or **`allow_writeable_chroot=YES`**, which tells vsftpd to take the risk. On node 1, the first:

```console runnable node=1
$ sudo chmod a-w /home/alex

$ sudo install -d -o alex -g alex /home/alex/upload
```

On node 2:

```console runnable node=2
$ printf '%s\n' 'user alex Blue-river7' 'pwd' 'cd /etc' 'put /etc/hostname upload/up.txt' 'ls upload' 'bye' | ftp -n -v 10.200.1.2
Connected to 10.200.1.2.
220 (vsFTPd 3.0.5)
331 Please specify the password.
230 Login successful.
Remote system type is UNIX.
Using binary mode to transfer files.
Remote directory: /
550 Failed to change directory.
local: /etc/hostname remote: upload/up.txt
229 Entering Extended Passive Mode (|||15506|)
150 Ok to send data.
100% |*******************************************************************************************************************|     5      212.29 KiB/s    00:00 ETA
226 Transfer complete.
5 bytes sent in 00:00 (42.83 KiB/s)
229 Entering Extended Passive Mode (|||60288|)
150 Here comes the directory listing.
-rw-------    1 1001     1001            5 Nov 01 01:55 up.txt
226 Directory send OK.
221 Goodbye.
```

`/` is `alex`'s home now, and there is no `/etc` in it. The file arrived with mode `600`: vsftpd's **`local_umask`** is `077`, and Ubuntu's commented-out `local_umask=022` is the usual change. Two lists keep users out:

- **`/etc/ftpusers`**, read through PAM: users who may never log in by FTP, root and the system's own accounts.
- **`/etc/vsftpd.user_list`**, with **`userlist_enable=YES`**: users turned away before they are asked for a password, or, with **`userlist_deny=NO`**, the only ones let in.

On node 2, root is turned away:

```console runnable node=2
$ printf '%s\n' 'user root anything' 'bye' | ftp -n -v 10.200.1.2
Connected to 10.200.1.2.
220 (vsFTPd 3.0.5)
331 Please specify the password.
530 Login incorrect.
Login failed.
221 Goodbye.
```

## Anonymous FTP

**Anonymous FTP** lets anyone log in with the user `anonymous`, or `ftp`, and any password, by custom an email address, to a public area. vsftpd locks anonymous users in the home directory of the Linux user `ftp`, which Ubuntu makes `/srv/ftp`, or in **`anon_root`**. On node 1, anonymous logins go on, with the passive ports in a range of ten, `30000` to `30009`, that a firewall can open:

```console runnable node=1
$ getent passwd ftp
ftp:x:108:112:ftp daemon:/srv/ftp:/usr/sbin/nologin

$ sudo install -d /srv/ftp/pub

$ echo 'Welcome to lab1.' | sudo tee /srv/ftp/pub/welcome.txt
Welcome to lab1.

$ sudo sed -i 's/^anonymous_enable=NO/anonymous_enable=YES/' /etc/vsftpd.conf

$ printf '%s\n' pasv_min_port=30000 pasv_max_port=30009 | sudo tee -a /etc/vsftpd.conf
pasv_min_port=30000
pasv_max_port=30009

$ sudo systemctl restart vsftpd
```

On node 2, `curl` speaks FTP too, and logs in as `anonymous` when no user is given:

```console runnable node=2
$ curl -s ftp://10.200.1.2/pub/welcome.txt
Welcome to lab1.

$ curl -s ftp://10.200.1.2/
drwxr-xr-x    2 0        0              60 Nov 01 01:55 pub

$ curl -s -T /etc/hostname ftp://10.200.1.2/pub/; echo "exit $?"
exit 25
```

Anonymous users may read and not write: exit 25 is `curl`'s *upload failed*. An upload area for them needs **`anon_upload_enable=YES`**, `write_enable`, and a directory the `ftp` user may write, inside an anonymous root it may not.

## Active and passive, on the wire

A capture shows which side opened each connection. On node 2, `tcpdump` catches only the packets that open a TCP connection, the ones with nothing but `SYN` set, while `curl` fetches the file once in passive mode and once in active mode, **`--ftp-port -`**, on an address of the client's choosing:

```console runnable node=2
$ sudo sh -c 'timeout 30 tcpdump -l -n --immediate-mode -i any -c 4 "tcp[tcpflags] == tcp-syn" > /tmp/syn.txt 2>/dev/null &'

$ curl -s ftp://10.200.1.2/pub/welcome.txt
Welcome to lab1.

$ curl -s --ftp-port - ftp://10.200.1.2/pub/welcome.txt
Welcome to lab1.

$ while pgrep -x tcpdump >/dev/null; do sleep 0.2; done; awk '{print $3, $5, $6, $7}' /tmp/syn.txt
Out 10.200.2.2.59276 > 10.200.1.2.21:
Out 10.200.2.2.52986 > 10.200.1.2.30009:
Out 10.200.2.2.59284 > 10.200.1.2.21:
In 10.200.1.2.20 > 10.200.2.2.57265:
```

Four connections opened, all from lab2 but the last. The first fetch, passive: lab2 to port 21, the control connection, then lab2 to a port of lab1's passive range, `30000` to `30009`, for the file. The second, active: lab2 to 21 again, and then **lab1** to lab2, from port 20, to the port lab2 sent in `EPRT`. A firewall in front of lab2 that lets out only what lab2 starts would have stopped the last one. tnftp's `passive` command turns passive mode off, and its replies show the same:

```console runnable node=2
$ printf '%s\n' 'user anonymous x' 'passive' 'ls pub' 'bye' | ftp -n -v 10.200.1.2 | grep -E '^(Passive|200|229|150)'
Passive mode: off; fallback to active mode: off.
200 EPRT command successful. Consider using EPSV.
150 Here comes the directory listing.
```

## Pure-FTPd

**Pure-FTPd** is another small FTP server, with virtual users of its own, quotas and an upload script. It and vsftpd are both Ubuntu's `ftp-server`, and only one can be installed at a time; the lab machine keeps Pure-FTPd's packages in `/srv/pure-ftpd`. On node 1, they go in, with **`DEBIAN_FRONTEND=noninteractive`** so the packages ask no questions, and vsftpd comes out with them:

```console runnable node=1
$ ls /srv/pure-ftpd
openbsd-inetd_0.20221205-3build5_arm64.deb  pure-ftpd_1.0.50-2.2build4_arm64.deb  update-inetd_4.54build1_all.deb
pure-ftpd-common_1.0.50-2.2build4_all.deb   tcpd_7.6.q-36build2_arm64.deb

$ sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q /srv/pure-ftpd/*.deb 2>&1 | grep -E '^(Removing|Setting up)'
Removing vsftpd (3.0.5-0.4) ...
Setting up pure-ftpd-common (1.0.50-2.2build4) ...
Setting up update-inetd (4.54build1) ...
Setting up tcpd (7.6.q-36build2) ...
Setting up openbsd-inetd (0.20221205-3build5) ...
Setting up pure-ftpd (1.0.50-2.2build4) ...

$ systemctl is-active pure-ftpd
active
```

`pure-ftpd` has no configuration file of its own: everything is a command-line option. Debian's **`pure-ftpd-wrapper`** builds them from a directory, **`/etc/pure-ftpd/conf/`**, with one file for each option, named after it, holding its value. On node 1:

```console runnable node=1
$ grep . /etc/pure-ftpd/conf/*
/etc/pure-ftpd/conf/AltLog:clf:/var/log/pure-ftpd/transfer.log
/etc/pure-ftpd/conf/FSCharset:UTF-8
/etc/pure-ftpd/conf/MinUID:1000
/etc/pure-ftpd/conf/NoAnonymous:yes
/etc/pure-ftpd/conf/PAMAuthentication:yes
/etc/pure-ftpd/conf/PureDB:/etc/pure-ftpd/pureftpd.pdb
/etc/pure-ftpd/conf/TLSCipherSuite:HIGH
/etc/pure-ftpd/conf/UnixAuthentication:no

$ sudo pure-ftpd-wrapper --show-options
-l pam -J HIGH -E -u 1000 -O clf:/var/log/pure-ftpd/transfer.log -g /var/run/pure-ftpd/pure-ftpd.pid

$ ps -o args= -C pure-ftpd
pure-ftpd (SERVER)
```

**`--show-options`** prints the options the files add up to, which is the way to see them: `pure-ftpd` rewrites its own process title, so `ps` shows `pure-ftpd (SERVER)` and not its options. The important Pure-FTPd command line options, each with the file that sets it:

| Option | File in `conf/` | What it does |
|---|---|---|
| `-A`, `--chrooteveryone` | `ChrootEveryone` | Lock every user in their home directory |
| `-a GID`, `--trustedgid` | `TrustedGID` | Lock everyone but the members of one group |
| `-E`, `--noanonymous` | `NoAnonymous` | No anonymous logins |
| `-e`, `--anonymousonly` | `AnonymousOnly` | Only anonymous logins |
| `-i`, `--anonymouscantupload` | `AnonymousCantUpload` | Anonymous users may not upload |
| `-l METHOD`, `--login` | `PAMAuthentication`, `UnixAuthentication`, `PureDB` | How users log in: `pam`, `unix`, or `puredb:FILE`, virtual users made with `pure-pw` |
| `-u UID`, `--minuid` | `MinUID` | Turn away users below this ID: root and the system's accounts |
| `-p FIRST:LAST`, `--passiveportrange` | `PassivePortRange` | The passive ports, a range a firewall can open |
| `-c N`, `--maxclientsnumber` | `MaxClientsNumber` | The most clients at once |
| `-C N`, `--maxclientsperip` | `MaxClientsPerIP` | The most from one address |
| `-I MINUTES`, `--maxidletime` | `MaxIdleTime` | Disconnect an idle client |
| `-j`, `--createhomedir` | `CreateHomeDir` | Make a user's home directory at their first login |
| `-U FILE:DIR`, `--umask` | `Umask` | The umask of uploaded files and directories |
| `-n FILES:MB`, `--quota` | `Quota` | The most files and megabytes a user may have |
| `-Y N`, `--tls` | `TLS` | `1` allows TLS, `2` requires it, `0` turns it off |
| `-O FORMAT:FILE`, `--altlog` | `AltLog` | A transfer log, `clf`, `stats` or `w3c` |
| `-S ADDRESS,PORT`, `--bind` | `Bind` | The address and port to listen on |
| `-B`, `--daemonize` | | Run in the background, as the wrapper does |

On node 1, every user goes into a chroot, and the passive ports into a range; the wrapper reads the files again when the server restarts:

```console runnable node=1
$ echo yes | sudo tee /etc/pure-ftpd/conf/ChrootEveryone
yes

$ echo '30000 30009' | sudo tee /etc/pure-ftpd/conf/PassivePortRange
30000 30009

$ sudo systemctl restart pure-ftpd

$ sudo pure-ftpd-wrapper --show-options
-l pam -p 30000:30009 -A -J HIGH -E -u 1000 -O clf:/var/log/pure-ftpd/transfer.log -g /var/run/pure-ftpd/pure-ftpd.pid
```

On node 2:

```console runnable node=2
$ printf '%s\n' 'user alex Blue-river7' 'pwd' 'ls' 'bye' | ftp -n -v 10.200.1.2
Connected to 10.200.1.2.
220---------- Welcome to Pure-FTPd [privsep] [TLS] ----------
220-You are user number 1 of 5 allowed.
220-Local time is now 01:56. Server port: 21.
220-This is a private system - No anonymous login
220-IPv6 connections are also welcome on this server.
220 You will be disconnected after 15 minutes of inactivity.
331 User alex OK. Password required
230 OK. Current restricted directory is /
Remote system type is UNIX.
Using binary mode to transfer files.
Remote directory: /
229 Extended Passive mode OK (|||30009|)
150 Accepted data connection
-rw-rw-r--    1 alex       alex               11 Nov  1 01:55 notes.txt
drwxr-xr-x    2 alex       alex               60 Nov  1 01:55 upload
226-Options: -l
226 2 matches total
221-Goodbye. You uploaded 0 and downloaded 0 kbytes.
221 Logout.
```

The greeting says what the options did: 5 clients at once, Debian's default, no anonymous logins, 15 minutes of idleness. `Current restricted directory is /` is the chroot, and the passive port is in the range. Pure-FTPd does not refuse a home the user can write in, as vsftpd does.

## ProFTPD

**ProFTPD** is the third of Linux's FTP servers, and the biggest: one configuration file, `/etc/proftpd/proftpd.conf`, written like Apache's, with `<Directory>`, `<Limit>`, `<VirtualHost>` and `<Anonymous>` sections, and modules for TLS, SQL and LDAP users, quotas, and `mod_sftp`, which serves SFTP and SCP itself, without OpenSSH. It is the choice for a server with many virtual hosts or users in a database; vsftpd for a small one that has to be safe; Pure-FTPd in between. It is not installed here.

## SFTP

**SFTP** runs over SSH, port 22, one encrypted connection for everything, with the user's SSH login, by password or key. OpenSSH's server runs **`sftp-server`** for each SFTP session, or, with **`internal-sftp`**, the same code inside `sshd` itself, which needs no program in the user's chroot. An account that may use SFTP and nothing else needs three settings in a **`Match`** block, which applies settings to some users only:

- **`ChrootDirectory`**: the directory the user is locked in. OpenSSH requires it, and every directory above it, to be owned by root and writable by nobody else.
- **`ForceCommand internal-sftp`**: whatever the user asks for, a shell or a command, they get SFTP.
- **`AllowTcpForwarding no`** and **`X11Forwarding no`**: no tunnels through the account.

On node 1, a group for such accounts and one account in it, `dropbox`, with no shell, a chroot of root's with an `upload` directory of its own, and the `Match` block in a file of its own in `/etc/ssh/sshd_config.d/`:

```console runnable node=1
$ sudo groupadd sftponly
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?

$ sudo useradd -m -G sftponly -s /usr/sbin/nologin dropbox 2>/dev/null

$ sudo install -d -m 755 /srv/sftp/dropbox

$ sudo install -d -o dropbox -g dropbox /srv/sftp/dropbox/upload

$ sudo tee /etc/ssh/sshd_config.d/sftponly.conf <<'EOF'
> Match Group sftponly
>     ChrootDirectory /srv/sftp/%u
>     ForceCommand internal-sftp
>     AllowTcpForwarding no
>     X11Forwarding no
> EOF
Match Group sftponly
    ChrootDirectory /srv/sftp/%u
    ForceCommand internal-sftp
    AllowTcpForwarding no
    X11Forwarding no

$ sudo sshd -t
```

`%u` is the user's name. **`sshd -t`** checks the configuration and prints nothing when it is good. **`sshd -T`** prints every setting, and with **`-C`** the settings a connection would get, from the user, host and address it names, which is how to check a `Match` block without logging in:

```console runnable node=1
$ sudo sshd -T -C user=dropbox,host=lab2,addr=10.200.2.2 | grep -E '^(chrootdirectory|forcecommand|allowtcpforwarding|x11forwarding) '
x11forwarding no
allowtcpforwarding no
forcecommand internal-sftp
chrootdirectory /srv/sftp/%u

$ sudo sshd -T -C user=alex,host=lab2,addr=10.200.2.2 | grep -E '^(chrootdirectory|forcecommand) '
forcecommand none
chrootdirectory none
```

`dropbox` gets the block, and `alex`, who is not in the group, does not. On node 1, SSH starts, and `dropbox` gets a key, which the learner on lab1 logs in with, to lab1's own address:

```console runnable node=1
$ sudo systemctl start ssh

$ install -d -m 700 ~/.ssh

$ ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/dropbox

$ sudo install -d -o dropbox -g dropbox -m 700 /home/dropbox/.ssh

$ sudo install -o dropbox -g dropbox -m 600 ~/.ssh/dropbox.pub /home/dropbox/.ssh/authorized_keys

$ printf '%s\n' 'pwd' 'ls -l' 'put /etc/hostname upload/' 'cd /etc' | sftp -b - -i ~/.ssh/dropbox -o StrictHostKeyChecking=accept-new dropbox@10.200.1.2
Warning: Permanently added '10.200.1.2' (ED25519) to the list of known hosts.
sftp> pwd
Remote working directory: /
sftp> ls -l
drwxr-xr-x    ? 1002     1003           40 Nov  1 01:56 upload
sftp> put /etc/hostname upload/
sftp> cd /etc
stat remote: No such file or directory

$ ssh -i ~/.ssh/dropbox dropbox@10.200.1.2 cat /etc/passwd
This service allows sftp connections only.
```

**`-b -`** runs `sftp`'s commands from standard input, and stops at the first that fails, here `cd /etc`: there is no `/etc` in the chroot. That is also why `ls -l` shows the owner and group as numbers and the link count as `?`: with no `/etc/passwd` in the chroot, `internal-sftp` has no names to give them. The key's `ssh` login with a command got SFTP instead, which a shell cannot use. The chroot's owner matters, and `sshd` says so only in its log. On node 1, the chroot is given to `dropbox`:

```console runnable node=1
$ sudo chown dropbox /srv/sftp/dropbox

$ echo pwd | sftp -b - -i ~/.ssh/dropbox dropbox@10.200.1.2
Read from remote host 10.200.1.2: Connection reset by peer
client_loop: send disconnect: Broken pipe
Connection closed

$ sudo journalctl -b -t sshd-session -o cat | grep chroot | tail -1
fatal: bad ownership or modes for chroot directory "/srv/sftp/dropbox"

$ sudo chown root /srv/sftp/dropbox
```

The client only learns the connection closed. The reason is in the journal under **`sshd-session`**, the process that serves one connection: **`-t`** picks entries by the program that wrote them. `journalctl -u ssh` misses this one, since by the time it is written the login has moved the process into the user's session, out of `ssh.service`. On node 1 and node 2, the lab machines stop:

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **FTP over the internet for anything private.** The password and every file cross the network in the clear; use SFTP, or FTPS.
- **Opening port 21 in a firewall and nothing else.** Passive data connections go to other ports: fix them with `pasv_min_port` and `pasv_max_port`, or `PassivePortRange`, and open that range.
- **Active mode through a NAT or a client's firewall.** The server's connection back to the client is stopped; clients use passive mode for this reason.
- **`chroot_local_user=YES` with a home the user can write.** vsftpd answers `500 OOPS: refusing to run with writable root inside chroot()`; make the home unwritable with a directory inside it that is, or set `allow_writeable_chroot=YES` knowingly.
- **Spaces around `=` in `vsftpd.conf`.** vsftpd reads `write_enable = YES` as a setting called `write_enable `, and will not start.
- **Looking for Pure-FTPd's options in `ps`.** It rewrites its process title; `pure-ftpd-wrapper --show-options` prints them.
- **An SFTP chroot owned by the user.** `sshd` closes the connection and logs `bad ownership or modes for chroot directory`; root owns the chroot, and the user a directory inside it.
- **`ForceCommand internal-sftp` without a `Match` block.** It applies to every user, the administrators too, and nobody gets a shell any more.
```

```quiz
id: ff-modes
question: "An FTP client sends `EPSV`, and the server answers `229 Entering Extended Passive Mode (|||30004|)`. Which side opens the data connection, and to which port?"
options:
  - text: "The client, to port 30004 on the server"
    correct: true
  - "The server, to port 30004 on the client"
  - "The server, from port 20, to a port the client chose"
  - "The client, to port 20 on the server"
explain: "Passive mode: the server listens and says where, and the client connects. In active mode the server connects from port 20 to the port the client sent in `PORT` or `EPRT`."
```

```quiz
id: ff-capture
question: "A capture of SYN packets shows `10.0.0.1.20 > 10.0.0.9.51000`, where `10.0.0.1` is an FTP server. What does it show?"
options:
  - text: "An active-mode data connection, opened by the server"
    correct: true
  - "A passive-mode data connection"
  - "The control connection"
  - "An SFTP session"
explain: "Port 20 is the server's active-mode data port, and the server opening a connection to the client is what active mode does. The control connection goes from the client to port 21."
```

```quiz
id: ff-oops
question: "vsftpd answers a login with `500 OOPS: vsftpd: refusing to run with writable root inside chroot()`. What is wrong?"
options:
  - text: "`chroot_local_user` is on, and the user can write in their home directory"
    correct: true
  - "The user is in `/etc/ftpusers`"
  - "`write_enable` is off"
  - "The password is wrong"
explain: "vsftpd will not lock a user in a directory they can write in. Remove the write permission and give them a directory inside it, or set `allow_writeable_chroot=YES`."
```

```quiz
id: ff-anon
question: "Where does vsftpd lock anonymous users, unless `anon_root` says otherwise?"
options:
  - text: "The home directory of the Linux user `ftp`"
    correct: true
  - "`/var/ftp/pub`"
  - "`/home/anonymous`"
  - "The root of the filesystem"
explain: "Anonymous users act as the `ftp` user and are locked in its home directory, which Ubuntu makes `/srv/ftp`."
```

```quiz
id: ff-pure
question: "On Debian or Ubuntu, how is Pure-FTPd told to lock every user in their home directory?"
options:
  - text: "A file `/etc/pure-ftpd/conf/ChrootEveryone` holding `yes`, and a restart"
    correct: true
  - "`chroot_local_user=YES` in `/etc/pure-ftpd/pure-ftpd.conf`"
  - "`ChrootDirectory %h` in a `Match` block"
  - "`pure-ftpd --chroot` in `/etc/ftpusers`"
explain: "Debian's `pure-ftpd-wrapper` turns each file in `conf/` into an option, here `-A`. `chroot_local_user` is vsftpd's, and `ChrootDirectory` OpenSSH's."
```

```quiz
id: ff-pure-ps
question: "Which command shows the options a running Pure-FTPd was started with, on Debian or Ubuntu?"
options:
  - text: "`pure-ftpd-wrapper --show-options`"
    correct: true
  - "`ps -o args= -C pure-ftpd`"
  - "`pure-ftpd --help`"
  - "`systemctl cat pure-ftpd`"
explain: "Pure-FTPd rewrites its process title to `pure-ftpd (SERVER)`, so `ps` hides the options. The wrapper builds them from `/etc/pure-ftpd/conf`, and `--show-options` prints them."
```

```quiz
id: ff-chroot
question: "An SFTP-only account has `ChrootDirectory /srv/sftp/%u`. Who has to own `/srv/sftp/dana`, and what does `dana` upload into?"
options:
  - text: "root, writable by nobody else; `dana` uploads into a directory inside it that `dana` owns"
    correct: true
  - "`dana`, so they can upload into it"
  - "root or `dana`, as long as the mode is `700`"
  - "The `sftponly` group"
explain: "OpenSSH refuses a chroot, or any directory above it, that anyone but root can write, and logs `bad ownership or modes for chroot directory`."
```

```quiz
id: ff-sshd-t
question: "Which command shows the settings `sshd` would give the user `dana` connecting from `10.0.0.9`, without them logging in?"
options:
  - text: "`sshd -T -C user=dana,host=pc9,addr=10.0.0.9`"
    correct: true
  - "`sshd -t`"
  - "`ssh -G dana@server`"
  - "`grep dana /etc/ssh/sshd_config`"
explain: "`-T` prints the settings, and `-C` names a connection for `Match` blocks to match. `sshd -t` only checks the file; `ssh -G` prints the client's own settings."
```

```task
id: ff-anonymous-area
title: An anonymous FTP area
goal: |
  On `lab1`, vsftpd is running, set up as Ubuntu installs it. Let anonymous users log in and read `/srv/ftp`, with no uploads, on passive ports `30000` to `30009` only. `/srv/ftp/pub/welcome.txt` is there. The checks fetch from `lab1` itself, at `10.200.1.2`.
setup: |
  lab stop
  lab run 'install -d /srv/ftp/pub; echo "Welcome to lab1." > /srv/ftp/pub/welcome.txt; systemctl enable --now vsftpd' >/dev/null 2>&1
hints:
  - '`anonymous_enable=YES` in `/etc/vsftpd.conf`, and no spaces around `=`.'
  - '`pasv_min_port=` and `pasv_max_port=`.'
  - '`systemctl restart vsftpd`, then `curl ftp://10.200.1.2/pub/welcome.txt`.'
checks:
  - name: anonymous users read welcome.txt
    timeout: 60
    run: |
      lab run 'for i in $(seq 50); do ss -Hltn "sport = :21" | grep -q . && break; sleep 0.2; done; curl -s ftp://10.200.1.2/pub/welcome.txt'
    expect: "Welcome to lab1."
  - name: the passive port is in 30000 to 30009
    timeout: 60
    run: |
      lab run 'curl -s -v ftp://10.200.1.2/pub/welcome.txt 2>&1 >/dev/null | grep -o "Connecting to 10.200.1.2 ([0-9.]*) port [0-9]*" | grep -oE "[0-9]+$"' | awk '{print ($1 >= 30000 && $1 <= 30009) ? "in range" : "port " $1}'
    expect: "in range"
  - name: they may not upload
    timeout: 60
    run: |
      lab run 'curl -s -T /etc/hostname ftp://10.200.1.2/pub/; echo "exit $?"'
    expect: "exit 25"
solution: |
  lab run 'sed -i "s/^anonymous_enable=NO/anonymous_enable=YES/" /etc/vsftpd.conf; printf "%s\n" pasv_min_port=30000 pasv_max_port=30009 >> /etc/vsftpd.conf; systemctl restart vsftpd'
```

```task
id: ff-local-homes
title: Local users in their homes
goal: |
  On `lab1`, vsftpd is running, set up as Ubuntu installs it, and `alex` has the password `Blue-river7`. Let local users write, lock each in their home directory, and let `alex` upload into `/home/alex/upload`, with `/home/alex` itself not writable by `alex`. The checks log in as `alex` from `lab1` itself, at `10.200.1.2`.
setup: |
  lab stop
  lab run 'useradd -m alex; echo "alex:Blue-river7" | chpasswd; systemctl enable --now vsftpd' >/dev/null 2>&1
hints:
  - '`write_enable=YES` and `chroot_local_user=YES`.'
  - 'vsftpd refuses a chroot the user can write: `chmod a-w /home/alex`, and a directory inside it that `alex` owns.'
  - 'Restart vsftpd after each change to `vsftpd.conf`.'
checks:
  - name: alex uploads into upload
    timeout: 60
    run: |
      lab run 'for i in $(seq 50); do ss -Hltn "sport = :21" | grep -q . && break; sleep 0.2; done; rm -f /home/alex/upload/check.txt; curl -s -u alex:Blue-river7 -T /etc/hostname ftp://10.200.1.2/upload/check.txt; stat -c %U /home/alex/upload/check.txt'
    expect: "alex"
  - name: alex's / is their home
    timeout: 60
    run: |
      lab run 'curl -s -u alex:Blue-river7 ftp://10.200.1.2/ | grep -c " upload$"'
    expect: "1"
  - name: /home/alex is not writable by alex
    run: |
      lab run 'runuser -u alex -- test -w /home/alex && echo writable || echo not writable'
    expect: "not writable"
  - name: chroot_local_user is on
    run: |
      lab run 'grep -cx "chroot_local_user=YES" /etc/vsftpd.conf'
    expect: "1"
solution: |
  lab run 'printf "%s\n" write_enable=YES chroot_local_user=YES >> /etc/vsftpd.conf; chmod a-w /home/alex; install -d -o alex -g alex /home/alex/upload; systemctl restart vsftpd'
```

```task
id: ff-sftp
title: An SFTP-only account
goal: |
  On `lab1`, the user `drop` exists, in the group `sftponly`, with a key the checks log in with. Make every member of `sftponly` an SFTP-only account locked in `/srv/sftp/USER`, with no forwarding, and give `drop` a chroot and an `upload` directory inside it to write in. Start SSH. The checks log in to `lab1` itself, at `10.200.1.2`.
setup: |
  lab stop
  lab run 'groupadd sftponly; useradd -m -G sftponly -s /usr/sbin/nologin drop; install -d -m 700 /root/.ssh; ssh-keygen -q -t ed25519 -N "" -f /root/.ssh/drop; install -d -o drop -g drop -m 700 /home/drop/.ssh; install -o drop -g drop -m 600 /root/.ssh/drop.pub /home/drop/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - 'A file in `/etc/ssh/sshd_config.d/` with `Match Group sftponly`, `ChrootDirectory /srv/sftp/%u`, `ForceCommand internal-sftp`, `AllowTcpForwarding no` and `X11Forwarding no`.'
  - 'root owns `/srv/sftp/drop`, mode `755`; `drop` owns `/srv/sftp/drop/upload`.'
  - '`sshd -t` checks the file; `systemctl start ssh` starts it.'
checks:
  - name: drop uploads into upload
    timeout: 60
    run: |
      lab run 'for i in $(seq 50); do ss -Hltn "sport = :22" | grep -q . && break; sleep 0.2; done; rm -f /srv/sftp/drop/upload/hostname; echo "put /etc/hostname upload/" | sftp -b - -i /root/.ssh/drop -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null drop@10.200.1.2 >/dev/null 2>&1; stat -c %U /srv/sftp/drop/upload/hostname'
    expect: "drop"
  - name: drop gets SFTP whatever it asks for
    timeout: 60
    run: |
      lab run 'ssh -i /root/.ssh/drop -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/dev/null drop@10.200.1.2 cat /etc/passwd 2>/dev/null'
    expect: "This service allows sftp connections only."
  - name: sshd gives sftponly the chroot, internal-sftp and no forwarding
    run: |
      lab run 'sshd -T -C user=drop,host=lab1,addr=10.200.1.2' | grep -E '^(chrootdirectory|forcecommand|allowtcpforwarding|x11forwarding) ' | sort
    expect: |
      allowtcpforwarding no
      chrootdirectory /srv/sftp/%u
      forcecommand internal-sftp
      x11forwarding no
solution: |
  lab run 'install -d -m 755 /srv/sftp/drop; install -d -o drop -g drop /srv/sftp/drop/upload; printf "%s\n" "Match Group sftponly" "    ChrootDirectory /srv/sftp/%u" "    ForceCommand internal-sftp" "    AllowTcpForwarding no" "    X11Forwarding no" > /etc/ssh/sshd_config.d/sftponly.conf; systemctl start ssh'
```
