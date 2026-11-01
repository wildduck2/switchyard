---
id: samba-in-depth
title: "Samba in depth"
summary: "The rest of Samba, between lab1 and lab2: `smbclient` with a credentials file, shares mounted with `mount.cifs` and the owners the kernel gives their files, NetBIOS names and a WINS server with `nmblookup`, Windows names mapped to Linux users, the security modes, a running server steered with `smbcontrol`, the `net` and `samba-tool` tools, and what `winbindd` does for a server in a domain."
minutes: 60
objectives:
  - Use a share with `smbclient` and a credentials file, and mount one with `mount.cifs`, from the command line and from `fstab`
  - Say who owns the files of a CIFS mount, and set it with `uid`, `gid`, `file_mode` and `dir_mode`
  - Resolve NetBIOS names with `nmblookup`, by broadcast and from a WINS server, and read a name table
  - Map Windows user names to Linux users with `username map`
  - Tell user, domain and AD security apart, and say why share security is gone
  - Reload, ping and steer a running server with `smbcontrol`, and use `net`, `samba-tool` and `wbinfo`
sources:
  - title: "smbclient(1)"
    url: https://www.samba.org/samba/docs/current/man-html/smbclient.1.html
  - title: "mount.cifs(8)"
    url: https://man7.org/linux/man-pages/man8/mount.cifs.8.html
  - title: "nmblookup(1)"
    url: https://www.samba.org/samba/docs/current/man-html/nmblookup.1.html
  - title: "smb.conf(5)"
    url: https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html
  - title: "smbcontrol(1)"
    url: https://www.samba.org/samba/docs/current/man-html/smbcontrol.1.html
  - title: "smbstatus(1)"
    url: https://www.samba.org/samba/docs/current/man-html/smbstatus.1.html
  - title: "testparm(1)"
    url: https://www.samba.org/samba/docs/current/man-html/testparm.1.html
  - title: "smbpasswd(8)"
    url: https://www.samba.org/samba/docs/current/man-html/smbpasswd.8.html
  - title: "net(8)"
    url: https://www.samba.org/samba/docs/current/man-html/net.8.html
  - title: "samba-tool(8)"
    url: https://www.samba.org/samba/docs/current/man-html/samba-tool.8.html
  - title: "winbindd(8)"
    url: https://www.samba.org/samba/docs/current/man-html/winbindd.8.html
  - title: "wbinfo(1)"
    url: https://www.samba.org/samba/docs/current/man-html/wbinfo.1.html
  - title: "idmap_rid(8)"
    url: https://www.samba.org/samba/docs/current/man-html/idmap_rid.8.html
  - title: "cifsiostat(1)"
    url: https://man7.org/linux/man-pages/man1/cifsiostat.1.html
  - title: "Linux kernel documentation: CIFS usage"
    url: https://www.kernel.org/doc/html/latest/admin-guide/cifs/usage.html
resources:
  - title: "Samba wiki: Setting up Samba as a Domain Member"
    url: https://wiki.samba.org/index.php/Setting_up_Samba_as_a_Domain_Member
    kind: guide
    note: "The Samba team's guide to `security = ads`: the `[global]` lines, `net ads join`, winbindd and its ID mapping."
  - title: "Samba wiki: idmap config ad"
    url: https://wiki.samba.org/index.php/Idmap_config_ad
    kind: reference
    note: "The ID mapping that reads each user's Linux numbers from Active Directory itself, against `rid`, which computes them."
  - title: "Ubuntu Server documentation: Samba"
    url: https://documentation.ubuntu.com/server/how-to/samba/
    kind: guide
    note: "Ubuntu's Samba guides: a file server, a print server, a domain member and access control."
  - title: "Using Samba, 3rd Edition (Gerald Carter, Jay Ts, Robert Eckstein)"
    url: https://www.oreilly.com/library/view/using-samba-3rd/0596007698/
    kind: book
    note: "NetBIOS names, browsing and WINS in more depth than anyone writes about them now, and the security modes as they were."
---

## The server for this lesson

On node 1, lab1 gets the last lesson's server again, in one go: the users `alex` and `sam`, the group `projects` with `alex` in it, their Samba passwords, and the share:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo groupadd projects 2>/dev/null; sudo useradd -m -G projects alex 2>/dev/null; sudo useradd -m sam 2>/dev/null

$ printf '%s\n' Blue-river7 Blue-river7 | sudo smbpasswd -s -a alex
Added user alex.

$ printf '%s\n' Green-hill4 Green-hill4 | sudo smbpasswd -s -a sam
Added user sam.

$ sudo install -d -g projects -m 2770 /srv/samba/projects

$ printf '%s\n' '[projects]' '   path = /srv/samba/projects' '   read only = no' '   valid users = @projects' '   create mask = 0660' | sudo tee -a /etc/samba/smb.conf >/dev/null

$ sudo systemctl enable --now smbd
Synchronizing state of smbd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable smbd
Created symlink '/etc/systemd/system/smb.service' → '/usr/lib/systemd/system/smbd.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/smbd.service' → '/usr/lib/systemd/system/smbd.service'.
```

`2>/dev/null` keeps the `sss_cache` lines of `groupadd` and `useradd` away, which *Samba* explained. **`install -d`** makes a directory with its group and mode in one command, and `smbd` starts, as in the last lesson.

## smbclient

On node 2, lab2 is the client. `smbclient` takes a password on the command line after `%`, where every user on the machine can read it in `ps`. **`-A FILE`**, an authentication file, keeps it out: a file only its owner can read, with the user, the password and the domain, each a `name=value` line:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ printf '%s\n' 'username=alex' 'password=Blue-river7' 'domain=WORKGROUP' > ~/.smbcred

$ chmod 600 ~/.smbcred

$ smbclient //10.200.1.2/projects -A ~/.smbcred -c 'mkdir reports; cd reports; put /etc/os-release os-release.txt; ls'
putting file /etc/os-release as \reports\os-release.txt (4100000.0 kB/s) (average inf kB/s)
  .                                   D        0  Sun Nov  1 01:48:39 2026
  ..                                  D        0  Sun Nov  1 01:48:39 2026
  os-release.txt                      A      410  Sun Nov  1 01:48:39 2026

		1009956 blocks of size 1024. 991004 blocks available
```

**`-c`** runs commands separated by `;`, like a session at `smbclient`'s `smb: \>` prompt, which opens without `-c`. Its commands are an FTP client's:

| Command | What it does |
|---|---|
| `ls`, `cd`, `pwd` | List, change and print the directory on the server |
| `lcd` | Change the directory on the client |
| `get FILE [LOCAL]`, `put LOCAL [FILE]` | Copy one file down or up |
| `mget`, `mput` | Several files, by pattern; `prompt` turns off the question for each, and `recurse` goes into directories |
| `mkdir`, `rmdir`, `rm`, `rename` | As on a disk |
| `allinfo FILE` | Everything the server says about a file: times, attributes, streams |
| `tar c FILE.tar` | A tar archive of the share, or of the directory, for a backup |

`ls` gives each entry's attributes, `D` a directory and `A` a file not yet backed up, Windows' archive bit; its size; and its time. The last line is the share's disk, in blocks. **`-D DIR`** starts in a directory, and **`-m SMB3`**, the highest protocol to offer, makes it SMB3 or nothing. **`-N`** asks for no password, for a guest share.

## mount.cifs

A share is mounted, as an NFS export is, with **`mount -t cifs`**, which runs **`mount.cifs`** from `cifs-utils`, and the kernel's client, `cifs`, does the rest. Each mount logs in to the server as one user, and every program on the client that uses the mount uses the server as that user. On node 2, `credentials=` reads the same file. `smbclient`'s manual writes the lines with spaces around the `=`, which `smbclient` takes and `mount.cifs` does not: with them, the mount fails with `Permission denied`, so the file has none:

```console runnable node=2
$ sudo mkdir -p /mnt/smb

$ sudo mount -t cifs //10.200.1.2/projects /mnt/smb -o credentials=/home/learner/.smbcred

$ ls -l /mnt/smb
total 0
drwxr-xr-x 2 root root 0 Nov  1 01:48 reports

$ ls -l /mnt/smb/reports
total 4
-rwxr-xr-x 1 root root 410 Nov  1 01:48 os-release.txt

$ touch /mnt/smb/mine
touch: cannot touch '/mnt/smb/mine': Permission denied
```

Everything belongs to root, with mode `755`, and the learner may not write, though on the server it is `alex`'s, in the group `projects`. SMB is a Windows protocol and does not carry Linux owners and modes, so the kernel makes them up: by default the user who mounted, here root through `sudo`, and `755`. The server still decides every write as `alex`; the owners on the client are only what the client's own permission checks see. The options that set them:

```console runnable node=2
$ sudo umount /mnt/smb

$ sudo mount -t cifs //10.200.1.2/projects /mnt/smb -o credentials=/home/learner/.smbcred,uid=learner,gid=learner,file_mode=0640,dir_mode=0750

$ ls -l /mnt/smb/reports
total 4
-rw-r----- 1 learner learner 410 Nov  1 01:48 os-release.txt

$ touch /mnt/smb/mine

$ grep /mnt/smb /proc/mounts
//10.200.1.2/projects /mnt/smb cifs rw,relatime,vers=3.1.1,cache=strict,upcall_target=app,username=alex,domain=WORKGROUP,uid=1000,forceuid,gid=1000,forcegid,addr=10.200.1.2,file_mode=0640,dir_mode=0750,soft,nounix,serverino,mapposix,reparse=nfs,rsize=4194304,wsize=4194304,bsize=1048576,retrans=1,echo_interval=60,actimeo=1,closetimeo=1 0 0
```

`uid` and `gid` give every file an owner on the client, and `file_mode` and `dir_mode` their modes, so the learner's `touch` works now: the client's own check lets the learner, and the server lets `alex`. In `/proc/mounts`: **`vers=3.1.1`**, the SMB version, which `vers=3.0` or `vers=2.1` would lower for an old server; **`username=alex`**, who the mount logged in as, and no password, which the kernel keeps to itself; **`soft`**, which, unlike NFS, is the default for CIFS; and **`nounix`**, since Samba no longer speaks the old Unix extensions to SMB that once carried Linux owners. Other options worth knowing: **`seal`**, encryption, **`sec=krb5`**, Kerberos, and **`multiuser`**, which makes each client user log in as themselves, with their own credentials, instead of everyone being one user.

In `/etc/fstab`, the line keeps the credentials in root's file, readable only by root, and waits for the network:

```text
//10.200.1.2/projects  /mnt/smb  cifs  credentials=/root/.smbcred,uid=learner,gid=learner,_netdev,nofail  0  0
```

The kernel counts what each mount does in **`/proc/fs/cifs/Stats`**:

```console runnable node=2
$ grep -A12 '^1)' /proc/fs/cifs/Stats
1) \\10.200.1.2\projects
SMBs: 35 since 2026-11-01 01:48:40 UTC
Bytes read: 0  Bytes written: 0
Open files: 1 total (local), 2 open on server
TreeConnects: 1 total 0 failed
TreeDisconnects: 0 total 0 failed
Creates: 11 total 0 failed
Closes: 9 total 0 failed
Flushes: 1 total 0 failed
Reads: 0 total 0 failed
Writes: 0 total 0 failed
Locks: 0 total 0 failed
IOCTLs: 1 total 0 failed
```

Each mounted share's SMB requests by kind, with how many failed, and the bytes read and written. **`cifsiostat`**, from the `sysstat` package, which these machines do not have, reads the same file and prints the rates per second, as `iostat` does for disks.

```console runnable node=2
$ sudo umount /mnt/smb
```

## NetBIOS names

Before DNS was in every Windows network, Windows machines found each other by **NetBIOS names**: up to 15 characters, and a sixteenth byte, the **type**, that says what the name is for. A machine asks for a name by **broadcast** on UDP 137, and the owner answers; or it asks a **WINS** server, Windows Internet Name Service, which every machine registers its names with. `nmbd` does both, and Ubuntu's `smb.conf` turns it off with `disable netbios = yes`. On node 1, NetBIOS goes on, and lab1 becomes the WINS server:

```console runnable node=1
$ sudo sed -i 's/^\(\s*\)disable netbios = yes/\1disable netbios = no/; s/^\(\s*\)workgroup = WORKGROUP/&\n\1wins support = yes/' /etc/samba/smb.conf

$ testparm -s 2>/dev/null | grep -E 'netbios|wins'
	wins support = Yes

$ sudo systemctl restart nmbd

$ systemctl is-active nmbd
active
```

`disable netbios = no` is the default, so `testparm -s`, which prints only what differs from the defaults, leaves it out. On node 2, the same, with lab1 as lab2's WINS server, so lab2's `nmbd` registers its names there:

```console runnable node=2
$ sudo sed -i 's/^\(\s*\)disable netbios = yes/\1disable netbios = no/; s/^\(\s*\)workgroup = WORKGROUP/&\n\1wins server = 10.200.1.2/' /etc/samba/smb.conf

$ sudo systemctl restart nmbd
```

**`nmblookup NAME`** looks a name up by broadcast, **`-U SERVER`** asks one server instead, and **`--recursion`** asks it as a WINS server, for any name registered with it rather than only its own. **`-A ADDRESS`** asks a machine for its **name table**, every name it has. On node 2:

```console runnable node=2
$ nmblookup LAB1
name_query failed to find name LAB1

$ nmblookup -U 10.200.1.2 --recursion LAB1
querying LAB1 on 10.200.1.2
10.200.1.2 LAB1<00>

$ nmblookup -U 10.200.1.2 --recursion LAB2
querying LAB2 on 10.200.1.2
10.200.2.2 LAB2<00>

$ nmblookup -A 10.200.1.2
Looking up status of 10.200.1.2
	LAB1            <00> -         H <ACTIVE>
	LAB1            <03> -         H <ACTIVE>
	LAB1            <20> -         H <ACTIVE>
	WORKGROUP       <00> - <GROUP> H <ACTIVE>
	WORKGROUP       <1e> - <GROUP> H <ACTIVE>

	MAC Address = 00-00-00-00-00-00
```

The broadcast found nothing: lab1 and lab2 are on different networks, and a broadcast does not cross the router between them, which is the reason WINS exists. lab1, the WINS server, knows both names, `LAB2` because lab2's `nmbd` registered it. The name table, with each name's type in hex:

| Type | Name | What it is |
|---|---|---|
| `<00>` | the machine | A workstation, the name other machines look up |
| `<03>` | the machine | The messenger service, an old pop-up message service |
| `<20>` | the machine | A file server: the name with this type is the one clients connect to |
| `<00>` | the workgroup, `<GROUP>` | Membership of the workgroup, a name many machines share |
| `<1d>` | the workgroup | The workgroup's **master browser**, which keeps the list of its machines |
| `<1e>` | the workgroup, `<GROUP>` | The machines that can stand in the election for master browser |
| `__MSBROWSE__` `<01>` | | A master browser, telling the others it is one |

`H` is a **hybrid node**, one that asks its WINS server first and broadcasts when that fails; `B` would be a broadcast node, `P` one that asks WINS alone. The MAC address is zeros because Samba does not send it. `<1d>` and `__MSBROWSE__` are missing because the workgroup's **browser election** takes a few minutes after `nmbd` starts; once lab1 has won it, its table has both. Samba's own tools find a name in the order of **`name resolve order`**, by default `lmhosts wins host bcast`: the `lmhosts` file, WINS, DNS and `/etc/hosts`, then broadcast, so `smbclient //LAB1/projects` works from lab2 now. lab1's WINS database is `/var/lib/samba/wins.dat`.

## Windows names, Linux users

A Windows user's name is often not their Linux one: `Alex Smith`, or `asmith`, for the Linux `alex`. **`username map`** names a file that maps them, one Linux user on the left and the names that become it on the right, in quotes when they have spaces. On node 1:

```console runnable node=1
$ echo 'alex = asmith "Alex Smith"' | sudo tee /etc/samba/users.map
alex = asmith "Alex Smith"

$ sudo sed -i 's/^\(\s*\)workgroup = WORKGROUP/&\n\1username map = \/etc\/samba\/users.map/' /etc/samba/smb.conf

$ testparm -s --parameter-name='username map' 2>/dev/null
/etc/samba/users.map
```

On node 2, `asmith` logs in with `alex`'s password, and writes a file:

```console runnable node=2
$ smbclient //10.200.1.2/projects -U asmith%Blue-river7 -c 'put /etc/hostname from-asmith.txt'
putting file /etc/hostname as \from-asmith.txt (50000.0 kB/s) (average inf kB/s)
```

On node 1, the file is `alex`'s:

```console runnable node=1
$ sudo ls -l /srv/samba/projects/from-asmith.txt
-rw-rw---- 1 alex projects 5 Nov  1 01:48 /srv/samba/projects/from-asmith.txt
```

The map is read when a client logs in, before the password is checked, so the password is the Linux user's. A line `!alex = asmith` stops at the first match, and `* = guest` maps every name not mapped before it.

## Security modes

**`security`** in `[global]` says who checks a client's password:

| Mode | Who checks the password | `server role` |
|---|---|---|
| `user` | The server itself, against its passdb. The default, and this lesson's | `standalone server` |
| `ads` | An Active Directory domain controller, with Kerberos; the server is a member of the domain | `member server` |
| `domain` | An old NT4-style domain controller | `member server` |
| `auto` | Worked out from `server role` | |

**Share security**, where each share had a password and anyone who knew it got in, with no user at all, was removed in Samba 4.0; so was `security = server`, which passed the password on to another server. `guest ok` and `map to guest` do what share security was used for. `testparm` turns an old file away. On node 1, with two files of their own:

```console runnable node=1
$ printf '%s\n' '[global]' '   security = share' > /tmp/share.conf

$ testparm -s /tmp/share.conf 2>&1 | grep -iE 'security|error|warn'
WARNING: Ignoring invalid value 'share' for parameter 'security'
Error loading services.

$ printf '%s\n' '[global]' '   security = ads' > /tmp/ads.conf

$ testparm -s /tmp/ads.conf 2>&1 | grep -iE 'realm|error'
ERROR: The 'security=ADS' mode requires 'realm' parameter to be set!
ERROR: Invalid idmap range for domain *!
```

`share` is no longer a value of `security`, and a value Samba cannot read stops the whole file from loading, as in *Samba*: `smbd` would not start with it. A member of a domain needs **`realm`**, the AD domain's Kerberos name, as `LAB.EXAMPLE` for `lab.example`; **`workgroup`**, its NetBIOS name; an **ID mapping range**, the Linux numbers `winbindd`, below, may give the domain's users, which the second error is about; and **`net ads join`** to make an account for the server in the domain.

## smbcontrol

**`smbcontrol DESTINATION MESSAGE`** sends a running daemon a message: the destination is `smbd`, `nmbd`, `winbindd`, a process ID, or `all`. On node 1:

```console runnable node=1
$ sudo smbcontrol smbd ping
PONG from pid 331

$ sudo smbcontrol all reload-config

$ sudo smbcontrol smbd debuglevel
PID 331: all:0 tdb:0 printdrivers:0 lanman:0 smb:0 rpc_parse:0 rpc_srv:0 rpc_cli:0 passdb:0 sam:0 auth:0 winbind:0 vfs:0 idmap:0 quota:0 acls:0 locking:0 msdfs:0 dmapi:0 registry:0 scavenger:0 dns:0 ldb:0 tevent:0 auth_audit:0 auth_json_audit:0 kerberos:0 drs_repl:0 smb2:0 smb2_credits:0 dsdb_audit:0 dsdb_json_audit:0 dsdb_password_audit:0 dsdb_password_json_audit:0 dsdb_transaction_audit:0 dsdb_transaction_json_audit:0 dsdb_group_audit:0 dsdb_group_json_audit:0 ldapsrv:0
```

`ping` checks the daemon answers, `reload-config` makes every daemon read `smb.conf` again, and `debuglevel` prints the log level of each part. The messages that change a server's behaviour without a restart:

| Message | What it does |
|---|---|
| `reload-config` | Read `smb.conf` again |
| `debug LEVEL` | Set the log level, `debug 3` or `debug auth_audit:3`, until the next reload |
| `close-share SHARE` | Disconnect every client from a share, after it is taken out of `smb.conf` |
| `kill-client-ip ADDRESS` | Disconnect one client |
| `shutdown` | Stop the daemon |

On node 2, the share is mounted, and on node 1 `smbcontrol` throws the client off it; `smbstatus -S` shows it before and after:

```console runnable node=2
$ sudo mount -t cifs //10.200.1.2/projects /mnt/smb -o credentials=/home/learner/.smbcred
```

```console runnable node=1
$ sudo smbstatus -S | grep projects
projects     540     10.200.2.2    Sun Nov  1 01:48:45 2026 UTC     -            -

$ sudo smbcontrol smbd close-share projects

$ sudo smbstatus -S | grep -c projects
0
```

The kernel's client on lab2 reconnects on its own at its next request, since the share is still in `smb.conf`: `close-share` is for a share that has been removed, and `smbpasswd -d` with `kill-client-ip` for a user who has to go now.

```console runnable node=2
$ ls /mnt/smb
from-asmith.txt  mine  reports

$ sudo umount /mnt/smb
```

## net and samba-tool

**`net`** is Samba's tool for the jobs Windows' `net` command does, in three families: **`net ads`** for Active Directory, **`net rpc`** for Windows' RPC, which every Windows server speaks, and **`net rap`** for the oldest servers, plus commands of its own. On node 2, the share list over RPC, and on node 1, the server's own identity:

```console runnable node=2
$ net rpc share list -S 10.200.1.2 -U alex%Blue-river7
print$
projects
IPC$
```

```console runnable node=1
$ sudo net getlocalsid
SID for domain LAB1 is: S-1-5-21-3434330647-630458967-2483110381

$ sudo net status sessions
PID     Username      Group         Machine
-------------------------------------------------------------------
```

The **SID**, security identifier, is how Windows names every user, group and machine: the machine's SID, then a number for each account, the **RID**, so `alex` is the machine's SID with `-1000` after it. `net status` lists what `smbstatus` does, and nobody is connected now. The commands of each family worth knowing:

- **`net ads join -U Administrator`** joins a domain, **`net ads testjoin`** checks the join, **`net ads info`** prints the domain controller and the time, and **`net ads leave`** undoes it.
- **`net rpc user`**, **`net rpc group`** and **`net rpc share`** list and change a Windows server's users, groups and shares, as a domain administrator.
- **`net usershare`** lets users share their own directories without root, when `usershare path` allows it.
- **`net conf`** keeps `smb.conf`'s settings in Samba's registry instead of the file, where `net conf setparm` changes them.
- **`net groupmap`** maps Windows groups to Linux ones, for a server that is a domain controller.

**`samba-tool`** is the tool of a Samba **Active Directory domain controller**: `samba-tool domain provision` makes a new domain, and `samba-tool user`, `group`, `computer`, `dns` and `gpo` manage what is in it. This machine is no domain controller, and on node 1 `samba-tool` says so:

```console runnable node=1
$ samba-tool --version
4.23.6-Ubuntu-4.23.6+dfsg-1ubuntu2.2

$ sudo samba-tool user list 2>&1 | tail -1
ERROR(ldb): uncaught exception - Unable to open tdb '/var/lib/samba/private/sam.ldb': No such file or directory
```

`sam.ldb` is the domain's directory, which only `samba-tool domain provision` makes, with the `samba` daemon, from `samba-ad-dc`, serving it.

## winbindd

A member server's users are in the domain, not in `/etc/passwd`, yet `smbd` has to act as a Linux user on the disk, with a user ID. **`winbindd`** gives it one: it asks the domain controller for users and groups, and **ID mapping**, `idmap config`, turns each SID into a number, with a **backend** for each domain:

- **`tdb`**: hands out numbers from a range in the order users are first seen, and keeps them in a database. The default, and different on each server.
- **`rid`**: computes the number from the user's RID, plus the start of a range, so every server computes the same.
- **`ad`**: reads the numbers stored in AD itself, in each user's `uidNumber` and `gidNumber`, the same everywhere, set by an administrator.
- **`autorid`**: `rid` for every domain in a forest, with a range each.

With `winbind` in `/etc/nsswitch.conf`, `getent passwd` and `id` see the domain's users, and `pam_winbind` lets them log in. **`wbinfo`** asks `winbindd`. A standalone server can run it too, for its own users. On node 1, it starts:

```console runnable node=1
$ sudo systemctl start winbind

$ wbinfo -p
Ping to winbindd succeeded

$ wbinfo --own-domain
WORKGROUP

$ wbinfo -u
Error looking up domain users

$ wbinfo -n alex
S-1-5-21-3434330647-630458967-2483110381-1000 SID_USER (1)

$ sid=$(wbinfo -n alex | cut -d' ' -f1)

$ wbinfo -S "$sid"
1001

$ wbinfo -s "$sid"
WORKGROUP\alex 1
```

**`-p`** pings `winbindd`; **`-u`** and **`-g`** list a domain's users and groups, and fail here, since a standalone server has no domain for them and its own users are in `/etc/passwd`. **`-n NAME`** gives a name's SID, **`-S SID`** the Linux user ID for a SID, and **`-s SID`** the name, with its type, `1` being a user. `alex`'s SID is the machine's with RID 1000, and it maps to 1001, `alex`'s Linux ID. In a domain, the same commands answer for the domain's users, as `DOMAIN\user`.

On node 1, the files of this lesson come off:

```console runnable node=1
$ sudo rm /tmp/share.conf /tmp/ads.conf

$ exit
logout
```

```console runnable node=2
$ rm ~/.smbcred

$ exit
logout
```

```mistakes
- **A password after `%` on the command line.** Every user on the client can read it with `ps`, and it stays in the shell's history; use `-A` or `credentials=` with a file only its owner can read.
- **Expecting a CIFS mount to show the server's owners.** SMB does not carry Linux owners and modes; the kernel shows `uid`, `gid`, `file_mode` and `dir_mode`, or root and `755`.
- **Thinking `uid=` decides what the server allows.** It only sets what the client shows. The server checks every request as the user the mount logged in as.
- **Using NetBIOS broadcasts across a router.** Broadcasts stay on their network; machines on two networks need a WINS server, or DNS.
- **`nmblookup -R` for a WINS query.** In current Samba it sets the resolve order; the WINS query is `--recursion`, with `-U` for the server.
- **Spaces around `=` in a credentials file.** `smbclient -A` takes them and `mount.cifs` fails with `Permission denied`; write `username=alex`.
- **`security = share` in an old `smb.conf`, or `security = ads` alone.** Samba 4 does not know `share`, and the file fails to load; `ads` needs `realm`, an ID mapping range and `net ads join`.
- **The `tdb` ID mapping on several member servers.** Each hands out its own numbers, so the same domain user owns files under different IDs; use `rid` or `ad`.
```

```quiz
id: sd-authfile
question: "How does `smbclient` log in without a password on its command line?"
options:
  - text: "`-A FILE`, a file with `username`, `password` and `domain` lines that only its owner can read"
    correct: true
  - "`-U USER%PASSWORD`"
  - "`-N`"
  - "`-P PASSWORD`"
explain: "`-A` reads an authentication file. `-U USER%PASSWORD` puts the password where `ps` shows it, and `-N` logs in with no password, as a guest."
```

```quiz
id: sd-cifs-owner
question: "Root mounts a share with `mount -t cifs //srv/data /mnt -o credentials=/root/.cred` and nothing else. Who owns the files under `/mnt` on the client?"
options:
  - text: "root, with mode `755`"
    correct: true
  - "The user in the credentials file"
  - "The owners they have on the server"
  - "nobody"
explain: "SMB does not carry Linux owners, so the kernel shows the user who mounted and `755` unless `uid`, `gid`, `file_mode` and `dir_mode` say otherwise."
```

```quiz
id: sd-broadcast
question: "lab1 is on `10.200.1.0/24`, lab2 on `10.200.2.0/24`, with a router between them. Why does `nmblookup LAB1` on lab2 find nothing?"
options:
  - text: "It asks by broadcast, and broadcasts do not cross the router"
    correct: true
  - "NetBIOS names only work on IPv6"
  - "`nmblookup` needs `-A` for a name"
  - "lab1's name is in lower case"
explain: "Without `-U`, `nmblookup` broadcasts on UDP 137 to the local network. A WINS server, asked with `-U SERVER --recursion`, knows the names of every network."
```

```quiz
id: sd-type
question: "In a name table, which type marks the name clients connect to for a machine's file shares?"
options:
  - text: "`<20>`"
    correct: true
  - "`<00>`"
  - "`<1d>`"
  - "`<1e>`"
explain: "`<20>` is the file server service. `<00>` is the workstation, `<1d>` the workgroup's master browser and `<1e>` the browser election group."
```

```quiz
id: sd-map
question: "`username map` has `alex = asmith`. A client logs in as `asmith`. Whose password must it give, and who does it act as on the disk?"
options:
  - text: "`alex`'s Samba password, and it acts as `alex`"
    correct: true
  - "`asmith`'s, and it acts as `asmith`"
  - "`asmith`'s, and it acts as `alex`"
  - "None: mapped users are guests"
explain: "The map is applied when the client logs in, before the password is checked, so `asmith` is `alex` from then on, password and all."
```

```quiz
id: sd-share
question: "An old `smb.conf` has `security = share`. What does Samba 4 do with it?"
options:
  - text: "Fails to load the file, so `smbd` does not start"
    correct: true
  - "Gives each share a password of its own"
  - "Ignores the line and uses user security"
  - "Makes every share a guest share"
explain: "Share security was removed in Samba 4.0, so `share` is not a value `security` takes, and a value Samba cannot read stops the whole file from loading: `testparm` says `Error loading services.` Guest shares do what share security was used for."
```

```quiz
id: sd-control
question: "Which command makes every running Samba daemon read `smb.conf` again?"
options:
  - text: "`smbcontrol all reload-config`"
    correct: true
  - "`smbstatus --reload`"
  - "`testparm -r`"
  - "`smbpasswd -r`"
explain: "`smbcontrol` sends messages to running daemons, and `all` sends it to each. `testparm` only checks the file, and `smbpasswd -r` names a remote machine to change a password on."
```

```quiz
id: sd-winbind
question: "What does `winbindd` give a Samba server that is a member of an AD domain?"
options:
  - text: "Linux user and group IDs for the domain's users and groups, mapped from their SIDs"
    correct: true
  - "NetBIOS name resolution"
  - "The file shares themselves"
  - "A domain of its own"
explain: "`winbindd` asks the domain for users and groups and maps each SID to a number with an idmap backend. `nmbd` does names, `smbd` the shares, and the `samba` daemon is a domain controller."
```

```task
id: sd-mount
title: The share from fstab, as alex
goal: |
  On `lab1`, the share `//10.200.1.2/projects` is there, and `alex` has the Samba password `Blue-river7`. On `lab1` itself, mount it at `/mnt/smb` from `/etc/fstab`, logged in as `alex` with a credentials file, `/root/.smbcred`, that only root can read, and with every file and directory under it shown as `learner`'s. Mount it now from that line.
setup: |
  lab stop
  lab run 'groupadd projects; useradd -m -G projects alex; printf "%s\n" Blue-river7 Blue-river7 | smbpasswd -s -a alex; install -d -g projects -m 2770 /srv/samba/projects; printf "%s\n" "[projects]" "   path = /srv/samba/projects" "   read only = no" "   valid users = @projects" >> /etc/samba/smb.conf; systemctl enable --now smbd' >/dev/null 2>&1
hints:
  - 'The credentials file has `username=alex` and `password=` lines, and mode `600`.'
  - 'The fstab line: `//10.200.1.2/projects /mnt/smb cifs credentials=/root/.smbcred,uid=learner,gid=learner,_netdev,nofail 0 0`.'
  - '`mkdir /mnt/smb`, `systemctl daemon-reload`, then `mount /mnt/smb`.'
checks:
  - name: /mnt/smb is the share, logged in as alex
    run: |
      lab run 'findmnt -n -o SOURCE,FSTYPE /mnt/smb; grep " /mnt/smb " /proc/mounts | tr "," "\n" | grep "^username="'
    expect: |
      //10.200.1.2/projects cifs
      username=alex
  - name: the files show as learner's
    run: |
      lab run 'stat -c "%U %G" /mnt/smb'
    expect: "learner learner"
  - name: the credentials file is root's alone
    run: |
      lab run 'stat -c "%U %a" /root/.smbcred; grep -c "^username *= *alex" /root/.smbcred'
    expect: |
      root 600
      1
  - name: it comes from fstab, with the credentials file
    run: |
      lab run 'findmnt --fstab -n -o OPTIONS /mnt/smb | tr "," "\n" | grep -x "credentials=/root/.smbcred"'
    expect: "credentials=/root/.smbcred"
solution: |
  lab run 'printf "%s\n" username=alex password=Blue-river7 > /root/.smbcred; chmod 600 /root/.smbcred; mkdir -p /mnt/smb; echo "//10.200.1.2/projects /mnt/smb cifs credentials=/root/.smbcred,uid=learner,gid=learner,_netdev,nofail 0 0" >> /etc/fstab; systemctl daemon-reload; mount /mnt/smb'
```

```task
id: sd-windows-names
title: Windows names for alex
goal: |
  On `lab1`, the share `//10.200.1.2/projects` is there, and `alex` has the Samba password `Blue-river7`. Make the Windows names `asmith` and `Alex Smith` log in as `alex`, from a map in `/etc/samba/users.map`, and load it. The checks connect from `lab1` itself.
setup: |
  lab stop
  lab run 'groupadd projects; useradd -m -G projects alex; printf "%s\n" Blue-river7 Blue-river7 | smbpasswd -s -a alex; install -d -g projects -m 2770 /srv/samba/projects; printf "%s\n" "[projects]" "   path = /srv/samba/projects" "   read only = no" "   valid users = @projects" >> /etc/samba/smb.conf; systemctl enable --now smbd' >/dev/null 2>&1
hints:
  - 'The map''s line: the Linux user, `=`, then the names, in quotes when they have a space.'
  - '`username map = /etc/samba/users.map` goes in `[global]`, not at the end of the file, where it would be in the last share.'
  - '`smbcontrol all reload-config` loads it.'
checks:
  - name: asmith writes as alex
    timeout: 60
    run: |
      lab run 'rm -f /srv/samba/projects/check.txt; smbclient //10.200.1.2/projects -U asmith%Blue-river7 -c "put /etc/hostname check.txt" >/dev/null 2>&1; stat -c %U /srv/samba/projects/check.txt'
    expect: "alex"
  - name: Alex Smith logs in as alex too
    timeout: 60
    run: |
      lab run 'smbclient //10.200.1.2/projects -U "Alex Smith%Blue-river7" -c ls 2>&1 | grep -c " check.txt "'
    expect: "1"
  - name: smb.conf names the map
    run: |
      lab run 'testparm -s --parameter-name="username map" 2>/dev/null'
    expect: "/etc/samba/users.map"
solution: |
  lab run 'echo "alex = asmith \"Alex Smith\"" > /etc/samba/users.map; sed -i "s|^\[global\]|&\n   username map = /etc/samba/users.map|" /etc/samba/smb.conf; smbcontrol all reload-config'
```

```task
id: sd-wins
title: lab1, the lab's WINS server
goal: |
  On `lab1`, turn NetBIOS on and make `lab1` the WINS server of the lab, with `nmbd` running. The checks ask `lab1` itself, at `10.200.1.2`, as a WINS server.
setup: |
  lab stop
hints:
  - '`disable netbios = no` and `wins support = yes`, in `[global]`.'
  - '`systemctl restart nmbd`, and `testparm -s` shows both.'
  - '`nmblookup -U 10.200.1.2 --recursion LAB1` asks the WINS server.'
checks:
  - name: nmbd is running
    run: |
      lab run 'systemctl is-active nmbd'
    expect: "active"
  - name: lab1 is a WINS server
    run: |
      lab run 'testparm -s --parameter-name="wins support" 2>/dev/null'
    expect: "Yes"
  - name: the WINS server knows LAB1
    timeout: 60
    run: |
      lab run 'for i in $(seq 30); do r=$(nmblookup -U 10.200.1.2 --recursion LAB1 2>/dev/null | grep "<00>$"); [ -n "$r" ] && break; sleep 1; done; echo "$r"'
    expect: "10.200.1.2 LAB1<00>"
solution: |
  lab run 'sed -i "s/^\(\s*\)disable netbios = yes/\1disable netbios = no/; s/^\(\s*\)workgroup = WORKGROUP/&\n\1wins support = yes/" /etc/samba/smb.conf; systemctl restart nmbd'
```
