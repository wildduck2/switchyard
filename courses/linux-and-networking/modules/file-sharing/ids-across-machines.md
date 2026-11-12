---
id: ids-across-machines
title: "IDs across machines"
summary: "A disk keeps numbers, not names: an NFS export shared by two machines whose users have different numbers, what each one sees, what NFSv4's ID mapping changes and when, what Samba does instead, and how to renumber a user and their files so the machines agree."
minutes: 40
objectives:
  - Say why a file has a number for its owner, and what a second machine with other numbers sees of it over NFS
  - Read `nfs4_disable_idmapping`, `/etc/idmapd.conf` and `nfsidmap`, and say when NFSv4 sends names instead of numbers
  - Say what `root_squash`, `all_squash` and `manage-gids` do with a client's numbers
  - Say why SMB clients do not need the server's numbers, and what `force user` and `winbindd` do with them
  - Renumber a user and a group with `usermod` and `groupmod`, and find their files with `find -uid`, `-gid`, `-nouser` and `-nogroup`
sources:
  - title: "idmapd.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/idmapd.conf.5.html
  - title: "nfsidmap(8)"
    url: https://man7.org/linux/man-pages/man8/nfsidmap.8.html
  - title: "rpc.idmapd(8)"
    url: https://man7.org/linux/man-pages/man8/rpc.idmapd.8.html
  - title: "exports(5)"
    url: https://man7.org/linux/man-pages/man5/exports.5.html
  - title: "nfs(5)"
    url: https://man7.org/linux/man-pages/man5/nfs.5.html
  - title: "usermod(8)"
    url: https://man7.org/linux/man-pages/man8/usermod.8.html
  - title: "groupmod(8)"
    url: https://man7.org/linux/man-pages/man8/groupmod.8.html
  - title: "find(1)"
    url: https://man7.org/linux/man-pages/man1/find.1.html
  - title: "login.defs(5)"
    url: https://man7.org/linux/man-pages/man5/login.defs.5.html
  - title: "smb.conf(5)"
    url: https://www.samba.org/samba/docs/current/man-html/smb.conf.5.html
resources:
  - title: "RFC 7530: Network File System (NFS) Version 4 Protocol, section 5.9"
    url: https://www.rfc-editor.org/rfc/rfc7530#section-5.9
    kind: spec
    note: "Why NFSv4 sends `owner` and `owner_group` as `user@domain` strings, and what a server does with a name it cannot map."
  - title: "idmap_rid(8)"
    url: https://www.samba.org/samba/docs/current/man-html/idmap_rid.8.html
    kind: reference
    note: "The `winbindd` backend that computes a domain user's Linux number from their RID, the same on every member server."
  - title: "Linux NFS wiki"
    url: https://linux-nfs.org/wiki/index.php/Main_Page
    kind: reference
    note: "The NFS developers' notes, with ID mapping, Kerberos and `manage-gids` among them."
---

## Numbers on the disk

A file's owner and group are not names on the disk: each is a number, the **user ID**, UID, and the **group ID**, GID, kept in the file's inode. `ls -l` turns them into names with the machine's own users and groups, `/etc/passwd` and `/etc/group`, and `ls -n` prints the numbers. When two machines share files, each turns the same numbers into names of its own, so the same user has to have the same number on both, or what one machine calls `alex`'s file the other calls someone else's.

## Two machines, two numberings

On node 1, lab1 serves NFS as in *NFS clients*, and gets a user, `alex`:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/file-lab server

$ sudo useradd -m alex 2>/dev/null

$ id alex
uid=1001(alex) gid=1001(alex) groups=1001(alex)
```

`2>/dev/null` keeps the `sss_cache` lines away, which *Samba* explained. `learner` is 1000, so `alex` got 1001, the next free number. On node 2, lab2 had another user first, `kim`, so `alex` gets the number after:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo useradd -m kim 2>/dev/null; sudo useradd -m alex 2>/dev/null

$ id kim; id alex
uid=1001(kim) gid=1001(kim) groups=1001(kim)
uid=1002(alex) gid=1002(alex) groups=1002(alex)

$ sudo mkdir -p /mnt/projects

$ sudo mount -t nfs4 10.200.1.2:/projects /mnt/projects
```

On node 1, `alex` writes a file in the export, which anyone may write in:

```console runnable node=1
$ echo 'from alex on lab1' | sudo -u alex tee /srv/nfs/projects/plan.txt
from alex on lab1
```

On node 2, the same file:

```console runnable node=2
$ ls -l /mnt/projects
total 4
-rw-rw-r-- 1 kim kim 18 Nov  1 01:55 plan.txt

$ ls -ln /mnt/projects
total 4
-rw-rw-r-- 1 1001 1001 18 Nov  1 01:55 plan.txt
```

lab1 stored 1001, `alex` there, and lab2 calls 1001 `kim`. It is not only what `ls` shows. On node 2, `alex` may not change their own file, and `kim` may:

```console runnable node=2
$ echo 'more from alex' | sudo -u alex tee -a /mnt/projects/plan.txt
tee: /mnt/projects/plan.txt: Permission denied
more from alex

$ echo 'from kim' | sudo -u kim tee -a /mnt/projects/plan.txt
from kim

$ echo 'from alex on lab2' | sudo -u alex tee /mnt/projects/notes.txt
from alex on lab2
```

`tee` still prints what it was given when it cannot write the file. On node 1, what lab2's users wrote:

```console runnable node=1
$ ls -l /srv/nfs/projects
total 8
-rw-rw-r-- 1 1002 1002 18 Nov  1 01:55 notes.txt
-rw-rw-r-- 1 alex alex 27 Nov  1 01:55 plan.txt
```

`notes.txt` is 1002's, a number no user on lab1 has, so `ls` prints the number. `plan.txt` is still `alex`'s, with `kim`'s line in it.

## Why NFS sends numbers

With `sec=sys`, the default, every NFS request carries **AUTH_SYS** credentials: the client's UID for the user making the request, their GID, and up to 16 more group IDs. The server checks permissions with those numbers as they come, as though the user were its own. Nothing is checked: anyone who is root on a client can send any number, which is why `sec=sys` belongs on a network of machines the server trusts, and why Kerberos, `sec=krb5`, exists.

The one number the server does not take as it comes is root's, 0, which is root on every machine. On node 2, root writes a file:

```console runnable node=2
$ echo 'from root on lab2' | sudo tee /mnt/projects/root.txt
from root on lab2
```

On node 1:

```console runnable node=1
$ ls -l /srv/nfs/projects/root.txt
-rw-r--r-- 1 nobody nogroup 18 Nov  1 01:55 /srv/nfs/projects/root.txt
```

That is **`root_squash`**, the default, from *An NFS server*: a request from UID 0 becomes the **anonymous** user, `nobody`, 65534, or `anonuid` and `anongid` when the export sets them. **`all_squash`** does that to every user, so a client's numbers stop mattering, at the price of every file being one user's. Two more export options turn on the numbers:

- **`manage-gids`**, in `nfs.conf`'s `[mountd]` section or `rpc.mountd -g`: the server ignores the client's group list and looks the user's groups up itself, by the user's number in its own users. It is how a user in more than 16 groups gets them all, and it needs the server's numbers to match the client's.
- **`sec=krb5`**: the user is a Kerberos name, not a number, and the server works out the number from the name.

## NFSv4's names

NFSv4 was meant to end this: in NFSv4, a file's owner and group travel as strings, `user@domain`, and each side maps them to its own numbers. Linux only does that when it has to. The kernel's NFS server and client each have a setting for it, **`nfs4_disable_idmapping`**, a parameter of the `nfsd` and `nfs` modules, read on a machine of your own with `cat /sys/module/nfsd/parameters/nfs4_disable_idmapping`; these lab machines do not show `/sys/module`. It is `Y` on both by default: with `sec=sys`, the server sends the owner as the number in a string, `"1001"`, and the client reads it back as a number. That is what lab2 got, and it is right for `sec=sys`, since the requests carry numbers anyway. With Kerberos, the server and the client send names, and map them with two programs that read the same file, **`/etc/idmapd.conf`**. On node 1:

```console runnable node=1
$ grep -Ev '^\s*(#|$)' /etc/idmapd.conf
[General]
Verbosity = 0
[Mapping]
Nobody-User = nobody
Nobody-Group = nogroup

$ sudo nfsidmap -d
localdomain

$ systemctl is-active nfs-idmapd
active
```

- **`Domain`** in `[General]` is the NFSv4 domain, the part after the `@`. When it is not set, it is the machine's DNS domain, and `nfsidmap -d` prints the one in use, here `localdomain`, since lab1's name has no domain. The server and every client have to have the same: a name from another domain does not map, and its files show as `Nobody-User` and `Nobody-Group`.
- On the server, **`rpc.idmapd`**, the `nfs-idmapd` service, maps names for `nfsd`.
- On the client, the kernel asks **`nfsidmap`**, which it runs through the keyring's `request-key`, as this file says:

```console runnable node=2
$ cat /etc/request-key.d/id_resolver.conf
create	id_resolver	*	*	/usr/sbin/nfsidmap -t 600 %k %d
```

`nfsidmap` looks each name up and the kernel keeps the answer in its keyring, for `-t`'s 600 seconds; `nfsidmap -c` empties that cache, after a user's number has changed. Names make the numbers matter less for what the files show, but a file still has a number on the server's disk, and with `sec=sys` the requests still carry the client's: the numbers have to agree either way.

## SMB sends names

SMB has no AUTH_SYS: a client logs in to the server with a user name and a password, and the server's `smbd` acts as its own user of that name. What the client's numbers are does not matter. On node 1, lab1 shares the same directory with Samba too, with a password for `alex`:

```console runnable node=1
$ printf '%s\n' Blue-river7 Blue-river7 | sudo smbpasswd -s -a alex
Added user alex.

$ printf '%s\n' '[projects]' '   path = /srv/nfs/projects' '   read only = no' | sudo tee -a /etc/samba/smb.conf >/dev/null

$ sudo systemctl enable --now smbd
Synchronizing state of smbd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable smbd
Created symlink '/etc/systemd/system/smb.service' → '/usr/lib/systemd/system/smbd.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/smbd.service' → '/usr/lib/systemd/system/smbd.service'.
```

On node 2, where `alex` is 1002, a file goes up over SMB:

```console runnable node=2
$ smbclient //10.200.1.2/projects -U alex%Blue-river7 -c 'put /etc/hostname from-smb.txt'
putting file /etc/hostname as \from-smb.txt (50000.0 kB/s) (average inf kB/s)
```

On node 1:

```console runnable node=1
$ ls -ln /srv/nfs/projects/from-smb.txt
-rwxr--r-- 1 1001 1001 5 Nov  1 01:55 /srv/nfs/projects/from-smb.txt
```

1001, lab1's `alex`, whatever lab2 calls them. The numbers that matter with SMB are the server's alone:

- On a **CIFS mount**, the client shows the owners `uid=` and `gid=` give, as in *Samba in depth*: they are the client's numbers, chosen at the mount, and the server never sees them.
- **`force user`** and **`force group`** in a share make `smbd` act as one user and group whoever logs in, so every file in the share is theirs, as `all_squash` with `anonuid` does for NFS.
- In a domain, **`winbindd`** gives the domain's users their numbers, and on several servers the backend decides whether they agree: `tdb` hands out numbers in the order each server first sees a user, so they differ, and `rid` and `ad` give the same numbers everywhere. A file server that serves both NFS and SMB needs `rid` or `ad`, so that its SMB users have the numbers its NFS clients send.

## Lining the numbers up

The fix is the same number for each user on every machine. `alex` is 1001 on lab1 and 1002 on lab2, and neither number is free on both, so `alex` gets a new one that is, 2001. Where `useradd` picks numbers from is `/etc/login.defs`; on node 2:

```console runnable node=2
$ grep -E '^(UID|GID)_(MIN|MAX)' /etc/login.defs
UID_MIN			 1000
UID_MAX			60000
GID_MIN			 1000
GID_MAX			60000
```

`useradd` takes the first free number from `UID_MIN` up, so machines that add users in different orders number them differently, as lab1 and lab2 did. `useradd -u` and `groupadd -g` choose the number, and a site picks one per person, from a list or, better, from a directory every machine reads, LDAP with SSSD, as in *Logging in with LDAP* in [[directory-services]].

On node 2, the share comes off first, since a mounted share's files are the server's to fix, and `alex` is renumbered, user and group:

```console runnable node=2
$ sudo umount /mnt/projects

$ sudo usermod -u 2001 alex 2>/dev/null

$ sudo groupmod -g 2001 alex 2>/dev/null

$ id alex
uid=2001(alex) gid=2001(alex) groups=2001(alex)
```

**`usermod -u`** changes the user's number in `/etc/passwd`, and the owner of every file in their home directory, and refuses while the user has a process running. **`groupmod -g`** changes the group's number in `/etc/group`, and the group of users whose primary group it is, but no file's. What still has the old numbers, **`-nouser`** and **`-nogroup`** find: files whose owner, or group, no user has. **`-xdev`** keeps `find` on the one file system, out of `/proc`, other disks and NFS mounts:

```console runnable node=2
$ sudo find / -xdev \( -nouser -o -nogroup \) -ls
      202      0 drwxr-x---   2 alex     1002          100 Nov  1 01:55 /home/alex
      122      4 -rw-r--r--   1 alex     1002         3771 Feb 13  2026 /home/alex/.bashrc
      121      4 -rw-r--r--   1 alex     1002          807 Feb 13  2026 /home/alex/.profile
      120      4 -rw-r--r--   1 alex     1002          220 Feb 13  2026 /home/alex/.bash_logout
```

`alex`'s home directory and the files in it, with their owner 2001 and their group still 1002. **`find -gid 1002`** finds them by the old number, and `-exec chgrp -h alex {} +` gives them the new group, `-h` changing a symbolic link itself and not the file it points to:

```console runnable node=2
$ sudo find / -xdev -gid 1002 -exec chgrp -h alex {} +

$ sudo find / -xdev \( -nouser -o -nogroup \) | wc -l
0
```

On node 1, the same, and then the export's files, which `find -xdev` from `/` does not go into, since `/srv/nfs/projects` is a disk of its own, so `find` is given it too. Every file with no owner there is `alex`'s, 1001 from lab1 and 1002 from lab2:

```console runnable node=1
$ sudo usermod -u 2001 alex 2>/dev/null

$ sudo groupmod -g 2001 alex 2>/dev/null

$ sudo find / /srv/nfs/projects -xdev \( -nouser -o -nogroup \) -ls
      207      0 drwxr-x---   2 alex     1001          100 Nov  1 01:55 /home/alex
      123      4 -rw-r--r--   1 alex     1001         3771 Feb 13  2026 /home/alex/.bashrc
      122      4 -rw-r--r--   1 alex     1001          807 Feb 13  2026 /home/alex/.profile
      121      4 -rw-r--r--   1 alex     1001          220 Feb 13  2026 /home/alex/.bash_logout
        5      4 -rwxr--r--   1 1001     1001            5 Nov  1 01:55 /srv/nfs/projects/from-smb.txt
        3      4 -rw-rw-r--   1 1002     1002           18 Nov  1 01:55 /srv/nfs/projects/notes.txt
        2      4 -rw-rw-r--   1 1001     1001           27 Nov  1 01:55 /srv/nfs/projects/plan.txt

$ sudo find / /srv/nfs/projects -xdev \( -nouser -o -nogroup \) -exec chown -h alex:alex {} +

$ ls -l /srv/nfs/projects
total 16
-rwxr--r-- 1 alex   alex     5 Nov  1 01:55 from-smb.txt
-rw-rw-r-- 1 alex   alex    18 Nov  1 01:55 notes.txt
-rw-rw-r-- 1 alex   alex    27 Nov  1 01:55 plan.txt
-rw-r--r-- 1 nobody nogroup 18 Nov  1 01:55 root.txt

$ sudo pdbedit -L
alex:2001:
```

`chown alex:alex` is right here because every file on the list is `alex`'s; on a real machine, read the list first, since a number with no user may be anyone's. `pdbedit -L` shows `alex` as 2001 with nothing changed in Samba: its passdb keeps the name, and Samba asks Linux for the number. On node 2, the share goes back on, and the numbers agree:

```console runnable node=2
$ sudo mount -t nfs4 10.200.1.2:/projects /mnt/projects

$ ls -l /mnt/projects
total 16
-rwxr--r-- 1 alex   alex     5 Nov  1 01:55 from-smb.txt
-rw-rw-r-- 1 alex   alex    18 Nov  1 01:55 notes.txt
-rw-rw-r-- 1 alex   alex    27 Nov  1 01:55 plan.txt
-rw-r--r-- 1 nobody nogroup 18 Nov  1 01:55 root.txt

$ echo 'more from alex on lab2' | sudo -u alex tee -a /mnt/projects/plan.txt
more from alex on lab2
```

`alex` on lab2 may write again. The share comes off node 2, and both lab machines stop:

```console runnable node=2
$ sudo umount /mnt/projects

$ exit
logout
```

```console runnable node=1
$ exit
logout
```

```mistakes
- **Adding the same users in a different order on each machine.** `useradd` numbers them in the order they come, and the machines disagree; give each user one number everywhere with `useradd -u`, or a directory.
- **Reading `ls -l` on a client as the server's owners.** The client turns the numbers into its own names; `ls -n` shows the numbers the server has.
- **Trusting `sec=sys` on a network anyone can join.** The server takes the client's numbers as they come; root on any client can be any user but root.
- **Setting NFSv4's `Domain` on the server alone.** Names from a domain the other side does not have map to `nobody`; the server and every client need the same.
- **Renumbering a user with `usermod -u` and stopping there.** It fixes the home directory alone; files elsewhere keep the old number, and `find -nouser` and `-nogroup` list them.
- **Expecting `groupmod -g` to change files.** It changes `/etc/group` and the users' primary group, and no file; `find -gid OLD -exec chgrp` does.
- **Running `find /` without `-xdev` to fix owners.** It goes into NFS mounts and changes the server's files with this machine's numbers, and into `/proc`.
- **Giving every orphaned file to one user without reading the list.** A number with no user may be any old account's; `-ls` first.
```

```quiz
id: ia-numbers
question: "lab1 and lab2 share an NFS export with `sec=sys`. `alex` is 1001 on lab1, and on lab2 1001 is `kim`. Who does lab2's `ls -l` say owns a file `alex` wrote on lab1?"
options:
  - text: "`kim`"
    correct: true
  - "`alex`"
  - "`nobody`"
  - "`1001`, as a number"
explain: "The server keeps the number, 1001, and lab2 turns it into lab2's name for 1001, `kim`. A number with no user on lab2 would show as a number."
```

```quiz
id: ia-authsys
question: "What does an NFS request with `sec=sys` tell the server about the user making it?"
options:
  - text: "The client's UID, GID and up to 16 more group IDs for them, which the server takes as they come"
    correct: true
  - "The user's name and password"
  - "A Kerberos ticket for the user"
  - "Nothing: every request is the anonymous user"
explain: "AUTH_SYS carries the client's numbers and nothing that proves them. Kerberos, `sec=krb5`, is what proves who the user is."
```

```quiz
id: ia-root
question: "On a client, root writes a file in an export with the default options. Who owns it on the server?"
options:
  - text: "`nobody`, or the export's `anonuid`"
    correct: true
  - "root"
  - "The user who mounted the export"
  - "The owner of the export's directory"
explain: "`root_squash`, the default, turns UID 0 into the anonymous user. `no_root_squash` would keep root as root."
```

```quiz
id: ia-idmapping
question: "`/sys/module/nfsd/parameters/nfs4_disable_idmapping` is `Y`. What does the server send as a file's owner to an NFSv4 client that mounted with `sec=sys`?"
options:
  - text: "The owner's number, as a string"
    correct: true
  - "`user@domain`, from `/etc/idmapd.conf`"
  - "Nothing"
  - "`nobody@domain`"
explain: "With ID mapping off for `sec=sys`, NFSv4 sends `\"1001\"` for 1001, and the client reads the number back. Names are for Kerberos mounts."
```

```quiz
id: ia-domain
question: "A Kerberos NFSv4 mount shows every file as `nobody`. What should be checked first?"
options:
  - text: "That `Domain` in `/etc/idmapd.conf`, or the DNS domain, is the same on the client and the server"
    correct: true
  - "That `root_squash` is off"
  - "The client's `/etc/login.defs`"
  - "That `smbd` is running"
explain: "Owners travel as `user@domain`, and a name from a domain the client does not have maps to `Nobody-User`. `nfsidmap -d` prints the domain in use."
```

```quiz
id: ia-smb
question: "Why does an SMB client not need the same user numbers as its server?"
options:
  - text: "It logs in with a name and password, and the server's `smbd` acts as its own user of that name"
    correct: true
  - "SMB sends numbers as strings"
  - "Samba squashes every user"
  - "SMB files have no owners"
explain: "The server turns the login name into its own user, with its own number. A CIFS mount's owners on the client come from `uid=` and `gid=`."
```

```quiz
id: ia-usermod
question: "`usermod -u 2001 alex` succeeded. Which of `alex`'s files still have the old number?"
options:
  - text: "Those outside `alex`'s home directory"
    correct: true
  - "None"
  - "Those in `alex`'s home directory"
  - "Only those on NFS mounts"
explain: "`usermod -u` changes the owner of the files in the home directory alone. `find / -xdev -uid OLD` finds the rest."
```

```quiz
id: ia-nouser
question: "Which `find` test lists files whose owner no user on the machine has?"
options:
  - text: "`-nouser`"
    correct: true
  - "`-uid 0`"
  - "`-user nobody`"
  - "`-orphan`"
explain: "`-nouser` and `-nogroup` match numbers with no user or group. `-user nobody` matches files that are the anonymous user's, 65534."
```

```task
id: ia-renumber
title: dana's new number
goal: |
  On `lab1`, the user `dana` and their group are 1001. The site's number for `dana` is 3001. Make `dana` user 3001 and the group `dana` 3001, with every file of theirs on `lab1` still `dana`'s, user and group: in their home, in `/var/lib/dana-data`, and in `/srv/nfs/projects`, a disk of its own.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab; useradd -m dana; echo plan > /srv/nfs/projects/dana.txt; install -d -o dana -g dana /var/lib/dana-data; echo data > /var/lib/dana-data/data.csv; chown dana:dana /srv/nfs/projects/dana.txt /var/lib/dana-data/data.csv' >/dev/null 2>&1
hints:
  - '`usermod -u 3001 dana` and `groupmod -g 3001 dana` change the numbers.'
  - '`usermod` fixes the home directory''s owners alone, and `groupmod` no file''s.'
  - '`find / /srv/nfs/projects -xdev -uid 1001` and `-gid 1001` find what still has the old numbers.'
checks:
  - name: dana is 3001, user and group
    run: |
      lab run 'id -u dana; getent group dana | cut -d: -f3'
    expect: |
      3001
      3001
  - name: dana's files are still dana's
    run: |
      lab run 'stat -c "%U:%G" /home/dana /var/lib/dana-data /var/lib/dana-data/data.csv /srv/nfs/projects/dana.txt'
    expect: |
      dana:dana
      dana:dana
      dana:dana
      dana:dana
  - name: nothing has the old numbers
    run: |
      lab run 'find / /srv/nfs/projects -xdev \( -uid 1001 -o -gid 1001 \) | wc -l'
    expect: "0"
solution: |
  lab run 'usermod -u 3001 dana; groupmod -g 3001 dana; find / /srv/nfs/projects -xdev -uid 1001 -exec chown -h dana {} +; find / /srv/nfs/projects -xdev -gid 1001 -exec chgrp -h dana {} +'
```

```task
id: ia-orphans
title: Files nobody owns
goal: |
  On `lab1`, a user was deleted and their files in `/srv/nfs/projects` were left with numbers no user or group has. They are `alex`'s now. Give every file and directory in `/srv/nfs/projects` with no user or no group to `alex`, user and group, and leave the others as they are.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab; useradd -m alex; useradd -m gone; install -d -o gone -g gone /srv/nfs/projects/old; echo report > /srv/nfs/projects/report.txt; echo 1,2 > /srv/nfs/projects/old/data.csv; chown gone:gone /srv/nfs/projects/report.txt /srv/nfs/projects/old/data.csv; echo root > /srv/nfs/projects/root.txt; userdel gone' >/dev/null 2>&1
hints:
  - '`find /srv/nfs/projects \( -nouser -o -nogroup \) -ls` lists them.'
  - '`-exec chown -h alex:alex {} +` gives them to `alex`.'
checks:
  - name: nothing in projects is unowned
    run: |
      lab run 'find /srv/nfs/projects \( -nouser -o -nogroup \) | wc -l'
    expect: "0"
  - name: the deleted user's files are alex's
    run: |
      lab run 'stat -c "%U:%G" /srv/nfs/projects/old /srv/nfs/projects/old/data.csv /srv/nfs/projects/report.txt'
    expect: |
      alex:alex
      alex:alex
      alex:alex
  - name: root's file is still root's
    run: |
      lab run 'stat -c "%U:%G" /srv/nfs/projects/root.txt'
    expect: "root:root"
solution: |
  lab run 'find /srv/nfs/projects \( -nouser -o -nogroup \) -exec chown -h alex:alex {} +'
```

```task
id: ia-force
title: Every file the team's
goal: |
  On `lab1`, the Samba share `[team]` is `/srv/samba/team`, for `alex` and `sam`, with the passwords `Blue-river7` and `Green-hill4`; only `alex` and the group `projects` may write in the directory. Make every file anyone writes through the share `alex`'s, in the group `projects`, whoever logs in, and load it. The checks connect as `sam` from `lab1` itself.
setup: |
  lab stop
  lab run 'groupadd projects; useradd -m -G projects alex; useradd -m sam; printf "%s\n" Blue-river7 Blue-river7 | smbpasswd -s -a alex; printf "%s\n" Green-hill4 Green-hill4 | smbpasswd -s -a sam; install -d -o alex -g projects -m 2770 /srv/samba/team; printf "%s\n" "[team]" "   path = /srv/samba/team" "   read only = no" "   valid users = alex sam" >> /etc/samba/smb.conf; systemctl enable --now smbd' >/dev/null 2>&1
hints:
  - '`force user` and `force group` go in the share''s section, at the end of `smb.conf`.'
  - '`smbcontrol all reload-config` loads it.'
checks:
  - name: sam writes as alex, in projects
    timeout: 60
    run: |
      lab run 'rm -f /srv/samba/team/check.txt; smbclient //10.200.1.2/team -U sam%Green-hill4 -c "put /etc/hostname check.txt" >/dev/null 2>&1; stat -c "%U:%G" /srv/samba/team/check.txt'
    expect: "alex:projects"
  - name: the share forces the user and the group
    run: |
      lab run 'testparm -s --section-name=team --parameter-name="force user" 2>/dev/null; testparm -s --section-name=team --parameter-name="force group" 2>/dev/null'
    expect: |
      alex
      projects
solution: |
  lab run 'printf "%s\n" "   force user = alex" "   force group = projects" >> /etc/samba/smb.conf; smbcontrol all reload-config'
```
