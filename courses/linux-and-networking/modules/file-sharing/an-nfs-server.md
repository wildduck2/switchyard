---
id: an-nfs-server
title: "An NFS server"
summary: "lab1 shares directories with lab2 over NFS: the disks a server can export, `/etc/exports` and `exportfs`, who may mount what, root and all users squashed to `nobody`, the RPC services `rpcinfo` lists and the exports `showmount` asks for, fixed ports for a firewall, TCP wrappers in front of `mountd`, and what NFSv4 does differently."
minutes: 60
objectives:
  - Say what an NFS server and an NFS client each run, and which parts are in the kernel
  - Export directories to hosts and networks in `/etc/exports`, and load, list and withdraw exports with `exportfs`
  - Choose between `root_squash`, `no_root_squash` and `all_squash`, and set the IDs squashed users get
  - Read the RPC services `rpcinfo` lists, and ask `mountd` for its exports and mounts with `showmount`
  - Put `mountd` and `statd` on fixed ports, and keep hosts away from `mountd` with TCP wrappers
  - Say what NFSv4 changes, with one port, one tree of exports, state and leases, owners by name, and Kerberos
sources:
  - title: "exports(5)"
    url: https://man7.org/linux/man-pages/man5/exports.5.html
  - title: "exportfs(8)"
    url: https://man7.org/linux/man-pages/man8/exportfs.8.html
  - title: "rpc.mountd(8)"
    url: https://man7.org/linux/man-pages/man8/rpc.mountd.8.html
  - title: "rpc.nfsd(8)"
    url: https://man7.org/linux/man-pages/man8/rpc.nfsd.8.html
  - title: "nfs.conf(5)"
    url: https://man7.org/linux/man-pages/man5/nfs.conf.5.html
  - title: "rpcinfo(8)"
    url: https://man7.org/linux/man-pages/man8/rpcinfo.8.html
  - title: "rpcbind(8)"
    url: https://man7.org/linux/man-pages/man8/rpcbind.8.html
  - title: "showmount(8)"
    url: https://man7.org/linux/man-pages/man8/showmount.8.html
  - title: "statd(8)"
    url: https://man7.org/linux/man-pages/man8/statd.8.html
  - title: "hosts_access(5)"
    url: https://manpages.debian.org/unstable/libwrap0/hosts_access.5.en.html
  - title: "Linux kernel documentation: Making filesystems exportable"
    url: https://www.kernel.org/doc/html/latest/filesystems/nfs/exporting.html
  - title: "RFC 1813: NFS Version 3 Protocol Specification"
    url: https://www.rfc-editor.org/rfc/rfc1813
  - title: "RFC 7530: Network File System (NFS) Version 4 Protocol"
    url: https://www.rfc-editor.org/rfc/rfc7530
  - title: "RFC 8881: Network File System (NFS) Version 4 Minor Version 1 Protocol"
    url: https://www.rfc-editor.org/rfc/rfc8881
  - title: "RFC 7862: Network File System (NFS) Version 4 Minor Version 2 Protocol"
    url: https://www.rfc-editor.org/rfc/rfc7862
  - title: "RFC 5531: RPC: Remote Procedure Call Protocol Specification Version 2"
    url: https://www.rfc-editor.org/rfc/rfc5531
  - title: "RFC 1833: Binding Protocols for ONC RPC Version 2"
    url: https://www.rfc-editor.org/rfc/rfc1833
resources:
  - title: "Ubuntu Server documentation: Network File System (NFS)"
    url: https://documentation.ubuntu.com/server/how-to/networking/install-nfs/
    kind: guide
    note: "Ubuntu's own short setup: the packages, `/etc/exports`, the client's mount and its `fstab` line."
  - title: "Linux NFS wiki"
    url: https://linux-nfs.org/wiki/index.php/Main_Page
    kind: reference
    note: "The Linux NFS developers' wiki: NFSv4 and its pseudo-root, idmapping, Kerberos and the server's tuning, from the people who write it."
  - title: "Managing NFS and NIS, 2nd Edition (Hal Stern, Mike Eisler, Ricardo Labiaga)"
    url: https://www.oreilly.com/library/view/managing-nfs-and/1565925106/
    kind: book
    note: "Old, and NFSv3 throughout, but the clearest account of RPC, file handles, mountd and the lock managers, which NFSv3 still works by."
---

## A disk on another machine

**NFS**, the Network File System, puts a directory of one machine, the **server**, into the tree of another, the **client**. After a mount, `ls`, `cp` and every program on the client open, read and write the server's files as if they were local: the client's kernel turns each of those calls into a request to the server, and the server's kernel carries it out on its own disk. Sun wrote it in 1984, and it is still how Linux and Unix machines share files with each other: home directories in a lab, a build's output, the disks of a cluster.

NFS is built on **RPC**, Sun's remote procedure calls, RFC 5531: a client calls a numbered procedure of a numbered **program** on the server, such as `READ` of program `100003`, NFS, and gets the result. Each program can be on any port, and a service called the **portmapper**, `rpcbind` on Linux, listens on port 111 and tells clients which port each program is on.

An NFS server runs these, on Linux:

- **`nfsd`**, threads in the kernel that serve the NFS program on port 2049: every read, write and directory lookup.
- **`rpc.mountd`**, a daemon that answers NFSv3's *mount* requests, and tells the kernel, when it asks, which clients may use which export.
- **`rpcbind`**, the portmapper.
- **`rpc.statd`** and **`lockd`**, the status monitor and the lock manager: file locks for NFSv3, and the notices that tell clients the server has rebooted and their locks are gone. `lockd` is in the kernel.

A client needs the kernel's NFS client and `mount.nfs`, from the `nfs-common` package, with its own `rpc.statd` for NFSv3's locks. NFSv4 folded the mount, the locks and the reboot notices into the NFS program itself, so a client needs nothing but port 2049, as the end of this lesson shows. The pieces, with SMB's, which the Samba lessons use:

```figure nfs-and-smb
```

This lesson's sandbox has two nodes, each with its own terminal tab and its own lab machine: `lab1` at `10.200.1.2` on node 1, the server, and `lab2` at `10.200.2.2` on node 2, the client. The two nodes route between the machines' networks. Each block says which node it runs on.

## The server, before it serves

On node 1, `lab1` has the server installed, `nfs-kernel-server`, and not running:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ systemctl is-enabled nfs-server rpcbind.socket
disabled
disabled

$ systemctl is-active nfs-server rpcbind
inactive
inactive

$ rpcinfo -p
rpcinfo: can't contact portmapper: RPC: Remote system error - No such file or directory
```

`nfs-server.service` is the server: starting it runs `exportfs -r`, starts `rpc.mountd` and `rpc.statd`, and starts the kernel's `nfsd` threads. It also wants `rpcbind.socket`, so the portmapper starts with it, and is not running before. **`rpcinfo -p`** asks the portmapper for every program registered with it, the local one through its socket, `/run/rpcbind.sock`, when no host is named; the socket is not there yet, which is the `No such file or directory`.

## Disks NFS can export

An export is a directory on a filesystem the kernel can export. A client names each file by a **file handle**, which the server made when the client looked the file up, and the server has to turn a handle back into the file, even after a reboot. A filesystem says how, or cannot. `exportfs -o OPTIONS CLIENT:DIR` exports a directory at once, without a configuration file:

```console runnable node=1
$ sudo mkdir -p /srv/share

$ sudo exportfs -o ro 10.200.0.0/16:/srv/share
exportfs: /srv/share does not support NFS export

$ findmnt -n -o TARGET,FSTYPE -T /srv/share
/ overlay
```

The lab machine's own disk is an **overlay**, layers of directories stacked into one, which cannot. A real server's disks are ext4, XFS or Btrfs, which can, and this lesson needs one of those. `file-lab` mounts three small disks of their own under `/srv/nfs`, each a `tmpfs`, a filesystem in memory, which can:

```console runnable node=1
$ sudo /usr/local/lib/lab/file-lab

$ findmnt -R -o TARGET,FSTYPE,OPTIONS /srv/nfs
TARGET              FSTYPE OPTIONS
/srv/nfs            tmpfs  rw,relatime,size=16384k,mode=755
├─/srv/nfs/projects tmpfs  rw,relatime,size=65536k
└─/srv/nfs/public   tmpfs  rw,relatime,size=65536k,mode=755

$ ls -ld /srv/nfs/projects /srv/nfs/public
drwxrwxrwt 2 root root 40 Nov  1 01:17 /srv/nfs/projects
drwxr-xr-x 2 root root 60 Nov  1 01:17 /srv/nfs/public

$ cat /srv/nfs/public/readme.txt
The lab's public share: read-only, and everyone is nobody here.
```

`projects` is open to everyone, with mode `1777` as `/tmp` has, so the files clients write there show who the server thinks wrote them. `public` is root's. A tmpfs is emptied at every reboot, which is fine for a lab and nothing else.

## /etc/exports

The server's exports are in **`/etc/exports`**, one directory to a line, followed by the clients that may mount it, each with its options in brackets:

```text
DIRECTORY  CLIENT(OPTIONS)  CLIENT(OPTIONS) ...
```

Ubuntu's file is all comments, with examples:

```console runnable node=1
$ cat /etc/exports
# /etc/exports: the access control list for filesystems which may be exported
#		to NFS clients.  See exports(5).
#
# Example for NFSv2 and NFSv3:
# /srv/homes       hostname1(rw,sync,no_subtree_check) hostname2(ro,sync,no_subtree_check)
#
# Example for NFSv4:
# /srv/nfs4        gss/krb5i(rw,sync,fsid=0,crossmnt,no_subtree_check)
# /srv/nfs4/homes  gss/krb5i(rw,sync,no_subtree_check)
#
```

A client can be written as:

- one host, by name or address: `lab2.lab.test`, `10.200.2.2`;
- a network, with a prefix length or a mask: `10.200.0.0/16`, `10.200.0.0/255.255.0.0`;
- names with wildcards, matched against the client's reverse DNS name: `*.lab.test`;
- an NIS netgroup: `@builders`;
- `*`, anyone who can reach the server;
- `gss/krb5`, `gss/krb5i` or `gss/krb5p`, clients that prove who they are with Kerberos, which NFSv4 brought in.

lab2 gets `projects` to read and write, and everyone in `10.200.0.0/16` gets `public` to read:

```console runnable node=1
$ sudo tee -a /etc/exports <<'EOF'
> /srv/nfs/projects 10.200.2.2(rw)
> /srv/nfs/public 10.200.0.0/16(ro,all_squash)
> EOF
/srv/nfs/projects 10.200.2.2(rw)
/srv/nfs/public 10.200.0.0/16(ro,all_squash)

$ sudo systemctl start nfs-server

$ sudo exportfs -v
/srv/nfs/projects
		10.200.2.2(sync,wdelay,hide,no_subtree_check,sec=sys,rw,secure,root_squash,no_all_squash)
/srv/nfs/public
		10.200.0.0/16(sync,wdelay,hide,no_subtree_check,sec=sys,ro,secure,root_squash,all_squash)
```

**`exportfs -v`** lists what the kernel exports now, with every option, the defaults filled in. They are:

- **`rw`** or **`ro`**: read and write, or only read. `ro` is the default.
- **`sync`**: the server writes data to its disk before it says a write is done. The default; **`async`** answers first, which is faster and loses what the client thinks is saved if the server crashes.
- **`wdelay`**: with `sync`, waits a moment before writing, in case more writes to the same file come; ignored with `async`.
- **`hide`**: a filesystem mounted inside an export is not shown to NFSv3 clients unless it is exported too. **`nohide`** and **`crossmnt`** show it.
- **`no_subtree_check`**: the server does not check that each file handle is inside the exported directory, only inside its filesystem. **`subtree_check`** does, for an export that is part of a filesystem, and breaks handles when files are renamed; it is off by default since nfs-utils 1.1.
- **`sec=sys`**: the client's user and group numbers are believed as sent, the next section's subject. `krb5`, `krb5i` and `krb5p` use Kerberos.
- **`secure`**: requests must come from a port below 1024, which only root can bind on most clients. **`insecure`** allows any.
- **`root_squash`**, **`no_all_squash`**: who a client's root, and its other users, are on the server, below.

The file is read whenever the server starts. **`exportfs -r`** makes the kernel's exports match it again, after an edit, without a restart: it exports what is new, changes what changed and withdraws what is gone. **`exportfs -a`** exports everything in it, and **`exportfs -ra`** both, the usual pair. **`exportfs -u CLIENT:DIR`** withdraws one export until the next `-r`, and **`-o`**, as above, adds one that lasts until then. **`exportfs -s`** prints the exports in the file's own format. What `exportfs` loaded is kept in **`/var/lib/nfs/etab`**, with every option spelled out, which `rpc.mountd` reads.

A space before the bracket changes the line's meaning. `10.200.2.2 (rw)` is two clients, `10.200.2.2` with the defaults and *anyone* with `rw`:

```console runnable node=1
$ sudo sed -i 's|^/srv/nfs/projects 10.200.2.2(rw)$|/srv/nfs/projects 10.200.2.2 (rw)|' /etc/exports

$ sudo exportfs -ra
exportfs: No options for /srv/nfs/projects 10.200.2.2: suggest 10.200.2.2(sync) to avoid warning
exportfs: No host name given with /srv/nfs/projects (rw), suggest *(rw) to avoid warning

$ sudo exportfs -v | grep -A1 projects
/srv/nfs/projects
		10.200.2.2(sync,wdelay,hide,no_subtree_check,sec=sys,ro,secure,root_squash,no_all_squash)
--
/srv/nfs/projects
		<world>(sync,wdelay,hide,no_subtree_check,sec=sys,rw,secure,root_squash,no_all_squash)

$ sudo sed -i 's|^/srv/nfs/projects 10.200.2.2 (rw)$|/srv/nfs/projects 10.200.2.2(rw)|' /etc/exports

$ sudo exportfs -ra
```

`<world>` is anyone, and lab2, the one host named, was only allowed to read. exportfs warned about each half, a host with no options and options with no host, and exported both anyway: the warnings are the only sign, and they scroll past in a server's start-up log.

## Mounting it from lab2

On node 2, `lab2` mounts `projects` with **`mount -t nfs`**, `SERVER:DIRECTORY` and a mount point. `vers=3` asks for NFSv3, whose pieces this lesson goes through first; NFSv4 comes at the end. `soft,timeo=30,retrans=2` makes a request fail with an error after about ten seconds without an answer, instead of waiting for ever, which is what the next lesson is about:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo mkdir -p /mnt/projects /mnt/public

$ sudo mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/projects
Created symlink '/run/systemd/system/remote-fs.target.wants/rpc-statd.service' → '/usr/lib/systemd/system/rpc-statd.service'.

$ echo hello from lab2 > /mnt/projects/hello.txt

$ ls -l /mnt/projects
total 4
-rw-rw-r-- 1 learner learner 16 Nov  1 01:17 hello.txt
```

The first NFSv3 mount started lab2's own `rpc.statd`, for locks, and the line is systemd saying so. `learner` on lab2 wrote a file, and it is `learner`'s. On node 1, lab1 shows it with the same owner:

```console runnable node=1
$ ls -ln /srv/nfs/projects
total 4
-rw-rw-r-- 1 1000 1000 16 Nov  1 01:17 hello.txt
```

`ls -n` shows the numbers. lab2 sent its `learner`'s user and group numbers, `1000`, with the write, and lab1 stored them; `learner` on lab1 is `1000` too, so both machines show the same name. The NFS request carries numbers, never names, and *IDs across machines* is about machines whose numbers differ.

lab1 itself is not in the line for `projects`:

```console runnable node=1
$ sudo mkdir -p /mnt/projects

$ sudo mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/projects
mount.nfs: access denied by server while mounting 10.200.1.2:/srv/nfs/projects
```

`rpc.mountd` answered the mount request with a refusal. The server checks the export's clients against the request's source address, lab1's own here, `10.200.1.2`, and none of them matched.

## Root, squashed

With `sec=sys`, the client says which user is asking, and the server believes it. That is fine for an ordinary user, whose files are theirs on both machines. It is not for **root**: root on any client could otherwise read and change every file on the server, root's own included. So by default a request from user `0` is done as **`nobody`**, user `65534`, which **`root_squash`** says. On node 2:

```console runnable node=2
$ sudo touch /mnt/projects/by-root

$ ls -l /mnt/projects
total 4
-rw-r--r-- 1 nobody  nogroup  0 Nov  1 01:17 by-root
-rw-rw-r-- 1 learner learner 16 Nov  1 01:17 hello.txt

$ sudo rm /mnt/projects/hello.txt
rm: cannot remove '/mnt/projects/hello.txt': Operation not permitted
```

root's file belongs to `nobody`, and root cannot remove `learner`'s file: `projects` is sticky, mode `1777`, where only a file's owner may remove it, and the server thinks root is `nobody`. **`no_root_squash`** believes root too, for a trusted client that needs it, such as a backup server or a diskless machine whose `/` is an export. On node 1:

```console runnable node=1
$ sudo sed -i 's|^/srv/nfs/projects 10.200.2.2(rw)$|/srv/nfs/projects 10.200.2.2(rw,no_root_squash)|' /etc/exports

$ sudo exportfs -ra
```

On node 2, the next request from root is root's, with no remount:

```console runnable node=2
$ sudo touch /mnt/projects/by-root-again

$ ls -l /mnt/projects
total 4
-rw-r--r-- 1 nobody  nogroup  0 Nov  1 01:17 by-root
-rw-r--r-- 1 root    root     0 Nov  1 01:17 by-root-again
-rw-rw-r-- 1 learner learner 16 Nov  1 01:17 hello.txt
```

**`all_squash`** goes the other way: every user is squashed, and every file written is `nobody`'s. `public` has it, so whatever lab2's users read, they read as `nobody`, and can never have more than everyone else has. **`anonuid=N`** and **`anongid=N`** pick the user and group squashed requests become instead of `65534`, for an export whose files should all belong to one account. On node 1, `projects` for lab2 with every user squashed to `learner`'s `1000`:

```console runnable node=1
$ sudo sed -i 's|^/srv/nfs/projects 10.200.2.2(rw,no_root_squash)$|/srv/nfs/projects 10.200.2.2(rw,all_squash,anonuid=1000,anongid=1000)|' /etc/exports

$ sudo exportfs -ra

$ sudo exportfs -s
/srv/nfs/projects  10.200.2.2(sync,wdelay,hide,no_subtree_check,anonuid=1000,anongid=1000,sec=sys,rw,secure,root_squash,all_squash)
/srv/nfs/public  10.200.0.0/16(sync,wdelay,hide,no_subtree_check,sec=sys,ro,secure,root_squash,all_squash)
```

On node 2, root's file is now `learner`'s:

```console runnable node=2
$ sudo touch /mnt/projects/by-root-squashed

$ ls -l /mnt/projects/by-root-squashed
-rw-r--r-- 1 learner learner 0 Nov  1 01:18 /mnt/projects/by-root-squashed
```

## The RPC services

The server is running now, and has registered its programs with the portmapper. On node 1:

```console runnable node=1
$ rpcinfo -p
   program vers proto   port  service
    100000    4   tcp    111  portmapper
    100000    3   tcp    111  portmapper
    100000    2   tcp    111  portmapper
    100000    4   udp    111  portmapper
    100000    3   udp    111  portmapper
    100000    2   udp    111  portmapper
    100005    1   udp  35049  mountd
    100005    1   tcp  39921  mountd
    100005    2   udp  51110  mountd
    100024    1   udp  44286  status
    100024    1   tcp  54039  status
    100005    2   tcp  47737  mountd
    100005    3   udp  45416  mountd
    100005    3   tcp  56991  mountd
    100003    3   tcp   2049  nfs
    100003    4   tcp   2049  nfs
    100021    1   udp  58424  nlockmgr
    100021    3   udp  58424  nlockmgr
    100021    4   udp  58424  nlockmgr
    100021    1   tcp  39917  nlockmgr
    100021    3   tcp  39917  nlockmgr
    100021    4   tcp  39917  nlockmgr
```

Each program is registered for each version and protocol it serves:

| Program | Name | What it is |
|---|---|---|
| `100000` | `portmapper` | `rpcbind` itself, port 111 |
| `100003` | `nfs` | `nfsd`, versions 3 and 4, port 2049, TCP only: Ubuntu's server no longer serves NFS over UDP |
| `100005` | `mountd` | `rpc.mountd`, on whatever port it got |
| `100021` | `nlockmgr` | `lockd`, the kernel's lock manager, for NFSv3's locks |
| `100024` | `status` | `rpc.statd`, which tells clients after a reboot that their locks are gone |

The names come from **`/etc/rpc`**. `mountd`, `nlockmgr` and `status` took whatever ports were free when they started, and `mountd` took one for each of its versions. On node 2, lab2 asks lab1 across the network, as every NFSv3 client does before it mounts. **`rpcinfo -s`** prints each program once, with all its versions, and **`rpcinfo -t HOST PROGRAM VERSION`** calls a program's procedure 0, which does nothing but answer, over TCP:

```console runnable node=2
$ rpcinfo -s 10.200.1.2
   program version(s) netid(s)                         service     owner
    100000  2,3,4     local,udp,tcp,udp6,tcp6          portmapper  superuser
    100005  3,2,1     tcp6,udp6,tcp,udp                mountd      superuser
    100024  1         tcp6,udp6,tcp,udp                status      112
    100003  4,3       tcp6,tcp                         nfs         superuser
    100021  4,3,1     tcp6,udp6,tcp,udp                nlockmgr    superuser

$ rpcinfo -t 10.200.1.2 nfs 3
program 100003 version 3 ready and waiting

$ rpcinfo -t 10.200.1.2 nfs 2
rpcinfo: RPC: Program/version mismatch; low version = 3, high version = 4
program 100003 version 2 is not available
```

The `owner` column is the user that registered the program, by number when it is not root. NFSv2, the oldest, is gone: the server serves versions 3 and 4. On node 1, the user `status` belongs to:

```console runnable node=1
$ ps -o user,comm -C rpc.statd
USER     COMMAND
statd    rpc.statd
```

`rpc.statd` starts as root and then runs as the owner of its directory, `/var/lib/nfs/sm`, the `statd` account, so a hole in it does not hand out root.

## showmount

**`showmount`** asks a server's `mountd`. **`-e`** lists its exports with the clients each one is for, and **`-a`** lists the mounts `mountd` has handed out, client and directory, from the list it keeps in `/var/lib/nfs/rmtab`. On node 2:

```console runnable node=2
$ showmount -e 10.200.1.2
Export list for 10.200.1.2:
/srv/nfs/public   10.200.0.0/16
/srv/nfs/projects 10.200.2.2

$ showmount -a 10.200.1.2
All mount points on 10.200.1.2:
10.200.2.2:/srv/nfs/projects
```

Every machine that can reach `mountd` can read the export list, which says what the server shares and with whom. `showmount -a` is only what `mountd` remembers: an NFSv3 client that is switched off without unmounting stays in the list, and NFSv4 clients never ask `mountd`, so they are never in it.

## Fixed ports for a firewall

A firewall in front of the server has to let clients reach every port above, and three of them change each time the services start. On node 1, the ports again after a restart:

```console runnable node=1
$ sudo systemctl restart nfs-server

$ rpcinfo -p | grep -E 'tcp.*(mountd|status|nlockmgr)' | sort -u -k5
    100005    1   tcp  56005  mountd
    100021    1   tcp  42699  nlockmgr
    100024    1   tcp  54039  status
```

`mountd` and `lockd` moved: restarting the server restarts both, and each took whatever port was free. `statd` kept its port, since `rpc-statd` stayed up. Settings for the server's daemons are in **`/etc/nfs.conf`**, in sections named after each daemon, and in files of their own in **`/etc/nfs.conf.d/`**, which are read after it. **`nfsconf --dump`** prints what they add up to:

```console runnable node=1
$ nfsconf --dump
[general]
 pipefs-directory = /run/rpc_pipefs

[mountd]
 manage-gids = y
```

Only what is set shows: Ubuntu's `nfs.conf` sets these two, and leaves every other setting at the default the daemon's man page gives. `mountd` and `statd` take a port each, and `statd` a second, `outgoing-port`, which it sends its reboot notices from:

```console runnable node=1
$ sudo tee /etc/nfs.conf.d/ports.conf <<'EOF'
> [mountd]
> port=20048
> [statd]
> port=32765
> outgoing-port=32766
> EOF
[mountd]
port=20048
[statd]
port=32765
outgoing-port=32766

$ sudo systemctl restart nfs-server rpc-statd

$ rpcinfo -p | grep -E 'tcp.*(mountd|status)' | sort -u -k5
    100005    1   tcp  20048  mountd
    100024    1   tcp  32765  status
```

`20048` is the port IANA lists for `mountd`. `lockd` is in the kernel, and its ports are the kernel's settings, `fs.nfs.nlm_tcpport` and `fs.nfs.nlm_udpport`, which nfs.conf's `[lockd]` section sets when the NFS services start. The lab's machines share one kernel with every other machine on the node, so this lesson leaves those as they are; on a server of its own, `[lockd] port=32768` and `udp-port=32768` fix them too. A firewall for NFSv3 then opens 111, 2049, 20048, 32765 and lockd's port; one for NFSv4 alone, 2049.

## TCP wrappers

Before firewalls were in every kernel, **TCP wrappers** let a program check who was connecting against two files, **`/etc/hosts.allow`** and **`/etc/hosts.deny`**: the first line that matches the program's name and the client in `hosts.allow` lets the client in, then one in `hosts.deny` turns it away, and a client neither file names is let in. The program has to be built with the library, `libwrap`. On node 1:

```console runnable node=1
$ ldd /usr/sbin/rpcbind /usr/sbin/rpc.mountd | grep -E '^/|libwrap'
/usr/sbin/rpcbind:
	libwrap.so.0 => /usr/lib/aarch64-linux-gnu/libwrap.so.0 (0x0000ffff95910000)
/usr/sbin/rpc.mountd:
	libwrap.so.0 => /usr/lib/aarch64-linux-gnu/libwrap.so.0 (0x0000ffffb8010000)

$ grep -v '^#' /etc/hosts.allow /etc/hosts.deny
/etc/hosts.allow:
/etc/hosts.deny:
```

Both are built with it, and both files are empty but for comments, so everyone is let in. Each line is `DAEMONS : CLIENTS`, the daemon by the name it checks under, `rpcbind` and `mountd` here, and the clients by address, network as `ADDRESS/MASK`, name, `.domain`, or `ALL`, with `EXCEPT` to leave some out. lab2 is kept away from `mountd`:

```console runnable node=1
$ echo 'mountd: 10.200.2.2' | sudo tee -a /etc/hosts.deny
mountd: 10.200.2.2
```

The files are read at each connection, with no restart. On node 2:

```console runnable node=2
$ showmount -e 10.200.1.2
rpc mount export: RPC: Authentication error; why = Failed (unspecified error)

$ sudo mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/public /mnt/public
mount.nfs: access denied by server while mounting 10.200.1.2:/srv/nfs/public
```

`mountd` turned lab2 away from both. lab2's mount of `projects`, made before, still works: the mount request is the only thing `mountd` serves a client, and every read and write after it goes to `nfsd`, which TCP wrappers do not cover. The same is true of NFSv4, which does not ask `mountd` at all. Debian and Ubuntu still build their RPC daemons with `libwrap`; Red Hat's distributions dropped it, and OpenSSH dropped it in 2014. A firewall does the job better, for every program and every port.

## NFSv4

NFSv4, RFC 7530 and its minor versions 4.1, RFC 8881, and 4.2, RFC 7862, is the default whenever both sides speak it. It changed the parts this lesson went through one by one:

- **One port.** Everything goes to `nfsd` on 2049: no portmapper, no `mountd`, no `statd`, no `nlockmgr`. The server still runs `mountd`, which tells the kernel who may use which export; clients never talk to it.
- **One tree.** A client does not mount an export by its path on the server: it mounts a path in one tree of all the server's exports, the **pseudo-root**, and can walk from one export into another.
- **State.** The server keeps track of each client's open files and locks, and each client renews a **lease**, every 90 seconds by default. After the server restarts, it waits through a **grace period**, as long as a lease, in which clients reclaim their locks before anyone may take new ones.
- **Owners by name.** Owners and groups go over the wire as `name@domain`, which **`rpc.idmapd`** turns into numbers, the subject of *IDs across machines*.
- **Security.** Kerberos is part of the protocol: `sec=krb5` proves who the user is, `krb5i` checks each message has not been changed, and `krb5p` encrypts them.
- **4.1 and 4.2** add sessions, which make retried requests safe; **pNFS**, data spread over several servers; and server-side copies, sparse files and SELinux labels.

The pseudo-root starts at the server's `/` unless an export says where it starts, with **`fsid=0`**, also spelled `fsid=root`. Here, `/` is the overlay, which the kernel cannot hand out handles for, and NFSv4 fails. On node 2, with `vers=4.2` asked for:

```console runnable node=2
$ sudo mount -t nfs -o vers=4.2,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/public /mnt/public
mount.nfs: mounting 10.200.1.2:/srv/nfs/public failed, reason given by server: No such file or directory
```

On node 1, `/srv/nfs`, a tmpfs, becomes the root of the tree, exported read-only to the lab. exports(5) says:

```console runnable node=1
$ man -P cat exports 2>/dev/null | grep -A2 'distinguished filesystem'
              For NFSv4, there is a distinguished filesystem which is the root of all exported filesystem.  This is specified with fsid=root or fsid=0 both  of
              which mean exactly the same thing.

$ echo '/srv/nfs 10.200.0.0/16(ro,fsid=0)' | sudo tee -a /etc/exports
/srv/nfs 10.200.0.0/16(ro,fsid=0)

$ sudo exportfs -ra

$ sudo exportfs -s | grep '^/srv/nfs\s'
/srv/nfs  10.200.0.0/16(sync,wdelay,hide,no_subtree_check,fsid=0,sec=sys,ro,secure,root_squash,no_all_squash)
```

**`-s`** prints the exports as `/etc/exports` lines, with every option the kernel uses, the defaults among them: `no_subtree_check`, which the line did not ask for, has been the default since nfs-utils 1.1. On node 2, an NFSv4 path is relative to that root: lab1's `/srv/nfs/public` is `/public`. A mount with no `vers` takes the highest version both sides speak:

```console runnable node=2
$ sudo mount -t nfs -o soft,timeo=30,retrans=2 10.200.1.2:/public /mnt/public

$ cat /mnt/public/readme.txt
The lab's public share: read-only, and everyone is nobody here.

$ touch /mnt/public/mine
touch: cannot touch '/mnt/public/mine': Read-only file system

$ findmnt -t nfs,nfs4 -o TARGET,SOURCE,FSTYPE
TARGET        SOURCE                       FSTYPE
/mnt/projects 10.200.1.2:/srv/nfs/projects nfs
/mnt/public   10.200.1.2:/public           nfs4

$ grep /mnt/public /proc/mounts
10.200.1.2:/public /mnt/public nfs4 rw,relatime,vers=4.2,rsize=262144,wsize=262144,namlen=255,soft,proto=tcp,timeo=30,retrans=2,sec=sys,clientaddr=10.200.2.2,local_lock=none,addr=10.200.1.2 0 0
```

`vers=4.2`, and type `nfs4`, with lab2 still in `hosts.deny` for `mountd`: NFSv4 never asked it. `public` kept its own options, `ro`: it is a filesystem of its own, exported on its own line, and the root's `ro` is not what applies inside it. A directory that is only part of the root's filesystem, with no line of its own, would take the root's options. lab2's mount is `rw`, as the client asked, and the server refused the write.

On node 1, the NFSv4 parts in **`/proc/fs/nfsd`**, the kernel server's settings and counters:

```console runnable node=1
$ sudo cat /proc/fs/nfsd/versions /proc/fs/nfsd/threads /proc/fs/nfsd/nfsv4leasetime /proc/fs/nfsd/nfsv4gracetime
+3 +4 +4.1 +4.2
16
90
90

$ showmount -a
All mount points on lab1:
10.200.2.2:/srv/nfs/projects
```

The versions it serves, the `nfsd` threads, 16, which is this nfs-utils's default, and the lease and grace times, in seconds. nfs.conf's `[nfsd]` section sets them all: `threads=16` for a busy server, `vers3=n` for one that serves NFSv4 alone, `grace-time` and `lease-time`. `showmount -a` lists `projects`, mounted with NFSv3, and not `public`.

On node 2, both mounts come off before the lab machine stops: a mount of a server that has gone away is the next lesson's subject.

```console runnable node=2
$ sudo umount /mnt/projects /mnt/public

$ exit
logout
```

```console runnable node=1
$ exit
logout
```

```mistakes
- **A space between the client and its options.** `/srv/x lab2 (rw)` exports to `lab2` read-only and to everyone read-write; `exportfs -v` shows the second as `<world>`.
- **Editing `/etc/exports` and not running `exportfs -ra`.** The kernel goes on with the old exports until the server restarts.
- **Exporting a directory on a filesystem that cannot be exported.** `exportfs` says `does not support NFS export`: an overlay, a FUSE filesystem or another NFS mount cannot be shared again.
- **`no_root_squash` for a whole network.** Every root on it can change every file in the export, `/etc` too if that is what it is.
- **Counting on `showmount -a`.** It is what `mountd` remembers from NFSv3 mounts, never NFSv4's, and keeps clients that went away without unmounting.
- **A firewall that opens 2049 alone for NFSv3 clients.** They ask the portmapper on 111 first, then `mountd`, `statd` and `lockd`, whose ports change at each start unless nfs.conf fixes them.
- **Taking TCP wrappers for a firewall.** They cover `rpcbind` and `mountd`, not `nfsd`: a client that has mounted, and every NFSv4 client, never meets them.
- **Mounting an NFSv4 export by its path on the server when the export has `fsid=0` above it.** Paths start at the pseudo-root: `lab1:/public`, not `lab1:/srv/nfs/public`.
```

```quiz
id: ns-space
question: "`/etc/exports` has `/srv/data 10.0.0.5 (rw)`. Who may write to `/srv/data`?"
options:
  - text: "Any host, and not `10.0.0.5`, which may only read"
    correct: true
  - "`10.0.0.5` alone"
  - "Nobody: the line is a syntax error, and the export is skipped"
  - "`10.0.0.5` and every other host"
explain: "The space makes two clients: `10.0.0.5` with the defaults, `ro` among them, and `(rw)` with no host, which is anyone. `exportfs -v` lists the second as `<world>`."
```

```quiz
id: ns-squash
question: "An export has `rw` and nothing else. A client's root creates a file in it. Who owns the file on the server?"
options:
  - text: "`nobody`, user 65534"
    correct: true
  - "`root`, user 0"
  - "The user who mounted the export"
  - "Nobody: the server refuses root's writes"
explain: "`root_squash` is the default: requests from user 0 are done as the anonymous user, 65534 unless `anonuid` says otherwise. Only `no_root_squash` keeps root as root."
```

```quiz
id: ns-allsquash
question: "Which export makes every file any client writes belong to user 2000 on the server?"
options:
  - text: "`/srv/drop *(rw,all_squash,anonuid=2000,anongid=2000)`"
    correct: true
  - "`/srv/drop *(rw,anonuid=2000,anongid=2000)`"
  - "`/srv/drop *(rw,no_root_squash,anonuid=2000)`"
  - "`/srv/drop *(rw,root_squash)`"
explain: "`all_squash` squashes every user, and `anonuid`/`anongid` say who they become. Without `all_squash`, only root is squashed, so the second line gives root's files to 2000 and everyone else's to themselves."
```

```quiz
id: ns-rpcinfo
question: "`rpcinfo -p` on an NFS server lists program `100005`. What is it?"
options:
  - text: "`mountd`, which answers NFSv3 clients' mount requests"
    correct: true
  - "`nfsd`, the NFS service itself"
  - "The portmapper"
  - "`statd`, the status monitor"
explain: "`100000` is the portmapper, `100003` NFS, `100005` mountd, `100021` the lock manager and `100024` statd, as `/etc/rpc` names them."
```

```quiz
id: ns-showmount
question: "A server has three NFSv4 clients and one NFSv3 client mounted. How many does `showmount -a` on it list?"
options:
  - text: "One"
    correct: true
  - "Four"
  - "Three"
  - "None: `showmount -a` lists exports, not mounts"
explain: "`showmount` asks `mountd`, and only NFSv3 clients mount through `mountd`. NFSv4 clients go to `nfsd` on 2049 and are never in `mountd`'s list."
```

```quiz
id: ns-ports
question: "A firewall in front of an NFS server should let NFSv4 clients in, and no NFSv3 client needs to mount. Which TCP ports does it have to open?"
options:
  - text: "2049"
    correct: true
  - "111 and 2049"
  - "111, 2049 and mountd's port"
  - "111, 2049, mountd's, statd's and lockd's ports"
explain: "NFSv4 does everything on the NFS service's port, mounts and locks included, with no portmapper. NFSv3 needs 111 to find the others, then mountd, statd and lockd."
```

```quiz
id: ns-wrappers
question: "`/etc/hosts.deny` on a server has `mountd: 10.0.0.9`. What can `10.0.0.9` still do?"
options:
  - text: "Use an NFSv4 mount, and an NFSv3 mount it made before the line was added"
    correct: true
  - "Nothing: it cannot reach the server at all"
  - "Mount with NFSv3, but not list the exports"
  - "Only what `hosts.allow` lets it, which is nothing by default"
explain: "TCP wrappers in `mountd` cover its mount and export-list requests. Reads and writes go to `nfsd`, which does not use them, and NFSv4 never asks `mountd`."
```

```quiz
id: ns-fsid0
question: "A server exports `/srv/nfs` with `fsid=0` and `/srv/nfs/home` on its own line. Which NFSv4 mount gets the home directories?"
options:
  - text: "`mount -t nfs4 server:/home /mnt`"
    correct: true
  - "`mount -t nfs4 server:/srv/nfs/home /mnt`"
  - "`mount -t nfs4 server:/srv/home /mnt`"
  - "`mount -t nfs4 server:/nfs/home /mnt`"
explain: "`fsid=0` makes `/srv/nfs` the root of the NFSv4 tree, so its `home` is `/home`. NFSv3 clients would mount `/srv/nfs/home`."
```

```task
id: ns-exports
title: Two exports for the lab
goal: |
  On `lab1`, export `/srv/nfs/projects` read-write to `lab2`, `10.200.2.2`, and read-only to the other machines of `10.200.1.0/24`, and `/srv/nfs/public` read-only to all of `10.200.0.0/16`, with every user squashed. The disks are mounted and the server is running. Make the exports permanent, and load them without restarting the server. The checks mount `projects` from `lab2` too, which they boot on node 2 if it is not running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab; systemctl start nfs-server'
hints:
  - 'One line per directory in `/etc/exports`, with each client and its options in brackets right after it, with no space between.'
  - '`ro` is the default, and `all_squash` squashes every user.'
  - '`exportfs -ra` loads the file; `exportfs -v` shows what is exported, with every option.'
checks:
  - name: lab2 may mount projects and write to it
    node: 2
    timeout: 120
    run: |
      lab run 'mkdir -p /mnt/check; if mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/check; then touch /mnt/check/.check && echo written; rm -f /mnt/check/.check; umount /mnt/check; fi'
    expect: "written"
  - name: lab1's network may mount projects, read-only
    run: |
      lab run 'mkdir -p /mnt/check; if mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/check; then touch /mnt/check/.check 2>&1 | grep -o "Read-only file system"; umount /mnt/check; fi'
    expect: "Read-only file system"
  - name: public is read-only for 10.200.0.0/16, with every user squashed
    run: |
      lab run 'exportfs -v' | tr -d '\t\n' | grep -o '/srv/nfs/public10.200.0.0/16([a-z_,=]*)' | grep -c ',ro,.*,all_squash)'
    expect: "1"
  - name: the exports are in /etc/exports
    run: |
      lab run 'grep -c "^/srv/nfs/\(projects\|public\) " /etc/exports'
    expect: "2"
  - name: the server was not restarted
    run: |
      lab run 'journalctl -u nfs-server -b -o cat | grep -c "^Starting"'
    expect: "1"
solution: |
  lab run 'printf "%s\n" "/srv/nfs/projects 10.200.2.2(rw) 10.200.1.0/24(ro)" "/srv/nfs/public 10.200.0.0/16(ro,all_squash)" >> /etc/exports; exportfs -ra'
```

```task
id: ns-root-for-lab2
title: Root for lab2, one account for the rest
goal: |
  On `lab1`, export `/srv/nfs/projects` read-write to `lab2`, `10.200.2.2`, with its root kept as root, and read-write to the other machines of `10.200.1.0/24` with every user, root included, made user `2000` and group `2000`. The disks are mounted and the server is running. Make it permanent and load it. The checks write from `lab2` too, which they boot on node 2 if it is not running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab; systemctl start nfs-server'
hints:
  - '`no_root_squash` keeps a client''s root as root.'
  - '`all_squash` with `anonuid=` and `anongid=` gives every request one user and group.'
  - 'lab1 is in `10.200.1.0/24`, so a mount of its own export is a client of that line.'
checks:
  - name: root on lab2 writes as root
    node: 2
    timeout: 120
    run: |
      lab run 'mkdir -p /mnt/check; if mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/check; then f=/mnt/check/.lab2-root; touch $f && stat -c "%u %g" $f; rm -f $f; umount /mnt/check; fi'
    expect: "0 0"
  - name: learner on lab1's network writes as 2000
    run: |
      lab run 'mkdir -p /mnt/check; if mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/check; then f=/mnt/check/.lab1-learner; runuser -u learner -- touch $f && stat -c "%u %g" $f; rm -f $f; umount /mnt/check; fi'
    expect: "2000 2000"
  - name: root on lab1's network writes as 2000
    run: |
      lab run 'mkdir -p /mnt/check; if mount -t nfs -o vers=3,soft,timeo=30,retrans=2 10.200.1.2:/srv/nfs/projects /mnt/check; then f=/mnt/check/.lab1-root; touch $f && stat -c "%u %g" $f; rm -f $f; umount /mnt/check; fi'
    expect: "2000 2000"
  - name: it is in /etc/exports
    run: |
      lab run 'grep -c "^/srv/nfs/projects .*no_root_squash.*anonuid=2000" /etc/exports'
    expect: "1"
solution: |
  lab run 'echo "/srv/nfs/projects 10.200.2.2(rw,no_root_squash) 10.200.1.0/24(rw,all_squash,anonuid=2000,anongid=2000)" >> /etc/exports; exportfs -ra'
```

```task
id: ns-fixed-ports
title: Fixed ports, and lab2 kept from mountd
goal: |
  On `lab1`, the server exports `/srv/nfs/public` to `10.200.0.0/16`. Put `mountd` on port `20048` and `statd` on `32765`, sending from `32766`, in a file of your own in `/etc/nfs.conf.d`, and restart the services so they take them. Then keep `lab2`, `10.200.2.2`, away from `mountd` with TCP wrappers, while every other machine may still ask it. The checks ask from `lab2` too, which they boot on node 2 if it is not running.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab; echo "/srv/nfs/public 10.200.0.0/16(ro)" >> /etc/exports; systemctl start nfs-server'
hints:
  - 'nfs.conf sections are named after the daemon: `[mountd]` with `port=`, `[statd]` with `port=` and `outgoing-port=`.'
  - '`systemctl restart nfs-server rpc-statd`, then `rpcinfo -p` shows the ports.'
  - '`mountd: ADDRESS` in `/etc/hosts.deny`; the files are read at each connection.'
checks:
  - name: mountd is on 20048
    run: |
      lab run 'rpcinfo -p' | awk '$5 == "mountd" && $3 == "tcp" {print $4}' | sort -u
    expect: "20048"
  - name: statd is on 32765
    run: |
      lab run 'rpcinfo -p' | awk '$5 == "status" && $3 == "tcp" {print $4}' | sort -u
    expect: "32765"
  - name: the ports are in a file in /etc/nfs.conf.d
    run: |
      lab run 'grep -l "^port *= *20048" /etc/nfs.conf.d/*.conf | wc -l'
    expect: "1"
  - name: lab1 may still list the exports
    run: |
      lab run 'showmount -e 10.200.1.2 | grep -c "^/srv/nfs/public"'
    expect: "1"
  - name: lab2 may not
    node: 2
    timeout: 120
    run: |
      lab run 'showmount -e 10.200.1.2 2>&1 | grep -c "Authentication error"'
    expect: "1"
solution: |
  lab run 'printf "%s\n" "[mountd]" "port=20048" "[statd]" "port=32765" "outgoing-port=32766" > /etc/nfs.conf.d/ports.conf; systemctl restart nfs-server rpc-statd; echo "mountd: 10.200.2.2" >> /etc/hosts.deny'
```
