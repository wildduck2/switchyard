---
id: a-container-by-hand
title: "A container by hand"
summary: "Put the module's parts together into a working container, with no runtime: a busybox root filesystem with a web server in it, a cgroup with limits, a network namespace wired to the node with a veth pair, and one script that starts the server in all of them at once, as PID 1, with its own root mount. Then look at it from the node and from inside, run commands in it the way docker exec does, see its limits hold, stop it, and find the same parts in the lab machine, a systemd-nspawn container."
minutes: 45
objectives:
  - Build a root filesystem with an init script in it, and a cgroup and a network namespace for it, wired to the node with a veth pair
  - Start a process in new namespaces, in a cgroup and in its own root mount, as PID 1, with `nsenter`, `unshare` and `pivot_root`, and reach its server from the node
  - Run a command in a running container with `nsenter`, in its cgroup as well as its namespaces, and see the container's limits hold
  - Stop a container's PID 1, say why `kill` alone does not, and find the same parts in a `systemd-nspawn` container
sources:
  - title: "pid_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
  - title: "cgroup_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html
  - title: "nsenter(1)"
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
  - title: "unshare(1)"
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: "veth(4)"
    url: https://man7.org/linux/man-pages/man4/veth.4.html
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
  - title: "systemd-nspawn(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-nspawn.1.html
resources:
  - title: "runc"
    url: https://github.com/opencontainers/runc
    kind: tool
    note: "The runtime under Docker and containerd: it makes the namespaces, the cgroup, the pivoted root, the capabilities and the seccomp filter of this lesson from one config file."
  - title: "OCI runtime specification: configuration"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config.md
    kind: reference
    note: "The config.json a runtime reads, field by field: root, mounts, namespaces, cgroup limits, capabilities and seccomp."
  - title: "Linux containers in 500 lines of code, by Lizzie Dixon"
    url: https://blog.lizzie.io/linux-containers-in-500-loc.html
    kind: article
    note: "A container runtime in C, from the same kernel parts, with the reasons behind each one."
---

## What a container is made of

Each lesson of this module took one kernel feature on its own. A **container** is a process started in all of them at once: namespaces decide what it sees, a cgroup what it may use, capabilities and seccomp what it may do, and a root filesystem which files it has. There is no container object in the kernel. A runtime such as `runc` or `systemd-nspawn` is a program that asks for those parts, in the right order, and then starts the container's first process.

This lesson does the runtime's work by hand. The container, the **box**, runs busybox's web server, `httpd`, in a root filesystem of its own, and the node reaches it over a network of its own:

```figure container-parts
The container built by hand in this lesson, as the kernel parts it is made of. In the middle, httpd: PID 1 inside the box, and an ordinary process with an ordinary PID on the node. On the left, what it sees, its namespaces: mnt, its own root mount, the rootfs folder, made the root with pivot_root; pid, in which it is PID 1 and sees only its own processes; uts, its own hostname, box; net, with lo and veth-box at 10.99.0.2; ipc, its own message queues and shared memory; and cgroup, in which its cgroup looks like the root. User and time are not new: they are shared with the node, so the box's root is the node's root. On the right, what it may use: the cgroup /sys/fs/cgroup/box, with memory.max 64M, memory.swap.max 0 and pids.max 32, past which the kernel kills or refuses. Under it, what it may do: capabilities, seccomp and no_new_privs, which a runtime uses to take most of the 41 capabilities away, filter system calls and stop privilege being gained; the box by hand keeps them all. Along the bottom, the node and its one kernel: veth-host, 10.99.0.1, is the other end of the box's veth-box, so curl http://10.99.0.2/ on the node reaches httpd.
```

The order matters, and the sections below follow it: the files first, then the cgroup and the network, which exist before any process does, and last the one script that starts the process in all of them.

## A root filesystem with a server in it

The box's files are a folder, `box`, built from busybox as in the lesson before this one, with a few more folders: `proc`, `dev` and `sys/fs/cgroup` to mount things on, and `www` for the web pages:

```console runnable
$ mkdir -p box/bin box/proc box/dev box/sys/fs/cgroup box/www
$ cp /usr/bin/busybox box/bin/ && sudo chroot box /bin/busybox --install -s /bin
$ echo 'hello from the box' > box/www/index.html
```

The box's first process is a script, `/init`. It sets up what only a process inside the box can, and then becomes the server:

```sh runnable
cat > box/init <<'EOF'
#!/bin/sh
# init: the box's first process, PID 1 inside it
mount -t proc proc /proc
mount -t cgroup2 cgroup2 /sys/fs/cgroup
mount -t tmpfs -o mode=755 dev /dev
mknod -m 666 /dev/null c 1 3
mknod -m 666 /dev/zero c 1 5
hostname box
exec httpd -f -h /www -p 80
EOF
```

Line by line:

- **`mount -t proc proc /proc`**: a `/proc` for the box's PID namespace, so `ps` in the box lists the box's processes and nothing else.
- **`mount -t cgroup2 cgroup2 /sys/fs/cgroup`**: the cgroup filesystem. In a cgroup namespace, its top is the box's own cgroup, so the box reads its limits as `/sys/fs/cgroup/memory.max`.
- **`mount -t tmpfs -o mode=755 dev /dev`**: an empty `/dev` in memory. A host's `/dev` has every disk and terminal in it; the box gets only what `mknod` makes.
- **`mknod -m 666 /dev/null c 1 3`**: a **device file**, a name for a driver in the kernel. `c` is a character device, and `1 3` its **major** and **minor** numbers, which pick the driver: the node's own `/dev/null` and `/dev/zero` show theirs, below.
- **`hostname box`**: the box's own hostname, in its own UTS namespace.
- **`exec httpd -f -h /www -p 80`**: busybox's web server, in the foreground (`-f`), serving `/www` (`-h`) on port 80 (`-p`). `exec` replaces the shell, so `httpd` is the box's first process from then on, not a child of it.

```console runnable
$ chmod 755 box/init && ls box
bin  dev  init  proc  sys  www
$ ls -l /dev/null /dev/zero
crw-rw-rw- 1 root root 1, 3 Oct 29 16:43 /dev/null
crw-rw-rw- 1 root root 1, 5 Oct 29 16:43 /dev/zero
```

`ls -l` prints a device file's major and minor numbers where a file's size would be, `1, 3` and `1, 5`, and its type is the first letter, `c`.

## A cgroup to hold it

The box's cgroup, as in the cgroups lesson: the node's top cgroup hands the memory and pids controllers down, so a new group below it has their files:

```console runnable
$ cat /sys/fs/cgroup/cgroup.subtree_control
cpuset cpu io memory hugetlb pids rdma
$ sudo mkdir /sys/fs/cgroup/box
$ echo 64M | sudo tee /sys/fs/cgroup/box/memory.max
64M
$ echo 0 | sudo tee /sys/fs/cgroup/box/memory.swap.max
0
$ echo 32 | sudo tee /sys/fs/cgroup/box/pids.max
32
```

The box may use 64 MiB of memory and no swap, and have 32 processes at once. No process is in the group yet; the start script moves itself in.

## A network namespace and a veth pair

A network namespace starts with nothing but `lo`, down. **`ip netns add box`** makes one with a name, and keeps it alive with no process in it, by a bind mount of it at `/run/netns/box`:

```text
ip netns add NAME - create a new named network namespace

       If  NAME  is  available  in /run/netns this command creates a new
       network namespace and assigns NAME.
```

A **veth** pair joins two namespaces. veth(4):

```text
veth devices are always created in interconnected pairs.
...
Packets  transmitted  on one device in the pair are immediately received
on the other device.  When either device is down, the link state of  the
pair is down.
```

It is a cable with an interface at each end. `ip link add` makes both, and **`peer name veth-box netns box`** puts the second straight into the box's namespace. `ip -n box`, short for `ip netns exec box ip`, runs `ip` in it:

```console runnable
$ sudo ip netns add box
$ sudo ip link add veth-host type veth peer name veth-box netns box
$ sudo ip addr add 10.99.0.1/24 dev veth-host && sudo ip link set veth-host up
$ sudo ip -n box addr add 10.99.0.2/24 dev veth-box && sudo ip -n box link set veth-box up && sudo ip -n box link set lo up
$ ip -br -4 addr show veth-host
veth-host@if11   UP             10.99.0.1/24
$ sudo ip -n box -br -4 addr show up
lo               UNKNOWN        127.0.0.1/8
veth-box@if576   UP             10.99.0.2/24
```

`-br` prints one line an interface, and `-4` only IPv4 addresses; `show up` leaves out the interfaces that are down. The node's end has `10.99.0.1`, the box's `10.99.0.2`, and the `/24` on each gives both a route to `10.99.0.0/24` through their end of the cable. After `@if` is the index of the other end, which is an interface in the other namespace.

## start.sh: one process, every namespace

The script that starts the box. It runs as root, from the folder `box` is in:

```sh runnable
cat > start.sh <<'EOF'
# start.sh: start the box, as root: its cgroup, its namespaces, its root
echo $$ > /sys/fs/cgroup/box/cgroup.procs
exec nsenter --net=/run/netns/box unshare --mount --uts --ipc --pid --fork --cgroup \
    sh -c 'mount --bind box box && cd box && pivot_root . . && umount -l . && exec /init'
EOF
```

Three steps, in one process that `exec` hands on from program to program:

1. **`echo $$ > .../box/cgroup.procs`**: the script moves itself into the box's cgroup. Everything it starts from then on starts there, because a child begins in its parent's cgroup. It comes first for a second reason, in cgroup_namespaces(7):

   ```text
   When a process creates a new cgroup namespace using  clone(2)  or  unshare(2)
   with  the  CLONE_NEWCGROUP  flag, its current cgroups directories become
   the cgroup root directories of the new namespace.
   ```

   The process is in `box` when `unshare --cgroup` runs, so `box` is the top of the box's cgroup namespace.
2. **`nsenter --net=/run/netns/box`**: joins the network namespace made above, by its file. Then **`unshare`** makes the other five new: mount, UTS, IPC, PID and cgroup. `--fork` makes the command its child, the first process of the new PID namespace and so PID 1, as in the first lesson of this module.
3. **`sh -c '...'`**: the pivot from the lesson before this one, in the new mount namespace: `box` becomes the root mount, the old root is unmounted, and `exec /init` runs the script, which `exec`s `httpd`.

Start it in the background, and wait for `httpd` to appear. `pgrep -x httpd` prints its PID on the node once there is one:

```console runnable
$ sudo sh start.sh > start.log 2>&1 &
[1] 458857
$ until P=$(pgrep -x httpd); do sleep 0.1; done; echo $P
458865
```

## The box, from the node

From the node, the box is a process like any other, with a PID of the node's:

```console runnable
$ ps -o pid,user,args -p $P
    PID USER     COMMAND
 458865 root     httpd -f -h /www -p 80
$ cat /proc/$P/cgroup
0::/box
$ sudo lsns -p $P
        NS TYPE   NPROCS    PID USER COMMAND
4026531837 user       14      1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533915 time       14      1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533919 net         2 458864 root unshare --mount --uts --ipc --pid --fork --cgroup sh -c mount --bind box box && cd box && pivot_root . . && umount -l . &&
4026534049 mnt         2 458864 root unshare --mount --uts --ipc --pid --fork --cgroup sh -c mount --bind box box && cd box && pivot_root . . && umount -l . &&
4026534050 uts         2 458864 root unshare --mount --uts --ipc --pid --fork --cgroup sh -c mount --bind box box && cd box && pivot_root . . && umount -l . &&
4026534051 ipc         2 458864 root unshare --mount --uts --ipc --pid --fork --cgroup sh -c mount --bind box box && cd box && pivot_root . . && umount -l . &&
4026534052 pid         1 458865 root └─httpd -f -h /www -p 80
4026534053 cgroup      2 458864 root unshare --mount --uts --ipc --pid --fork --cgroup sh -c mount --bind box box && cd box && pivot_root . . && umount -l . &&
```

`httpd` runs as root, in the cgroup `/box`. `lsns` lists its eight namespaces; the PID column is the lowest PID in each namespace, NPROCS how many processes are in it, and COMMAND is cut at the terminal's width:

- **net, mnt, uts, ipc, cgroup**: new, with two processes in each, `unshare` and `httpd`. `unshare --fork` stays behind outside the PID namespace, waiting for its child, like a runtime's monitor process.
- **pid**: new, with `httpd` alone in it.
- **user, time**: the node's own, with PID 1 of the node in them. The box's root is the node's root, as the figure shows.

The node reaches the server through `veth-host`:

```console runnable
$ curl -s http://10.99.0.2/
hello from the box
```

## The box, from inside

**`nsenter -t PID -a`** runs a program in every namespace of process PID. nsenter(1):

```text
-a, --all
    Enter all namespaces of the target process by the default
    /proc/[pid]/ns/* namespace paths.
```

In the box's mount namespace, paths are the box's: `/bin/hostname` is busybox in `box/bin`, and the node's programs are not there at all.

```console runnable
$ sudo nsenter -t $P -a /bin/hostname
box
$ sudo nsenter -t $P -a /bin/ps
PID   USER     COMMAND
    1 0        httpd -f -h /www -p 80
   13 0        /bin/ps
$ sudo nsenter -t $P -a /bin/ls /
bin   dev   init  proc  sys   www
$ sudo nsenter -t $P -a /bin/awk '{print $5}' /proc/self/mountinfo
/
/proc
/sys/fs/cgroup
/dev
```

- **`hostname`**: `box`, where the node's is `node1`.
- **`ps`**: two processes, `httpd` as PID 1 and `ps` itself. The USER column is a number because the box has no `/etc/passwd` to turn 0 into `root`.
- **`ls /`**: the folder `box`, as `/`.
- **mountinfo**: four mounts, the root and the three that `/init` made. The node's mounts are not in the box's namespace at all.

The limits and the network, from inside:

```console runnable
$ sudo nsenter -t $P -a /bin/cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max
67108864
32
$ sudo nsenter -t $P -a /bin/ping -c 1 -W 1 10.99.0.1
PING 10.99.0.1 (10.99.0.1): 56 data bytes
64 bytes from 10.99.0.1: seq=0 ttl=64 time=0.138 ms

--- 10.99.0.1 ping statistics ---
1 packets transmitted, 1 packets received, 0% packet loss
round-trip min/avg/max = 0.138/0.138/0.138 ms
$ sudo nsenter -t $P --net ip -br -4 addr
lo               UNKNOWN        127.0.0.1/8
veth-box@if576   UP             10.99.0.2/24
```

`memory.max` reads in bytes: 64 MiB is 67108864. The box reaches the node at the other end of the cable. The last command enters only the network namespace, with `--net` in place of `-a`: the files are still the node's, so `ip` is the node's `ip`, with `-br`, run on the box's network. The box has `lo` and `veth-box`, and none of the node's interfaces.

What the box may do:

```console runnable
$ sudo nsenter -t $P -a /bin/grep -E 'CapEff|NoNewPrivs|Seccomp:' /proc/1/status
CapEff:	000001ffffffffff
NoNewPrivs:	0
Seccomp:	0
```

All 41 capabilities, no `no_new_privs` and no seccomp filter. Root in the box is root on the node, with nothing taken away: it could load a kernel module, or make a device file for the node's disk and mount it. A runtime does more here. It drops most capabilities from the bounding set, sets `no_new_privs` and installs a seccomp filter before `/init` starts, as the lessons on capabilities and seccomp showed one at a time.

## Running a command in the box: nsenter is not docker exec

`nsenter` joins namespaces, and a cgroup is not a namespace:

```console runnable
$ sudo nsenter -t $P -a /bin/cat /proc/self/cgroup
0::/../init
$ sudo sh -c "echo \$\$ > /sys/fs/cgroup/box/cgroup.procs && exec nsenter -t $P -a /bin/cat /proc/self/cgroup"
0::/
```

The first `cat` is in the box's namespaces but still in the cgroup `sudo` ran in, the node's `/init`. Seen from the box's cgroup namespace, whose top is `/box`, that is `/../init`: outside the box, and outside its limits. The second joins the box's cgroup first, as `start.sh` did, and is at `/` of the box's cgroup namespace, `/box` on the node. `docker exec` does both: the namespaces and the cgroup.

In the cgroup, the box's limits hold. `tail /dev/zero` reads an endless stream with no newline in it, and keeps it all in memory, looking for the last line:

```console runnable
$ sudo sh -c "echo \$\$ > /sys/fs/cgroup/box/cgroup.procs && exec nsenter -t $P -a /bin/tail /dev/zero"; echo "status $?"
Killed                     sudo sh -c "echo \$\$ > /sys/fs/cgroup/box/cgroup.procs && exec nsenter -t $P -a /bin/tail /dev/zero"
status 137
$ grep oom_kill /sys/fs/cgroup/box/memory.events
oom_kill 1
```

At 64 MiB, the kernel's out-of-memory killer ends it with `SIGKILL`, 128 + 9 = 137, and `memory.events` counts the kill. Started with plain `nsenter`, outside the cgroup, it would have grown until the node ran out of memory.

The process limit, with 40 `sleep`s started at once:

```console runnable
$ sudo sh -c "echo \$\$ > /sys/fs/cgroup/box/cgroup.procs && exec nsenter -t $P -a /bin/sh -c 'for i in \$(seq 40); do sleep 2 & done; wait'"
/bin/sh: can't fork: Resource temporarily unavailable
$ cat /sys/fs/cgroup/box/pids.events
max 1
```

`fork` fails with `EAGAIN` once the box has 32 processes, which busybox's shell reports as `can't fork`, and `pids.events` counts the refusals. The `sleep`s already started end on their own; their parent is gone, so the kernel hands them to the box's PID 1, and `httpd`, which ignores `SIGCHLD`, has them cleaned up as they end.

## Stopping it

A plain `kill` sends `SIGTERM`:

```console runnable
$ sudo kill $P; sleep 0.5; ps -o pid,args -p $P
    PID COMMAND
 458865 httpd -f -h /www -p 80
$ grep -E 'SigIgn|SigCgt' /proc/$P/status
SigIgn:	0000000000010000
SigCgt:	0000000000000001
```

`httpd` is still there, though root sent the signal. pid_namespaces(7):

```text
Likewise,  a  process in an ancestor namespace can--subject to the usual
permission checks described  in  kill(2)--send  signals  to  the  "init"
process  of  a child PID namespace only if the "init" process has estab-
lished a handler for that signal.  (Within the  handler,  the  siginfo_t
si_pid  field  described  in  sigaction(2)  will  be  zero.)  SIGKILL or
SIGSTOP are treated exceptionally: these signals are forcibly  delivered
when  sent from an ancestor PID namespace.
```

`SigCgt` is the mask of signals a process has a handler for, and `SigIgn` the ones it ignores: bit *n* − 1 is signal *n*. `httpd` catches only signal 1, `SIGHUP`, and ignores 17, `SIGCHLD`. It has no handler for `SIGTERM`, 15, so the kernel drops it. That is why `docker stop` on a container whose first process never sets one waits its full ten seconds before it sends `SIGKILL`. `SIGKILL` gets through:

```console runnable
$ sudo kill -KILL $P; sleep 0.5; cat /sys/fs/cgroup/box/cgroup.events
[1]+  Killed                     sudo sh start.sh > start.log 2>&1
populated 0
frozen 0
```

The background job ends with it, and the cgroup is empty, `populated 0`. When a PID namespace's PID 1 ends, the kernel kills every other process in the namespace with `SIGKILL`, so nothing of the box outlives its first process. The namespaces with no process left go too, except the network namespace, which the bind mount at `/run/netns/box` still holds, with `veth-box` in it. Deleting one end of a veth pair deletes both:

```console runnable
$ sudo ip link del veth-host && sudo ip netns del box && sudo rmdir /sys/fs/cgroup/box
$ ls box
bin  dev  init  proc  sys  www
```

The files stay, as a stopped container's do, ready for the next `sudo sh start.sh` once the cgroup and the network are made again.

## A runtime does the same: the lab machine

The lab machine is a container too, started by **`systemd-nspawn`**. `lab run` starts it if it is not running:

```console runnable
$ lab run true
$ tr '\0' '\n' < /proc/$(pgrep -x systemd-nspawn)/cmdline
systemd-nspawn
--quiet
--boot
--machine=lab1
--directory=/run/lab/root
--network-veth
--bind=/home/learner/lab
--register=no
--keep-unit
--console=read-only
--link-journal=no
--capability=CAP_SYSLOG
```

`/proc/PID/cmdline` holds a process's arguments, each ended by a NUL byte; `tr` turns those into newlines. Most of the options are this lesson's steps:

- **`--directory=/run/lab/root`**: the root filesystem, which `systemd-nspawn` pivots into in a new mount namespace.
- **`--boot`**: run the root filesystem's own init, systemd, as PID 1.
- **`--network-veth`**: a veth pair, `ve-lab1` on the node and `host0` in the container, in a network namespace of its own.
- **`--bind=/home/learner/lab`**: the node's `~/lab`, bind mounted at the same path inside.
- **`--capability=CAP_SYSLOG`**: one capability more than its default set.
- **`--register=no`** and **`--keep-unit`**: do not tell systemd on the host about it, and stay in the cgroup it was started in.

What it gave the lab machine's PID 1, systemd, the oldest process named `systemd` on the node:

```console runnable
$ L=$(pgrep -xo systemd); sudo lsns -p $L
        NS TYPE   NPROCS    PID USER COMMAND
4026531837 user       17      1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533915 time       17      1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533919 net         6 459511 root /usr/lib/systemd/systemd
4026533920 mnt         4 459511 root /usr/lib/systemd/systemd
4026533921 uts         5 459511 root /usr/lib/systemd/systemd
4026533922 ipc         6 459511 root /usr/lib/systemd/systemd
4026533923 pid         6 459511 root /usr/lib/systemd/systemd
4026534053 cgroup      6 459511 root /usr/lib/systemd/systemd
$ grep -E '^(CapEff|NoNewPrivs|Seccomp|Seccomp_filters):' /proc/$L/status
CapEff:	00000004fdecbfff
NoNewPrivs:	0
Seccomp:	2
Seccomp_filters:	4
$ capsh --decode=$(awk '/^CapBnd/ {print $2}' /proc/$L/status) | tr ',' '\n' | wc -l
28
$ cat /proc/$L/cgroup
0::/lab/payload/init.scope
$ ip -br link show type veth
eth0@if77        UP             f2:6f:74:c2:30:c5 <BROADCAST,MULTICAST,UP,LOWER_UP>
ve-lab1@if11     UP             92:73:a0:19:ae:f9 <BROADCAST,MULTICAST,UP,LOWER_UP>
```

- **lsns**: the same six new namespaces as the box, and the node's user and time namespaces. The cgroup namespace has the number the box's had: that one ended with the box, and the kernel gave its number to the next.
- **CapEff, and the bounding set**: 28 capabilities of the 41. systemd-nspawn(1) lists 26 it always keeps, adds `CAP_NET_ADMIN` for a container with a network of its own, and `--capability` added `CAP_SYSLOG`; `CAP_SYS_MODULE`, to load kernel modules, is not among them.
- **Seccomp 2**: a filter, in fact four stacked. systemd-nspawn(1) says it is an allowlist: "systemd-nspawn always implements a system call allow list (as opposed to a deny list!)".
- **cgroup**: `/lab/payload/init.scope`, a cgroup tree of its own.
- **veth**: `ve-lab1`, the node's end of the lab machine's cable, and `eth0`: the node's own interface is a veth too, because the node is itself a container, in Docker.

`machinectl`, the tool for nspawn containers, asks `systemd-machined` on the host, and the node has no systemd:

```console runnable
$ machinectl list
System has not been booted with systemd as init system (PID 1). Can't operate.
Failed to connect to system scope bus via local transport: Host is down
$ lab stop
```

On a host that boots with systemd, `machinectl list` lists every registered nspawn container, and `machinectl shell NAME` opens a shell in one. The Docker course builds the same parts again, from an image, in its *Under the hood* module, in the lesson *A container from scratch*.

## Mistakes

**Joining the cgroup after `unshare --cgroup`.** The namespace's top is the cgroup the process was in when it was made, the node's `/init`. In the box, `/proc/self/cgroup` then reads `0::/../box`, and the `cgroup2` it mounts at `/sys/fs/cgroup` is `/init`'s, with `memory.max` of `max`. Write to `cgroup.procs` first.

**Treating `nsenter -t PID -a` as `docker exec`.** It joins the namespaces only. A command run that way is outside the container's memory and process limits: join the cgroup as well.

**Stopping a container with `kill PID`.** The container's PID 1 gets only the signals it has a handler for, root sending or not. Send `SIGKILL`, or give PID 1 a handler: a real init, such as the one `docker run --init` adds, has one.

**Forgetting `lo` in a new network namespace.** It starts down, and nothing in the box reaches `127.0.0.1` until `ip link set lo up`.

**Deleting the network namespace before the veth.** `ip netns del` drops the name at once, and the kernel takes the namespace and `veth-box` apart a moment later, so `veth-host` can still be there right after. Delete the veth first, which removes both ends at once.

## Check yourself

```quiz
id: bh-order
question: "`start.sh` moves itself into `/sys/fs/cgroup/box` before `unshare --cgroup`. What goes wrong if it moves itself in after?"
options:
  - text: "The cgroup namespace's top is the cgroup the process was in when it was made, the node's `/init`, so the box sees itself at `/../box` and mounts `/init`'s cgroup, not its own"
    correct: true
  - "Nothing: the limits apply either way, and so does the view"
  - "`unshare` refuses to make a cgroup namespace for a process outside `/sys/fs/cgroup`"
  - "The process cannot write to `cgroup.procs` from a new mount namespace"
explain: "cgroup_namespaces(7): the process's current cgroups become the root directories of the new namespace. The limits would still apply once it moved; the box's view of them would not be its own."
```

```quiz
id: bh-signal
question: "`sudo kill $P`, with `$P` the box's `httpd`, leaves it running. Why?"
options:
  - text: "A PID namespace's PID 1 gets a signal from outside only if it has a handler for it, and `httpd` has none for `SIGTERM`; `SIGKILL` and `SIGSTOP` are forced"
    correct: true
  - "`sudo` does not pass signals on to other namespaces"
  - "`httpd` runs as a different root, in a user namespace of its own"
  - "The node's `kill` cannot see PIDs in another PID namespace"
explain: "The rule protects a namespace's init from stray signals, even root's; `SigCgt` in `/proc/PID/status` shows which signals a process catches."
```

```quiz
id: bh-nsenter
question: "`sudo nsenter -t $P -a /bin/sh` opens a shell in the box. Which memory limit applies to what that shell runs?"
options:
  - text: "None of the box's: `nsenter` joins namespaces, not cgroups, so the shell is in the cgroup `sudo` ran in, on the node"
    correct: true
  - "The box's `memory.max`, because the shell is in the box's cgroup namespace"
  - "The box's `memory.max`, because it reads `/sys/fs/cgroup/memory.max` in the box"
  - "No limit at all, ever, because the shell's parent is outside the box"
explain: "A cgroup namespace changes how cgroup paths look, not which cgroup a process is in. Write the shell's PID to the box's `cgroup.procs` first, as `docker exec` does."
```

```quiz
id: bh-veth
question: "On the node, `curl http://10.99.0.2/` reaches the box's `httpd`. Which way does the request go?"
options:
  - text: "Out of `veth-host`, the node's route to `10.99.0.0/24`, and in at `veth-box`, its other end, in the box's network namespace"
    correct: true
  - "Through `lo`, because the box runs on the same kernel"
  - "Out of `eth0` to the Docker network, and back in to the box"
  - "Through `/run/netns/box`, the file that names the namespace"
explain: "A veth pair is two interfaces joined like a cable; `peer name veth-box netns box` put one end in the box's namespace."
```

```quiz
id: bh-end
question: "The box's PID 1 ends. What happens to the other processes in its PID namespace?"
options:
  - text: "The kernel kills them all with `SIGKILL`, and no new process can enter the namespace"
    correct: true
  - "They are handed to the node's PID 1, and go on running"
  - "The oldest of them becomes the new PID 1"
  - "They are stopped, and go on when PID 1 is started again"
explain: "pid_namespaces(7): if the init process of a PID namespace terminates, the kernel terminates all of the processes in the namespace via SIGKILL."
```

```command
id: bh-ps-cmd
question: "Run the box's `/bin/ps` in every namespace of the process with PID 4242, as root."
accept:
  - "sudo nsenter -t 4242 -a /bin/ps"
  - "sudo nsenter --target 4242 --all /bin/ps"
  - "sudo nsenter -a -t 4242 /bin/ps"
pattern: '^sudo nsenter ((-t ?|--target[ =])4242 (-a|--all)|(-a|--all) (-t ?|--target[ =])4242) /bin/ps$'
explain: "`-t` names the process, `-a` enters all its namespaces, and `/bin/ps` is then looked up in its mount namespace, the box's files."
```

## Practice

```task
id: bh-wire
title: Wire a network namespace to the node
goal: |
  Make a network namespace named `crate`, and join it to the node with a veth pair: the node's end is `veth-crate`, with `10.98.0.1/24`, and the end in `crate` is `eth0`, with `10.98.0.2/24`. Both ends are up, and so is `lo` in `crate`.
setup: |
  sudo ip link del veth-crate 2>/dev/null; sudo ip netns del crate 2>/dev/null; true
hints:
  - '`sudo ip netns add crate` makes the namespace; `ip link add A type veth peer name B netns crate` makes a pair with B in it.'
  - 'The node already has an `eth0`, but a peer made in `crate` is named there, so `eth0` is free.'
  - '`sudo ip -n crate ...` runs `ip` in the namespace, for its addresses and its `link set ... up`.'
checks:
  - name: eth0 in crate has 10.98.0.2/24
    run: |
      [ -e /run/netns/crate ] || { echo "no namespace crate"; exit; }; sudo ip -n crate -o -4 addr show dev eth0 2>&1 | awk '{print $2, $4}'
    expect: eth0 10.98.0.2/24
  - name: veth-crate on the node has 10.98.0.1/24, and reaches crate
    run: |
      a=$(ip -o -4 addr show dev veth-crate 2>&1 | awk '{print $2, $4}'); ping -c 1 -W 1 10.98.0.2 > /dev/null 2>&1 && echo "$a, reaches crate" || echo "$a, no answer from 10.98.0.2"
    expect: veth-crate 10.98.0.1/24, reaches crate
  - name: crate reaches the node, and itself on lo
    run: |
      [ -e /run/netns/crate ] || { echo "no namespace crate"; exit; }
      sudo ip netns exec crate sh -c 'ping -c 1 -W 1 10.98.0.1 > /dev/null 2>&1 && echo node || echo "no node"; ping -c 1 -W 1 127.0.0.1 > /dev/null 2>&1 && echo lo || echo "no lo"' | paste -sd ' '
    expect: node lo
solution: |
  sudo ip netns add crate && sudo ip link add veth-crate type veth peer name eth0 netns crate && sudo ip addr add 10.98.0.1/24 dev veth-crate && sudo ip link set veth-crate up && sudo ip -n crate addr add 10.98.0.2/24 dev eth0 && sudo ip -n crate link set eth0 up && sudo ip -n crate link set lo up
```

```task
id: bh-start
title: A start script
goal: |
  `~/lab/isolation-from-scratch/a-container-by-hand/rootfs` is a busybox root filesystem whose `/init` is a script. Write `start.sh` in the same folder, which, run as `sudo sh start.sh` from that folder, starts `rootfs/init` the way this lesson started the box, and waits for it to end: in the cgroup `/sys/fs/cgroup/crate`, which has a 32 MiB memory limit; in new mount, UTS, IPC, network, PID and cgroup namespaces, as PID 1; and with `rootfs` as its root mount and the old root unmounted. The checks replace `/init` with scripts of their own.
setup: |
  d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; mkdir -p $d; rm -f $d/start.sh; sudo rm -rf --one-file-system $d/rootfs
  mkdir -p $d/rootfs/bin $d/rootfs/proc $d/rootfs/sys/fs/cgroup; cp /usr/bin/busybox $d/rootfs/bin/; sudo chroot $d/rootfs /bin/busybox --install -s /bin
  printf '%s\n' '#!/bin/sh' 'mount -t proc proc /proc' 'hostname crate' 'echo "PID $$ on $(hostname)"' 'umount /proc' > $d/rootfs/init; chmod 755 $d/rootfs/init
  sudo mkdir -p /sys/fs/cgroup/crate; echo 32M | sudo tee /sys/fs/cgroup/crate/memory.max > /dev/null
hints:
  - 'The order is this lesson''s: `echo $$` into the cgroup first, then `unshare` with a flag for each namespace and `--fork`, then the pivot.'
  - 'With `--net`, `unshare` makes a new network namespace, with only `lo` in it, where the lesson joined a prepared one with `nsenter --net`.'
  - '`sh -c ''mount --bind rootfs rootfs && cd rootfs && pivot_root . . && umount -l . && exec /init''` is the last step.'
checks:
  - name: init runs as PID 1, in the crate cgroup, with its limit
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/start.sh ] || { echo "no start.sh"; exit; }
      printf '%s\n' '#!/bin/sh' 'mount -t proc proc /proc' 'mount -t cgroup2 cgroup2 /sys/fs/cgroup' 'echo "PID $$"' 'cat /proc/self/cgroup /sys/fs/cgroup/memory.max' 'umount /sys/fs/cgroup /proc' > $d/rootfs/init; chmod 755 $d/rootfs/init
      cd $d && timeout 20 sudo sh start.sh 2>&1 | paste -sd ' '
    expect: PID 1 0::/ 33554432
  - name: every namespace but user and time is new
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/start.sh ] || { echo "no start.sh"; exit; }
      printf '%s\n' '#!/bin/sh' 'mount -t proc proc /proc' 'for t in mnt uts ipc net pid cgroup; do echo $t $(readlink /proc/self/ns/$t); done' 'umount /proc' > $d/rootfs/init; chmod 755 $d/rootfs/init
      cd $d && timeout 20 sudo sh start.sh 2>&1 | while read t n; do [ "$n" = "$(readlink /proc/self/ns/$t)" ] && echo "$t shared" || echo "$t new"; done | paste -sd ' '
    expect: mnt new uts new ipc new net new pid new cgroup new
  - name: rootfs is the root mount, and the old root is gone
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/start.sh ] || { echo "no start.sh"; exit; }
      printf '%s\n' '#!/bin/sh' 'mount -t proc proc /proc' 'awk "{print \$5}" /proc/self/mountinfo' 'umount /proc' > $d/rootfs/init; chmod 755 $d/rootfs/init
      cd $d && timeout 20 sudo sh start.sh 2>&1 | paste -sd ' '
    expect: / /proc
  - name: nothing is left behind on the node
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/start.sh ] || { echo "no start.sh"; exit; }
      printf '%s\n' '#!/bin/sh' 'true' > $d/rootfs/init; chmod 755 $d/rootfs/init; (cd $d && timeout 20 sudo sh start.sh > /dev/null 2>&1)
      n=$(awk -v r=$d/rootfs '$5 == r || index($5, r "/") == 1' /proc/self/mountinfo | wc -l); p=$(wc -l < /sys/fs/cgroup/crate/cgroup.procs); echo "$n mounts, $p processes"
    expect: 0 mounts, 0 processes
solution: |
  printf '%s\n' 'echo $$ > /sys/fs/cgroup/crate/cgroup.procs' 'exec unshare --mount --uts --ipc --net --pid --fork --cgroup sh -c '"'"'mount --bind rootfs rootfs && cd rootfs && pivot_root . . && umount -l . && exec /init'"'" > ~/lab/isolation-from-scratch/a-container-by-hand/start.sh
```

```task
id: bh-exec
title: An exec script
goal: |
  A container is running: its files are in `~/lab/isolation-from-scratch/a-container-by-hand/pod`, its PID 1 is `httpd`, and its cgroup is `/sys/fs/cgroup/pod`. Write `exec.sh` in that folder, this lesson's `docker exec`: run as `sudo sh exec.sh PID COMMAND...`, it runs COMMAND, with its arguments, in every namespace of process PID and in the cgroup PID is in, which it reads from `/proc/PID/cgroup`.
setup: |
  d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; mkdir -p $d; rm -f $d/exec.sh
  c=/sys/fs/cgroup/pod; if [ -d $c ]; then echo 1 | sudo tee $c/cgroup.kill > /dev/null; i=0; while grep -q 'populated 1' $c/cgroup.events && [ $i -lt 100 ]; do sleep 0.1; i=$((i+1)); done; sudo rmdir $c; fi
  sudo rm -rf --one-file-system $d/pod; mkdir -p $d/pod/bin $d/pod/proc $d/pod/www; cp /usr/bin/busybox $d/pod/bin/; sudo chroot $d/pod /bin/busybox --install -s /bin
  printf '%s\n' '#!/bin/sh' 'mount -t proc proc /proc' 'hostname pod' 'exec httpd -f -h /www -p 80' > $d/pod/init; chmod 755 $d/pod/init
  sudo mkdir $c; echo 16 | sudo tee $c/pids.max > /dev/null
  cd $d; sudo setsid sh -c 'echo $$ > /sys/fs/cgroup/pod/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork --cgroup sh -c "mount --bind pod pod && cd pod && pivot_root . . && umount -l . && exec /init"' < /dev/null > /dev/null 2>&1 &
  i=0; until grep -qx httpd /dev/null $(sed 's|.*|/proc/&/comm|' $c/cgroup.procs) 2>/dev/null || [ $i -ge 100 ]; do sleep 0.1; i=$((i+1)); done
hints:
  - '`cat /sys/fs/cgroup/pod/cgroup.procs` lists the pod''s processes on the node: `unshare`, and `httpd`, whose PID is the one to give `exec.sh`.'
  - '`P=$1; shift` keeps the PID and leaves the command in `"$@"`.'
  - 'The third field of `/proc/PID/cgroup`, `cut -d: -f3`, is the cgroup''s path under `/sys/fs/cgroup`.'
  - 'Write `$$` to that cgroup''s `cgroup.procs`, then `exec nsenter -t $P -a "$@"`.'
checks:
  - name: the command runs in the pod's namespaces
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/exec.sh ] || { echo "no exec.sh"; exit; }; P=$(for p in $(cat /sys/fs/cgroup/pod/cgroup.procs); do [ "$(cat /proc/$p/comm 2>/dev/null)" = httpd ] && echo $p; done)
      sudo sh $d/exec.sh $P /bin/sh -c 'for t in mnt uts ipc net pid cgroup; do echo $t $(readlink /proc/self/ns/$t); done' 2>&1 | while read t n; do [ "$n" = "$(sudo readlink /proc/$P/ns/$t)" ] && echo "$t same" || echo "$t different"; done | paste -sd ' '
    expect: mnt same uts same ipc same net same pid same cgroup same
  - name: and in the pod's cgroup
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/exec.sh ] || { echo "no exec.sh"; exit; }; P=$(for p in $(cat /sys/fs/cgroup/pod/cgroup.procs); do [ "$(cat /proc/$p/comm 2>/dev/null)" = httpd ] && echo $p; done); sudo sh $d/exec.sh $P /bin/cat /proc/self/cgroup 2>&1
    expect: 0::/
  - name: the command gets its arguments
    run: |
      d=/home/learner/lab/isolation-from-scratch/a-container-by-hand; [ -f $d/exec.sh ] || { echo "no exec.sh"; exit; }; P=$(for p in $(cat /sys/fs/cgroup/pod/cgroup.procs); do [ "$(cat /proc/$p/comm 2>/dev/null)" = httpd ] && echo $p; done); sudo sh $d/exec.sh $P /bin/echo one two 2>&1
    expect: one two
solution: |
  printf '%s\n' 'P=$1; shift' 'echo $$ > /sys/fs/cgroup$(cut -d: -f3 /proc/$P/cgroup)/cgroup.procs' 'exec nsenter -t $P -a "$@"' > ~/lab/isolation-from-scratch/a-container-by-hand/exec.sh
```
