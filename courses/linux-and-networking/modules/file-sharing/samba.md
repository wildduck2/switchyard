---
id: samba
title: "Samba"
summary: "lab1 shares a directory with lab2 the way Windows machines do: SMB and the daemons that serve it, `/etc/samba/smb.conf` read through `testparm`, Samba's own users and passwords with `smbpasswd` and `pdbedit`, a share for one group, the Linux permissions under it, who is connected and what they have open with `smbstatus`, and the logs in `/var/log/samba/`."
minutes: 55
objectives:
  - Say what SMB is, and what `smbd`, `nmbd` and `winbindd` each do
  - Read `/etc/samba/smb.conf` and its sections, and check it, with every default, with `testparm`
  - Give Linux users Samba passwords with `smbpasswd`, and list and change them with `pdbedit`
  - Share a directory with one group, and set the Linux permissions under it so the share works
  - See who is connected, to which share, with which files open, with `smbstatus`
  - Find Samba's logs in `/var/log/samba/`, one per client
sources:
  - title: "smb.conf(5)"
    url: https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html
  - title: "smbd(8)"
    url: https://www.samba.org/samba/docs/current/man-html/smbd.8.html
  - title: "nmbd(8)"
    url: https://www.samba.org/samba/docs/current/man-html/nmbd.8.html
  - title: "winbindd(8)"
    url: https://www.samba.org/samba/docs/current/man-html/winbindd.8.html
  - title: "testparm(1)"
    url: https://www.samba.org/samba/docs/current/man-html/testparm.1.html
  - title: "smbpasswd(8)"
    url: https://www.samba.org/samba/docs/current/man-html/smbpasswd.8.html
  - title: "pdbedit(8)"
    url: https://www.samba.org/samba/docs/current/man-html/pdbedit.8.html
  - title: "smbstatus(1)"
    url: https://www.samba.org/samba/docs/current/man-html/smbstatus.1.html
  - title: "smbclient(1)"
    url: https://www.samba.org/samba/docs/current/man-html/smbclient.1.html
  - title: "[MS-SMB2]: Server Message Block (SMB) Protocol Versions 2 and 3"
    url: https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-smb2/5606ad47-5ee0-437a-817e-70c366052962
resources:
  - title: "Ubuntu Server documentation: Set up Samba as a file server"
    url: https://documentation.ubuntu.com/server/how-to/samba/file-server/
    kind: guide
    note: "Ubuntu's own short setup of a share, with the package, the share's lines and the client's side."
  - title: "Samba wiki: Setting up Samba as a Standalone Server"
    url: https://wiki.samba.org/index.php/Setting_up_Samba_as_a_Standalone_Server
    kind: guide
    note: "The Samba team's guide to the setup this lesson builds: a server that keeps its own users, with no domain."
  - title: "Detect, enable and disable SMBv1, SMBv2 and SMBv3 in Windows"
    url: https://learn.microsoft.com/en-us/windows-server/storage/file-server/troubleshoot/detect-enable-and-disable-smbv1-v2-v3
    kind: article
    note: "Microsoft on why SMB1 is off everywhere now, from the Windows side Samba talks to."
  - title: "Using Samba, 3rd Edition (Gerald Carter, Jay Ts, Robert Eckstein)"
    url: https://www.oreilly.com/library/view/using-samba-3rd/0596007698/
    kind: book
    note: "Old, but the parameters it walks through are still the ones in smb.conf, with the reasons for each."
---

## Windows file sharing

Windows machines share files and printers with **SMB**, Server Message Block. IBM wrote it in the 1980s, Microsoft made it Windows' own, and a version of it was renamed **CIFS** in the 1990s, a name that stuck to Linux's client. **SMB1** is the old one, with holes that worms went through, and every current system has it off. **SMB2**, from Windows Vista, rebuilt the protocol, and **SMB3**, from Windows 8, added encryption, multiple connections and failover. SMB runs on TCP port **445**; before Windows 2000 it ran over **NetBIOS**, Windows' old naming layer, on port 139, with names looked up on UDP 137 and 138.

**Samba**, which Andrew Tridgell started in 1992, is SMB for Unix: Linux machines share directories and printers with Windows, macOS and each other, and can join, or be, a Windows domain. Unlike NFS, Samba is all in user space, and serves any directory on any filesystem. It runs as up to three daemons:

- **`smbd`**, the server: logins, shares, files, locks and printers, on 445 and 139. Each client gets an `smbd` process of its own.
- **`nmbd`**, NetBIOS names: it answers lookups of the server's name on UDP 137, takes part in the network neighbourhood's browsing on 138, and can be a **WINS** server, NetBIOS's name server.
- **`winbindd`**, for a server in a Windows domain: it turns the domain's users and groups into Linux users and groups, through NSS and PAM.

A fourth, **`samba`**, is the daemon of an Active Directory domain controller, which is Samba playing Windows Server, and is not installed here. *Samba in depth* goes into the domain side.

## Samba on lab1

On node 1, `lab1` has Samba installed, and not started:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ systemctl is-enabled smbd nmbd winbind
disabled
disabled
disabled

$ systemctl is-active smbd nmbd winbind
inactive
inactive
inactive

$ ls /etc/samba/
gdbcommands  smb.conf
```

`smbd.service`, `nmbd.service` and `winbind.service`, the unit of `winbindd`, are each a daemon. This lesson needs `smbd` alone. On node 1, it starts, now and at every boot:

```console runnable node=1
$ sudo systemctl enable --now smbd
Synchronizing state of smbd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable smbd
Created symlink '/etc/systemd/system/smb.service' → '/usr/lib/systemd/system/smbd.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/smbd.service' → '/usr/lib/systemd/system/smbd.service'.

$ sudo ss -Hltnp 'sport = :445 or sport = :139'
LISTEN           0                 50                           0.0.0.0:445                       0.0.0.0:*            users:(("smbd",pid=266,fd=29))
LISTEN           0                 50                           0.0.0.0:139                       0.0.0.0:*            users:(("smbd",pid=266,fd=30))
LISTEN           0                 50                              [::]:445                          [::]:*            users:(("smbd",pid=266,fd=27))
LISTEN           0                 50                              [::]:139                          [::]:*            users:(("smbd",pid=266,fd=28))

$ sudo ls /var/log/samba/
cores  log.smbd
```

Enabling it made two links: the one that starts it at boot, and `smb.service`, a second name for the unit. `smbd` listens on 445 and 139, for IPv4 and IPv6. `nmbd` stays off: Ubuntu's configuration turns NetBIOS off, which *Samba in depth* turns back on. **`/etc/samba/`** holds the configuration, **`smb.conf`**, and **`/var/log/samba/`** the daemons' logs. Samba's own data, its users' passwords, its locks and its open files, is in `/var/lib/samba/` and in `/run/samba/`.

## smb.conf

`smb.conf` is in sections, each a name in brackets and lines of `parameter = value` under it. **`[global]`** is for the server, and every other section is a **share**, the name clients ask for, with three names kept for special shares: **`[homes]`**, each user's home directory, shared under the user's name; **`[printers]`**, every printer; and **`[print$]`**, the printer drivers Windows clients download. Lines that start with `#` or `;` are comments. On node 1, the lines that are not:

```console runnable node=1
$ grep -Ev '^\s*([#;]|$)' /etc/samba/smb.conf
[global]
   workgroup = WORKGROUP
   disable netbios = yes
   server string = %h server (Samba, Ubuntu)
   log file = /var/log/samba/log.%m
   max log size = 1000
   logging = file
   panic action = /usr/share/samba/panic-action %d
   server role = standalone server
   obey pam restrictions = yes
   unix password sync = yes
   passwd program = /usr/bin/passwd %u
   passwd chat = *Enter\snew\s*\spassword:* %n\n *Retype\snew\s*\spassword:* %n\n *password\supdated\ssuccessfully* .
   pam password change = yes
   map to guest = bad user
   usershare allow guests = yes
[printers]
   comment = All Printers
   browseable = no
   path = /var/tmp
   printable = yes
   guest ok = no
   read only = yes
   create mask = 0700
[print$]
   comment = Printer Drivers
   path = /var/lib/samba/printers
   browseable = yes
   read only = yes
   guest ok = no
```

The lines in `[global]`:

| Parameter | What it does |
|---|---|
| `workgroup` | The Windows workgroup, or domain, the server is in |
| `server string` | The server's description; `%h` is its host name. Samba fills in **variables** like it: `%m` the client's name, `%u` the user, `%S` the share |
| `disable netbios` | Whether NetBIOS is off: no `nmbd`, no port 139 names |
| `log file` | Where the logs go: one file per client, `%m` being the client's name, or its address when it gives none |
| `max log size` | In kilobytes: a log that grows past it is moved to `.old` and started again |
| `logging` | Where logs go: `file`, `syslog` or `systemd` |
| `server role` | What the server is: `standalone server`, with its own users; `member server`, in a domain; `active directory domain controller` |
| `obey pam restrictions` | Run PAM's account and session checks when a user logs in |
| `unix password sync`, `passwd program`, `passwd chat`, `pam password change` | Change the user's Linux password too, through `passwd` or PAM, when they change their Samba password from a client |
| `map to guest = bad user` | A login with a user name the server does not know becomes the **guest**, which only shares with `guest ok = yes` let in |
| `usershare allow guests` | Let users' own shares, made with `net usershare`, allow guests |

Every parameter has a default, and the file sets only what differs from it.

## testparm

**`testparm`** reads `smb.conf` as the daemons do, says what is wrong with it, and prints what it loaded. **`-s`** prints without waiting for Enter first, and the lines Samba checks with go to standard error. On node 1:

```console runnable node=1
$ testparm -s >/dev/null
Load smb config files from /etc/samba/smb.conf
Loaded services file OK.
Weak crypto is allowed by GnuTLS (e.g. NTLM as a compatibility fallback)

Server role: ROLE_STANDALONE
```

The file loaded with no errors, and the server is a standalone one. The `Weak crypto` line is about NTLM, the hashes Samba's passwords are in, which GnuTLS still allows. What it prints to standard output is the file without its comments, its parameters in the order Samba keeps them, and only those that differ from the default. **`-v`** prints every parameter, defaults too, and **`--parameter-name`** one parameter, with **`--section-name`** for a share's:

```console runnable node=1
$ testparm -sv 2>/dev/null | wc -l
512

$ testparm -s --parameter-name='server min protocol' 2>/dev/null
SMB2_02

$ testparm -s -d0 --parameter-name='log level' 2>/dev/null
0

$ testparm -s --section-name=printers --parameter-name=path 2>/dev/null
/var/tmp
```

More than 500 lines, most of them defaults: the lowest protocol the server accepts is SMB2, version 2.02, so SMB1 clients are turned away, and the log level is 0, errors only. **`-d0`** matters there: every Samba command takes `-d LEVEL` for its own log level, which is 1 for a command by default, and without it `testparm` prints its own level, `1`, as the parameter's value. A file of your own can be checked before it goes in place: `testparm` takes a file name. On node 1, a file with a mistyped parameter and a share whose directory is not there:

```console runnable node=1
$ printf '%s\n' '[global]' '   workgroup = LAB' '[oops]' '   pth = /srv' '   path = /srv/nowhere' > /tmp/try.conf

$ testparm -s /tmp/try.conf >/dev/null; echo "exit $?"
Load smb config files from /tmp/try.conf
Unknown parameter encountered: "pth"
Ignoring unknown parameter "pth"
Loaded services file OK.
Weak crypto is allowed by GnuTLS (e.g. NTLM as a compatibility fallback)

Server role: ROLE_STANDALONE

exit 0
```

It names the parameter it does not know, says `Loaded services file OK.` and exits with 0: Samba skips a parameter it does not know and goes on, so a typo does not stop the server but quietly leaves a parameter at its default. It says nothing of `/srv/nowhere` either: `testparm` does not look at the disk, and a client finds out the directory is missing when it connects. A value it cannot read is worse:

```console runnable node=1
$ echo '   read only = maybe' >> /tmp/try.conf

$ testparm -s /tmp/try.conf >/dev/null; echo "exit $?"
Load smb config files from /tmp/try.conf
Unknown parameter encountered: "pth"
Ignoring unknown parameter "pth"
set_variable_helper(maybe): value is not boolean!
Error loading services.
exit 1
```

A yes-or-no parameter takes `yes`, `no`, `true`, `false`, `1` or `0`, and anything else stops the whole file from loading. Read every line `testparm` prints after each change.

## Samba's users

A Samba server in the `standalone server` role keeps its own users. Each is a Linux user too, since `smbd` acts as that user on the disk, but SMB logs in with Windows' password hash, the **NT hash**, which Linux's `/etc/shadow` does not have. So Samba keeps a password of its own for each user, in its **passdb**, by default `tdbsam`, a database in `/var/lib/samba/private/passdb.tdb`.

On node 1, two Linux users, `alex` and `sam`, and a group, `projects`, with `alex` in it:

```console runnable node=1
$ sudo groupadd projects
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?

$ sudo useradd -m -G projects alex
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?

$ sudo useradd -m sam
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?
[sss_cache] [sss_tool_confdb_init] (0x0010): Can't access '/var/lib/sss/db/config.ldb', probably SSSD isn't configured
Can't find configuration db, was SSSD configured and run?

$ id alex
uid=1001(alex) gid=1002(alex) groups=1002(alex),1001(projects)
```

The `sss_cache` lines are harmless, and every `groupadd`, `useradd`, `usermod` and `userdel` in the rest of the course prints them. This machine has SSSD's tools installed, for *Logging in with LDAP* in [[directory-services]], and these commands run **`sss_cache`** after each change, to empty SSSD's cache of users and groups; SSSD is not set up, so there is no cache, `sss_cache` says so, twice, and the command succeeded.

**`smbpasswd -a USER`** adds a user to the passdb, and asks for the password twice. **`-s`**, silent, reads the two lines from standard input with no prompts, for a script:

```console runnable node=1
$ printf '%s\n' Blue-river7 Blue-river7 | sudo smbpasswd -s -a alex
Added user alex.

$ printf '%s\n' Green-hill4 Green-hill4 | sudo smbpasswd -s -a sam
Added user sam.

$ printf '%s\n' Red-stone2 Red-stone2 | sudo smbpasswd -s -a ghost
Failed to add entry for user ghost.
```

`ghost` is not a Linux user, and Samba will not add one it cannot act as. **`pdbedit`** reads and edits the passdb: **`-L`** lists it, **`-v`** with every field, **`-u`** one user:

```console runnable node=1
$ sudo pdbedit -L
alex:1001:
sam:1002:

$ sudo pdbedit -Lv -u alex | grep -E 'Unix username|Account Flags|Logon time|Password last set'
Unix username:        alex
Account Flags:        [U          ]
Logon time:           0
Password last set:    Sun, 01 Nov 2026 01:51:36 UTC
```

Each line of `-L` is the user, their Linux user ID and their full name, here empty. The **account flags** are letters in brackets: `U` a normal user, `D` disabled, `N` no password needed, `X` a password that never expires, `W` a machine account. `smbpasswd` changes them too: **`-d`** disables a user, **`-e`** enables them again, **`-x`** deletes them from the passdb, and `smbpasswd USER` alone, as root, sets a new password. A user runs `smbpasswd` with no name to change their own.

## A share for a group

A share for the members of `projects`, on node 1. The directory first, as Linux sees it, owned by root and writable by root alone:

```console runnable node=1
$ sudo mkdir -p /srv/samba/projects

$ ls -ld /srv/samba/projects
drwxr-xr-x 2 root root 40 Nov  1 01:51 /srv/samba/projects
```

Then the share, at the end of `smb.conf`:

```console runnable node=1
$ sudo tee -a /etc/samba/smb.conf <<'EOF'
> [projects]
>    comment = The projects group's files
>    path = /srv/samba/projects
>    read only = no
>    valid users = @projects
>    create mask = 0660
>    directory mask = 2770
> EOF
[projects]
   comment = The projects group's files
   path = /srv/samba/projects
   read only = no
   valid users = @projects
   create mask = 0660
   directory mask = 2770

$ testparm -s --section-name=projects 2>/dev/null

[projects]
	comment = The projects group's files
	create mask = 0660
	directory mask = 02770
	path = /srv/samba/projects
	read only = No
	valid users = @projects
```

| Parameter | What it does |
|---|---|
| `path` | The directory the share is |
| `read only = no` | Clients may write; `writable = yes` is the same thing. The default is read-only |
| `valid users = @projects` | Only these users may connect: names, and groups with `@`. `invalid users` is the opposite |
| `create mask` | The most a new file's mode may be: Samba ands the mode the client asks for with it |
| `directory mask` | The same for new directories, here with the setgid bit, `2`, so what is made in them stays in the group |

`smbd` reloads `smb.conf` when it changes, within a few minutes, and `systemctl reload smbd` tells it at once:

```console runnable node=1
$ sudo systemctl reload smbd
```

## From lab2

On node 2, `lab2` is the client. **`smbclient`**, Samba's command-line client, is like `ftp`: **`-L`** lists a server's shares, **`-U USER%PASSWORD`** logs in, and a share named `//SERVER/SHARE` opens a session in it, with **`-c`** for the commands to run:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ smbclient -L //10.200.1.2 -U alex%Blue-river7

	Sharename       Type      Comment
	---------       ----      -------
	print$          Disk      Printer Drivers
	projects        Disk      The projects group's files
	IPC$            IPC       IPC Service (lab1 server (Samba, Ubuntu))
SMB1 disabled -- no workgroup available

$ smbclient //10.200.1.2/projects -U alex%Blue-river7 -c 'put /etc/hostname from-lab2.txt'
NT_STATUS_ACCESS_DENIED opening remote file \from-lab2.txt
```

`IPC$` is the share the listing itself goes through, and `SMB1 disabled` is `smbclient` saying it cannot ask for the workgroup's other servers, a list only SMB1 gave. `alex` may use the share, and Samba let them in, but the write failed: `smbd` writes as `alex`, and Linux does not let `alex` write in a directory only root may. On node 1, the directory is given to the group:

```console runnable node=1
$ sudo chgrp projects /srv/samba/projects

$ sudo chmod 2770 /srv/samba/projects
```

On node 2, again, and then as `sam`, who is not in `projects`:

```console runnable node=2
$ smbclient //10.200.1.2/projects -U alex%Blue-river7 -c 'put /etc/hostname from-lab2.txt; ls'
putting file /etc/hostname as \from-lab2.txt (50000.0 kB/s) (average inf kB/s)
  .                                   D        0  Sun Nov  1 01:51:44 2026
  ..                                  D        0  Sun Nov  1 01:51:44 2026
  from-lab2.txt                       A        5  Sun Nov  1 01:51:44 2026

		1009956 blocks of size 1024. 990896 blocks available

$ smbclient //10.200.1.2/projects -U sam%Green-hill4 -c ls
tree connect failed: NT_STATUS_ACCESS_DENIED

$ smbclient //10.200.1.2/projects -U alex%wrong -c ls
session setup failed: NT_STATUS_LOGON_FAILURE
```

Three different failures: the share let `sam` log in to the server, the **session setup**, and turned them away from the share, the **tree connect**; a wrong password fails at the session setup. On node 1, the file `alex` wrote:

```console runnable node=1
$ sudo ls -l /srv/samba/projects
total 4
-rw-rw---- 1 alex projects 5 Nov  1 01:51 from-lab2.txt
```

`alex` owns it, in the group `projects` from the directory's setgid bit, with mode `660` from the create mask. Both have to say yes for a client to do something: Samba's share, with `read only`, `valid users` and the rest, and Linux's permissions on the directory and the file.

## Who is connected: smbstatus

`smbclient -c` logs out when its commands are done. A mount stays: on node 2, the share is mounted with **`mount.cifs`**, the subject of *Samba in depth*, and a file is held open by a program in the background:

```console runnable node=2
$ sudo mkdir -p /mnt/smb

$ sudo mount -t cifs //10.200.1.2/projects /mnt/smb -o username=alex,password=Blue-river7

$ sudo sh -c 'tail -f /mnt/smb/from-lab2.txt > /dev/null &'
```

On node 1, **`smbstatus`** prints the connected clients, the shares they use and the files they have open:

```console runnable node=1
$ sudo smbstatus

Samba version 4.23.6-Ubuntu-4.23.6+dfsg-1ubuntu2.2
PID     Username     Group        Machine                                   Protocol Version  Encryption           Signing
----------------------------------------------------------------------------------------------------------------------------------------
666     alex         alex         10.200.2.2 (ipv4:10.200.2.2:55146)        SMB3_11           -                    partial(AES-128-CMAC)

Service      pid     Machine       Connected at                     Encryption   Signing
---------------------------------------------------------------------------------------------
IPC$         666     10.200.2.2    Sun Nov  1 01:51:45 2026 UTC     -            -
projects     666     10.200.2.2    Sun Nov  1 01:51:45 2026 UTC     -            -


Locked files:
Pid          User(ID)   DenyMode   Access      R/W        Oplock           SharePath   Name   Time
--------------------------------------------------------------------------------------------------
666          1001       DENY_NONE  0x120089    RDONLY     LEASE(RWH)       /srv/samba/projects   from-lab2.txt   Sun Nov  1 01:51:45 2026
```

Three tables:

- **Processes**: one `smbd` for each client, with its process ID, the user it logged in as and that user's group, the client's address and port, the SMB version they agreed on, `SMB3_11` being SMB 3.1.1, and whether the connection is encrypted or signed.
- **Shares**: each share each process has connected to, the **tree connects**, and when.
- **Locked files**: each open file, the user ID, how it is shared, `DENY_NONE` letting others open it too, the access it asked for, read-only here, and its **lease**, `RWH`, which lets the client cache reads, writes and the file's handle, since no one else has the file open.

**`-b`** prints the processes alone, **`-S`** the shares, **`-L`** the locked files. **`-u USER`** limits it to one user. Each `PID` is a client's `smbd`: killing it disconnects that client, and `smbcontrol`, in *Samba in depth*, does it more gently. On node 2, the program and the mount go away:

```console runnable node=2
$ sudo pkill -x tail

$ sudo umount /mnt/smb
```

## The logs

On node 1, Samba's logs:

```console runnable node=1
$ sudo ls /var/log/samba/
cores  log.10.200.2.2  log.rpcd_classic   log.rpcd_fsrvp  log.rpcd_mdssvc   log.rpcd_winreg   log.samba-dcerpcd
log.   log.lab2        log.rpcd_epmapper  log.rpcd_lsad   log.rpcd_spoolss  log.rpcd_witness  log.smbd

$ sudo tail -n 3 /var/log/samba/log.smbd
[2026/11/01 01:51:34.390814,  0] source3/smbd/server.c:2119(main)
  smbd version 4.23.6-Ubuntu-4.23.6+dfsg-1ubuntu2.2 started.
  Copyright Andrew Tridgell and the Samba Team 1992-2025

$ sudo cat /var/log/samba/log.lab2
[2026/11/01 01:51:45.437030,  0] source3/lib/sysquotas.c:508(sys_get_quota)
  sys_path_to_bdev() failed for path [from-lab2.txt]!
[2026/11/01 01:51:45.437155,  0] source3/lib/sysquotas.c:508(sys_get_quota)
  sys_path_to_bdev() failed for path [from-lab2.txt]!
```

**`log.smbd`** is the main `smbd`'s, the one that listens. Each client's `smbd` writes to its own, **`log.%m`**: it opens `log.10.200.2.2`, under the client's address, when the client connects, and moves to `log.lab2` once the client has said its NetBIOS name, which is its host name. `log.lab2` has what lab2's `smbd` logged, at level 0: Samba's quota code looked for the disk under the file `tail` had open and found none, since lab1's files are on no block device of their own, which is harmless for a share with no quotas. `log.samba-dcerpcd` and the `log.rpcd_*` files are for **`samba-dcerpcd`**, which `smbd` starts for the RPC calls clients make through `IPC$`, such as the list of shares `smbclient -L` asked for, and its helpers, one for each group of RPC services; they start before they have a name for `%m`, and write in `log.` until they do. Each entry is a header, the time, the **level** and the place in Samba's source that wrote it, then the message. The `log level` parameter sets how much they say: 0 for errors, 1 for a little more, 3 for each request, 10 for everything, and a level for one part, such as `log level = 1 auth_audit:3`, which logs every login. `max log size` rotates them, and Ubuntu's `logrotate` does too.

On node 1, the test file comes off, and both lab machines stop:

```console runnable node=1
$ sudo rm /tmp/try.conf

$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **A Linux user with no Samba password.** `smbd` cannot check a Linux password over SMB: each user needs `smbpasswd -a` too, and `pdbedit -L` lists who has one.
- **Adding a Samba user that is not a Linux user.** `smbpasswd -a` fails: Samba acts as a Linux user on the disk, so the account has to be there first.
- **A writable share on a directory the users cannot write.** `read only = no` lets the client ask; Linux's permissions still decide. Give the directory to the share's group.
- **Forgetting the `@` in `valid users`.** `valid users = projects` is a user called `projects`, not the group.
- **Believing `Loaded services file OK.`** `testparm` says it even when it ignored a parameter it did not know; read the lines above it.
- **Leaving SMB1 on for an old client.** `server min protocol = NT1` opens the protocol worms went through; replace the client.
- **Expecting `smbstatus` to list everyone who ever connected.** It lists who is connected now; the logs and `auth_audit` keep the rest.
- **Reading `log.smbd` for a client's problem.** Each client's `smbd` writes to `log.%m`, the file named after it.
```

```quiz
id: sm-daemons
question: "Which Samba daemon serves the files of a share to a client?"
options:
  - text: "`smbd`"
    correct: true
  - "`nmbd`"
  - "`winbindd`"
  - "`samba`"
explain: "`smbd` does logins, shares, files, locks and printers, with a process for each client. `nmbd` is NetBIOS names, `winbindd` domain users, and `samba` an AD domain controller."
```

```quiz
id: sm-ports
question: "A firewall in front of a Samba server with NetBIOS off should let current Windows clients use its shares. Which port does it open?"
options:
  - text: "TCP 445"
    correct: true
  - "TCP 139"
  - "UDP 137 and 138"
  - "TCP 2049"
explain: "SMB2 and SMB3 run on TCP 445 directly. 139 is SMB over NetBIOS, and 137 and 138 NetBIOS's names and browsing, which only old clients and network neighbourhood browsing need. 2049 is NFS."
```

```quiz
id: sm-passdb
question: "`smbpasswd -a dana` says `Failed to add entry for user dana.` What is the most likely reason?"
options:
  - text: "There is no Linux user `dana`"
    correct: true
  - "`dana` already has a Samba password"
  - "`smbd` is not running"
  - "The password was too short"
explain: "Every Samba user is a Linux user too, since `smbd` acts as that user on the disk. Add the Linux account first, then the Samba password."
```

```quiz
id: sm-testparm
question: "Which command prints the value a share's parameter has, even when `smb.conf` does not set it?"
options:
  - text: "`testparm -s --section-name=SHARE --parameter-name=NAME`"
    correct: true
  - "`testparm -s`"
  - "`grep NAME /etc/samba/smb.conf`"
  - "`smbstatus -S`"
explain: "`testparm` knows every default. `-s` alone prints only what differs from the defaults, and `smb.conf` holds only what it sets."
```

```quiz
id: sm-perms
question: "A share has `read only = no`, and its directory is `drwxr-xr-x root root`. A valid user's write fails. What fixes it?"
options:
  - text: "Giving the directory to a group the user is in, writable by the group"
    correct: true
  - "Adding `writable = yes` to the share"
  - "Running `smbpasswd -e` for the user"
  - "Restarting `smbd`"
explain: "`smbd` writes as the user, and Linux lets only root write in the directory. `writable = yes` is `read only = no` again; the share already allows the write."
```

```quiz
id: sm-valid
question: "A share has `valid users = @staff`. A user not in `staff`, with the right password, connects to it with `smbclient`. What do they get?"
options:
  - text: "`tree connect failed: NT_STATUS_ACCESS_DENIED`"
    correct: true
  - "`session setup failed: NT_STATUS_LOGON_FAILURE`"
  - "The share, read-only"
  - "The share, as the guest"
explain: "The login, the session setup, succeeds: the password is right. Connecting to the share, the tree connect, is what `valid users` refuses."
```

```quiz
id: sm-status
question: "Which `smbstatus` option lists the files clients have open on the server?"
options:
  - text: "`-L`"
    correct: true
  - "`-b`"
  - "`-S`"
  - "`-u`"
explain: "`-L` lists the locked files, `-b` the processes alone, `-S` the shares, and `-u USER` limits the output to one user."
```

```quiz
id: sm-logs
question: "`log file = /var/log/samba/log.%m`. Where does the `smbd` serving the client `10.0.0.7`, which gives no NetBIOS name, write?"
options:
  - text: "`/var/log/samba/log.10.0.0.7`"
    correct: true
  - "`/var/log/samba/log.smbd`"
  - "`/var/log/samba/log.%m`"
  - "The journal"
explain: "`%m` is the client's NetBIOS name, or its address when it gives none. `log.smbd` is the listening `smbd`'s own."
```

```task
id: sm-share
title: A share for staff
goal: |
  On `lab1`, the Linux users `alex`, in the group `staff`, and `sam`, who is not, have Samba passwords, `Blue-river7` and `Green-hill4`. Share `/srv/samba/reports` as `reports`: writable by the members of `staff`, and by no one else, with every file a client makes there in the group `staff`. The checks connect to `//10.200.1.2/reports` from `lab1` itself.
setup: |
  lab stop
  lab run 'groupadd staff; useradd -m -G staff alex; useradd -m sam; printf "%s\n" Blue-river7 Blue-river7 | smbpasswd -s -a alex; printf "%s\n" Green-hill4 Green-hill4 | smbpasswd -s -a sam; systemctl enable --now smbd' >/dev/null 2>&1
hints:
  - 'A section `[reports]` with `path`, `read only = no` and `valid users = @staff`.'
  - 'Linux has to let the group write too: `chgrp staff` and `chmod 2770`, the `2` keeping new files in the group.'
  - '`testparm -s` checks the file; `systemctl reload smbd` loads it at once.'
checks:
  - name: alex may write to reports
    timeout: 60
    run: |
      lab run 'smbclient //10.200.1.2/reports -U alex%Blue-river7 -c "put /etc/hostname check.txt" 2>&1 | grep -c "^putting file"'
    expect: "1"
  - name: the file is alex's, in the group staff
    run: |
      lab run 'stat -c "%U %G" /srv/samba/reports/check.txt'
    expect: "alex staff"
  - name: sam may not connect
    timeout: 60
    run: |
      lab run 'smbclient //10.200.1.2/reports -U sam%Green-hill4 -c ls 2>&1 | grep -o "tree connect failed: NT_STATUS_ACCESS_DENIED"'
    expect: "tree connect failed: NT_STATUS_ACCESS_DENIED"
  - name: smb.conf names the share's path
    run: |
      lab run 'testparm -s --section-name=reports --parameter-name=path 2>/dev/null'
    expect: "/srv/samba/reports"
solution: |
  lab run 'mkdir -p /srv/samba/reports; chgrp staff /srv/samba/reports; chmod 2770 /srv/samba/reports; printf "%s\n" "[reports]" "   path = /srv/samba/reports" "   read only = no" "   valid users = @staff" >> /etc/samba/smb.conf; systemctl reload smbd'
```

```task
id: sm-users
title: Samba's users
goal: |
  On `lab1`, the Linux users `alex`, `sam` and `old` exist, and only `old` has a Samba password. Give `alex` the Samba password `Blue-river7` and `sam` `Green-hill4`, and disable `old`'s Samba account without deleting it. The checks log in to `//10.200.1.2` from `lab1` itself.
setup: |
  lab stop
  lab run 'useradd -m alex; useradd -m sam; useradd -m old; printf "%s\n" Old-gate5 Old-gate5 | smbpasswd -s -a old; systemctl enable --now smbd' >/dev/null 2>&1
hints:
  - '`smbpasswd -a USER` adds a user; `-s` reads the password twice from standard input.'
  - '`smbpasswd -d USER` disables one, and `-e` enables them again.'
  - '`pdbedit -Lv -u USER` shows the account flags, with `D` for disabled.'
checks:
  - name: alex logs in with Blue-river7, and not with another password
    timeout: 60
    run: |
      lab run 'a=$(smbclient -L //10.200.1.2 -U alex%Blue-river7 2>&1 | grep -c "^\s*IPC[$]"); b=$(smbclient -L //10.200.1.2 -U alex%Not-this9 2>&1 | grep -c NT_STATUS_LOGON_FAILURE); echo "$a $b"'
    expect: "1 1"
  - name: sam logs in with Green-hill4, and not with another password
    timeout: 60
    run: |
      lab run 'a=$(smbclient -L //10.200.1.2 -U sam%Green-hill4 2>&1 | grep -c "^\s*IPC[$]"); b=$(smbclient -L //10.200.1.2 -U sam%Not-this9 2>&1 | grep -c NT_STATUS_LOGON_FAILURE); echo "$a $b"'
    expect: "1 1"
  - name: old is refused as disabled
    timeout: 60
    run: |
      lab run 'smbclient -L //10.200.1.2 -U old%Old-gate5 2>&1 | grep -o NT_STATUS_ACCOUNT_DISABLED'
    expect: "NT_STATUS_ACCOUNT_DISABLED"
  - name: old is still in the passdb
    run: |
      lab run 'pdbedit -L' | grep -c '^old:'
    expect: "1"
solution: |
  lab run 'printf "%s\n" Blue-river7 Blue-river7 | smbpasswd -s -a alex; printf "%s\n" Green-hill4 Green-hill4 | smbpasswd -s -a sam; smbpasswd -d old'
```

```task
id: sm-guest
title: A public share and the homes
goal: |
  On `lab1`, share `/srv/samba/public` as `public`, read-only, for anyone, with no password, and give each Samba user their home directory as a share named after them, with `homes` itself kept out of the share list. `alex` has the Samba password `Blue-river7`, and `/srv/samba/public/readme.txt` is there. The checks connect from `lab1` itself.
setup: |
  lab stop
  lab run 'useradd -m alex; printf "%s\n" Blue-river7 Blue-river7 | smbpasswd -s -a alex; mkdir -p /srv/samba/public; echo "Read me." > /srv/samba/public/readme.txt; echo "alex only" > /home/alex/mine.txt; chown alex: /home/alex/mine.txt; systemctl enable --now smbd' >/dev/null 2>&1
hints:
  - '`guest ok = yes` lets the guest in, and Ubuntu''s `map to guest = bad user` makes an unknown or empty login the guest; `smbclient -N` logs in with no password.'
  - 'A section called `[homes]` is each user''s home; `browseable = no` keeps it out of the list, and Samba still lists a user''s own share to them.'
  - 'Samba shares are read-only unless `read only = no`.'
checks:
  - name: anyone may read public
    timeout: 60
    run: |
      lab run 'smbclient -N //10.200.1.2/public -c "get readme.txt /dev/stdout" 2>/dev/null | head -1'
    expect: "Read me."
  - name: nobody may write to it
    timeout: 60
    run: |
      lab run 'smbclient -N //10.200.1.2/public -c "put /etc/hostname x.txt" 2>&1 | grep -o NT_STATUS_ACCESS_DENIED | head -1'
    expect: "NT_STATUS_ACCESS_DENIED"
  - name: alex has their home as the share alex
    timeout: 60
    run: |
      lab run 'smbclient //10.200.1.2/alex -U alex%Blue-river7 -c ls 2>&1 | grep -c " mine.txt "'
    expect: "1"
  - name: homes is not in the share list
    timeout: 60
    run: |
      lab run 'smbclient -L //10.200.1.2 -U alex%Blue-river7 2>/dev/null | grep -Ec "^\s*homes\s"'
    expect: "0"
solution: |
  lab run 'printf "%s\n" "[public]" "   path = /srv/samba/public" "   guest ok = yes" "[homes]" "   browseable = no" "   read only = no" >> /etc/samba/smb.conf; systemctl reload smbd'
```
