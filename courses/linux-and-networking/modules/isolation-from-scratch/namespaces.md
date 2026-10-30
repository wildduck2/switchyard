---
id: namespaces
title: "Namespaces"
summary: "Give a process a view of the machine of its own: its own hostname, mounts, process IDs, network, IPC, clocks and cgroup root. Read which namespaces a process is in from /proc/PID/ns and lsns, make new ones with unshare, and enter another process's with nsenter, the lab machine's among them."
minutes: 45
objectives:
  - Name the eight kinds of namespace and what each one gives a process its own copy of
  - Tell from `/proc/PID/ns` and `lsns` which namespaces a process is in, and whether two processes share one
  - Make a new namespace of each kind with `unshare`, and say why a PID namespace needs `--fork` and `--mount-proc`
  - Run a command in another process's namespaces with `nsenter`, and keep a namespace with no process in it
sources:
  - title: "namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
  - title: "lsns(8)"
    url: https://man7.org/linux/man-pages/man8/lsns.8.html
  - title: "unshare(1)"
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: "nsenter(1)"
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
  - title: "pid_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
  - title: "mount_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/mount_namespaces.7.html
  - title: "time_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/time_namespaces.7.html
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
resources:
  - title: "Namespaces in operation, part 1: namespaces overview"
    url: https://lwn.net/Articles/531114/
    kind: article
    note: "The series that explains each namespace with small C programs, starting with what they are for."
---

## One kernel, many views

A container is not a thing the kernel knows. It is an ordinary process, started with a different view of the machine: its own hostname, its own processes, its own network, its own files. The Docker course runs containers, and its *Under the hood* module takes Docker's own apart, a namespace and a cgroup file at a time. This module starts from the other end, the kernel's own parts, with no runtime and no container to look at, and the first of those parts is the **namespace**. namespaces(7) says what one is:

```text
A namespace wraps a global system resource in an abstraction that makes
it appear to the processes within the namespace that they have their own
isolated instance of the global resource.  Changes to the global resource
are visible to other processes that are members of the namespace, but are
invisible to other processes.
```

There are eight kinds, each named by the flag a program passes to the kernel to make one:

| Namespace | Flag | What its processes get a copy of |
| --- | --- | --- |
| mount | `CLONE_NEWNS` | the mounts: which file system is where |
| UTS | `CLONE_NEWUTS` | the hostname and the NIS domain name |
| IPC | `CLONE_NEWIPC` | System V IPC objects and POSIX message queues |
| PID | `CLONE_NEWPID` | process IDs |
| network | `CLONE_NEWNET` | network interfaces, addresses, routes, firewall rules, ports |
| user | `CLONE_NEWUSER` | user and group IDs, and the capabilities that go with them |
| cgroup | `CLONE_NEWCGROUP` | the root of the cgroup tree it sees |
| time | `CLONE_NEWTIME` | the boot and monotonic clocks |

Mount was the first, in 2002, before anyone thought there would be others, so its flag is the only one without its own name. User namespaces have a lesson of their own, *User namespaces*, and cgroups too, in *cgroups*.

## Which namespaces a process is in

Every process has a folder **`/proc/PID/ns`**, with one link for each kind. `$$` is your shell's PID:

```console runnable
$ mkdir -p ~/lab/isolation-from-scratch/namespaces; cd ~/lab/isolation-from-scratch/namespaces

$ ls -l /proc/$$/ns
total 0
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 cgroup -> 'cgroup:[4026533786]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 ipc -> 'ipc:[4026533784]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 mnt -> 'mnt:[4026533782]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 net -> 'net:[4026533787]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 pid -> 'pid:[4026533785]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 pid_for_children -> 'pid:[4026533785]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 time -> 'time:[4026533915]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 time_for_children -> 'time:[4026533915]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 user -> 'user:[4026531837]'
lrwxrwxrwx 1 learner learner 0 Oct 29 21:32 uts -> 'uts:[4026533783]'
```

Each link names its kind and, in brackets, a number: the inode of the namespace in `nsfs`, a file system the kernel keeps for them. `ls` puts the targets in quotes because of the brackets, which a shell would read as a pattern. Two processes are in the same namespace when their links name the same number. `pid_for_children` and `time_for_children` are the namespaces this process's *children* will be born in, which a process may change for its children but never for itself.

**`readlink`** prints a link's target. Your own shell's is yours to read; PID 1, the node's first process, is root's:

```console runnable
$ readlink /proc/$$/ns/uts
uts:[4026533783]

$ readlink -v /proc/1/ns/uts
readlink: /proc/1/ns/uts: Permission denied

$ sudo readlink /proc/1/ns/uts
uts:[4026533783]
```

Without `-v`, `readlink` fails without a word. namespaces(7) says who may read the links:

```text
Permission to dereference or read (readlink(2)) these symbolic links is
governed by a ptrace access mode PTRACE_MODE_READ_FSCREDS check; see
ptrace(2).
```

That is the right to look inside a process with a debugger, which you have over your own processes and root over all of them. Once read, the two links name the same number: your shell and PID 1 share a UTS namespace, and so a hostname.

**`lsns`** lists namespaces instead of processes: one line for each, with how many processes are in it, the lowest PID among them and its owner and command. As you, it sees your own processes only:

```console runnable
$ lsns
        NS TYPE   NPROCS   PID USER    COMMAND
4026531837 user        4 13242 learner /usr/bin/bash -l
4026533782 mnt         4 13242 learner /usr/bin/bash -l
4026533783 uts         4 13242 learner /usr/bin/bash -l
4026533784 ipc         4 13242 learner /usr/bin/bash -l
4026533785 pid         4 13242 learner /usr/bin/bash -l
4026533786 cgroup      4 13242 learner /usr/bin/bash -l
4026533787 net         4 13242 learner /usr/bin/bash -l
4026533915 time        4 13242 learner /usr/bin/bash -l

$ sudo lsns -t uts
        NS TYPE NPROCS PID USER COMMAND
4026533783 uts      10   1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
```

`-t TYPE` keeps one kind. The node itself is a container, started by Docker on Docker Desktop's VM, so its PID 1 is Docker's small init, `docker-init`, and every number above is a namespace Docker made for the node.

## A namespace of your own: unshare

**`unshare`** runs a command in new namespaces, one for each option: `--mount`, `--uts`, `--ipc`, `--pid`, `--net`, `--user`, `--cgroup`, `--time`. Making any but a user namespace takes the capability `CAP_SYS_ADMIN`, so as you it needs `sudo`. A new UTS namespace starts as a copy of the old one, and a change in it stays in it:

```console runnable
$ sudo unshare --uts sh -c 'hostname box; hostname; readlink /proc/self/ns/uts'
box
uts:[4026533919]

$ hostname
node1
```

`hostname box` renamed the machine for `sh` and nothing else, and the link names a new namespace. When `sh` ended, nothing was left in that namespace, and the kernel deleted it.

## Mount namespaces

A new **mount** namespace starts with a copy of every mount. A mount made in it is in it alone, so `/mnt` gets a `tmpfs`, a file system in memory, that the node never sees:

```console runnable
$ sudo unshare --mount sh -c 'mount -t tmpfs scratch /mnt; touch /mnt/x; ls /mnt; findmnt /mnt'
x
TARGET SOURCE  FSTYPE OPTIONS
/mnt   scratch tmpfs  rw,relatime

$ ls -A /mnt; echo "outside: $(ls -A /mnt | wc -l) files"
outside: 0 files
```

That needs one more thing, which `unshare` did without being asked. Mounts can be **shared**: a mount made under a shared one appears in every namespace that shares it, which is how a USB stick mounted on the desktop shows up in a container that has `/media`. **`findmnt -o TARGET,PROPAGATION`** shows it:

```console runnable
$ findmnt -o TARGET,PROPAGATION /
TARGET PROPAGATION
/      shared

$ sudo unshare --mount findmnt -o TARGET,PROPAGATION /
TARGET PROPAGATION
/      private
```

The node's `/` is shared, and in the new namespace it is **private**: unshare(1) says it sets every mount there to private, its `--propagation private` default, so that the tmpfs on `/mnt` did not travel back to the node. mount_namespaces(7) has the other kinds, `slave` and `unbindable`.

## PID namespaces

In a new **PID** namespace, process IDs start again at 1. The first process born in it is its PID 1, its init: when PID 1 ends, the kernel kills every other process in the namespace, and no new one may start. That makes the obvious command fail, after a first command that works:

```console runnable
$ sudo unshare --pid sh -c 'sleep 0; echo second; sleep 0'
second
sh: 1: Cannot fork
```

`unshare` cannot move itself into the namespace it makes; the kernel moves only the children it starts after. `sh` stayed outside, its first child, `sleep 0`, became PID 1 and ended, and with it the namespace: `sh` could still `echo`, a builtin, but not start the second `sleep`. pid_namespaces(7) describes exactly this:

```text
Another possible scenario can occur after a call to unshare(2): if the
first child subsequently created by a fork(2) terminates, then subsequent
calls to fork(2) fail with ENOMEM.
```

`ENOMEM` is the error for no memory, which `sh` reports as `Cannot fork` and `bash` as `Cannot allocate memory`, though memory has nothing to do with it. **`--fork`** makes `unshare` start the command as its child, so that the command is the namespace's PID 1:

```console runnable
$ sudo unshare --pid --fork sh -c 'echo $$; ps -o pid,comm | head -n 4'
1
fatal library error, lookup self
```

`sh` is PID 1. But `ps` failed: it reads the processes from `/proc`, and the `/proc` mounted in the node lists the node's PID namespace, where `ps` looked for its own PID and did not find it. **`--mount-proc`** makes a mount namespace too, and mounts a new `/proc` in it, for the new PID namespace:

```console runnable
$ sudo unshare --pid --fork --mount-proc ps -ef
UID          PID    PPID  C STIME TTY          TIME CMD
root           1       0  0 21:32 pts/3    00:00:00 ps -ef
```

One process, PID 1, whose parent is `0`: none it can see. From the node, the same process has an ordinary PID too; a PID namespace sees its own processes and those of the namespaces it makes, never those of its parent.

## Network, IPC, time and cgroup namespaces

A new **network** namespace has no interface but its loopback, and that one down:

```console runnable
$ sudo unshare --net ip -br link
lo               DOWN           00:00:00:00:00:00 <LOOPBACK>
tunl0@NONE       DOWN           0.0.0.0 <NOARP>
gre0@NONE        DOWN           0.0.0.0 <NOARP>
gretap0@NONE     DOWN           00:00:00:00:00:00 <BROADCAST,MULTICAST>
erspan0@NONE     DOWN           00:00:00:00:00:00 <BROADCAST,MULTICAST>
ip_vti0@NONE     DOWN           0.0.0.0 <NOARP>
ip6_vti0@NONE    DOWN           :: <NOARP>
sit0@NONE        DOWN           0.0.0.0 <NOARP>
ip6tnl0@NONE     DOWN           :: <NOARP>
ip6gre0@NONE     DOWN           :: <NOARP>
```

The rest are not real interfaces. This kernel has its tunnel drivers built in, and each of them adds a fallback device, `tunl0`, `gre0` and the others, to every network namespace; they carry nothing until a tunnel is set up. No route leads out: a process in here cannot reach anything, not even `127.0.0.1` until `lo` is up. The networking part of the course builds whole networks out of namespaces like this one.

An **IPC** namespace has its own System V message queues, semaphores and shared memory. **`ipcmk -Q`** makes a queue and **`ipcs -q`** lists them:

```console runnable
$ ipcmk -Q
Message queue id: 2

$ ipcs -q

------ Message Queues --------
key        msqid      owner      perms      used-bytes   messages
0x83e74a5b 2          learner    644        0            0

$ sudo unshare --ipc ipcs -q

------ Message Queues --------
key        msqid      owner      perms      used-bytes   messages

$ ipcrm --all=msg
```

The queue is in the node's IPC namespace and not in the new one. `ipcrm --all=msg` removes every queue you own.

A **time** namespace moves two clocks: `CLOCK_BOOTTIME`, the time since boot, and `CLOCK_MONOTONIC`. The first number in `/proc/uptime` is the seconds since boot. **`--boottime SECONDS`** sets the offset, and like `--pid`, it takes effect for children, so it needs `--fork`:

```console runnable
$ cat /proc/uptime; sudo unshare --time --fork --boottime 86400 cat /proc/uptime
42696.26 159696.19
129096.26 159696.21

$ uptime -p; sudo unshare --time --fork --boottime 86400 uptime -p
up 11 hours, 51 minutes
up 1 day, 11 hours, 51 minutes
```

One day more, for that process alone. The wall clock, `date`, is not in it: no namespace has its own, and setting it changes it for the whole kernel. That is why a program restored on another machine, as a migrated container is, can keep its uptime.

A **cgroup** namespace makes the cgroup a process is in look like the root. **`/proc/self/cgroup`** names the cgroup; the node is in `/init`, below Docker's own:

```console runnable
$ cat /proc/self/cgroup; sudo unshare --cgroup cat /proc/self/cgroup
0::/init
0::/
```

The node's processes see `/init` because the node is already in a cgroup namespace of its own, which Docker made: the whole VM's tree has the node much further down. *cgroups* reads that tree.

## Entering a namespace: nsenter

**`nsenter`** runs a command in the namespaces of a process that is already running: **`-t PID`** names it, and `--mount`, `--uts`, `--ipc`, `--net`, `--pid`, `--user`, `--cgroup` and `--time` pick which of its namespaces, or **`-a`** all of them. The lab machine is a container of exactly this kind: `systemd-nspawn` started its systemd in new namespaces. Boot it, and its systemd is a process of the node too. **`pgrep -xo systemd`** finds the oldest process named exactly `systemd`, the machine's PID 1:

```console runnable
$ lab run true

$ P=$(pgrep -xo systemd); echo $P; ps -o pid,user,comm -p $P
428485
    PID USER     COMMAND
 428485 root     systemd

$ sudo lsns -t uts
        NS TYPE NPROCS    PID USER COMMAND
4026533783 uts      11      1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533921 uts       5 428485 root /usr/lib/systemd/systemd
4026534054 uts       1 428580 root └─/usr/lib/systemd/systemd-logind
```

The machine has a UTS namespace of its own, and `systemd-logind` in it another: its unit asks for one, which is how systemd keeps a service from changing the hostname, as *Sandboxing services* shows. Compare the machine's links with your own:

```console runnable
$ sudo ls -l /proc/$P/ns | awk 'NR > 1 {print $9, $11}'
cgroup cgroup:[4026534053]
ipc ipc:[4026533922]
mnt mnt:[4026533920]
net net:[4026533919]
pid pid:[4026533923]
pid_for_children pid:[4026533923]
time time:[4026533915]
time_for_children time:[4026533915]
user user:[4026531837]
uts uts:[4026533921]
```

Six are new; `time` and `user` are the node's own. Now look inside from the node, one namespace at a time:

```console runnable
$ sudo nsenter -t $P --uts hostname
lab1

$ sudo nsenter -t $P --net ip -br addr
lo               UNKNOWN        127.0.0.1/8 ::1/128
tunl0@NONE       DOWN
gre0@NONE        DOWN
gretap0@NONE     DOWN
erspan0@NONE     DOWN
ip_vti0@NONE     DOWN
ip6_vti0@NONE    DOWN
sit0@NONE        DOWN
ip6tnl0@NONE     DOWN
ip6gre0@NONE     DOWN
host0@if566      UP             10.200.1.2/24 fe80::40ae:a9ff:febb:fb96/64

$ sudo nsenter -t $P --pid --mount ps -e | head -n 5
    PID TTY          TIME CMD
      1 ?        00:00:00 systemd
     22 ?        00:00:00 systemd-journal
     34 ?        00:00:00 systemd-network
     52 ?        00:00:00 dbus-daemon

$ sudo nsenter -t $P -a cat /etc/os-release | head -n 2
PRETTY_NAME="Ubuntu 26.04.1 LTS"
NAME="Ubuntu"
```

`hostname` ran the node's program in the machine's UTS namespace and printed `lab1`. `ip` ran in its network namespace, where `host0` is one end of the veth link to the node. `ps` needed the machine's PID namespace and its mount namespace both, for the `/proc` that lists it. With `-a`, `cat` ran in all of them, and the mount namespace gave it the machine's own files: its `/etc/os-release`. This is what `docker exec` and `lab` do, with more care about the environment and the terminal.

## A namespace that outlives its processes

A namespace lives while a process is in it, or while something holds its file open: a file descriptor, or a **bind mount** of its link from `/proc/PID/ns`. **`ip netns add NAME`** makes a network namespace and keeps it with a bind mount on `/run/netns/NAME`:

```console runnable
$ sudo ip netns add blue; ls -l /run/netns
total 0
-r--r--r-- 1 root root 0 Oct 29 21:32 blue

$ sudo lsns -t net
        NS TYPE NPROCS    PID USER    NETNSID NSFS            COMMAND
4026533787 net      11      1 root unassigned                 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533919 net       6 428485 root          1                 /usr/lib/systemd/systemd
4026534055 net       0        root            /run/netns/blue

$ sudo nsenter --net=/run/netns/blue ip -br link show lo
lo               DOWN           00:00:00:00:00:00 <LOOPBACK>

$ sudo ip netns delete blue
```

`blue` has no process, `NPROCS 0`, and its `NSFS` column names the file that keeps it. `--net=FILE` enters a namespace by a file instead of a process; **`ip netns exec blue CMD`** is the same. `ip netns delete` removes the mount, and with nothing left holding it, the namespace. The lab machine's network has a `NETNSID` of 1: the node's name for it, which `ip` prints where a veth's other end lives.

## Mistakes

- **`unshare --pid` without `--fork`.** The command stays outside, its first child is PID 1, and when that one ends nothing more can start: `Cannot fork`.
- **`--pid --fork` without `--mount-proc`.** `ps` and `top` read the node's `/proc`, and list the node's processes, or fail to find themselves.
- **Reading `uts:[N]` as an ID you can type.** The number is an inode. To name a namespace, use a PID with `-t`, or a file with `--net=FILE`.
- **Expecting `date` to change in a time namespace.** Only the boot and monotonic clocks have offsets; the wall clock is the kernel's.
- **Thinking a namespace is a security boundary on its own.** A root process in new namespaces is still root, with every capability. *Capabilities* and *User namespaces* take the power away.

## Check yourself

```quiz
id: ns-same
question: "`readlink /proc/812/ns/net` and `readlink /proc/977/ns/net` both print `net:[4026533919]`. What does that tell you?"
options:
  - text: "The two processes are in the same network namespace, and see the same interfaces"
    correct: true
  - "They are in the same container"
  - "Both have the network namespace number 4026533919 in their environment"
  - "Nothing: the numbers are assigned again at each boot"
explain: "The number is the namespace's inode. One network namespace in common says nothing about the other kinds, which a container might not share."
```

```quiz
id: ns-fork
question: "Why does `sudo unshare --pid bash` print `fork: Cannot allocate memory` after its first command?"
options:
  - text: "bash stayed outside the new PID namespace; its first child became its PID 1 and ended, and a namespace without its PID 1 takes no more processes"
    correct: true
  - "A new PID namespace has no memory of its own until `--mount-proc` gives it one"
  - "bash needs a terminal in the new namespace"
  - "Each PID namespace may hold one process at a time"
explain: "`--fork` makes `unshare` start the command as its child, so that the command is the namespace's PID 1."
```

```quiz
id: ns-mountproc
question: "In `sudo unshare --pid --fork bash`, `ps -e` lists every process of the node. Why?"
options:
  - text: "`ps` reads `/proc`, and the `/proc` mounted is the node's, for the node's PID namespace"
    correct: true
  - "The new PID namespace did not take effect, because of `sudo`"
  - "A PID namespace sees all the processes of its parent"
  - "`ps -e` lists every namespace's processes on purpose"
explain: "`--mount-proc` mounts a `/proc` for the new namespace, in a mount namespace of its own so the node's stays as it was."
```

```quiz
id: ns-sudo
question: "Why does `unshare --uts hostname box` need `sudo`, when the hostname would change for that one command?"
options:
  - text: "Making any namespace but a user namespace takes `CAP_SYS_ADMIN`"
    correct: true
  - "`hostname` always needs root, in any namespace"
  - "A UTS namespace changes the hostname of the whole machine"
  - "unshare needs root to read `/proc/self/ns`"
explain: "A process could use a mount namespace, for instance, to put its own files where a setuid program expects others. *User namespaces* shows how an ordinary user gets around it."
```

```quiz
id: ns-held
question: "`sudo lsns -t net` lists a namespace with `NPROCS 0` and `/run/netns/blue` under `NSFS`. What keeps it alive?"
options:
  - text: "A bind mount of its namespace file on `/run/netns/blue`, which `ip netns add` made"
    correct: true
  - "A process `lsns` cannot see"
  - "Nothing: it will be deleted at the next `lsns`"
  - "The loopback interface in it"
explain: "A namespace lives while a process is in it, or a file descriptor or a mount holds it. `ip netns delete` takes the mount away."
```

```command
id: ns-nsenter-cmd
question: "Run `hostname` in the UTS namespace of process 4242."
accept:
  - "sudo nsenter -t 4242 --uts hostname"
  - "sudo nsenter -t 4242 -u hostname"
pattern: '^sudo nsenter (-t ?4242 (--uts|-u)|(--uts|-u) -t ?4242|--target[= ]4242 (--uts|-u)|(--uts|-u) --target[= ]4242) hostname$'
explain: "`-t` names the process and `--uts` the namespace; `-a` would enter all of them."
```

## Practice

```task
id: ns-lab
title: What the lab machine does not share
goal: |
  The lab machine is running. In `~/lab/isolation-from-scratch/namespaces`, write to `apart.txt` the kinds of namespace, one a line in alphabetical order, in which the machine's PID 1 is not in the node's namespace of that kind: `cgroup`, `ipc`, `mnt`, `net`, `pid`, `time`, `user` or `uts`. Compare from the node, without `lab run`.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/namespaces; rm -f /home/learner/lab/isolation-from-scratch/namespaces/apart.txt
  lab run true > /dev/null 2>&1
hints:
  - '`pgrep -xo systemd` is the machine''s PID 1, as the node numbers it.'
  - '`sudo readlink /proc/PID/ns/net` and `readlink /proc/$$/ns/net` name each process''s namespace; the same number is the same namespace.'
  - 'A loop over `cgroup ipc mnt net pid time user uts` prints each kind whose two links differ.'
checks:
  - name: apart.txt names the six kinds the machine has its own of
    run: |
      cat /home/learner/lab/isolation-from-scratch/namespaces/apart.txt 2>/dev/null || echo "no apart.txt"
    expect: |
      cgroup
      ipc
      mnt
      net
      pid
      uts
solution: |
  cd ~/lab/isolation-from-scratch/namespaces && P=$(pgrep -xo systemd) && for t in cgroup ipc mnt net pid time user uts; do [ "$(sudo readlink /proc/$P/ns/$t)" = "$(readlink /proc/$$/ns/$t)" ] || echo $t; done > apart.txt
```

```task
id: ns-pid
title: A process alone
goal: |
  Write `~/lab/isolation-from-scratch/namespaces/alone.sh`, a script that runs `ps -o pid=,comm=` in a new PID namespace, so that the only process it lists is `ps` itself, as PID 1. The script must not change the node's `/proc`.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/namespaces; rm -f /home/learner/lab/isolation-from-scratch/namespaces/alone.sh
hints:
  - 'With `--fork`, the command `unshare` runs is the namespace''s PID 1.'
  - '`ps` lists what `/proc` lists: `--mount-proc` mounts one for the new namespace, in a mount namespace of its own.'
checks:
  - name: alone.sh lists ps alone, as PID 1
    run: |
      f=/home/learner/lab/isolation-from-scratch/namespaces/alone.sh; [ -f $f ] && sh $f 2>&1 | awk '{print $1, $2}' || echo "no alone.sh"
    expect: 1 ps
  - name: the node's /proc still lists the node's processes
    run: |
      [ -d /proc/1 ] && [ "$(ls -d /proc/[0-9]* | wc -l)" -gt 3 ] && echo "the node's /proc" || echo "/proc has changed"
    expect: the node's /proc
solution: |
  printf '%s\n' 'sudo unshare --pid --fork --mount-proc ps -o pid=,comm=' > ~/lab/isolation-from-scratch/namespaces/alone.sh
```

```task
id: ns-quiet
title: A network with no process
goal: |
  Make a network namespace named `quiet` that stays after every command you run has ended, and bring its loopback interface up, so that `127.0.0.1` answers in it.
setup: |
  sudo ip netns delete quiet 2>/dev/null; true
hints:
  - '`sudo ip netns add NAME` makes one and keeps it on `/run/netns/NAME`.'
  - '`sudo ip netns exec quiet ip link set lo up` runs `ip` inside it.'
checks:
  - name: quiet is kept on /run/netns/quiet
    run: |
      ip netns list | awk '{print $1}' | grep -qx quiet && echo "quiet is there" || echo "no namespace quiet"
    expect: quiet is there
  - name: 127.0.0.1 answers in quiet
    run: |
      sudo ip netns exec quiet ping -c 1 -W 2 127.0.0.1 > /dev/null 2>&1 && echo "127.0.0.1 answers" || echo "127.0.0.1 does not answer"
    expect: 127.0.0.1 answers
solution: |
  sudo ip netns add quiet && sudo ip netns exec quiet ip link set lo up
```
