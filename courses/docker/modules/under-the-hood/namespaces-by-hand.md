---
id: namespaces-by-hand
title: Namespaces by hand
summary: "Namespaces are what make a process a container. Compare a container's eight namespace links with the node's, make each type yourself with unshare (and see what breaks without --fork or --mount-proc), keep a namespace alive with no process in it, wire a network namespace with a veth pair, and step into a container with nsenter, which keeps the node's capabilities and cgroup."
minutes: 40
objectives:
  - "Read /proc/<pid>/ns and lsns, and tell which namespaces a container shares with the node"
  - "Find the file Docker keeps a container's network namespace in, and enter it through that file"
  - "Create UTS, PID, mount, IPC, time, user and cgroup namespaces with unshare, and explain --fork, --mount-proc and --map-root-user"
  - "Explain why a PID namespace stops working when its init exits, and why ps fails without a new /proc"
  - "Keep a namespace alive with a bind mount, and free it again"
  - "Build a network namespace connected to the node with a veth pair, a loopback and a default route"
  - "Enter a container's namespaces with nsenter, and say how that differs from docker exec in capabilities, seccomp and cgroup"
  - "Share another container's PID, network or UTS namespace with docker run"
sources:
  - title: namespaces(7)
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
  - title: unshare(1)
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: nsenter(1)
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
  - title: pid_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
  - title: user_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/user_namespaces.7.html
  - title: time_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/time_namespaces.7.html
  - title: network_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/network_namespaces.7.html
  - title: cgroup_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html
  - title: uts_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/uts_namespaces.7.html
resources:
  - title: "lsns(8)"
    url: https://man7.org/linux/man-pages/man8/lsns.8.html
    kind: reference
    note: "Lists every namespace on the system with its type, its process count and a process in it."
  - title: "ip-netns(8)"
    url: https://man7.org/linux/man-pages/man8/ip-netns.8.html
    kind: reference
    note: "Named network namespaces in /run/netns, and running commands in them."
  - title: "Namespaces in operation, part 1 (LWN)"
    url: https://lwn.net/Articles/531114/
    kind: article
    note: "Michael Kerrisk's series on the namespace system calls, with small C programs to run."
  - title: "Linux kernel: networking sysctls"
    url: https://docs.kernel.org/admin-guide/sysctl/net.html
    kind: reference
    note: "fb_tunnels_only_for_init_net, the reason a new network namespace has nine tunnel devices."
  - title: "runc: libcontainer/specconv/spec_linux.go"
    url: https://github.com/opencontainers/runc/blob/v1.5.1/libcontainer/specconv/spec_linux.go
    kind: reference
    note: "How runc turns config.json's namespaces into its own config, loopback included."
---
## Eight views of the system

A namespace wraps one global resource of the kernel so that the processes inside it get their own copy. The man page: "A namespace wraps a global system resource in an abstraction that makes it appear to the processes within the namespace that they have their own isolated instance of the global resource" (from the docs, `namespaces(7)`). Linux has eight types:

| Namespace | Isolates (from `namespaces(7)`) | What a Docker container gets |
| --- | --- | --- |
| `cgroup` | Cgroup root directory | Its own cgroup shown as `/` |
| `ipc` | System V IPC, POSIX message queues | Its own queues, semaphores and shared memory |
| `net` | Network devices, stacks, ports, etc. | Its own `lo` and `eth0`, routes, firewall rules and ports |
| `mnt` | Mount points | Its own root filesystem and mount table |
| `pid` | Process IDs | Its main process as PID 1, and only its own processes |
| `time` | Boot and monotonic clocks | Its own, with no offset |
| `user` | User and group IDs | The node's, unless user namespace remapping is on ([[engine-hardening]]) |
| `uts` | Hostname and NIS domain name | Its own hostname, the short container ID |

```diagram namespace-views
One process, two points of view. Namespaces change what it sees, not where it runs.
```

## A process's namespaces

Every process's namespaces are symbolic links in `/proc/<pid>/ns`. `/proc/self` is the process reading it, here `ls` on the node:

```console runnable
$ ls -l /proc/self/ns | tail -n +2 | awk '{print $9, $10, $11}'
cgroup -> cgroup:[4026533377]
ipc -> ipc:[4026533375]
mnt -> mnt:[4026533373]
net -> net:[4026533378]
pid -> pid:[4026533376]
pid_for_children -> pid:[4026533376]
time -> time:[4026533506]
time_for_children -> time:[4026533506]
user -> user:[4026531837]
uts -> uts:[4026533374]
```

- **`cgroup -> cgroup:[4026533377]`**: the type, then the namespace's **inode number**. Two processes are in the same namespace exactly when their links show the same number.
- **`pid_for_children`** and **`time_for_children`**: the namespace the process's *next children* will be in. A process never changes its own PID or time namespace; `unshare` changes only where its children go. Here they match `pid` and `time`.
- **`user:[4026531837]`**: 4026531837 is `0xEFFFFFFD`, the number the kernel gives the **initial** user namespace, the one the machine booted with: `PROC_USER_INIT_INO = 0xEFFFFFFDU` (from the source, `include/linux/proc_ns.h`). Every other number is larger, because the node is itself a container: its cgroup, IPC, mount, network, PID, time and UTS namespaces are not the machine's first ones.

Start nginx and compare its main process with the node, type by type:

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' web); for t in cgroup ipc mnt net pid pid_for_children time time_for_children user uts; do a=$(readlink /proc/$$/ns/$t); b=$(sudo readlink /proc/$P/ns/$t); printf '%-18s %-22s %-22s %s\n' $t $a $b $( [ $a = $b ] && echo shared || echo own); done
cgroup             cgroup:[4026533377]    cgroup:[4026533518]    own
ipc                ipc:[4026533375]       ipc:[4026533516]       own
mnt                mnt:[4026533373]       mnt:[4026533513]       own
net                net:[4026533378]       net:[4026533519]       own
pid                pid:[4026533376]       pid:[4026533517]       own
pid_for_children   pid:[4026533376]       pid:[4026533517]       own
time               time:[4026533506]      time:[4026533647]      own
time_for_children  time:[4026533506]      time:[4026533647]      own
user               user:[4026531837]      user:[4026531837]      shared
uts                uts:[4026533374]       uts:[4026533515]       own
```

Every row says **`own`** except **`user`**. The container got a new namespace of seven types, the ones in its `config.json` (the previous lesson, *The OCI specs, by hand*), and shares the user namespace with the node, so root in the container is root on the node, held back only by capabilities, seccomp and the rest of [[security]].

`lsns` lists namespaces from all processes. `-t net` keeps one type, `-p` one process:

```console runnable
$ sudo lsns -t net; sudo lsns -p $(docker inspect -f '{{.State.Pid}}' web)
        NS TYPE NPROCS   PID USER    NETNSID NSFS                           COMMAND
4026533378 net      16     1 root unassigned /run/docker/netns/default      /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533519 net       5 20077 root          1 /run/docker/netns/245b6bada736 nginx: master process nginx -g daemon off;
        NS TYPE   NPROCS   PID USER COMMAND
4026531837 user       20     1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533513 mnt         5 20077 root nginx: master process nginx -g daemon off;
4026533515 uts         5 20077 root nginx: master process nginx -g daemon off;
4026533516 ipc         5 20077 root nginx: master process nginx -g daemon off;
4026533517 pid         5 20077 root nginx: master process nginx -g daemon off;
4026533518 cgroup      5 20077 root nginx: master process nginx -g daemon off;
4026533519 net         5 20077 root nginx: master process nginx -g daemon off;
4026533647 time        5 20077 root nginx: master process nginx -g daemon off;
```

- **`NPROCS`**: **16** processes in the node's network namespace, **5** in the container's: nginx's master and its four workers.
- **`PID`**: the "lowest PID in the namespace" (from `lsns -H`, which describes every column). `20077` is nginx's master as the node numbers it.
- **`NETNSID`**: the "namespace ID as used by network subsystem". **`1`** is the ID the node's namespace uses to refer to the container's, the number a veth reports for its peer's namespace; **`unassigned`** is the node's own.
- **`NSFS`**: the "nsfs mountpoint", the file the namespace is mounted on. **`/run/docker/netns/245b6bada736`** is the container's. **`/run/docker/netns/default`** is the node's own namespace: dockerd keeps a handle on it as well.
- The second table: the eight namespaces of nginx's master. The **`user`** row shows **20** processes and the node's PID 1, the same one the node's processes are in.

Docker records that file as the container's **`SandboxKey`**:

```console runnable
$ docker inspect -f '{{.NetworkSettings.SandboxKey}}' web; sudo ls -l /run/docker/netns/; grep -E 'docker/netns' /proc/self/mountinfo | cut -d' ' -f4,5,9,10
/var/run/docker/netns/245b6bada736
total 0
-r--r--r-- 1 root root 0 Oct  5 17:01 245b6bada736
-r--r--r-- 1 root root 0 Oct  5 02:14 default
net:[4026533378] /run/docker/netns/default nsfs nsfs
net:[4026533519] /run/docker/netns/245b6bada736 nsfs nsfs
```

- **`/var/run/docker/netns/245b6bada736`**: `/var/run` links to `/run`, so this is the file `lsns` named. `245b6bada736` is the sandbox ID, not the container's ID.
- **`-r--r--r-- ... 0`**: an empty file. What makes it the namespace is a mount:
- **`net:[4026533519] /run/docker/netns/245b6bada736 nsfs nsfs`**: fields 4, 5, 9 and 10 of `mountinfo`: the source (the namespace itself), the mount point, the filesystem type `nsfs` and the source name. The namespace is mounted on the file the way a disk is mounted on a folder.

Entering through the file or through the process lands in the same place:

```console runnable
$ sudo readlink /proc/$(docker inspect -f '{{.State.Pid}}' web)/ns/net; sudo nsenter --net=$(docker inspect -f '{{.NetworkSettings.SandboxKey}}' web) readlink /proc/self/ns/net
net:[4026533519]
net:[4026533519]
```

**`net:[4026533515]`** twice. This file is how dockerd keeps a container's network namespace while the container is stopped and restarted, and why a container that joins another's network (`--network container:web`) can be set up before anything runs in it.

The cgroup namespace changes what a process sees in `/proc/self/cgroup`:

```console runnable
$ cat /proc/self/cgroup; docker exec web cat /proc/self/cgroup; cat /proc/$(docker inspect -f '{{.State.Pid}}' web)/cgroup | sed -E 's/[0-9a-f]{64}/<id>/'
0::/init
0::/
0::/docker/<id>
```

- **`0::/init`**: the node's shell, in the cgroup `/init` of the node's view.
- **`0::/`**: inside the container its own cgroup is the root.
- **`0::/docker/<id>`**: the same nginx process seen from the node: `/docker/<container ID>`. The cgroup namespace changed nothing about where the process is, only how the path is shown. *Cgroups by hand* follows that path.

The time namespace exists but changes nothing:

```console runnable
$ cat /proc/$(docker inspect -f '{{.State.Pid}}' web)/timens_offsets; docker exec web cut -d' ' -f1 /proc/uptime; cut -d' ' -f1 /proc/uptime
monotonic           0         0
boottime            0         0
259699.55
259699.56
```

- **`monotonic 0 0`** and **`boottime 0 0`**: no offset in seconds and nanoseconds for either clock.
- **`259699.55`** and **`259699.56`**: the container's uptime and the node's, 10 ms apart, the time between the two commands. `docker run` has no option to set an offset.

```quiz
id: shared-namespace
question: "In the comparison above, nginx shares one namespace type with the node. Which, and what follows from it?"
options:
  - text: "`user`: UID 0 in the container is UID 0 on the node, so other mechanisms (capabilities, seccomp) must hold it back"
    correct: true
  - text: "`net`: the container uses the node's interfaces"
    why: "The `net` row says `own`: the container has its own `eth0` and `lo`."
  - text: "`time`: the container's clock is the node's"
    why: "The `time` row says `own`. The clocks match only because the offsets are 0."
  - text: "`cgroup`: the container is in the node's cgroup"
    why: "The `cgroup` row says `own`, and from the node nginx is in `/docker/<id>`, not `/init`."
explain: "Docker leaves the user namespace alone unless the daemon runs with `userns-remap`, which *User namespace remapping* in [[engine-hardening]] sets up."
```

## UTS: a hostname of your own

`unshare` runs a command in new namespaces of the types you name. UTS is the gentlest start:

```console runnable
$ hostname; sudo unshare --uts sh -c 'hostname lab; hostname'; hostname
node1
lab
node1
```

**`node1`**, **`lab`**, **`node1`**: inside, `hostname lab` changed the name and printed it; after `sh` exited, the node's name was untouched. "Changes made to these identifiers are visible to all other processes in the same UTS namespace, but are not visible to processes in other UTS namespaces" (from the docs, `uts_namespaces(7)`). Docker uses this for `--hostname` and for the default hostname, the short container ID.

## PID: a process numbering of your own

A new PID namespace needs two more options:

```console runnable
$ sudo unshare --pid --fork --mount-proc sh -c 'echo "I am PID $$"; ps -o pid,ppid,args; true'
I am PID 1
    PID    PPID COMMAND
      1       0 sh -c echo "I am PID $$"; ps -o pid,ppid,args; true
      2       1 ps -o pid,ppid,args
```

- **`I am PID 1`**: `sh` is the first process of the new namespace, so it is its PID 1, its init.
- **`--fork`**: "Fork the specified program as a child process of unshare rather than running it directly. This is useful when creating a new PID namespace" (from the docs, `unshare(1)`). `unshare` is already running, so it cannot become PID 1; its child can.
- **`--mount-proc`**: "Just before running the program, mount the proc filesystem at mountpoint (default is /proc) ... It also implies creating a new mount namespace since the /proc mount would otherwise mess up existing programs on the system" (from the docs). `ps` reads `/proc`, so without a new one it would list the node's processes.
- **`1 0 sh ...`** and **`2 1 ps ...`**: the parent of PID 1 is `0`: from inside, nothing is above init.

The node still sees both processes, under its own numbers:

```console runnable
$ sudo unshare --pid --fork --mount-proc sleep 300 > /dev/null 2>&1 & sleep 1; S=$(pgrep -x sleep -n); U=$(ps -o ppid= -p $S | tr -d ' '); ps -o pid,ppid,args -p $U,$S; grep NSpid /proc/$U/status /proc/$S/status
    PID    PPID COMMAND
  18592   18591 unshare --pid --fork --mount-proc sleep 300
  18594   18592 sleep 300
/proc/18592/status:NSpid:	18592
/proc/18594/status:NSpid:	18594	1
```

- **`18592 18591 unshare ...`**: `unshare` on the node, waiting for its child.
- **`18594 18592 sleep 300`**: the child, whose parent is `unshare`.
- **`NSpid: 18592`**: one number, because `unshare` stayed in the node's PID namespace.
- **`NSpid: 18594 1`**: one number per PID namespace the process is in, outermost first: **18594** on the node, **1** inside. That is how `docker top` and `ps` on the node show a container's PID 1 under a large number.

Without `--fork`, the first child becomes PID 1, and the namespace dies with it:

```console runnable
$ sudo unshare --pid sh -c 'echo "sh: $$ on the node"; sh -c "echo first child: \$\$"; sh -c "echo second child: \$\$"; echo "exit $?"'
sh: 18600 on the node
first child: 1
sh: can't fork: Out of memory
```

- **`sh: 18600 on the node`**: `sh` itself runs outside the new namespace, with a node PID.
- **`first child: 1`**: the first process it starts is PID 1 of the new namespace, and exits.
- **`sh: can't fork: Out of memory`**: the second child cannot be created. The man page: "if the first child subsequently created by a fork(2) terminates, then subsequent calls to fork(2) fail with ENOMEM" (from the docs, `pid_namespaces(7)`). `ENOMEM` is printed as "Out of memory", though no memory is short. **`exit`** never printed: `sh` stopped at the failed fork.

With `--fork` but without `--mount-proc`, `/proc` is still the node's:

```console runnable
$ sudo unshare --pid --fork sh -c 'echo "I am PID $$"; readlink /proc/self; ls /proc | grep -c "^[0-9]"; ps -o pid,args | head -3'
I am PID 1
18605
17
fatal library error, lookup self
```

- **`I am PID 1`**: the namespace works.
- **`18605`**: `/proc/self` resolves to the node's number, because this `/proc` was mounted for the node's PID namespace.
- **`17`**: the numbered folders are the node's processes.
- **`fatal library error, lookup self`**: procps' `ps` looked up its own PID in this `/proc` and failed. Mount a new `/proc` in the new namespace, which is what `--mount-proc` does, and what runc does for every container.

```quiz
id: why-fork
question: "Why does `unshare --pid` need `--fork` to give you a working shell?"
options:
  - text: The first process created in the new PID namespace becomes its PID 1, and unshare is already running, so it has to create a child
    correct: true
  - text: Forking is what copies the node's processes into the new namespace
    why: Nothing is copied. The new namespace starts empty.
  - text: It makes the process run in the background
    why: "That is `&`. With `--fork`, unshare waits for its child."
explain: "A process never moves into a new PID namespace itself: `pid_for_children` changes, and its next child is the first one inside. Without `--fork`, that first child is whatever the command starts first, and when it exits no process can be created in the namespace again."
```

```task
id: pid-one
title: PID 1 of your own
goal: "Leave `sleep 4242` running in the background as **PID 1** of a new PID namespace."
hints:
  - "`unshare --pid --fork` makes the command the first process of the new namespace."
  - "End the line with `&` to keep your prompt."
checks:
  - name: sleep 4242 is PID 1 in its own PID namespace
    run: 'for p in $(pgrep -x sleep); do [ "$(tr "\0" " " < /proc/$p/cmdline)" = "sleep 4242 " ] && awk "/^NSpid/ {print \$NF}" /proc/$p/status; done'
    expect: "1"
solution: sudo unshare --pid --fork --mount-proc sleep 4242 &
```

## Mount: a mount table of your own

A mount made in a new mount namespace stays there:

```console runnable
$ sudo unshare --mount sh -c 'mount -t tmpfs lab /home/learner/lab/ns/m; touch /home/learner/lab/ns/m/inside; grep /home/learner/lab/ns/m /proc/self/mountinfo | cut -d" " -f5,7,9,10; ls /home/learner/lab/ns/m'; echo outside:; grep -c /home/learner/lab/ns/m /proc/self/mountinfo; ls -A /home/learner/lab/ns/m | wc -l
/home/learner/lab/ns/m - lab rw
inside
outside:
0
0
```

- **`~/lab/ns/m - lab rw`**: inside, a tmpfs named `lab` is mounted on `~/lab/ns/m`; **`inside`** is the file just created in it.
- **`outside:`** **`0`** and **`0`**: back on the node, `mountinfo` has no such mount, and the folder is empty. The file was in the tmpfs, and the tmpfs went away with the namespace.

The mount did not leak out because `unshare` makes every mount in the new namespace **private**: "The default is to set the propagation to private" (from the docs, `unshare(1)`). runc does the same for containers, which is why a mount made inside a container never appears on the node, and why bind propagation (`rshared`, in *Bind mounts* in [[storage]]) is something you ask for.

## IPC: message queues of your own

```console runnable
$ ipcmk -Q; ipcs -q | tail -n +3; echo inside:; sudo unshare --ipc ipcs -q | tail -n +3; ipcrm --all=msg
Message queue id: 1
key        msqid      owner      perms      used-bytes   messages    
0x01802582 1          learner    644        0            0           

inside:
key        msqid      owner      perms      used-bytes   messages    
```

- **`Message queue id: 1`**: `ipcmk -Q` created a System V message queue on the node.
- **`0x01802582 1 learner 644`**: `ipcs -q` lists it: its key, ID, owner and permissions.
- **`inside:`**: in a new IPC namespace, the list is empty. Programs that use shared memory or queues to talk (some databases do) must share the namespace: `--ipc container:<name>` joins another container's, and `--ipc shareable` lets others join this one's.

## Time: clocks with an offset

```console runnable
$ cut -d' ' -f1 /proc/uptime; sudo unshare --time --fork --boottime 86400 sh -c 'cut -d" " -f1 /proc/uptime; cat /proc/self/timens_offsets'
259557.25
345957.26
monotonic           0         0
boottime        86400         0
```

- **`259557.25`**: the node's uptime in seconds, from `/proc/uptime`.
- **`345957.26`**: inside a new time namespace with **`--boottime 86400`**, the same clock reads a day later.
- **`boottime 86400 0`**: the offset, which can be set only before the first process enters: "after the first process has been created in or has entered the namespace, write(2)s on this file fail with the error EACCES" (from the docs, `time_namespaces(7)`). The wall clock (`date`) is not in a time namespace at all; only the monotonic and boot-time clocks are.

## User: IDs of your own

A new user namespace with no mapping:

```console runnable
$ unshare --user sh -c 'id; cat /proc/self/uid_map | wc -l'
uid=65534(nobody) gid=65534(nogroup) groups=65534(nogroup)
0
```

- **`uid=65534(nobody)`**: every ID is shown as 65534. "An unmapped user ID is converted to the overflow user ID (group ID); the default value for the overflow user ID (group ID) is 65534" (from the docs, `user_namespaces(7)`).
- **`0`**: `uid_map` has no lines; nothing is mapped yet.

`--map-root-user` maps your ID to 0 inside:

```console runnable
$ unshare --user --map-root-user sh -c 'id; cat /proc/self/uid_map; grep CapEff /proc/self/status; hostname x; echo "hostname: $?"'
uid=0(root) gid=0(root) groups=0(root),65534(nogroup)
         0       1000          1
CapEff:	000001ffffffffff
hostname: you must be root to change the host name
hostname: 1
```

- **`uid=0(root)`**: root inside the namespace.
- **`0 1000 1`**: the map: ID **0** inside is ID **1000** outside, yours, for **1** ID.
- **`CapEff: 000001ffffffffff`**: every capability, within this user namespace.
- **`you must be root to change the host name`**: yet `hostname` fails, with `EPERM`. The UTS namespace still belongs to the node's user namespace, where this process has nothing new: "Privileged operations on resources governed by the nonuser namespace require that the process has the necessary capabilities in the user namespace that owns the nonuser namespace" (from the docs, `user_namespaces(7)`).

Create the UTS namespace in the same call, and the new user namespace owns it:

```console runnable
$ unshare --user --map-root-user --uts sh -c 'hostname x; hostname'; hostname
x
node1
```

**`x`** inside, **`node1`** outside. This ownership is what makes rootless Docker possible (*Rootless mode* in [[engine-hardening]]): an unprivileged user maps itself to root in a user namespace and creates every other namespace from there.

## Cgroup: a cgroup root of your own

```console runnable
$ sudo unshare --cgroup cat /proc/self/cgroup; cat /proc/self/cgroup
0::/
0::/init
```

- **`0::/`**: in a new cgroup namespace, the cgroup the process was in becomes its root.
- **`0::/init`**: outside, the same shell's cgroup is `/init`. "Cgroup namespaces virtualize the view of a process's cgroups (see cgroups(7)) as seen via /proc/pid/cgroup and /proc/pid/mountinfo" (from the docs, `cgroup_namespaces(7)`).

## Namespaces that outlive their processes

"Absent any other factors, a namespace is automatically torn down when the last process in the namespace terminates or leaves the namespace" (from the docs, `namespaces(7)`). One factor that keeps it: "An open file descriptor or a bind mount exists for the corresponding /proc/pid/ns/* file". Give `unshare` a file after the namespace option and it makes that bind mount:

```console runnable
$ touch /home/learner/lab/ns/uts; sudo unshare --uts=/home/learner/lab/ns/uts hostname lab-box; echo "exit $?"; hostname; sudo nsenter --uts=/home/learner/lab/ns/uts hostname
exit 0
node1
lab-box
```

- **`exit 0`**: `hostname lab-box` ran in a new UTS namespace and exited. No process is left in it.
- **`node1`**: the node's name did not change.
- **`lab-box`**: `nsenter --uts=<file>` entered the namespace through the file, and the hostname is still there.

```console runnable
$ grep /home/learner/lab/ns/uts /proc/self/mountinfo | cut -d' ' -f4,5,9; stat -c '%s bytes, inode %i' /home/learner/lab/ns/uts; readlink /proc/self/ns/uts
uts:[4026533513] /home/learner/lab/ns/uts nsfs
0 bytes, inode 4026533513
uts:[4026533374]
```

- **`uts:[4026533513] ~/lab/ns/uts nsfs`**: the namespace is mounted on the file, as dockerd's are on `/run/docker/netns/`.
- **`0 bytes, inode 4026533513`**: `stat` on the file reports the namespace's own inode.
- **`uts:[4026533374]`**: the shell's own UTS namespace, a different one.

Unmount it, and with no process and no mount left, the namespace is gone:

```console runnable
$ sudo umount /home/learner/lab/ns/uts; sudo nsenter --uts=/home/learner/lab/ns/uts hostname; echo "exit $?"
nsenter: reassociate to namespace 'ns/uts' failed: Invalid argument
exit 1
```

**`reassociate to namespace 'ns/uts' failed: Invalid argument`**: the file is now an ordinary empty file, not a namespace, so `setns` refuses it. `unshare(1)` says the same: "Once a persistent namespace is no longer needed, it can be unpersisted by using umount(8) to remove the bind mount".

```task
id: persistent-uts
title: A hostname with no process
goal: "Create a UTS namespace that persists at `~/lab/ns/uts`, with the hostname **lab-box**. The node's own hostname must not change."
hints:
  - "The file must exist before unshare can bind the namespace onto it."
  - "`unshare --uts=<file> <command>`"
setup: mkdir -p /home/learner/lab/ns
checks:
  - name: The namespace at ~/lab/ns/uts has hostname lab-box
    run: sudo nsenter --uts=/home/learner/lab/ns/uts hostname
    expect: lab-box
  - name: The node keeps its hostname
    run: '[ "$(hostname)" = "$(cat /etc/hostname)" ] && echo unchanged'
    expect: unchanged
solution: |
  touch /home/learner/lab/ns/uts
  sudo unshare --uts=/home/learner/lab/ns/uts hostname lab-box
```

## A network namespace, wired by hand

`ip netns` manages persistent network namespaces the same way, with files in `/run/netns`:

```console runnable
$ sudo ip netns add lab; sudo ip netns list; ls -l /run/netns; sudo ip netns exec lab ip -br link
lab
total 0
-r--r--r-- 1 root root 0 Oct  5 16:59 lab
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

- **`lab`** and the file **`/run/netns/lab`**: an empty file with the namespace mounted on it. `ip netns list` reads only `/run/netns`, so Docker's namespaces in `/run/docker/netns` are not listed.
- **`lo DOWN`**: a new network namespace has a loopback interface, down, and no address.
- **`tunl0@NONE`** to **`ip6gre0@NONE`**: nine tunnel devices, all down. The node's kernel has those tunnel drivers loaded, and each creates a fallback device in every new network namespace. The kernel's description of `fb_tunnels_only_for_init_net`: "value = 0; respective fallback tunnels are created when module is loaded in every net namespaces (backward compatible behavior)" (from the docs, `Documentation/admin-guide/sysctl/net.rst`). Containers have them too, which is why a container's `eth0` is interface number 11.

A **veth pair** is two interfaces joined like the ends of a cable: what goes in one comes out of the other. "A virtual network (veth(4)) device pair provides a pipe-like abstraction that can be used to create tunnels between network namespaces" (from the docs, `network_namespaces(7)`).

```console runnable
$ sudo ip link add veth-host type veth peer name veth-lab; ip -br link show type veth | grep veth-
veth-lab@veth-host DOWN           66:65:18:cf:95:f9 <BROADCAST,MULTICAST,M-DOWN>
veth-host@veth-lab DOWN           fe:e1:0c:4a:8a:c4 <BROADCAST,MULTICAST,M-DOWN>
```

- **`veth-lab@veth-host`** and **`veth-host@veth-lab`**: each end names its peer after the `@`.
- **`DOWN`** and **`M-DOWN`**: both ends are down. `M-DOWN` means the device this one is linked to, here its peer, is not up: `ip` reads the linked device's flags and prints it when `!(m_flag & IFF_UP)` (from the source, iproute2 `lib/utils.c`).

Move one end into `lab`:

```console runnable
$ sudo ip link set veth-lab netns lab; ip -br link show veth-host; sudo ip netns exec lab ip -br link show veth-lab
veth-host@if2240 DOWN           fe:e1:0c:4a:8a:c4 <BROADCAST,MULTICAST>
veth-lab@if2241  DOWN           66:65:18:cf:95:f9 <BROADCAST,MULTICAST>
```

- **`veth-host@if2240`**: the peer is now in another namespace, so the node shows only its **interface index** there, 2240, and no longer checks whether it is up: `M-DOWN` is gone.
- **`veth-lab@if2241`**: inside `lab`, the peer is index 2241 in the node's namespace. A container's `eth0@ifN` reads the same way.

Give each end an address and bring it up:

```console runnable
$ sudo ip addr add 10.200.0.1/24 dev veth-host; sudo ip link set veth-host up; sudo ip netns exec lab ip addr add 10.200.0.2/24 dev veth-lab; sudo ip netns exec lab ip link set veth-lab up; ip -br addr show veth-host; sudo ip netns exec lab ip -br addr
veth-host@if2240 UP             10.200.0.1/24 fe80::fce1:cff:fe4a:8ac4/64
lo               DOWN
tunl0@NONE       DOWN
gre0@NONE        DOWN
gretap0@NONE     DOWN
erspan0@NONE     DOWN
ip_vti0@NONE     DOWN
ip6_vti0@NONE    DOWN
sit0@NONE        DOWN
ip6tnl0@NONE     DOWN
ip6gre0@NONE     DOWN
veth-lab@if2241  UP             10.200.0.2/24 fe80::6465:18ff:fecf:95f9/64
```

- **`veth-host@if2240 UP 10.200.0.1/24`** and the `fe80::` address: the kernel added an IPv6 link-local address when the interface came up.
- Inside: **`lo DOWN`** still, and **`veth-lab@if2241 UP 10.200.0.2/24`**.

```console runnable
$ ping -c 1 -W 2 10.200.0.2 | head -2; sudo ip netns exec lab ping -c 1 -W 2 10.200.0.2 | tail -2; sudo ip netns exec lab ip link set lo up; sudo ip netns exec lab ping -c 1 -W 2 10.200.0.2 | head -2
PING 10.200.0.2 (10.200.0.2) 56(84) bytes of data.
64 bytes from 10.200.0.2: icmp_seq=1 ttl=64 time=1.05 ms
1 packets transmitted, 0 received, 100% packet loss, time 0ms

PING 10.200.0.2 (10.200.0.2) 56(84) bytes of data.
64 bytes from 10.200.0.2: icmp_seq=1 ttl=64 time=0.051 ms
```

- **`64 bytes from 10.200.0.2`**: the node reaches the namespace through the pair.
- **`100% packet loss`**: inside `lab`, pinging its own address fails. Traffic to a local address goes through `lo`, which is down.
- After **`ip link set lo up`**, the same ping answers in **`0.051 ms`**. runc brings `lo` up in every container with a network namespace of its own: for a private network namespace it adds `configs.Network{Type: "loopback"}` (from the source, runc `libcontainer/specconv/spec_linux.go`).

```console runnable
$ ip route get 10.200.0.2; sudo ip netns exec lab ip route; sudo ip netns exec lab ping -c 1 -W 2 172.17.0.1 2>&1 | tail -1
10.200.0.2 dev veth-host src 10.200.0.1 uid 1000
    cache
10.200.0.0/24 dev veth-lab proto kernel scope link src 10.200.0.2
ping: connect: Network is unreachable
```

- **`10.200.0.2 dev veth-host src 10.200.0.1`**: the node's route to the namespace goes out of `veth-host`, from the route the kernel added with the address.
- **`10.200.0.0/24 dev veth-lab proto kernel scope link`**: the namespace's only route, also added with the address.
- **`ping: connect: Network is unreachable`**: `172.17.0.1`, Docker's bridge address on the node, is outside `10.200.0.0/24`, and the namespace has no default route.

```console runnable
$ sudo ip netns exec lab ip route add default via 10.200.0.1; sudo ip netns exec lab ping -c 1 -W 2 172.17.0.1 | head -2
PING 172.17.0.1 (172.17.0.1) 56(84) bytes of data.
64 bytes from 172.17.0.1: icmp_seq=1 ttl=64 time=0.103 ms
```

With **`default via 10.200.0.1`**, the namespace sends everything else to the node, and the node answers for `172.17.0.1`, one of its own addresses. Docker's bridge driver does the same for every container: one end of a veth is the container's `eth0`, the other is attached to the `docker0` bridge, and the container's default route points at the bridge's address ([[networking]]).

Deleting the namespace destroys the veth inside it, and the pair with it:

```console runnable
$ sudo ip netns delete lab; ip -br link show veth-host; sleep 1; ip -br link show veth-host; echo "exit $?"
veth-host@if2240 UP             fe:e1:0c:4a:8a:c4 <BROADCAST,MULTICAST,UP,LOWER_UP>
Device "veth-host" does not exist.
exit 1
```

- **`veth-host@if2240 UP`**: right after `ip netns delete`, the node's end still exists. The kernel frees a network namespace in the background. (The index is 2240 here because this line comes from a second run of the script; the previous `veth-host` had been removed.)
- **`Device "veth-host" does not exist.`**: a second later it is gone. "When a namespace is freed, the veth(4) devices that it contains are destroyed" (from the docs, `network_namespaces(7)`), and a veth never lives without its peer.

```task
id: netns-veth
title: Wire a namespace to the node
goal: "Create a network namespace **lab**. Connect it with a veth pair: **veth-host** on the node with `10.200.0.1/24`, and **veth-lab** inside lab with `10.200.0.2/24`. The node must be able to ping `10.200.0.2`."
hints:
  - "`ip link add veth-host type veth peer name veth-lab`, then move veth-lab with `ip link set … netns lab`."
  - "Both ends have to be up."
setup: |
  sudo ip netns delete lab 2>/dev/null
  sudo ip link delete veth-host 2>/dev/null
  true
checks:
  - name: veth-lab has 10.200.0.2/24 inside lab
    run: sudo ip netns exec lab ip -4 -o addr show veth-lab | awk '{print $4}'
    expect: 10.200.0.2/24
  - name: veth-host has 10.200.0.1/24 on the node
    run: ip -4 -o addr show veth-host | awk '{print $4}'
    expect: 10.200.0.1/24
  - name: The node reaches 10.200.0.2
    run: ping -c 1 -W 2 10.200.0.2 >/dev/null && echo reachable
    expect: reachable
solution: |
  sudo ip netns add lab
  sudo ip link add veth-host type veth peer name veth-lab
  sudo ip link set veth-lab netns lab
  sudo ip addr add 10.200.0.1/24 dev veth-host
  sudo ip link set veth-host up
  sudo ip netns exec lab ip addr add 10.200.0.2/24 dev veth-lab
  sudo ip netns exec lab ip link set veth-lab up
```

## nsenter: step into a container

`nsenter` runs a command in the namespaces of an existing process. `-t` names the process, and one option per type picks which of its namespaces to enter:

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); echo $pid; sudo nsenter -t $pid -u hostname; sudo nsenter -t $pid -n ss -ltn
19234
cbcce8554b51
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
LISTEN 0      511             [::]:80           [::]:*
```

- **`19234`**: nginx's main PID on the node, from `docker inspect`.
- **`cbcce8554b51`**: with **`-u`**, only the UTS namespace: the container's hostname.
- **`LISTEN 0 511 0.0.0.0:80`** and **`[::]:80`**: with **`-n`**, only the network namespace. `ss` is the node's program, run from the node's filesystem, but it sees the container's sockets.

The image has no `ss`:

```console runnable
$ docker exec web ss -ltn; echo "exit $?"
OCI runtime exec failed: exec failed: unable to start container process: exec: "ss": executable file not found in $PATH
exit 127
```

**`executable file not found in $PATH`**, exit **127**: `docker exec` runs inside every namespace of the container, mount namespace included, so it can use only the image's programs. That is the everyday use of `nsenter -n`: debug a container's network with the node's tools.

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); sudo nsenter -t $pid -n ip -br addr show eth0; ip -br link show master docker0
eth0@if2242      UP             172.17.0.2/16
vethb90b28e@if11 UP             e2:08:e3:62:d8:4c <BROADCAST,MULTICAST,UP,LOWER_UP>
```

- **`eth0@if2242 UP 172.17.0.2/16`**: the container's `eth0`, whose peer is interface 2242 on the node.
- **`vethb90b28e@if11`**: on the node, the veth attached to `docker0` (`master docker0`), whose peer is interface 11 inside the container: `lo`, the nine fallback tunnels, then `eth0`.

`nsenter` from the node also keeps the node's privileges:

```console runnable
$ docker exec web hostname renamed; echo "exit $?"; pid=$(docker inspect -f '{{.State.Pid}}' web); sudo nsenter -t $pid -u hostname renamed; docker exec web hostname; docker exec web cat /etc/hostname
hostname: sethostname: Operation not permitted
exit 1
renamed
cbcce8554b51
```

- **`sethostname: Operation not permitted`**, exit **1**: inside the container, root lacks `CAP_SYS_ADMIN`, which `sethostname` requires.
- `nsenter -t $pid -u hostname renamed` printed nothing and succeeded, and **`docker exec web hostname`** now prints **`renamed`**: the change is in the container's UTS namespace, for every process in it.
- **`cbcce8554b51`**: `/etc/hostname` still holds the old name. It is a file Docker bind-mounts from the container's folder, and `hostname` does not write it.

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); docker exec web grep -E 'CapEff|Seccomp:' /proc/self/status; sudo nsenter -t $pid -a grep -E 'CapEff|Seccomp:' /proc/self/status
CapEff:	00000000a80425fb
Seccomp:	2
CapEff:	000001ffffffffff
Seccomp:	0
```

- **`CapEff: 00000000a80425fb`** and **`Seccomp: 2`**: a process from `docker exec` has the container's 14 capabilities and the seccomp filter (mode 2).
- **`CapEff: 000001ffffffffff`** and **`Seccomp: 0`**: the same check through `nsenter -a`, in every namespace of the container, has all capabilities and no filter. Namespaces decide what a process sees; capabilities and seccomp decide what it may do, and `nsenter` adds none of them.

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); sudo nsenter -t $pid -a ps -o pid,user,args; sudo nsenter -t $pid -a cat /proc/self/cgroup
PID   USER     COMMAND
    1 root     nginx: master process nginx -g daemon off;
   30 nginx    nginx: worker process
   31 nginx    nginx: worker process
   32 nginx    nginx: worker process
   33 nginx    nginx: worker process
   65 root     ps -o pid,user,args
0::/../../init
```

- **`-a`**: "Enter all namespaces of the target process" (from the docs, `nsenter(1)`). The mount namespace too, so `ps` is the image's BusyBox `ps` (its columns, `PID USER COMMAND`), and it lists the container's processes: nginx's master, four workers and `ps` itself as **`65`**.
- **`0::/../../init`**: the cgroup namespace was entered, but the process did not move into the container's cgroup. It is still in the node's `/init`, which, seen from the container's cgroup root `/docker/<id>`, is two levels up and across.

```console runnable
$ pid=$(docker inspect -f '{{.State.Pid}}' web); sudo nsenter -t $pid -a sh -c 'cat /proc/self/cgroup; echo $$' & sleep 1; wait; cat /sys/fs/cgroup/docker/$(docker inspect -f '{{.Id}}' web)/cgroup.procs
0::/../../init
67
19234
19282
19283
19284
19285
```

The shell that `nsenter` started is **`67`** inside, yet the container's `cgroup.procs` lists only nginx's five PIDs (**`19234`** and its workers). A process entered with `nsenter` is not counted against the container's memory or PID limits. A `docker exec` process is placed in the container's cgroup: earlier, `docker exec web cat /proc/self/cgroup` printed `0::/`, the container's own cgroup.

```command
id: nsenter-net
question: "The variable `pid` holds a container's main PID. Run `ip addr` in that container's network namespace, with the node's `ip`."
accept:
  - nsenter -t $pid -n ip addr
  - nsenter --target $pid --net ip addr
pattern: '^nsenter (-t|--target) \$pid (-n|--net) ip (a|addr)$'
placeholder: nsenter …
```

```task
id: rename-web
title: Change what docker exec cannot
goal: "Container **web** runs nginx. Change its hostname to **renamed** without restarting it. `docker exec` is not allowed to; the node is."
hints:
  - "nsenter's `-u` enters only the UTS namespace."
setup: |
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web nginx:alpine >/dev/null
  docker inspect -f '{{.State.StartedAt}}' web > /home/learner/lab/web-started
checks:
  - name: web sees the hostname renamed
    run: docker exec web hostname
    expect: renamed
  - name: web was not restarted
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" web)" = "$(cat /home/learner/lab/web-started)" ] && echo same'
    expect: same
solution: sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -u hostname renamed
```

## Sharing namespaces between containers

Docker can put a new container into another container's namespaces instead of new ones. In `config.json` that is a namespace with a `path` (*The OCI specs, by hand*):

```console runnable
$ docker run --rm --pid container:web alpine:3.22 ps -o pid,args
PID   COMMAND
    1 nginx: master process nginx -g daemon off;
   30 nginx: worker process
   31 nginx: worker process
   32 nginx: worker process
   33 nginx: worker process
   69 ps -o pid,args
```

`--pid container:web` gives the Alpine container nginx's PID namespace: it sees nginx as **PID 1** and its workers, and its own `ps` as **`69`**. Debugging tools use this to inspect a container that has none.

```console runnable
$ docker run --rm --network container:web alpine:3.22 wget -qO- localhost | grep title; docker run --rm --uts host alpine:3.22 hostname
<title>Welcome to nginx!</title>
node1
```

- **`<title>Welcome to nginx!</title>`**: with `--network container:web`, `localhost` is nginx's loopback, so the Alpine container reaches nginx on port 80 without any published port.
- **`node1`**: `--uts host` shares the node's UTS namespace, so the container's hostname is the node's.

Each type has its own flag: `--pid`, `--network`, `--ipc`, `--uts` and `--userns` take `host` or `container:<name>` (not every type takes both), and `--cgroupns` takes `host` or `private`. *The Docker security model* in [[security]] shows what `host` opens up.

```mistakes Common mistakes
- **`unshare --pid` without `--fork`.** `unshare` itself never enters the new PID namespace. The command's first child becomes PID 1, and once it exits every later fork fails with "Out of memory".
- **Forgetting `--mount-proc`.** `/proc` still belongs to the node's PID namespace: `/proc/self` resolves to the node's number and procps' `ps` fails with "fatal library error, lookup self".
- **Expecting `ip netns list` to show Docker's namespaces.** It reads `/run/netns`; Docker keeps its own in `/run/docker/netns`. Use `nsenter --net=<SandboxKey>` or `nsenter -t <pid> -n`.
- **A veth end down, or `lo` down.** Both ends need `ip link set … up`, an address in the same subnet, and a namespace pings even its own address only through `lo`.
- **Treating `nsenter` as `docker exec`.** It keeps the node's capabilities, skips seccomp and stays in the node's cgroup, so it can do what the container cannot, and its processes escape the container's limits.
- **Using a user namespace's root for everything.** Root in a new user namespace has capabilities only over namespaces that user namespace owns, so `hostname` fails until the UTS namespace is created with it.
- **Leaving a persistent namespace behind.** A namespace bound to a file lives until it is unmounted; `ip netns delete` and `umount` free it.
```
