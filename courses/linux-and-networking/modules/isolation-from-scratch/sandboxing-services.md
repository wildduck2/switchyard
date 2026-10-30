---
id: sandboxing-services
title: "Sandboxing services"
summary: "systemd can start a service in the same kernel parts a container is made of, one setting at a time. Score a service with systemd-analyze security, try each setting on its own with systemd-run, confine a running service with a drop-in, and look at its namespaces, its user, its capabilities, its seccomp filter and its read-only mounts from outside. Then see what the score counts, and what it does not."
minutes: 45
objectives:
  - Read a service's exposure with `systemd-analyze security`, the table for one unit and the list for all of them, and fail a check above a threshold
  - Try a sandbox setting on its own with `systemd-run -p`, and name the kernel feature behind `ProtectSystem=`, `PrivateTmp=`, `PrivateNetwork=`, `ProtectHostname=`, `CapabilityBoundingSet=`, `NoNewPrivileges=` and `SystemCallFilter=`
  - Give a service a user that exists only while it runs with `DynamicUser=` and `StateDirectory=`, and one capability with `AmbientCapabilities=`
  - Confine a running service with a drop-in, and check from outside, in `/proc` and with `lsns` and `nsenter`, that the sandbox is there
sources:
  - title: "systemd.exec(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.exec.5.html
  - title: "systemd-analyze(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-analyze.1.html
  - title: "systemd-run(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-run.1.html
  - title: "systemd.service(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.service.5.html
  - title: "capabilities(7)"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
resources:
  - title: "Dynamic Users with systemd, by Lennart Poettering"
    url: https://0pointer.net/blog/dynamic-users-with-systemd.html
    kind: article
    note: "Why `DynamicUser=` exists, how the user is picked and released, and what `StateDirectory=` and `/var/lib/private` are for."
  - title: "systemd/Sandboxing"
    url: https://wiki.archlinux.org/title/Systemd/Sandboxing
    kind: guide
    note: "The sandbox settings grouped by what they protect, with the ones that break common services."
  - title: "Mastering systemd: Securing and sandboxing applications and services"
    url: https://www.redhat.com/en/blog/mastering-systemd
    kind: article
    note: "A service taken from a high exposure to a low one, setting by setting, with `systemd-analyze security` after each."
---

## How exposed is a service

The lessons before this one built isolation by hand: a mount namespace with `unshare`, a capability dropped with `capsh`, a seccomp filter from a C program, a cgroup with `mkdir`. systemd starts every service, and it can start one in any of those parts, from a line in its unit: **`ProtectSystem=`** is a mount namespace with read-only mounts, **`PrivateNetwork=`** a network namespace, **`CapabilityBoundingSet=`** the bounding set, **`SystemCallFilter=`** a seccomp filter. The **sandbox** of a service is the set of these it has. No line, no sandbox: a service with none runs as root, sees every file and every network, and may call anything.

**`systemd-analyze security`** reads which settings a service has, and turns them into one number. With no unit named, it scores every service that runs:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/isolation-from-scratch/sandboxing-services; cd ~/lab/isolation-from-scratch/sandboxing-services

$ systemd-analyze security --no-pager
UNIT                                 EXPOSURE PREDICATE HAPPY
console-getty.service                     9.6 UNSAFE    😨
dbus.service                              9.2 UNSAFE    😨
emergency.service                         9.5 UNSAFE    😨
getty@tty1.service                        9.6 UNSAFE    😨
rc-local.service                          9.6 UNSAFE    😨
rescue.service                            9.5 UNSAFE    😨
run-p65-i2647178.service                  9.2 UNSAFE    😨
systemd-ask-password-console.service      9.4 UNSAFE    😨
systemd-ask-password-wall.service         9.4 UNSAFE    😨
systemd-bsod.service                      9.5 UNSAFE    😨
systemd-hostnamed.service                 1.7 OK        🙂
systemd-importd.service                   5.0 MEDIUM    😐
systemd-journald.service                  4.9 OK        🙂
systemd-logind.service                    2.8 OK        🙂
systemd-machined.service                  6.2 MEDIUM    😐
systemd-networkd.service                  2.9 OK        🙂
user@1000.service                         9.4 UNSAFE    😨
```

- **`UNIT`** is the service, one line for each that is loaded and runs for long; a service that starts, does a job and ends is not in it.
- **`EXPOSURE`** is the number, from 0.0, every setting there is, to 10.0, none.
- **`PREDICATE`** says it in a word: `SAFE`, `OK`, `MEDIUM`, `EXPOSED` and `UNSAFE`, from low to high. **`HAPPY`** says it again as a face.

Two of the lines are yours: the `run-p…` service is the shell `lab` opened, which it starts with `systemd-run` as a service of its own, and `user@1000.service` is your own systemd, which the login started. The services systemd itself ships, such as `systemd-hostnamed` at 1.7 and `systemd-logind` at 2.8, come with long sandboxes. `getty@tty1`, the login prompt, is at 9.6: it must start a login shell for any user, and it cannot be kept from much. systemd-analyze(1):

> Note that this only analyzes the per-service security features systemd itself implements. This means that any additional security mechanisms applied by the service code itself are not accounted for. The exposure level determined this way should not be misunderstood: a high exposure level neither means that there is no effective sandboxing applied by the service code itself, nor that the service is actually vulnerable to remote or local attacks.

The score counts settings. It is a list of what could be tightened, not a test of the program.

## A service with nothing set

This lesson confines one service, **`stamp`**: a shell loop that adds the date to a file every five seconds. Write its unit in the lab machine and start it:

```sh runnable
sudo tee /etc/systemd/system/stamp.service > /dev/null <<'EOF'
[Unit]
Description=Stamp the time

[Service]
StateDirectory=stamp
ExecStart=/bin/sh -c "while :; do date >> /var/lib/stamp/log; sleep 5; done"
EOF
sudo systemctl daemon-reload
sudo systemctl start stamp
```

**`StateDirectory=stamp`** makes `/var/lib/stamp` before the service starts, and gives it to the service's user. It is the one sandbox-related line here, and it is there for later: a service whose file system is read-only needs a folder it may write. Named with a unit, `systemd-analyze security` prints a table, a line for each setting it knows:

```console runnable
$ systemd-analyze security --no-pager stamp.service | head -n 12
  NAME                                                        DESCRIPTION                                                             EXPOSURE
✗ RootDirectory=/RootImage=                                   Service runs within the host's root directory                                0.1
  SupplementaryGroups=                                        Service runs as root, option does not matter
  RemoveIPC=                                                  Service runs as root, option does not apply
✗ User=/DynamicUser=                                          Service runs as root user                                                    0.4
✗ CapabilityBoundingSet=~CAP_SYS_TIME                         Service processes may change the system clock                                0.2
✗ NoNewPrivileges=                                            Service processes may acquire new privileges                                 0.2
✓ AmbientCapabilities=                                        Service process does not receive ambient capabilities
✗ PrivateDevices=                                             Service potentially has access to hardware devices                           0.2
✗ ProtectClock=                                               Service may write to the hardware clock or system clock                      0.2
✗ CapabilityBoundingSet=~CAP_SYS_PACCT                        Service may use acct()                                                       0.1
✗ CapabilityBoundingSet=~CAP_KILL                             Service may send UNIX signals to arbitrary processes                         0.1
Failed to print table: Broken pipe

$ systemd-analyze security --no-pager stamp.service | tail -n 1
→ Overall exposure level for stamp.service: 9.6 UNSAFE 😨
```

- **`✗`** marks a setting the service lacks, and **`EXPOSURE`** says how much it adds to the score. **`✓`** marks one it has, or does not need: `AmbientCapabilities=` is right when it gives nothing. No mark: the setting does not apply, here because a service that runs as root can read anything anyway.
- **`NAME`** is the setting, as it would be written in the unit. `CapabilityBoundingSet=~CAP_SYS_TIME` means a bounding set without `CAP_SYS_TIME`, the `~` that takes a capability out.
- **`DESCRIPTION`** says what the missing setting leaves the service able to do.
- The last line, **`Overall exposure level`**, is the number of the list, 9.6 for `stamp`.

The lines that end in a number are the settings that cost. **`awk`** keeps them, and `wc -l` counts them:

```console runnable
$ systemd-analyze security --no-pager stamp.service | awk '$NF ~ /^[0-9]+\.[0-9]$/' | wc -l
75
```

75 settings `stamp` lacks. What it runs as, from outside, in its main process's **`/proc/PID/status`**, the fields of *Capabilities* and *seccomp and no_new_privs*:

```console runnable
$ P=$(systemctl show -p MainPID --value stamp); grep -E '^(Uid|CapEff|NoNewPrivs|Seccomp):' /proc/$P/status
Uid:	0	0	0	0
CapEff:	00000004fdecbfff
NoNewPrivs:	0
Seccomp:	2
```

- **`Uid`** 0: root, in all four of the real, effective, saved and file-system IDs.
- **`CapEff`** `00000004fdecbfff`: the 28 capabilities the lab machine has, every one it can give. *A container by hand* decoded this mask in the lab machine's PID 1.
- **`NoNewPrivs`** 0: a setuid program would still raise it.
- **`Seccomp`** 2: a filter, but not the service's. `systemd-nspawn` put one on the whole machine, and every process in it inherits it. The score does not count it.

## One setting at a time

**`systemd-run`**, from *Transient units and resource control* in [[systemd]], runs a command as a service on the spot, and **`-p`** gives that service any setting a unit file could. **`--wait`** waits for the command to end, **`--pipe`** passes its input and output through to the terminal, and **`--quiet`** leaves out systemd's own lines. It asks the system's systemd, so it runs with `sudo`. systemd-run(1):

> If specified, standard input, output, and error of the transient service are inherited from the systemd-run command itself. This allows systemd-run to be used within shell pipelines.

Each setting below is one part of this module, asked for by name.

### ProtectSystem=: a read-only file system

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p ProtectSystem=strict touch /usr/x
touch: cannot touch '/usr/x': Read-only file system
```

Root, and `touch` cannot write: the file system is read-only in the service's own mount namespace. systemd.exec(5):

> If true, mounts the /usr/ and the boot loader directories (/boot and /efi) read-only for processes invoked by this unit. If set to "full", the /etc/ directory is mounted read-only, too. If set to "strict" the entire file system hierarchy is mounted read-only, except for the API file system subtrees /dev/, /proc/ and /sys/

This is *Namespaces* and *chroot and pivot_root* put together: a new mount namespace, and in it the mounts remounted read-only, which nothing outside sees. **`ReadWritePaths=`** makes one path writable again, and `StateDirectory=` does it for its own folder.

### ProtectHome= and PrivateTmp=: folders taken away and given

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p ProtectHome=yes ls -A /home

$ ls -A /home
learner

$ touch /tmp/from-outside; ls /tmp/from-outside
/tmp/from-outside

$ sudo systemd-run --wait --pipe --quiet -p PrivateTmp=yes ls /tmp/from-outside
ls: cannot access '/tmp/from-outside': No such file or directory
```

**`ProtectHome=yes`** makes `/home`, `/root` and `/run/user` empty and closed for the service: `ls` there lists nothing. **`PrivateTmp=yes`** mounts a `/tmp` and a `/var/tmp` of its own over the shared ones, so the file made outside is not in the service's. systemd.exec(5):

> If enabled, a new file system namespace will be set up for the executed processes, and /tmp/ and /var/tmp/ directories inside it are not shared with processes outside of the namespace, plus all temporary files created by a service in these directories will be removed after the service is stopped.

The service's `/tmp` is a folder `/tmp/systemd-private-…` on the machine, gone with the service. Two services cannot leave files in `/tmp` for each other to trip on.

### PrivateNetwork=: no network

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p PrivateNetwork=yes ip -br -4 addr
lo               UNKNOWN        127.0.0.1/8
```

A new network namespace, with only `lo` up, as `unshare --net` made in *Namespaces*; the tunnel devices are there too, with no address. systemd.exec(5):

> If true, sets up a new network namespace for the executed processes and configures only the loopback network device "lo" inside it. No other network devices will be available to the executed process.

A service that reads files and writes files, and talks to nothing, loses nothing by it.

### ProtectHostname=: a hostname of its own

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p ProtectHostname=yes hostname box
hostname: you must be root to change the host name

$ sudo systemd-run --wait --pipe --quiet -p ProtectHostname=yes readlink /proc/self/ns/uts; readlink /proc/self/ns/uts
uts:[4026534056]
uts:[4026533921]
```

The service has a UTS namespace of its own, a number that is not the shell's, and on top of it a seccomp filter refuses `sethostname()`. `hostname` was root, and says "you must be root" for any refusal. systemd.exec(5):

> If enabled, sets up a new UTS namespace for the executed processes. [...] If set to a true value, changing hostname or domainname via sethostname() and setdomainname() system calls is prevented.

This is the namespace *Namespaces* found on `systemd-logind`: its unit has `ProtectHostname=yes`.

### DynamicUser=: a user only for the service

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p DynamicUser=yes sh -c 'id; grep -c ":$(id -u):" /etc/passwd'
uid=64447 gid=64447 groups=64447
0
```

Not root, and not a user anyone made: **`DynamicUser=yes`** picks a free UID and GID, between 61184 and 65519, when the service starts, and frees them when it stops. `grep -c` finds it on 0 lines of `/etc/passwd`. systemd.exec(5):

> If set, a UNIX user and group pair is allocated dynamically when the unit is started, and released as soon as it is stopped. The user and group will not be added to /etc/passwd or /etc/group, but are managed transiently during runtime.

`id` prints no name: the module that names these users, `nss-systemd`, is not in this machine's `/etc/nsswitch.conf`, which reads `passwd: files`. On a usual Ubuntu it is, and the name is the unit's. Such a user owns no file outside the service's own folders, so a service that is broken into has nothing of anyone's to write. `ProtectSystem=strict` and `PrivateTmp=yes` come with it.

### CapabilityBoundingSet= and AmbientCapabilities=: root in pieces

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p PrivateTmp=yes -p CapabilityBoundingSet=CAP_NET_BIND_SERVICE sh -c 'grep ^CapEff /proc/self/status; touch /tmp/mine; chown learner /tmp/mine'
CapEff:	0000000000000400
chown: changing ownership of '/tmp/mine': Operation not permitted
```

**`CapabilityBoundingSet=`** sets the bounding set to the capabilities listed, and the others go from every set: root with only bit 10, `CAP_NET_BIND_SERVICE`, cannot give a file away, which takes `CAP_CHOWN`. `PrivateTmp=yes` kept `/tmp/mine` out of the machine's `/tmp`. systemd.exec(5):

> If the empty string is assigned to this option, the bounding set is reset to the empty capability set, and all prior settings have no effect.

The other way round is a user who is not root and needs one thing root may do, such as listen on a port below 1024. **`AmbientCapabilities=`** gives the service's process that capability in its ambient set, as `setpriv --ambient-caps` did in *Capabilities*. A line of Python that binds port 80, kept in a variable:

```console runnable
$ bind='import socket; socket.socket().bind(("127.0.0.1", 80)); print("bound to port 80")'

$ sudo systemd-run --wait --pipe --quiet -p DynamicUser=yes python3 -c "$bind"
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    import socket; socket.socket().bind(("127.0.0.1", 80)); print("bound to port 80")
                   ~~~~~~~~~~~~~~~~~~~~^^^^^^^^^^^^^^^^^^^
PermissionError: [Errno 13] Permission denied

$ sudo systemd-run --wait --pipe --quiet -p DynamicUser=yes -p AmbientCapabilities=CAP_NET_BIND_SERVICE python3 -c "$bind"
bound to port 80
```

The same user, refused and then let in, with one capability and none of the other 27. A web server written this way never runs as root at all.

### NoNewPrivileges=: no way up

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p User=learner -p NoNewPrivileges=yes sudo true
sudo: The "no new privileges" flag is set, which prevents sudo from running as root.
sudo: If sudo is running in a container, you may need to adjust the container configuration to disable the flag.
```

The service runs as `learner`, who may use `sudo` on this machine, and `sudo` refuses: the `no_new_privs` bit of *seccomp and no_new_privs* is set, so its setuid bit gives it nothing, and it says so. systemd.exec(5):

> If true, ensures that the service process and all its children can never gain new privileges through execve() (e.g. via setuid or setgid bits, or filesystem capabilities). This is the simplest and most effective way to ensure that a process and its children can never elevate privileges again.

### SystemCallFilter=: a seccomp filter by group

Writing a filter by hand took a C program in *seccomp and no_new_privs*. systemd takes names, and groups of names that start with `@`. **`systemd-analyze syscall-filter`** lists what a group holds:

```console runnable
$ systemd-analyze syscall-filter @mount
@mount
    # Mounting and unmounting of file systems
    chroot
    fsconfig
    fsmount
    fsopen
    fspick
    mount
    mount_setattr
    move_mount
    open_tree_attr
    pivot_root
    umount
    umount2
```

`chroot`, `mount`, `umount2` and `pivot_root`, the calls of *chroot and pivot_root*, are all in it. A list allows only what it names; a list that starts with **`~`** denies what it names and allows the rest. A filter that denies `@mount`, with no `--quiet` this time, to see how the service ends:

```console runnable
$ sudo systemd-run --wait --pipe -p SystemCallFilter=~@mount mount -t tmpfs none /mnt
Running as unit: run-p510-i2647703.service; invocation ID: e129538de08e4b8eaa85f4c1598bbc21
          Finished with result: signal
Main processes terminated with: code=killed, status=31/SYS
               Service runtime: 26ms
             CPU time consumed: 5ms
                   Memory peak: 1.7M (swap: 0B)
```

- **`Running as unit:`** names the transient service systemd made for the command, and the **invocation ID** is a number for this one run of it, which the journal records too.
- **`Finished with result: signal`**: it ended on a signal, not with an exit status.
- **`code=killed, status=31/SYS`**: signal 31, `SIGSYS`. `mount` called `mount()`, and the filter killed it on the spot, before it could print a word.

A filter that kills tells nobody why. **`SystemCallErrorNumber=`** makes the denied call fail with an error instead, and the program says what failed:

```console runnable
$ sudo systemd-run --wait --pipe --quiet -p SystemCallFilter=~@mount -p SystemCallErrorNumber=EPERM mount -t tmpfs none /mnt
mount: /mnt: permission denied.
       dmesg(1) may have more information after failed mount system call.
```

systemd.exec(5):

> When this setting is not used, or when the empty string or the special setting "kill" is assigned, the process will be terminated immediately when the filter is triggered.

The group a service usually wants is **`@system-service`**, the calls an ordinary service makes, allowed, and the rest denied.

## Confining stamp

The settings go into a drop-in, as in *Overrides and drop-ins* of [[systemd]], so the unit file stays as it was. **`systemctl edit --stdin`** takes the drop-in from standard input and reloads systemd, and **`--drop-in=sandbox`** names it `sandbox.conf`:

```console runnable
$ sudo systemctl edit --stdin --drop-in=sandbox stamp <<'EOF'
> [Service]
> DynamicUser=yes
> ProtectSystem=strict
> ProtectHome=yes
> PrivateTmp=yes
> PrivateDevices=yes
> PrivateNetwork=yes
> NoNewPrivileges=yes
> CapabilityBoundingSet=
> SystemCallFilter=@system-service
> SystemCallArchitectures=native
> EOF
Successfully installed edited file '/etc/systemd/system/stamp.service.d/sandbox.conf'.

$ sudo systemctl restart stamp
```

- **`PrivateDevices=yes`** gives the service a `/dev` of its own, with `null`, `zero`, `random` and the like, and no disks.
- **`CapabilityBoundingSet=`** with nothing after `=` is the empty set: no capabilities at all.
- **`SystemCallArchitectures=native`** denies the calls of other architectures, such as 32-bit x86 calls on a 64-bit machine, which a filter written for one would let through.
- The rest are the settings of the section before.

A namespace, a user and a filter are made when a process starts: the running `stamp` kept the old ones until `restart`. The journal says what `DynamicUser=` did to the folder:

```console runnable
$ sudo journalctl -u stamp -o cat --no-pager | tail -n 2
stamp.service: Found pre-existing public StateDirectory= directory /var/lib/stamp, migrating to /var/lib/private/stamp.
stamp.service: Apparently, service previously had DynamicUser= turned off, and has now turned it on.

$ ls -l /var/lib/stamp
lrwxrwxrwx 1 root root 13 Oct 30 08:54 /var/lib/stamp -> private/stamp
```

A dynamic user's folder lives in **`/var/lib/private`**, which only root may enter, and `/var/lib/stamp` became a link to it: a UID that the next service may get must not leave its files where anyone can read them. The score:

```console runnable
$ systemd-analyze security --no-pager stamp.service | tail -n 1
→ Overall exposure level for stamp.service: 3.3 OK 🙂
```

From 9.6 to 3.3, with ten lines. The process, from outside:

```console runnable
$ P=$(systemctl show -p MainPID --value stamp); grep -E '^(Uid|CapEff|CapBnd|NoNewPrivs|Seccomp|Seccomp_filters):' /proc/$P/status
Uid:	62516	62516	62516	62516
CapEff:	0000000000000000
CapBnd:	0000000000000000
NoNewPrivs:	1
Seccomp:	2
Seccomp_filters:	10
```

- **`Uid`** 62516: the dynamic user.
- **`CapEff`** and **`CapBnd`** 0: no capability, and none it could get back.
- **`NoNewPrivs`** 1.
- **`Seccomp_filters`** 10: the filters stacked on it, `systemd-nspawn`'s and systemd's for this service, as *seccomp and no_new_privs* stacked them by hand.

Its namespaces, next to the machine's PID 1:

```console runnable
$ sudo lsns -p $P -o NS,TYPE,PID,USER
        NS TYPE     PID USER
4026531837 user       1 root
4026533915 time       1 root
4026533921 uts        1 root
4026533922 ipc        1 root
4026533923 pid        1 root
4026534053 cgroup     1 root
4026534057 net      594 62516
4026534186 mnt      594 62516
```

**`PID`** is the lowest PID in each namespace. Six are PID 1's, the machine's own; `net` and `mnt` start at `stamp`, made for it: `PrivateNetwork=` the first, and every file-system setting the second. And its mounts, read in its own mount namespace with `nsenter -m`, as *A container by hand* entered the box:

```console runnable
$ for m in / /home /tmp /var/lib/private/stamp /dev; do sudo nsenter -t $P -m findmnt -n -o TARGET,VFS-OPTIONS -M $m | head -n 1; done
/ ro,nosuid,relatime
/home ro,nosuid,nodev,noexec
/tmp rw,nosuid,nodev
/var/lib/private/stamp rw,nosuid,relatime
/dev ro,nosuid,noexec

$ sudo nsenter -t $P -m ls /dev
char  core  fd	full  hugepages  log  mqueue  null  ptmx  pts  random  shm  stderr  stdin  stdout  tty	urandom  zero
```

- **`/`** is `ro`: `ProtectSystem=strict`. **`nosuid`** on every mount comes with `NoNewPrivileges=`: a setuid bit is not obeyed at all.
- **`/home`** is `ro` and `noexec`, an empty mount over the real one: `ProtectHome=`.
- **`/tmp`** is `rw`, its own: `PrivateTmp=`.
- **`/var/lib/private/stamp`** is the one place it may write: `StateDirectory=`.
- **`/dev`** is a small one of its own, with no disk in it: `PrivateDevices=`.

The service still works:

```console runnable
$ systemctl is-active stamp; sudo tail -n 1 /var/lib/stamp/log
active
Fri Oct 30 08:54:18 UTC 2026
```

## What is left

3.3 is the settings that are still missing, and the table lists them. The same `awk`, printing the name and the cost:

```console runnable
$ systemd-analyze security --no-pager stamp.service | awk '$NF ~ /^[0-9]+\.[0-9]$/ { print $2, $NF }'
SystemCallFilter=~@resources 0.2
SystemCallFilter=~@privileged 0.2
RootDirectory=/RootImage= 0.1
ProtectClock= 0.2
ProtectKernelLogs= 0.2
ProtectControlGroups= 0.2
ProtectKernelModules= 0.2
MemoryDenyWriteExecute= 0.1
RestrictNamespaces=~user 0.3
RestrictNamespaces=~pid 0.1
RestrictNamespaces=~net 0.1
RestrictNamespaces=~uts 0.1
RestrictNamespaces=~mnt 0.1
RestrictNamespaces=~cgroup 0.1
RestrictNamespaces=~ipc 0.1
ProtectHostname= 0.1
LockPersonality= 0.1
ProtectKernelTunables= 0.2
RestrictAddressFamilies=~AF_PACKET 0.2
RestrictAddressFamilies=~AF_NETLINK 0.1
RestrictAddressFamilies=~AF_UNIX 0.1
RestrictAddressFamilies=~… 0.3
RestrictAddressFamilies=~AF_(INET|INET6) 0.3
RestrictRealtime= 0.1
ProtectProc= 0.2
ProcSubset= 0.1
PrivateUsers= 0.2
IPAddressDeny= 0.2
UMask= 0.1
```

Each of them is a part this module showed:

- **`RestrictNamespaces=yes`** stops the service making namespaces of its own, with `unshare` or `clone()`: a seccomp filter on the calls of *Namespaces*.
- **`PrivateUsers=yes`** starts it in a user namespace, as *User namespaces* did, in which only its own user and root are mapped.
- **`RestrictAddressFamilies=AF_UNIX`** lets `socket()` make only local sockets, and **`IPAddressDeny=any`** drops its IP packets: two more walls for a service with no network.
- **`ProtectKernelTunables=`**, **`ProtectKernelModules=`**, **`ProtectKernelLogs=`**, **`ProtectControlGroups=`** and **`ProtectClock=`** make `/proc/sys`, `/sys`, the kernel's log and `/sys/fs/cgroup` read-only or closed, and deny the calls that load modules or set the clock.
- **`ProtectProc=invisible`** and **`ProcSubset=pid`** mount `/proc` with `hidepid`: the service sees its own processes, and not the machine's numbers.
- **`LockPersonality=`**, **`MemoryDenyWriteExecute=`** and **`RestrictRealtime=`** deny a call each: changing the execution domain, making memory both writable and runnable, and taking a real-time priority.
- **`UMask=0077`** makes the files it creates its own alone.

Not every service can take every one. A program that compiles code as it runs, such as a JavaScript engine, dies under `MemoryDenyWriteExecute=`, and a service that runs containers needs its namespaces. The list says what is possible; the program says what it needs.

**`--threshold=`** turns the score into a test that a script or a CI job can run. It takes the exposure in tenths, and the command fails above it:

```console runnable
$ systemd-analyze security --threshold=20 --no-pager stamp.service > /dev/null; echo "exit $?"
exit 1
```

3.3 is above 2.0, so the exit status is 1.

## What the score does not know

`Seccomp` 2 was on `stamp` before any setting, from `systemd-nspawn`, and the score never saw it. A server that drops root on its own, as many do after they open their port, scores as root. And a setting the kernel cannot honour still counts; systemd.exec(5) on `ProtectSystem=`:

> ProtectSystem= has no effect if the kernel is built without file system namespacing or if the service manager runs in a container manager that makes file system namespacing unavailable to its payload.

The other way round matters more: a low score is not a service that works. `ProtectSystem=strict` on a service that writes to `/var/cache` scores well and fails every write. After each change, `systemctl status` and the service's log say whether it still does its job, and `/proc` and `nsenter` say whether the sandbox is really there.

One more thing to know when reading `/proc` right after a restart: for a few milliseconds, the main PID is systemd's own child, named `(sh)` in `ps`, still root, setting the sandbox up before it runs the program. A service started the default way, **`Type=simple`**, counts as started at that moment. systemd.service(5):

> the service manager will consider the unit started immediately after the main service process has been forked off (i.e. immediately after fork(), and before various process attributes have been configured and in particular before the new process has called execve() to invoke the actual service binary). Typically, Type=exec is the better choice

**`Type=exec`** makes `systemctl start` wait until the program runs, and fail when it cannot.

```console runnable
$ exit
logout
```

## Mistakes

```mistakes
- **`ProtectSystem=strict` and nowhere to write.** The service runs, and every write fails with `Read-only file system`, often only in its log. `StateDirectory=` for its own data, `ReadWritePaths=` for a path that must stay where it is.
- **`SystemCallFilter=` with no `SystemCallErrorNumber=`.** A program that makes one call outside the list is killed with `status=31/SYS`, and prints nothing. `SystemCallErrorNumber=EPERM` while you find the call, then `systemd-analyze syscall-filter` for its group.
- **`CapabilityBoundingSet=` with nothing after `=`, to keep the capabilities as they are.** An empty value is the empty set: none. Leave the line out to keep them.
- **`DynamicUser=` on a service whose files belong to root.** The new user cannot write them. `StateDirectory=`, which moves the folder to `/var/lib/private` and gives it to the user.
- **A drop-in, and no restart.** The namespaces, the user and the filter are made when the process starts. `sudo systemctl restart`.
- **Reading `/proc/MAINPID/status` the instant after `restart`.** A process named `(name)` is systemd's child before the program runs, still root. A moment later, or `Type=exec`.
- **The score as a verdict.** It counts systemd's settings, not what the program does for itself, and not whether the service still works. The status and the log after each change.
```

## Check yourself

```quiz
id: ss-unsafe
question: "`systemd-analyze security` puts a web server at `9.6 UNSAFE`. What does that say?"
options:
  - text: "systemd starts it with almost none of its sandbox settings; it says nothing about whether the program can be broken into"
    correct: true
  - "The web server has a known security hole"
  - "The web server runs with no seccomp filter at all"
  - "The web server's files can be read by anyone"
explain: "The number adds up the settings the unit lacks. The program may drop root itself, and a filter from elsewhere, such as the lab machine's from `systemd-nspawn`, is not counted either."
```

```quiz
id: ss-strict
question: "After `ProtectSystem=strict`, a service logs `cannot create /var/cache/thumbs/a.png: Read-only file system`. What keeps `strict` and lets it work?"
options:
  - text: "`CacheDirectory=thumbs`, or `ReadWritePaths=/var/cache/thumbs`"
    correct: true
  - "`PrivateTmp=yes`"
  - "`ProtectSystem=full`"
  - "`chmod 777 /var/cache/thumbs`"
explain: "`strict` makes everything read-only in the service's mount namespace, and these two make one path writable again. `CacheDirectory=` is `StateDirectory=` for `/var/cache`. `full` would leave `/var` writable, which is not `strict`, and no file mode beats a read-only mount."
```

```quiz
id: ss-sigsys
question: "A service with `SystemCallFilter=@system-service` fails, and `systemctl status` says `code=killed, status=31/SYS`. Nothing is in its log. What happened?"
options:
  - text: "It made a system call outside `@system-service`, and the seccomp filter killed it with `SIGSYS`"
    correct: true
  - "It ran out of memory"
  - "It was killed by another user with signal 31"
  - "Its binary is for another architecture"
explain: "Signal 31 is `SIGSYS`, the filter's default answer. `SystemCallErrorNumber=EPERM` makes the call fail instead, and the program's own error message names what it tried."
```

```quiz
id: ss-dynamic
question: "A service with `DynamicUser=yes` runs as UID 62516. Which is true of that user?"
options:
  - text: "It is in no file in `/etc`; systemd made it when the service started, and frees it when the service stops"
    correct: true
  - "It is added to `/etc/passwd` and removed at the next boot"
  - "It is root in a user namespace"
  - "It is `nobody`, the same for every such service"
explain: "systemd picks a free UID from 61184 to 65519 for each such service, and `nss-systemd` names it where that module is in `/etc/nsswitch.conf`. Its files live in `/var/lib/private`, which only root enters, so the next service to get that number finds nothing of it."
```

```quiz
id: ss-ambient
question: "A server must listen on port 443 and must not run as root. Which settings do that?"
options:
  - text: "`DynamicUser=yes` and `AmbientCapabilities=CAP_NET_BIND_SERVICE`"
    correct: true
  - "`DynamicUser=yes` and `CapabilityBoundingSet=CAP_NET_BIND_SERVICE`"
  - "`User=root` and `NoNewPrivileges=yes`"
  - "`PrivateNetwork=yes`"
explain: "The bounding set only limits what a process could have. A process that is not root has no capabilities to begin with, and the ambient set is what gives it one. `PrivateNetwork=` would leave it only `lo` to listen on."
```

```quiz
id: ss-restart
question: "`sudo systemctl edit --stdin --drop-in=who report` prints `Successfully installed edited file`, and the drop-in has `DynamicUser=yes`. Minutes later, `/proc/MAINPID/status` still says `Uid: 0`. Why?"
options:
  - text: "The process started before the drop-in, and a user and namespaces are set when a process starts: it needs `systemctl restart report`"
    correct: true
  - "`systemctl edit` did not reload systemd, and `daemon-reload` would apply it"
  - "`DynamicUser=` only takes effect at the next boot"
  - "The drop-in must be called `override.conf`"
explain: "`systemctl edit` reloads systemd itself, and the unit's settings change at once; the process that runs does not. `restart` starts a new one, in the new sandbox."
```

```command
id: ss-threshold-cmd
question: "Print the exposure table of `nginx.service`, and make the command fail if the exposure is above 3.0."
accept:
  - "systemd-analyze security --threshold=30 nginx.service"
  - "systemd-analyze security --threshold=30 nginx"
  - "systemd-analyze security --no-pager --threshold=30 nginx.service"
pattern: '^systemd-analyze security (--no-pager )?--threshold=30 (--no-pager )?nginx(\.service)?$'
explain: "`--threshold=` takes the exposure in tenths, so 3.0 is 30, and the exit status is not 0 above it. The default is 100, which nothing is above."
```

## Practice

```task
id: ss-who
title: A user for one service
goal: |
  On the lab machine, `ledger.service` runs as root, with every capability the machine has. Without changing `/etc/systemd/system/ledger.service`, make it run as a user that exists only while it runs, with no capabilities, and with no way to gain any through a setuid program.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' 'exec sleep infinity' > /usr/local/bin/ledger && chmod 755 /usr/local/bin/ledger && printf '%s\n' '[Unit]' 'Description=Ledger' '' '[Service]' 'ExecStart=/usr/local/bin/ledger' > /etc/systemd/system/ledger.service && sha256sum /etc/systemd/system/ledger.service > /root/ledger.sum && systemctl daemon-reload && systemctl start ledger" > /dev/null 2>&1
hints:
  - '`DynamicUser=yes` is a user that is in no file in `/etc`, `CapabilityBoundingSet=` with nothing after `=` takes every capability away, and `NoNewPrivileges=yes` stops setuid programs.'
  - 'A drop-in keeps the unit file as it is: `sudo systemctl edit --stdin ledger` reads one from standard input.'
  - 'The process that runs keeps its old settings until `sudo systemctl restart ledger`.'
checks:
  - name: ledger runs as a user that is not in /etc/passwd
    run: |
      lab run 'P=$(systemctl show -p MainPID --value ledger); i=0; while grep -q "^(" /proc/$P/comm 2>/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; U=$(awk "/^Uid:/ {print \$2}" /proc/$P/status 2>/dev/null); if [ -z "$U" ]; then echo "ledger is not running"; elif [ "$U" = 0 ]; then echo "uid 0, root"; elif grep -q "^[^:]*:[^:]*:$U:" /etc/passwd; then echo "uid $U, in /etc/passwd"; else echo "a user only for ledger"; fi'
    expect: a user only for ledger
  - name: no capabilities, and none to gain
    run: |
      lab run 'P=$(systemctl show -p MainPID --value ledger); i=0; while grep -q "^(" /proc/$P/comm 2>/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; grep -E "^(CapBnd|NoNewPrivs):" /proc/$P/status | tr -s "\t" " "'
    expect: |
      CapBnd: 0000000000000000
      NoNewPrivs: 1
  - name: the unit file is as it was
    run: |
      lab run 'sha256sum -c --status /root/ledger.sum && echo "unchanged" || echo "changed"'
    expect: unchanged
solution: |
  lab run "printf '%s\n' '[Service]' 'DynamicUser=yes' 'CapabilityBoundingSet=' 'NoNewPrivileges=yes' | systemctl edit --stdin ledger && systemctl restart ledger"
```

```task
id: ss-scratch
title: Keep a worker out of /etc
goal: |
  On the lab machine, `scratch.service` adds a line to `/var/lib/scratch/results` every second. On the way, it writes a note into `/etc`, and keeps a file in the `/tmp` every program shares. With a drop-in, make the whole file system read-only for it except `/var/lib/scratch`, and give it a `/tmp` of its own. Its results must keep growing.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' 'while :; do' '  date > /tmp/scratch.tmp' '  date > /etc/scratch.note 2>/dev/null' '  wc -l < /tmp/scratch.tmp >> /var/lib/scratch/results' '  sleep 1' 'done' > /usr/local/bin/scratch && chmod 755 /usr/local/bin/scratch && printf '%s\n' '[Unit]' 'Description=Scratch worker' '' '[Service]' 'ExecStartPre=/bin/mkdir -p /var/lib/scratch' 'ExecStart=/usr/local/bin/scratch' > /etc/systemd/system/scratch.service && sha256sum /etc/systemd/system/scratch.service > /root/scratch.sum && systemctl daemon-reload && systemctl start scratch" > /dev/null 2>&1
hints:
  - '`ProtectSystem=strict` makes every path read-only for the service, and `PrivateTmp=yes` gives it a `/tmp` of its own.'
  - 'Under `strict`, `/var/lib/scratch` needs to be made writable again: `ReadWritePaths=/var/lib/scratch`, or `StateDirectory=scratch`.'
  - '`printf ''%s\n'' ''[Service]'' ''ProtectSystem=strict'' ''ReadWritePaths=/var/lib/scratch'' ''PrivateTmp=yes'' | sudo systemctl edit --stdin scratch`, then `sudo systemctl restart scratch`.'
checks:
  - name: its results keep growing
    run: |
      lab run 'f=/var/lib/scratch/results; n=$(wc -l < $f); i=0; while [ $(wc -l < $f) -lt $((n+2)) ] && [ $i -lt 50 ]; do sleep 0.2; i=$((i+1)); done; if [ $(wc -l < $f) -ge $((n+2)) ]; then echo "results grow"; else echo "results stopped at $(wc -l < $f) lines, scratch is $(systemctl is-active scratch)"; fi'
    expect: results grow
  - name: only /var/lib/scratch is writable for it
    run: |
      lab run 'P=$(systemctl show -p MainPID --value scratch); i=0; while grep -q "^(" /proc/$P/comm 2>/dev/null && [ $i -lt 50 ]; do sleep 0.1; i=$((i+1)); done; for d in /etc /var/lib /usr/local /var/lib/scratch; do nsenter -t $P -m sh -c "touch $d/.probe 2>/dev/null && rm -f $d/.probe && echo $d writable || echo $d read-only"; done'
    expect: |
      /etc read-only
      /var/lib read-only
      /usr/local read-only
      /var/lib/scratch writable
  - name: its /tmp is its own
    run: |
      lab run 'rm -f /tmp/scratch.tmp; f=/var/lib/scratch/results; n=$(wc -l < $f); i=0; while [ $(wc -l < $f) -lt $((n+2)) ] && [ $i -lt 50 ]; do sleep 0.2; i=$((i+1)); done; if [ $(wc -l < $f) -lt $((n+2)) ]; then echo "results stopped"; elif [ -e /tmp/scratch.tmp ]; then echo "it writes the shared /tmp"; else echo "a /tmp of its own"; fi'
    expect: a /tmp of its own
  - name: the unit file is as it was
    run: |
      lab run 'sha256sum -c --status /root/scratch.sum && echo "unchanged" || echo "changed"'
    expect: unchanged
solution: |
  lab run "printf '%s\n' '[Service]' 'ProtectSystem=strict' 'ReadWritePaths=/var/lib/scratch' 'PrivateTmp=yes' | systemctl edit --stdin scratch && systemctl restart scratch"
```

```task
id: ss-score
title: Below 2.0
goal: |
  On the lab machine, `tally.service` counts the seconds into `/var/lib/tally/count`, and `systemd-analyze security tally.service` puts its exposure at 9.6. Bring it below 2.0 with a drop-in, leave `/etc/systemd/system/tally.service` as it is, and have the process that counts run with the new settings. It must keep counting.
setup: |
  lab stop
  lab run "printf '%s\n' '[Unit]' 'Description=Count the seconds' '' '[Service]' 'StateDirectory=tally' 'ExecStart=/bin/sh -c \"n=0; while :; do n=\$\$((n+1)); echo \$\$n > /var/lib/tally/count; sleep 1; done\"' > /etc/systemd/system/tally.service && sha256sum /etc/systemd/system/tally.service > /root/tally.sum && systemctl daemon-reload && systemctl start tally" > /dev/null 2>&1
hints:
  - 'The ten settings that confined `stamp` bring it to 3.3.'
  - '`systemd-analyze security --no-pager tally.service | awk ''$NF ~ /^[0-9]+\.[0-9]$/ { print $2, $NF }''` lists what is left and what each costs: `RestrictNamespaces=yes`, `ProtectKernelTunables=yes`, `PrivateUsers=yes`, `RestrictAddressFamilies=AF_UNIX` and the rest.'
  - '`sudo systemctl restart tally` after the drop-in, and `cat /var/lib/tally/count` twice, a second apart, to see it still counts.'
checks:
  - name: the exposure is below 2.0
    run: |
      lab run 'systemd-analyze security --no-pager tally.service' | awk '/Overall exposure/ { if ($(NF-2) < 2) print "below 2.0"; else print "exposure " $(NF-2) }'
    expect: below 2.0
  - name: it still counts
    run: |
      lab run 'f=/var/lib/tally/count; a=$(cat $f 2>/dev/null); i=0; while [ "$(cat $f 2>/dev/null)" = "$a" ] && [ $i -lt 25 ]; do sleep 0.2; i=$((i+1)); done; if [ "$(cat $f 2>/dev/null)" = "$a" ]; then echo "the count is stuck at $a, tally is $(systemctl is-active tally)"; else echo "counting"; fi'
    expect: counting
  - name: the process that counts started after its drop-ins
    run: |
      lab run 'P=$(systemctl show -p MainPID --value tally); if [ "$P" -eq 0 ]; then echo "tally is not running"; exit 0; fi; start=$(( $(date +%s) - $(ps -o etimes= -p $P) )); late=""; for f in $(systemctl show -p DropInPaths --value tally); do [ $(stat -c %Y $f) -gt $start ] && late="$late $f"; done; if [ -z "$late" ]; then echo "it runs with its drop-ins"; else echo "it started before$late"; fi'
    expect: it runs with its drop-ins
  - name: the unit file is as it was
    run: |
      lab run 'sha256sum -c --status /root/tally.sum && echo "unchanged" || echo "changed"'
    expect: unchanged
solution: |
  lab run "printf '%s\n' '[Service]' 'DynamicUser=yes' 'ProtectSystem=strict' 'ProtectHome=yes' 'PrivateTmp=yes' 'PrivateDevices=yes' 'PrivateNetwork=yes' 'NoNewPrivileges=yes' 'CapabilityBoundingSet=' 'SystemCallFilter=@system-service' 'SystemCallArchitectures=native' 'RestrictAddressFamilies=AF_UNIX' 'RestrictNamespaces=yes' 'PrivateUsers=yes' 'ProtectKernelTunables=yes' 'ProtectKernelModules=yes' 'ProtectKernelLogs=yes' 'ProtectControlGroups=yes' 'ProtectClock=yes' 'ProtectHostname=yes' 'ProtectProc=invisible' 'ProcSubset=pid' 'LockPersonality=yes' 'MemoryDenyWriteExecute=yes' 'RestrictRealtime=yes' 'RestrictSUIDSGID=yes' 'IPAddressDeny=any' 'UMask=0077' | systemctl edit --stdin --drop-in=sandbox tally && systemctl restart tally"
```
