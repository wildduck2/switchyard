---
id: security-model
title: The Docker security model
summary: "A container is a process on the host with walls around it. Measure each wall: the namespaces that decide what it sees and the host modes that remove them, the one kernel every container shares, the user ID that stays root, the cgroups that limit nothing until you set limits, and the daemon whose socket is root on the host, even mounted read-only. Everything else in this module builds on this picture."
minutes: 35
objectives:
  - Find a container's namespaces from the host, compare them with the host's, and explain what each `host` mode removes
  - Explain why a container shares the host's kernel and user IDs, and what that means for root in a container
  - Show that cgroups limit nothing by default, and what a PID limit does to a fork bomb and to `docker exec`
  - Explain why access to the Docker socket, or the `docker` group, equals root on the host, even with a read-only mount
  - List Docker's default protections and what turns each one off, and read the daemon's security options
sources:
  - title: Docker Engine security
    url: https://docs.docker.com/engine/security/
  - title: namespaces(7) manual page
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
  - title: Rootless mode
    url: https://docs.docker.com/engine/security/rootless/
  - title: Isolate containers with a user namespace
    url: https://docs.docker.com/engine/security/userns-remap/
resources:
  - title: "Moby docker-v29.8.1: daemon/oci_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/oci_linux.go
    kind: reference
    note: "WithNamespaces: which namespaces a container gets, and how each host mode and userns-remap change the list."
  - title: "Moby docker-v29.8.1: daemon/pkg/oci/defaults.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/pkg/oci/defaults.go
    kind: reference
    note: "The default spec: namespaces, masked and read-only paths, device rules."
  - title: "Protect the Docker daemon socket"
    url: https://docs.docker.com/engine/security/protect-access/
    kind: docs
    note: "If the daemon must be reachable remotely: SSH or TLS, never plain TCP."
  - title: "Docker security non-events"
    url: https://docs.docker.com/engine/security/non-events/
    kind: docs
    note: "Real kernel vulnerabilities that the default container protections already blocked."
  - title: "CIS Docker Benchmark"
    url: https://www.cisecurity.org/benchmark/docker
    kind: guide
    note: "The industry checklist for hardening Docker hosts and containers."
  - title: "Docker Bench for Security"
    url: https://github.com/docker/docker-bench-security
    kind: tool
    note: "A script that checks a host against the CIS benchmark."
  - title: "Container Security (Liz Rice)"
    url: https://www.oreilly.com/library/view/container-security/9781492056690/
    kind: book
    note: "The best single book on how namespaces, cgroups and capabilities protect containers."
---

A container is a process on the host, started with walls around it. This lesson takes the docs' *Docker Engine security* page apart and measures each wall on Docker 29.8.1: the namespaces that decide what a container sees, the shared kernel, the user ID that stays root, the control groups that limit what it uses, and the daemon whose API is root on the host. The next lessons tighten each part: *Capabilities and privileges*, *Seccomp and security profiles*, *Running as non-root*, *Read-only root filesystem*.

"There are four major areas to consider when reviewing Docker security" (from the docs):

- "The intrinsic security of the kernel and its support for namespaces and cgroups"
- "The attack surface of the Docker daemon itself"
- "Loopholes in the container configuration profile, either by default, or when customized by users"
- "The "hardening" security features of the kernel and how they interact with containers"

```diagram security-layers
```

## Namespaces: what a container sees

"Namespaces provide the first and most straightforward form of isolation. Processes running within a container cannot see, and even less affect, processes running in another container, or in the host system" (from the docs).

A namespace gives a group of processes their own copy of one kind of kernel resource. Linux has eight kinds (from the man page, *namespaces(7)*):

| Namespace | Isolates |
|---|---|
| Cgroup | Cgroup root directory |
| IPC | System V IPC, POSIX message queues |
| Network | Network devices, stacks, ports, etc. |
| Mount | Mount points |
| PID | Process IDs |
| Time | Boot and monotonic clocks |
| User | User and group IDs |
| UTS | Hostname and NIS domain name |

Docker's starting list (from the source, `daemon/pkg/oci/defaults.go`):

```go
			Namespaces: []specs.LinuxNamespace{
				{Type: specs.MountNamespace},
				{Type: specs.NetworkNamespace},
				{Type: specs.TimeNamespace},
				{Type: specs.UTSNamespace},
				{Type: specs.PIDNamespace},
				{Type: specs.IPCNamespace},
			},
```

Mount, network, time, UTS, PID and IPC: six. `WithNamespaces` in `daemon/oci_linux.go` then adjusts the list for each container: a **user** namespace only when the daemon runs with `userns-remap`, a **cgroup** namespace when the container's cgroup namespace mode is `private` (the default on cgroup v2), and each `--network`, `--pid`, `--ipc` and `--uts` set to `host` removes that one. The time namespace goes when the kernel is too old:

```go
		// Remove time-namespace if not supported. We can remove this once we
		// drop support for kernel < 5.6.
		sysInfo, err := daemon.RawSysInfo()
		if err != nil {
			return errdefs.System(err)
		}
		if !sysInfo.TimeNamespaces {
			oci.RemoveNamespace(s, specs.TimeNamespace)
		}
```

### A container's namespaces

```console runnable
$ docker run -d --name ns1 busybox sleep 1d
45c618cd00383434cdba03ab593d58cd27625f8151b8931dfcf7a71961074fc7
```

```console runnable
$ docker run -d --name ns1 busybox sleep 1d >/dev/null; PID=$(docker inspect -f '{{.State.Pid}}' ns1); sudo ls -l /proc/$PID/ns | awk 'NR>1 {print $9, $10, $11}'
cgroup -> cgroup:[4026533514]
ipc -> ipc:[4026533512]
mnt -> mnt:[4026533510]
net -> net:[4026533515]
pid -> pid:[4026533513]
pid_for_children -> pid:[4026533513]
time -> time:[4026533643]
time_for_children -> time:[4026533643]
user -> user:[4026531837]
uts -> uts:[4026533511]
```

`docker inspect -f '{{.State.Pid}}'` gives the PID of the container's first process **as the node sees it**. `/proc/PID/ns` holds one link per namespace (only root may read them for another user's process, hence `sudo`): the kind and a number, the namespace's inode, which identifies it. (`pid_for_children` and `time_for_children` are where that process's future children go: the same here.)

```console runnable
$ PID=$(docker inspect -f '{{.State.Pid}}' ns1); for n in cgroup ipc mnt net pid time user uts; do a=$(readlink /proc/self/ns/$n); b=$(sudo readlink /proc/$PID/ns/$n); [ "$a" = "$b" ] && s=shared || s=own; printf '%-7s %-22s %-22s %s\n' $n $a $b $s; done
cgroup  cgroup:[4026533377]    cgroup:[4026533514]    own
ipc     ipc:[4026533375]       ipc:[4026533512]       own
mnt     mnt:[4026533373]       mnt:[4026533510]       own
net     net:[4026533378]       net:[4026533515]       own
pid     pid:[4026533376]       pid:[4026533513]       own
time    time:[4026533506]      time:[4026533643]      own
user    user:[4026531837]      user:[4026531837]      shared
uts     uts:[4026533374]       uts:[4026533511]       own
```

The same links compared with the node's own shell (`/proc/self`): the second column is the node, the third the container. Seven of eight are the container's own. **`user` is shared**: `user:[4026531837]` in both. Without a user namespace, user IDs mean the same thing inside and outside: the container's root is the host's root.

### PID: its own process tree

```console runnable
$ docker exec ns1 ps
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 1d
    7 root      0:00 ps
```

Inside, `ps` sees two processes: `sleep 1d` as **PID 1**, and `ps` itself. Nothing of the node.

```console runnable
$ PID=$(docker inspect -f '{{.State.Pid}}' ns1); grep -E '^(Name|NSpid|Uid|Gid|CapEff)' /proc/$PID/status
Name:	sleep
Uid:	0	0	0	0
Gid:	0	0	0	0
NSpid:	21841	1
CapEff:	00000000a80425fb
```

The node sees the same process through `/proc/21841/status`. `NSpid: 21841	1` lists its PID in each PID namespace it belongs to, from the outermost: 21841 on the node, 1 in the container. `Uid` and `Gid` are four zeros each (real, effective, saved, filesystem): root. `CapEff` is the default fourteen (*Capabilities and privileges*).

```console runnable
$ ps -e -o pid,user,args | grep '[s]leep 1d'
  21841 root     sleep 1d
```

The node's `ps` (`-e` lists every process, not only yours): PID 21841, user `root`, `sleep 1d`. A container's processes are ordinary processes of the host, visible, signalable and traceable by the host's root. (The brackets in `[s]leep` keep `grep` from matching its own command line.)

```console runnable
$ docker run --rm --pid host busybox sh -c 'ps | wc -l; ps | grep -c dockerd'
15
6
```

`--pid host` drops the PID namespace: the container's `ps` lists the node's processes, 15 lines with its header, and 6 of them mention `dockerd`, the daemon among them. Everything running on the node is now visible from the container.

### UTS and network

```console runnable
$ docker exec ns1 hostname; hostname; docker exec ns1 ip -br addr 2>/dev/null || docker exec ns1 ip addr | grep -E '^[0-9]|inet '
45c618cd0038
node1
1: lo: <LOOPBACK,UP,LOWER_UP> mtu 65536 qdisc noqueue qlen 1000
    inet 127.0.0.1/8 scope host lo
2: tunl0@NONE: <NOARP> mtu 1480 qdisc noop qlen 1000
3: gre0@NONE: <NOARP> mtu 1476 qdisc noop qlen 1000
4: gretap0@NONE: <BROADCAST,MULTICAST> mtu 1462 qdisc noop qlen 1000
5: erspan0@NONE: <BROADCAST,MULTICAST> mtu 1450 qdisc noop qlen 1000
6: ip_vti0@NONE: <NOARP> mtu 1480 qdisc noop qlen 1000
7: ip6_vti0@NONE: <NOARP> mtu 1428 qdisc noop qlen 1000
8: sit0@NONE: <NOARP> mtu 1480 qdisc noop qlen 1000
9: ip6tnl0@NONE: <NOARP> mtu 1452 qdisc noop qlen 1000
10: ip6gre0@NONE: <NOARP> mtu 1448 qdisc noop qlen 1000
11: eth0@if361: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue
    inet 172.17.0.2/16 brd 172.17.255.255 scope global eth0
```

The container's hostname is its short ID, `45c618cd0038`; the node's is `node1`. The container has its own interfaces: `lo`, `eth0` with `172.17.0.2/16`, and a row of tunnel devices (`tunl0`, `gre0`, `sit0`...) in the `DOWN` state: the kernel creates one of each in every new network namespace when their modules are loaded. "Each container also gets its own network stack, meaning that a container doesn't get privileged access to the sockets or interfaces of another container" (from the docs).

### Sharing the host's namespaces

```console runnable
$ docker run -d --name hostns --pid host --network host --uts host --ipc host busybox sleep 1d >/dev/null; PID=$(docker inspect -f '{{.State.Pid}}' hostns); for n in cgroup ipc mnt net pid time user uts; do a=$(readlink /proc/self/ns/$n); b=$(sudo readlink /proc/$PID/ns/$n); [ "$a" = "$b" ] && s=shared || s=own; printf '%-7s %s\n' $n $s; done
cgroup  own
ipc     shared
mnt     own
net     shared
pid     shared
time    own
user    shared
uts     shared
```

`--pid host --network host --uts host --ipc host`: those four are now shared with the node. The mount namespace stays the container's own (its own root filesystem), and so does the cgroup namespace (`--cgroupns host` would share it).

```console runnable
$ docker exec hostns sh -c 'hostname; ps | grep -c .; ip addr | grep -c "^[0-9]"'; ip addr | grep -c '^[0-9]'
node1
16
13
13
```

The container's `hostname` is `node1`, it counts the node's 16 processes, and it sees the node's 13 interfaces, the same count as the node's own `ip addr`. Every `host` mode takes one wall away. `--network host` is common for performance or for tools that watch the host's network; each one should be a decision, not a default.

### Cgroup namespace

```console runnable
$ docker exec ns1 cat /proc/1/cgroup; PID=$(docker inspect -f '{{.State.Pid}}' ns1); cat /proc/$PID/cgroup
0::/
0::/docker/45c618cd00383434cdba03ab593d58cd27625f8151b8931dfcf7a71961074fc7
```

Inside, `/proc/1/cgroup` says `0::/`: the container's cgroup looks like the root. From the node, the same process is in `/docker/45c618cd...`. The cgroup namespace hides where the container sits in the host's tree.

## One kernel for everyone

```console runnable
$ uname -r; docker run --rm busybox uname -r; docker run --rm alpine:3.22 uname -r
6.12.76-linuxkit
6.12.76-linuxkit
6.12.76-linuxkit
```

The node, a `busybox` container and an `alpine:3.22` container report the same kernel, `6.12.76-linuxkit`. A container has no kernel of its own: every system call from every container goes to this one. A kernel bug reachable through a system call is reachable from every container, which is why the docs list "the intrinsic security of the kernel" first, and why Docker filters system calls with seccomp and removes capabilities: to shrink the part of the kernel a container can reach.

## Root in a container is root

```console runnable
$ docker run --rm busybox id; docker run --rm -v /home/learner/lab/sm:/data busybox sh -c 'echo from-container > /data/made-by-root'; ls -ln /home/learner/lab/sm/made-by-root
uid=0(root) gid=0(root) groups=0(root),10(wheel)
-rw-r--r-- 1 0 0 15 Oct  5 01:30 /home/learner/lab/sm/made-by-root
```

The default user is root (`uid=0`). The file it wrote into a bind-mounted folder belongs to UID 0 on the node: `ls -ln` shows `0 0`. The user namespace is shared, so nothing translates the ID on the way out.

Docker keeps that root weaker than the host's: fourteen capabilities instead of 41, a seccomp filter, masked and read-only paths in `/proc` and `/sys`. Those are walls, not a different identity. If a process gets past them, through a kernel bug, a host folder mounted into the container, or a setting like `--privileged`, it's root on the host. Two features change the identity itself:

- **User namespace remapping** (`userns-remap` in daemon.json) maps the container's UID 0 to an unprivileged range of host UIDs. "This facility is available but not enabled by default" (from the docs).
- **Rootless mode** runs the daemon and its containers as an ordinary user.

Both are in [[engine-hardening]], with their limits. Without either, the rule is *Running as non-root*: a process that doesn't need root shouldn't run as root.

## Control groups: what a container uses

"They implement resource accounting and limiting... they also help ensure that each container gets its fair share of memory, CPU, disk I/O; and, more importantly, that a single container cannot bring the system down by exhausting one of those resources" (from the docs). And the limit of what they do: "while they do not play a role in preventing one container from accessing or affecting the data and processes of another container, they are essential to fend off some denial-of-service attacks" (from the docs).

Each container gets a folder of the host's cgroup tree, `/docker/ID` on this node, as shown above, and every limit is a file in it.

```console runnable
$ docker exec ns1 sh -c 'cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/pids.max /sys/fs/cgroup/cpu.max'
max
max
max 100000
```

The catch: **a container has no limits unless you set them**. `memory.max`, `pids.max` and the quota of `cpu.max` all say `max`. A default container can use all the memory and CPU of the host and start processes until the host's own limit. The cgroup only counts; *Memory, CPU, and PID limits* sets the numbers.

```console runnable
$ docker run -d --name forky --pids-limit 20 busybox sleep 1d >/dev/null; docker exec forky sh -c 'for i in $(seq 1 30); do sleep 300 & done; echo all started'; echo "exit $?"
sh: line 0: can't fork: Resource temporarily unavailable
exit 2
```

A container with `--pids-limit 20`, and a shell in it trying to start 30 `sleep`s. The kernel refused the fork once the cgroup held 20 processes: `can't fork: Resource temporarily unavailable`, and the shell gave up with status 2 before `echo all started`.

```console runnable
$ docker exec forky cat /sys/fs/cgroup/pids.max /sys/fs/cgroup/pids.current /sys/fs/cgroup/pids.events; docker inspect -f '{{.HostConfig.PidsLimit}}' forky; docker stats --no-stream --format '{{.Name}} {{.PIDs}}' forky
OCI runtime exec failed: exec failed: unable to start container process: error executing setns process: exit status 1; runc init error(s): nsexec-0[24164]: unable to spawn stage-1: Resource temporarily unavailable
20
forky 19
```

`docker exec` itself can't start a process in it any more: runc's `unable to spawn stage-1: Resource temporarily unavailable`. `HostConfig.PidsLimit` is `20`, and `docker stats` counts 19 processes:

```console runnable
$ docker top forky -o pid,args | awk 'NR>1 {print $2, $3}' | sort | uniq -c
      1 sleep 1d
     18 sleep 300
```

`docker top` lists them: `sleep 1d` and 18 `sleep 300`s; the shell that started them has exited. One slot is free, but runc's exec forks helper processes inside the container's cgroup before it runs the command (`stage-1` in the error), and that needs more than one.

```console runnable
$ docker exec forky echo hello; echo "exit $?"
OCI runtime exec failed: exec failed: unable to start container process: error executing setns process: exit status 1; runc init error(s): nsexec-0[24206]: unable to spawn stage-1: Resource temporarily unavailable
exit 128
```

Any `docker exec` fails the same way, with status 128.

```console runnable
$ docker rm -f forky
forky
```

`docker rm -f` still works: killing doesn't need a new process. The rest of the node is untouched, which is the point: a fork bomb in a container with a PID limit stops at the limit. Without one, it runs until the host's limit, and takes every container with it.

## The daemon: root behind an API

"Running containers (and applications) with Docker implies running the Docker daemon. This daemon requires `root` privileges unless you opt-in to Rootless mode... First of all, only trusted users should be allowed to control your Docker daemon" (from the docs).

The reason is the API itself: "Docker allows you to share a directory between the Docker host and a guest container; and it allows you to do so without limiting the access rights of the container. This means that you can start a container where the `/host` directory is the `/` directory on your host; and the container can alter your host filesystem without any restriction" (from the docs).

```console runnable
$ docker run --rm -v /:/host busybox chroot /host sh -c 'id; hostname; cat /etc/hostname; ls /home/learner/lab'
uid=0(root) gid=0(root) groups=0(root),10(uucp)
604484506dd4
node1
sm
```

`-v /:/host` mounts the node's whole filesystem at `/host`, and `chroot /host` makes it the root directory. The shell is now `uid=0` in the node's files: `/etc/hostname` says `node1`, and `~/lab` is the node's. `hostname` still prints the container's ID: chroot changes the files a process sees, not its namespaces.

```console runnable
$ docker run --rm -v /:/host busybox sh -c 'echo planted-by-a-container > /host/home/learner/lab/sm/planted'; ls -l /home/learner/lab/sm/planted; cat /home/learner/lab/sm/planted
-rw-r--r-- 1 root root 23 Oct  5 01:31 /home/learner/lab/sm/planted
planted-by-a-container
```

Writing works too: a file planted from a container appears on the node, owned by `root`. The daemon checked nothing: the API was asked for a bind mount of `/`, and that's a valid request.

```diagram daemon-socket
```

### Who can reach the API

"the REST API endpoint (used by the Docker CLI to communicate with the Docker daemon) changed in Docker 0.5.2, and now uses a Unix socket instead of a TCP socket bound on 127.0.0.1... You can then use traditional Unix permission checks to limit access to the control socket" (from the docs).

```console runnable
$ ls -l /var/run/docker.sock; grep '^docker:' /etc/group
srw-rw---- 1 root docker 0 Oct 13 11:04 /var/run/docker.sock
docker:x:999:learner
```

The socket belongs to `root` and the group `docker`, mode `rw-rw----`: root and members of `docker` can connect, nobody else. The `docker` group (GID 999 on this node) has one member, `learner`, which is why your `docker` commands need no `sudo`. On a host, adding a user to it with `usermod -aG docker USER` is how they get to run `docker` without `sudo`, and it is the same as giving them root: they can run the `-v /:/host` container above.

### The socket inside a container

Mounting the socket into a container hands that container the daemon:

```console runnable
$ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:cli docker ps --format '{{.Names}} {{.Image}}'
relaxed_grothendieck docker:cli
forky busybox
```

A `docker:cli` container with the socket lists the containers of the node, including itself (`relaxed_grothendieck`).

```console runnable
$ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock docker:cli docker run --rm -v /:/host busybox cat /host/etc/hostname
node1
```

And it starts a new container with the node's `/` mounted, reading the node's `/etc/hostname`. Whatever runs in a container that holds the socket is root on the host.

```console runnable
$ docker run --rm -v /var/run/docker.sock:/var/run/docker.sock:ro docker:cli docker run --rm busybox echo created through a read-only mount
created through a read-only mount
```

`:ro` doesn't help: the container still created and ran a new one. A read-only mount stops writes to the socket **file**, not connections through it. The Engine API has no read-only mode on this socket.

```console runnable
$ docker run --rm --user 1000 -v /var/run/docker.sock:/var/run/docker.sock docker:cli docker ps 2>&1 | tail -1
permission denied while trying to connect to the docker API at unix:///var/run/docker.sock
```

What does stop it is the socket's permissions, for a non-root user: user 1000 got `permission denied while trying to connect to the docker API`.

```console runnable
$ docker run --rm --user 1000 --group-add $(stat -c %g /var/run/docker.sock) -v /var/run/docker.sock:/var/run/docker.sock docker:cli sh -c 'id; docker ps --format {{.Names}}'
uid=1000 gid=0(root) groups=0(root),999(ping)
trusting_ellis
ns1
```

Until the container adds the socket's group, 999, with `--group-add`: then `docker ps` works. (The image's own `/etc/group` calls 999 `ping`; only the number counts.) *The API socket inside a container* in [[contexts-api-and-plugins]] goes further into what a container with the socket can do.

### The API on TCP

"You can also expose the REST API over HTTP if you explicitly decide to do so... Note that even if you have a firewall to limit accesses to the REST API endpoint from other hosts in the network, the endpoint can be still accessible from containers, and it can easily result in the privilege escalation. Therefore it is *mandatory* to secure API endpoints with HTTPS and certificates" (from the docs). The docs add that a daemon configured for HTTP without TLS fails "early on startup". Docker 29.8.1 doesn't fail yet: it logs a deprecation notice, waits 15 seconds, and listens anyway (*Protecting a remote daemon with TLS* shows the messages). Use SSH (`DOCKER_HOST=ssh://USER@HOST`) or mutual TLS; never plain TCP.

### What else the daemon takes in

"The daemon is also potentially vulnerable to other inputs, such as image loading from either disk with `docker load`, or from the network with `docker pull`" (from the docs). Two defences the docs name: images are extracted in a separate, chrooted process, and "all images are stored and accessed by the cryptographic checksums of their contents":

```console runnable
$ docker image inspect busybox -f '{{.Id}}'; docker image inspect busybox -f '{{json .RepoDigests}}'
sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
["busybox@sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e"]
```

The image's ID is a SHA-256 digest of its content, here the same digest as the registry's index (`RepoDigests`). A different image can't take its place under the same ID.

Finally, "if you run Docker on a server, it is recommended to run exclusively Docker on the server, and move all other services within containers controlled by Docker" (from the docs): anything else on the host, and every account that can reach the socket, is part of what an attacker can use.

## The configuration profile: Docker's defaults

The third area, "loopholes in the container configuration profile", is the set of protections every container gets unless someone turns them off. Each has its own lesson:

| Default | What it does | Turned off by |
|---|---|---|
| Namespaces | Own processes, network, mounts, hostname, IPC, clocks | `--pid host`, `--network host`, `--ipc host`, `--uts host`, `--cgroupns host` |
| 14 capabilities | Root without mounts, raw I/O, modules, ptrace... | `--cap-add`, `--privileged` (*Capabilities and privileges*) |
| Seccomp profile | Dozens of system calls refused, others only with a capability | `--security-opt seccomp=unconfined`, `--privileged` (*Seccomp and security profiles*) |
| Masked and read-only paths | `/proc/kcore`, `/proc/keys`... hidden; `/proc/sys`, `/sys` read-only | `--security-opt systempaths=unconfined`, `--privileged` |
| Device cgroup | Only null, zero, random, tty and a few others | `--device`, `--privileged` |
| AppArmor or SELinux | A policy on files and operations, where the host has one | `apparmor=unconfined`, `label=disable`, `--privileged` |

What Docker does **not** do by default: run as a non-root user, make the root filesystem read-only, limit memory, CPU or processes, remap user IDs, or check image signatures. Those are yours to add.

## Hardening features of the kernel

"Capabilities are just one of the many security features provided by modern Linux kernels. It is also possible to leverage existing, well-known systems like TOMOYO, AppArmor, SELinux, GRSEC, etc. with Docker" (from the docs).

```console runnable
$ docker info -f '{{json .SecurityOptions}}'; docker info -f 'cgroup {{.CgroupVersion}} driver {{.CgroupDriver}}'
["name=seccomp,profile=builtin","name=cgroupns"]
cgroup 2 driver cgroupfs
```

The daemon reports what it applies: `name=seccomp,profile=builtin`, the built-in seccomp profile for every container, and `name=cgroupns`, a private cgroup namespace by default. This node runs cgroup v2 with the `cgroupfs` driver. On hosts with AppArmor, such as Ubuntu and Debian, the list also has `name=apparmor`; with SELinux and a daemon started with `selinux-enabled`, `name=selinux`; and `name=userns`, `name=rootless` or `name=no-new-privileges` when the daemon is configured that way (*Capabilities and privileges* shows the last one).

```console runnable
$ cat /sys/kernel/security/lsm; echo
capability,bpf,landlock
```

The kernel's list of active security modules: `capability`, `bpf` and `landlock`. The linuxkit kernel of this sandbox has neither AppArmor nor SELinux, so Docker applies no profile of either kind.

The docs' examples of what else can harden a host:

- A kernel with GRSEC and PAX: "many safety checks, both at compile-time and run-time", system-wide, with nothing to configure in Docker.
- The distribution's templates: "we ship a template that works with AppArmor and Red Hat comes with SELinux policies for Docker" (*AppArmor and SELinux* in [[engine-hardening]]).
- Your own policies, with whichever access control system you use.

Signed images: the docs still describe Docker Content Trust, but it's gone from Docker CLI 29; verifying signatures is a step you add (*Signing and verification* in [[supply-chain-security]]).

## The docs' conclusion

"Docker containers are, by default, quite secure; especially if you run your processes as non-privileged users inside the container. You can add an extra layer of safety by enabling AppArmor, SELinux, GRSEC, or another appropriate hardening system" (from the docs).

Measured here, "quite secure" means: a container can't see the host's processes or interfaces, has 14 of 41 capabilities, and is filtered by seccomp. It doesn't mean: protected from the kernel's own bugs (one kernel for everyone), limited in what it consumes (no limits by default), or anything at all once someone with access to the socket decides otherwise.

```quiz
id: root-uid
question: A process runs as root inside a container on a normal Docker Engine. Which UID does the host's kernel see?
options:
  - A random high UID
  - text: 0, the same root, with fewer capabilities and filters around it
    correct: true
  - The UID of the user who ran docker
  - None; containers have no UIDs
explain: The container shares the host's user namespace (the same `user:[...]` link), so a file it writes into a bind mount belongs to UID 0. Only userns-remap or rootless mode change that.
```

```quiz
id: default-limits
question: Which resource limits does a container started with plain `docker run busybox` have?
options:
  - 1 GB of memory and 1 CPU
  - Half the host's memory
  - text: None; memory.max, pids.max and the CPU quota all say max
    correct: true
  - Whatever the image declares
explain: Cgroups count everything, but limit nothing until you set --memory, --cpus or --pids-limit.
```

```quiz
id: socket-mount
question: A monitoring container asks for `-v /var/run/docker.sock:/var/run/docker.sock:ro`. What does it get?
options:
  - Read-only access to container information
  - text: Full control of the Docker daemon, and through it root on the host
    correct: true
  - Nothing unless it runs as root
  - Access only to its own container
explain: ":ro stops writes to the socket file, not connections through it. A container with the socket started another container with the host's / mounted."
```

```quiz
id: chroot-hostname
question: A container runs `chroot /host` after `-v /:/host`. What does `hostname` print, and why?
options:
  - The host's name, because chroot enters the host
  - text: The container's ID, because chroot changes only the files the process sees, not its UTS namespace
    correct: true
  - Nothing, hostname fails after chroot
  - localhost
explain: "`cat /etc/hostname` shows the host's name: that's a file. `hostname` asks the kernel, which answers from the container's UTS namespace."
```

```command
id: secopts-cmd
question: Print the daemon's security options as JSON.
accept:
  - docker info --format '{{json .SecurityOptions}}'
  - docker info -f '{{json .SecurityOptions}}'
  - docker system info --format '{{json .SecurityOptions}}'
  - docker info --format "{{json .SecurityOptions}}"
pattern: '^docker (system )?info (-f|--format)[ =](''|")\{\{ ?json \.SecurityOptions ?\}\}(''|")$'
```

```command
id: host-pid-cmd
question: Print the PID that the node sees for the first process of the container `web`.
accept:
  - docker inspect -f '{{.State.Pid}}' web
  - docker inspect --format '{{.State.Pid}}' web
  - docker container inspect -f '{{.State.Pid}}' web
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.State\.Pid ?\}\}(''|") web$'
```

```mistakes
- **Adding people to the `docker` group casually.** It's root on the host.
- **Mounting the Docker socket** into containers that don't absolutely need it, and believing `:ro` makes it safe.
- **Assuming "it's in a container" means "it's contained"** while it runs as root, with host mounts or host namespaces.
- **Leaving out resource limits.** A container without `--pids-limit` or `--memory` can take the whole host down.
- **`--pid host` or `--network host` by habit.** Each one removes a namespace.
- **Exposing the daemon on TCP without TLS.**
- **Running other services next to Docker on a server**, instead of in containers.
```

## Practice

```task
id: secopts
title: Look at the defaults
goal: |
  Save the daemon's security options, as JSON, into `~/lab/m10/secopts.json`. Save the UID that a default `alpine:3.22` container runs as into `~/lab/m10/default-uid.txt`.
checks:
  - name: secopts.json matches the daemon and lists seccomp
    run: test "$(cat /home/learner/lab/m10/secopts.json)" = "$(docker info --format '{{json .SecurityOptions}}')" && echo match; grep -o 'name=seccomp' /home/learner/lab/m10/secopts.json
    expect: |-
      match
      name=seccomp
  - name: The default UID is 0
    run: cat /home/learner/lab/m10/default-uid.txt
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/m10
  docker info --format '{{json .SecurityOptions}}' > /home/learner/lab/m10/secopts.json
  docker run --rm alpine:3.22 id -u > /home/learner/lab/m10/default-uid.txt
```

```task
id: ns-report
title: Which namespaces are shared?
goal: |
  The button below starts `probe` with some of the node's namespaces. Compare its namespaces with the node's own, and write the **shared** ones, one name per line, sorted, into `~/lab/m10/shared.txt`. Consider the kinds `cgroup`, `ipc`, `mnt`, `net`, `pid`, `time`, `user` and `uts`.
hints:
  - "`docker inspect -f '{{.State.Pid}}' probe` gives the PID; `readlink /proc/PID/ns/net` gives its network namespace."
  - "Compare each with `readlink /proc/self/ns/net` on the node."
setup: |
  docker rm -f probe >/dev/null 2>&1
  docker run -d --name probe --network host --pid host busybox sleep 1d >/dev/null
checks:
  - name: shared.txt lists the shared namespaces
    run: cat /home/learner/lab/m10/shared.txt
    expect: |-
      net
      pid
      user
solution: |
  mkdir -p /home/learner/lab/m10
  PID=$(docker inspect -f '{{.State.Pid}}' probe)
  for n in cgroup ipc mnt net pid time user uts; do
    [ "$(readlink /proc/self/ns/$n)" = "$(readlink /proc/$PID/ns/$n)" ] && echo $n
  done > /home/learner/lab/m10/shared.txt
```

```task
id: fenced
title: A container that can't take the node down
goal: |
  Run `busybox` in the background as `fenced` (`sleep 1d`) with at most **64** processes and **128 MiB** of memory, and check both in its cgroup files.
checks:
  - name: pids.max is 64
    run: docker exec fenced cat /sys/fs/cgroup/pids.max
    expect: "64"
  - name: memory.max is 128 MiB
    run: docker exec fenced cat /sys/fs/cgroup/memory.max
    expect: "134217728"
solution: |
  docker run -d --name fenced --pids-limit 64 --memory 128m busybox sleep 1d
```

```exercise
id: audit
title: A quick container audit
prompt: |
  Write `audit.sh NAME`, printing the risky settings of a container, one word per line, **sorted**, from this list:

  - `docker-socket` when `/var/run/docker.sock` is mounted into it
  - `host-pid` when it shares the host's PID namespace
  - `no-memory-limit` when it has no memory limit
  - `privileged` when it runs with `--privileged`
  - `root-user` when it runs as root (no user set, or `root`, `0` or `0:0`)

  Print `ok` when none apply. The checker audits three containers.
file: /home/learner/lab/m10/audit.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: audit.sh NAME
before: |
  docker rm -f a-plain a-risky a-tight >/dev/null 2>&1
  docker run -d --name a-plain alpine:3.22 sleep 1d >/dev/null
  docker run -d --name a-risky --privileged --pid host -v /var/run/docker.sock:/var/run/docker.sock alpine:3.22 sleep 1d >/dev/null
  docker run -d --name a-tight --user 1000:1000 -m 64m alpine:3.22 sleep 1d >/dev/null
checks:
  - name: A default container
    run: sh /home/learner/lab/m10/audit.sh a-plain | paste -sd ' '
    expect: no-memory-limit root-user
  - name: A risky container
    run: sh /home/learner/lab/m10/audit.sh a-risky | paste -sd ' '
    expect: docker-socket host-pid no-memory-limit privileged root-user
  - name: A hardened container
    run: sh /home/learner/lab/m10/audit.sh a-tight
    expect: ok
solution: |
  #!/bin/sh
  # usage: audit.sh NAME
  out=$(
    [ "$(docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' "$1" | grep -c /var/run/docker.sock)" -gt 0 ] && echo docker-socket
    [ "$(docker inspect -f '{{.HostConfig.PidMode}}' "$1")" = host ] && echo host-pid
    [ "$(docker inspect -f '{{.HostConfig.Memory}}' "$1")" = 0 ] && echo no-memory-limit
    [ "$(docker inspect -f '{{.HostConfig.Privileged}}' "$1")" = true ] && echo privileged
    case "$(docker inspect -f '{{.Config.User}}' "$1")" in ""|root|0|0:0) echo root-user ;; esac
  )
  if [ -n "$out" ]; then echo "$out" | sort; else echo ok; fi
```
