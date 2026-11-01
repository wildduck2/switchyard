---
id: nfs-clients
title: "NFS clients"
summary: "lab2 mounts lab1's exports: by hand with `mount.nfs` and the options that matter, what a mount does when its server goes away, `/proc/mounts` and `nfsstat`, a line in `/etc/fstab` that boot waits for the network to mount, and autofs, which mounts on the first use and unmounts when idle."
minutes: 50
objectives:
  - Mount an NFS export by hand, and read its options in `/proc/mounts` and `nfsstat -m`
  - Choose a mount's version, `hard` or `soft`, timeouts and sizes, and say what each does when the server is gone
  - Read a client's and a server's RPC counts with `nfsstat`
  - Mount NFS at boot from `/etc/fstab`, with `_netdev` and `nofail`, and say what systemd makes of the line
  - Mount on demand with autofs, from `/etc/auto.master`, a file in `/etc/auto.master.d` and a map
  - Unmount a busy mount, and say what `umount -l` and `umount -f` do
sources:
  - title: "nfs(5)"
    url: https://man7.org/linux/man-pages/man5/nfs.5.html
  - title: "mount.nfs(8)"
    url: https://man7.org/linux/man-pages/man8/mount.nfs.8.html
  - title: "nfsstat(8)"
    url: https://man7.org/linux/man-pages/man8/nfsstat.8.html
  - title: "fstab(5)"
    url: https://man7.org/linux/man-pages/man5/fstab.5.html
  - title: "auto.master(5)"
    url: https://man7.org/linux/man-pages/man5/auto.master.5.html
  - title: "autofs(5)"
    url: https://man7.org/linux/man-pages/man5/autofs.5.html
  - title: "automount(8)"
    url: https://man7.org/linux/man-pages/man8/automount.8.html
  - title: "RFC 7530: Network File System (NFS) Version 4 Protocol"
    url: https://www.rfc-editor.org/rfc/rfc7530
resources:
  - title: "Ubuntu Server documentation: Network File System (NFS)"
    url: https://documentation.ubuntu.com/server/how-to/networking/install-nfs/
    kind: guide
    note: "The client's side in Ubuntu's words: `nfs-common`, a mount by hand and the `fstab` line."
  - title: "auto.master(5) on manpages.debian.org"
    url: https://manpages.debian.org/unstable/autofs/auto.master.5.en.html
    kind: reference
    note: "The master map's every option, with the `+dir:` include Debian and Ubuntu ship, and the `-hosts` and `-null` maps."
  - title: "Linux NFS wiki"
    url: https://linux-nfs.org/wiki/index.php/Main_Page
    kind: reference
    note: "The client's developers on mount options, `nconnect`, the attribute cache and the newer RPC-over-TLS."
---

## The server for this lesson

The last lesson built lab1's server one step at a time. On node 1, `file-lab server` builds the same server at once: the three disks, an `/etc/exports` with the NFSv4 root, `mountd` and `statd` on fixed ports, and the server running:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/file-lab server

$ cat /etc/exports
# the file-sharing lab's exports, from file-lab server
/srv/nfs 10.200.0.0/16(ro,fsid=0,no_subtree_check)
/srv/nfs/projects 10.200.0.0/16(rw,no_subtree_check)
/srv/nfs/public 10.200.0.0/16(ro,all_squash,no_subtree_check)
```

`projects` is read-write for the whole lab, `public` read-only, and `/srv/nfs` the root NFSv4 clients see, so they mount `10.200.1.2:/projects` and `10.200.1.2:/public`.

## Mounting by hand

On node 2, lab2 is the client. A mount of a server's export is **`mount -t nfs SERVER:PATH DIRECTORY`**, which runs **`mount.nfs`**, from `nfs-common`; `-t nfs4` is the same with NFSv4 required. **`-v`** makes `mount.nfs` say what it does:

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo mkdir -p /mnt/projects /mnt/public

$ sudo mount -v -t nfs 10.200.1.2:/projects /mnt/projects
mount.nfs: timeout set for Sun Nov  1 01:51:24 2026
mount.nfs: trying text-based options 'vers=4.2,addr=10.200.1.2,clientaddr=10.200.2.2'

$ grep /mnt/projects /proc/mounts
10.200.1.2:/projects /mnt/projects nfs4 rw,relatime,vers=4.2,rsize=262144,wsize=262144,namlen=255,hard,proto=tcp,timeo=600,retrans=2,sec=sys,clientaddr=10.200.2.2,local_lock=none,addr=10.200.1.2 0 0
```

`mount.nfs` tried NFSv4.2 first, the highest it knows, and would have tried 4.1, 4.0 and then 3 if the server had refused. The timeout is two minutes ahead: `mount.nfs` keeps trying a server that does not answer until then, and fails. **`/proc/mounts`**, the kernel's list of what is mounted, has six fields to a line, as `/etc/fstab` does: what is mounted, where, the type, the options, and two zeros, which are only there to match fstab's. The options are the ones the kernel uses, with every default filled in:

- **`vers=4.2`**: the version both sides agreed on.
- **`rsize=262144,wsize=262144`**: the most a single `READ` or `WRITE` carries, 256 KiB here, the largest both sides allow.
- **`namlen=255`**: the longest file name the server takes.
- **`hard`**: a request the server does not answer is sent again for ever. Below.
- **`proto=tcp`**: the transport; NFSv4 is always TCP.
- **`timeo=600,retrans=2`**: wait 600 tenths of a second, a minute, for an answer, then send the request again, and after 2 resends say `server not responding` in the kernel's log.
- **`sec=sys`**: user and group numbers, believed by the server.
- **`clientaddr=10.200.2.2`**: the address the server calls back on, for delegations, below.
- **`local_lock=none`**: locks go to the server, so other clients see them.
- **`addr=10.200.1.2`**: the server's address, once its name is looked up.

**`nfsstat -m`** prints each NFS mount with the same options:

```console runnable node=2
$ nfsstat -m
/mnt/projects from 10.200.1.2:/projects
 Flags:	rw,relatime,vers=4.2,rsize=262144,wsize=262144,namlen=255,hard,proto=tcp,timeo=600,retrans=2,sec=sys,clientaddr=10.200.2.2,local_lock=none,addr=10.200.1.2

$ sudo umount /mnt/projects
```

## The options that matter

Options go after **`-o`**, separated by commas, as for every filesystem. The ones worth knowing:

| Option | What it does |
|---|---|
| `vers=4.2`, `vers=3`, `nfsvers=` | The version to use; with none, the highest both sides speak |
| `hard` | Retry a request for ever; the program waits until the server is back. The default |
| `soft` | Give up after `retrans` resends and return an error, `EIO`, to the program |
| `softerr` | As `soft`, with `ETIMEDOUT` instead of `EIO`, so programs can tell a timeout from a broken disk |
| `timeo=N` | Tenths of a second to wait for an answer, longer at each resend; 600 for TCP |
| `retrans=N` | Resends before a `soft` mount gives up, or a `hard` one logs `server not responding` |
| `rsize=N`, `wsize=N` | The largest read and write; leave them to the two sides to agree |
| `ro`, `rw`, `noexec`, `nosuid`, `nodev` | As for any mount, on the client's side of the server's own checks |
| `ac`, `noac`, `actimeo=N` | The attribute cache: how long the client trusts a file's size and times before asking again |
| `nconnect=N` | Up to 16 TCP connections to the server, for more speed on a fast network |
| `sec=krb5`, `krb5i`, `krb5p` | Kerberos instead of `sec=sys` |
| `port=N`, `mountport=N` | NFSv3: the server's NFS and `mountd` ports, so the portmapper need not be asked |
| `nolock` | NFSv3: locks stay on the client, with no `lockd` or `statd` |
| `bg` | NFSv3: a mount that fails at once keeps trying in the background, so boot goes on |
| `_netdev`, `nofail` | In fstab: needs the network; boot does not fail without it |

`hard` is the default because it is safe for data: a program that wrote to a file never learns of a write that did not happen, and carries on when the server is back. Its cost is that every program touching the mount waits, `ls` and `df` included, for as long as the server is gone; since Linux 2.6.25 the wait can at least be killed with `kill -9`. `soft` returns errors, which a program that handles them, or a person at a prompt, prefers to waiting; a program that ignores a failed write loses data, which is why `soft` is only for read-mostly mounts and labs. This lesson's mounts are `soft`, with a short timeout. On node 2, both exports, `public` read-only:

```console runnable node=2
$ sudo mount -t nfs4 -o soft,timeo=30,retrans=2 10.200.1.2:/projects /mnt/projects

$ sudo mount -t nfs4 -o ro,soft,timeo=30,retrans=2 10.200.1.2:/public /mnt/public

$ findmnt -t nfs4 -o TARGET,SOURCE,VFS-OPTIONS
TARGET        SOURCE               VFS-OPTIONS
/mnt/projects 10.200.1.2:/projects rw,relatime
/mnt/public   10.200.1.2:/public   ro,relatime

$ echo report > /mnt/projects/report.txt

$ cat /mnt/public/readme.txt
The lab's public share: read-only, and everyone is nobody here.
```

## When the server stops answering

On node 1, a firewall rule in lab1 drops every packet sent to the NFS port, which is what a server that has crashed, or a cable that has been cut, looks like from the client. nftables is the subject of [[firewalls]]; here it is three commands, a table, a chain on the packets coming in, and the rule:

```console runnable node=1
$ sudo nft add table inet lab

$ sudo nft add chain inet lab input '{ type filter hook input priority 0; }'

$ sudo nft add rule inet lab input tcp dport 2049 drop
```

On node 2, lab2 looks up a file it has never asked about, so the client cannot answer from its cache and has to ask the server. `time` measures how long it waits:

```console runnable node=2
$ time stat /mnt/projects/plan.txt
stat: cannot statx '/mnt/projects/plan.txt': Input/output error

real	1m39.264s
user	0m0.000s
sys	0m0.003s
```

Well over a minute, and then `EIO`, `Input/output error`. `timeo=30` made the client wait three seconds for an answer to a request, then send it again and wait three seconds longer, six, then nine: over TCP, each resend waits `timeo` longer than the last, up to ten minutes, so one request gives up after 18 seconds and `retrans=2` resends. A `soft` mount then fails the call. `stat` of a name lab2 had not seen took several requests, each with its own timeouts, and calls such as `ls` and `df` can take minutes to fail. A `hard` mount would have kept `stat` waiting, in the `D` state `ps` shows for a process waiting on a disk, for as long as the server was gone, with `server not responding` in lab2's kernel log, and carried on when it was back. On node 1, the rule goes:

```console runnable node=1
$ sudo nft delete table inet lab
```

On node 2, the same mount works again, with nothing done on lab2: the client keeps trying the server, and once the answers come back the calls succeed. The loop waits for that:

```console runnable node=2
$ until df /mnt/projects >/dev/null 2>&1; do sleep 1; done

$ ls /mnt/projects
report.txt
```

A server that restarts looks the same to its clients, but for one thing: an NFSv4 server gives them a grace period, the lease time, to take back their open files and locks before it lets anyone take new ones, and the clients do it on their own.

## nfsstat

**`nfsstat`** prints the RPC counts the kernel keeps: **`-c`** a client's, **`-s`** a server's, with **`-2`**, **`-3`** or **`-4`** for one version and **`-l`** for one line per count. On node 2, the client's:

```console runnable node=2
$ nfsstat -c -4
Client rpc stats:
calls      retrans    authrefrsh
75         0          75

Client nfs v4:
null             read             write            commit           open             
1         1%     1         1%     1         1%     0         0%     2         2%     
open_conf        open_noat        open_dgrd        close            setattr          
0         0%     0         0%     0         0%     2         2%     1         1%     
…
```

**`calls`** are all the RPC requests sent, **`retrans`** how many were sent again because no answer came in time, and **`authrefrsh`** how many times the credentials were sent afresh. A `retrans` that keeps growing means a slow or lossy network, or a server that cannot keep up. Under them, every NFS operation with its count and its share of the total: `read`, `write`, `open`, `close`, and the rest. On node 1, the server's side:

```console runnable node=1
$ nfsstat -s -o rpc
Server rpc stats:
calls      badcalls   badfmt     badauth    badclnt
79         0          0          0          0

$ nfsstat -s -4 -l | grep -E 'read|write|open'
nfs v4 servop         open:        2
nfs v4 servop         read:        1
nfs v4 servop      readdir:        1
nfs v4 servop        write:        1
```

`badcalls` counts requests the server refused, `badauth` those with credentials it did not accept and `badclnt` those from a client it did not know. With **`-o rpc`**, `nfsstat` prints the RPC part alone; **`-o net`** prints counts of the packets and connections under it.

## A mount at boot

A mount in **`/etc/fstab`** happens at every boot, and `mount` knows it by its directory alone. An NFS line is the same six fields as a disk's: the export, the directory, `nfs` or `nfs4`, the options, and two zeros, since `dump` and `fsck` have nothing to do with NFS. Two options are for boot:

- **`_netdev`**: the mount needs the network. systemd works that out for `nfs` and `nfs4` on its own, from the type, and other network filesystems need it said.
- **`nofail`**: if the mount fails, boot goes on without it, instead of stopping in emergency mode because a server elsewhere was down.

On node 2, `projects` comes off and goes into fstab:

```console runnable node=2
$ sudo umount /mnt/projects

$ echo '10.200.1.2:/projects /mnt/projects nfs4 soft,timeo=30,retrans=2,_netdev,nofail 0 0' | sudo tee -a /etc/fstab
10.200.1.2:/projects /mnt/projects nfs4 soft,timeo=30,retrans=2,_netdev,nofail 0 0

$ sudo mount /mnt/projects
mount: (hint) your fstab has been modified, but systemd still uses
       the old version; use 'systemctl daemon-reload' to reload.

$ sudo systemctl daemon-reload

$ systemctl list-units -t mount --no-legend 'mnt-*'
  mnt-projects.mount loaded active mounted /mnt/projects
  mnt-public.mount   loaded active mounted /mnt/public

$ systemctl show -p After -p WantedBy mnt-projects.mount | tr ' ' '\n' | grep -E '^(After|WantedBy)=|remote|network'
WantedBy=remote-fs.target
After=remote-fs-pre.target
network-online.target
network.target
```

At boot, systemd's fstab generator turns each fstab line into a **mount unit**, named after the directory, `mnt-projects.mount`, and every mount has a unit, by hand or not, which is why `public` is in the list too. A network filesystem's unit comes after `network-online.target` and is wanted by **`remote-fs.target`**, which the boot waits for after the local disks; `daemon-reload` makes systemd read fstab again, as `mount` said. Two more options are systemd's own: **`x-systemd.automount`** mounts on the first use, as autofs does below, and **`noauto`** leaves a line for `mount DIRECTORY` by hand. **`mount -a`** mounts every fstab line that is not mounted yet and not `noauto`, the way to try a new line before a reboot does.

## On demand: autofs

A machine that mounts many exports from many servers, home directories above all, does not want them all mounted all the time, nor boot to wait for each. **autofs** mounts an export the first time a program looks inside its directory, and unmounts it when nothing has used it for a while. Its daemon, **`automount`**, reads **`/etc/auto.master`**, the master map, which names the directories autofs looks after, each with a map of its own:

```console runnable node=2
$ systemctl is-enabled autofs
disabled

$ systemctl is-active autofs
inactive

$ grep -v '^#' /etc/auto.master | grep .
+dir:/etc/auto.master.d
+auto.master

$ ls -d /etc/auto.*
/etc/auto.master  /etc/auto.master.d  /etc/auto.misc  /etc/auto.net  /etc/auto.smb

$ ls -A /etc/auto.master.d
```

autofs is installed and not started, and `/etc/auto.master.d` is empty. Ubuntu's master map has two lines that are not comments: **`+dir:/etc/auto.master.d`** reads every file in that directory whose name ends in `.autofs`, and **`+auto.master`** a master map from NIS or LDAP, if the machine has one. A master map line is a directory, a map and options for every mount in it:

```text
/mnt/auto  /etc/auto.lab  --timeout=10
```

Maps are usually called `/etc/auto.[dir]`, after the directory they serve: Ubuntu's examples are `/etc/auto.misc`, `/etc/auto.net` and `/etc/auto.smb`. A map has a line for each **key**, the name under the master map's directory, with the mount's options and what to mount:

```text
projects  -fstype=nfs4,soft,timeo=30,retrans=2  10.200.1.2:/projects
```

So `/mnt/auto/projects` is lab1's `projects`. On node 2, a master map file in `/etc/auto.master.d` and its map, with a 10-second timeout for this lesson; the default is 600:

```console runnable node=2
$ echo '/mnt/auto /etc/auto.lab --timeout=10' | sudo tee /etc/auto.master.d/lab.autofs
/mnt/auto /etc/auto.lab --timeout=10

$ sudo tee /etc/auto.lab <<'EOF'
> projects  -fstype=nfs4,soft,timeo=30,retrans=2     10.200.1.2:/projects
> public    -fstype=nfs4,ro,soft,timeo=30,retrans=2  10.200.1.2:/public
> EOF
projects  -fstype=nfs4,soft,timeo=30,retrans=2     10.200.1.2:/projects
public    -fstype=nfs4,ro,soft,timeo=30,retrans=2  10.200.1.2:/public

$ sudo systemctl enable --now autofs
Synchronizing state of autofs.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable autofs
Created symlink '/etc/systemd/system/multi-user.target.wants/autofs.service' → '/usr/lib/systemd/system/autofs.service'.

$ ls /mnt/auto

$ grep /mnt/auto /proc/mounts | cut -d' ' -f1-3
/etc/auto.lab /mnt/auto autofs
```

`enable --now` starts autofs, and starts it at every boot; once it runs, **`systemctl reload autofs`** reads the maps again after a change, and leaves what is mounted alone. `/mnt/auto` is an **autofs** mount of its own, and empty: autofs shows a key only once it is mounted, unless the master map line says **`--ghost`**, or `browse`, which shows every key as an empty directory beforehand. Looking inside a key mounts it:

```console runnable node=2
$ cat /mnt/auto/public/readme.txt
The lab's public share: read-only, and everyone is nobody here.

$ ls /mnt/auto
public

$ grep /mnt/auto /proc/mounts | cut -d' ' -f1-3
/etc/auto.lab /mnt/auto autofs
10.200.1.2:/public /mnt/auto/public nfs4

$ while grep -q ' /mnt/auto/public ' /proc/mounts; do sleep 1; done; echo unmounted
unmounted

$ ls /mnt/auto
```

Ten seconds after the last use, autofs unmounted `public` again. **`automount -m`** prints every map automount has read, with what each key mounts:

```console runnable node=2
$ sudo automount -m 2>/dev/null | grep -v '^$'
autofs dump map information
===========================
global options: none configured
Mount point: /mnt/auto
source(s):
  instance type(s): file
  map: /etc/auto.lab
  projects | -fstype=nfs4,soft,timeo=30,retrans=2     10.200.1.2:/projects
  public | -fstype=nfs4,ro,soft,timeo=30,retrans=2  10.200.1.2:/public
```

A map can do more than list keys:

- **`*`** as the key matches any name, and **`&`** in what to mount is the name, so `* -fstype=nfs4 10.200.1.2:/&` mounts any export of lab1 under its own name, and `* fileserver:/home/&` gives each user their home directory.
- A **direct map**, named on the master map line **`/-`**, has full paths for keys, for mounts that do not share a directory: `/srv/backup -fstype=nfs4 10.200.1.2:/projects`.
- The built-in **`-hosts`** map, which Ubuntu's `/etc/auto.master` has as a comment, `/net -hosts`, mounts every export of any host as `/net/HOST/PATH`, from its `showmount -e` list.
- Maps can come from LDAP, NIS or a program, named in the master map, instead of a file.

## Unmounting

A mount in use cannot come off. On node 2, a shell inside it:

```console runnable node=2
$ cd /mnt/projects

$ sudo umount /mnt/projects
umount.nfs4: /mnt/projects: device is busy

$ sudo fuser -vm /mnt/projects
                     USER        PID ACCESS COMMAND
/mnt/projects:       root     kernel mount /mnt/projects
                     learner      77 ..c.. bash
                     root        774 ..c.. sudo
                     root        776 ..c.. sudo

$ cd

$ sudo umount /mnt/projects
```

**`fuser -m`** lists the processes using the filesystem a path is on, and **`-v`** says how: `c` is a current directory, `f` an open file, `e` a running program. `kernel` is the mount itself; `bash` is the shell whose current directory is in it, and the two `sudo` processes, started from there too, are the one running `fuser` and the one watching over it; `fuser` leaves itself out. **`umount -l`**, lazy, takes the mount out of the tree at once and finishes when the last user lets go; **`umount -f`**, force, is for an NFS server that is gone for good, and makes the waiting requests fail.

On node 2, the rest comes off before the lab machine stops:

```console runnable node=2
$ sudo umount /mnt/public

$ exit
logout
```

```console runnable node=1
$ exit
logout
```

```mistakes
- **Leaving NFS mounts `hard` and forgetting it.** A server that goes away freezes every program that touches the mount, `ls`, `df` and the shell's prompt included, until it is back.
- **Making a mount `soft` for data that is written.** A write that times out is lost, and a program that does not check for `EIO` never knows.
- **An NFS line in fstab without `nofail`.** A server that is down at boot leaves the client in emergency mode, waiting for someone at the console.
- **Editing fstab and not running `systemctl daemon-reload`.** `mount` warns; boot uses the new lines, and systemd's units the old ones until then.
- **Mounting an NFSv4 export by the server's path when the server has an `fsid=0` root.** NFSv4 paths start at that root, so `lab1:/projects`, not `lab1:/srv/nfs/projects`.
- **A master map file in `/etc/auto.master.d` whose name does not end in `.autofs`.** `+dir:` skips it, and autofs never mounts anything there.
- **Expecting to see autofs's keys with `ls`.** Without `--ghost`, a key's directory exists only while it is mounted; `cd` into it, or name a file inside.
- **`umount -l` on a mount that is still being written.** It disappears from the tree, and the programs using it carry on writing to a server nobody can see.
```

```quiz
id: nc-hard
question: "A mount has `hard,timeo=600,retrans=2`. The server is switched off. What happens to `ls` on the mount?"
options:
  - text: "It waits until the server is back, with `server not responding` in the kernel's log"
    correct: true
  - "It fails with `Input/output error` after about three minutes"
  - "It fails with `Input/output error` after one minute"
  - "It shows the files from the client's cache"
explain: "`hard` retries for ever; `retrans` only says when to log `server not responding`. A `soft` mount would fail after the resends."
```

```quiz
id: nc-timeo
question: "What does `timeo=30` mean on an NFS mount?"
options:
  - text: "Wait 3 seconds for an answer before sending the request again"
    correct: true
  - "Wait 30 seconds for an answer"
  - "Give up after 30 resends"
  - "Unmount after 30 seconds without use"
explain: "`timeo` is in tenths of a second, and grows at each resend. `retrans` is the number of resends, and autofs's `--timeout` the idle time before an unmount."
```

```quiz
id: nc-nofail
question: "Which fstab line mounts lab1's export at boot without stopping the boot when lab1 is down?"
options:
  - text: "`lab1:/projects /mnt/projects nfs4 _netdev,nofail 0 0`"
    correct: true
  - "`lab1:/projects /mnt/projects nfs4 noauto 0 0`"
  - "`lab1:/projects /mnt/projects nfs4 defaults 0 2`"
  - "`lab1:/projects /mnt/projects nfs4 soft 1 1`"
explain: "`nofail` lets the boot go on if the mount fails. `noauto` never mounts it at boot at all, and the last two fields are for `dump` and `fsck`, which have nothing to do with NFS."
```

```quiz
id: nc-autofs-file
question: "`/etc/auto.master` has `+dir:/etc/auto.master.d`. Which file in that directory does autofs read?"
options:
  - text: "`/etc/auto.master.d/home.autofs`"
    correct: true
  - "`/etc/auto.master.d/home.conf`"
  - "`/etc/auto.master.d/home`"
  - "All three"
explain: "`+dir:` includes the files whose names end in `.autofs` and skips the rest."
```

```quiz
id: nc-autofs-key
question: "A master map has `/home /etc/auto.home`, and `/etc/auto.home` has `* fs1:/export/home/&`. A user runs `ls /home/sam`. What does autofs mount?"
options:
  - text: "`fs1:/export/home/sam` on `/home/sam`"
    correct: true
  - "`fs1:/export/home` on `/home`"
  - "`fs1:/export/home/&` on `/home/sam`"
  - "Nothing: `*` keys need `--ghost`"
explain: "`*` matches any key, and `&` is replaced by it. Each user's home is mounted on its own, the first time anyone looks inside it."
```

```quiz
id: nc-nfsstat
question: "On a client, `nfsstat -c` shows `retrans` growing quickly. What does it point to?"
options:
  - text: "Requests that went unanswered in time: a lossy network, or a slow server"
    correct: true
  - "Files rewritten often"
  - "A server that refused the client's credentials"
  - "A mount with `soft`"
explain: "`retrans` counts RPC requests sent again after `timeo` ran out. Refused credentials are the server's `badauth`."
```

```quiz
id: nc-proc
question: "Where does a client see the options the kernel uses for each NFS mount, defaults included?"
options:
  - text: "`/proc/mounts`, and `nfsstat -m`"
    correct: true
  - "`/etc/fstab`"
  - "`/etc/exports`"
  - "`/etc/auto.master`"
explain: "fstab and the maps hold what was asked for. `/proc/mounts` is the kernel's list, with `vers`, `rsize`, `timeo` and the rest filled in, and `nfsstat -m` prints the same per mount."
```

```quiz
id: nc-busy
question: "`umount /mnt/projects` says `device is busy`. What shows which processes are using it?"
options:
  - text: "`fuser -vm /mnt/projects`"
    correct: true
  - "`nfsstat -m`"
  - "`showmount -a`"
  - "`umount -f /mnt/projects`"
explain: "`fuser -m` lists the processes using the filesystem the path is on, and `-v` says how. `umount -f` forces it off without saying who was using it."
```

```task
id: nc-fstab
title: lab1's projects from fstab
goal: |
  `lab1` serves NFS, as `file-lab server` set it up. On `lab1` itself, as a client of its own server at `10.200.1.2`, mount the NFSv4 export `/projects` at `/mnt/projects` from `/etc/fstab`: NFSv4.2, `soft` with a timeout of 5 seconds and 3 resends, no programs run from it, and a boot that goes on if it fails. Mount it now from that line.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab server'
hints:
  - 'The six fields: `10.200.1.2:/projects`, the directory, `nfs4`, the options, `0` and `0`.'
  - '`vers=4.2`, `soft`, `timeo=` in tenths of a second, `retrans=`, `noexec`, `nofail`.'
  - '`mkdir` the directory, `systemctl daemon-reload`, then `mount /mnt/projects`.'
checks:
  - name: /mnt/projects is lab1's /projects, over NFSv4.2
    run: |
      lab run 'findmnt -n -o SOURCE,FSTYPE /mnt/projects; grep " /mnt/projects " /proc/mounts | tr " ," "\n\n" | grep "^vers="'
    expect: |
      10.200.1.2:/projects nfs4
      vers=4.2
  - name: soft, 5 seconds, 3 resends, noexec
    run: |
      lab run 'grep " /mnt/projects " /proc/mounts | tr "," "\n" | grep -xE "soft|timeo=50|retrans=3|noexec" | sort'
    expect: |
      noexec
      retrans=3
      soft
      timeo=50
  - name: it comes from fstab, with nofail
    run: |
      lab run 'findmnt --fstab -n -o OPTIONS /mnt/projects | tr "," "\n" | grep -cx nofail'
    expect: "1"
solution: |
  lab run 'mkdir -p /mnt/projects; echo "10.200.1.2:/projects /mnt/projects nfs4 vers=4.2,soft,timeo=50,retrans=3,noexec,_netdev,nofail 0 0" >> /etc/fstab; systemctl daemon-reload; mount /mnt/projects'
```

```task
id: nc-autofs
title: lab1's exports on demand
goal: |
  `lab1` serves NFS, as `file-lab server` set it up. On `lab1` itself, with autofs, make `/mnt/auto/projects` lab1's NFSv4 `/projects` and `/mnt/auto/public` its `/public`, read-only, mounted when first used and unmounted after 20 seconds without use. Put the master map line in a file of its own in `/etc/auto.master.d`, and the keys in a map called `/etc/auto.lab`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab server'
hints:
  - 'The master map line: `/mnt/auto /etc/auto.lab --timeout=20`, in a file whose name ends in `.autofs`.'
  - 'Each map line: the key, `-fstype=nfs4` and any options, then `10.200.1.2:/EXPORT`.'
  - '`systemctl enable --now autofs` starts autofs; once it runs, `systemctl reload autofs` reads the maps again. `ls /mnt/auto/public` mounts it.'
checks:
  - name: /mnt/auto/public mounts lab1's /public, read-only
    run: |
      lab run 'cat /mnt/auto/public/readme.txt >/dev/null; findmnt -n -o SOURCE,FSTYPE /mnt/auto/public; findmnt -n -o OPTIONS /mnt/auto/public | cut -d, -f1'
    expect: |
      10.200.1.2:/public nfs4
      ro
  - name: /mnt/auto/projects mounts lab1's /projects, read-write
    run: |
      lab run 'ls /mnt/auto/projects >/dev/null; findmnt -n -o SOURCE,FSTYPE /mnt/auto/projects; findmnt -n -o OPTIONS /mnt/auto/projects | cut -d, -f1'
    expect: |
      10.200.1.2:/projects nfs4
      rw
  - name: autofs unmounts after 20 seconds
    run: |
      lab run 'grep " /mnt/auto autofs " /proc/mounts | tr "," "\n" | grep "^timeout="'
    expect: "timeout=20"
  - name: the master map line is in /etc/auto.master.d, the keys in /etc/auto.lab
    run: |
      lab run 'grep -l "^/mnt/auto */etc/auto.lab" /etc/auto.master.d/*.autofs | wc -l; grep -cE "^(projects|public)[[:space:]]" /etc/auto.lab'
    expect: |
      1
      2
solution: |
  lab run 'echo "/mnt/auto /etc/auto.lab --timeout=20" > /etc/auto.master.d/lab.autofs; printf "%s\n" "projects -fstype=nfs4 10.200.1.2:/projects" "public -fstype=nfs4,ro 10.200.1.2:/public" > /etc/auto.lab; systemctl enable --now autofs'
```

```task
id: nc-v3
title: An NFSv3 mount that skips the portmapper
goal: |
  `lab1` serves NFS, as `file-lab server` set it up, with `mountd` on port `20048`. On `lab1` itself, mount its `public` export with NFSv3 at `/mnt/public3`, read-only, telling `mount.nfs` the NFS port, `2049`, and `mountd`'s port, so it never asks the portmapper. NFSv3 names an export by its path on the server.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/file-lab server'
hints:
  - 'The NFSv3 path is the directory on lab1: `/srv/nfs/public`.'
  - '`vers=3`, `port=`, `mountport=` and `ro`.'
  - '`grep /mnt/public3 /proc/mounts` shows what the kernel uses.'
checks:
  - name: /mnt/public3 is lab1's /srv/nfs/public over NFSv3
    run: |
      lab run 'findmnt -n -o SOURCE,FSTYPE /mnt/public3; grep " /mnt/public3 " /proc/mounts | tr " ," "\n\n" | grep "^vers="'
    expect: |
      10.200.1.2:/srv/nfs/public nfs
      vers=3
  - name: read-only, on ports 2049 and 20048
    run: |
      lab run 'grep " /mnt/public3 " /proc/mounts | tr "," " " | tr " " "\n" | grep -xE "ro|port=2049|mountport=20048" | sort'
    expect: |
      mountport=20048
      port=2049
      ro
solution: |
  lab run 'mkdir -p /mnt/public3; mount -t nfs -o vers=3,ro,port=2049,mountport=20048 10.200.1.2:/srv/nfs/public /mnt/public3'
```
