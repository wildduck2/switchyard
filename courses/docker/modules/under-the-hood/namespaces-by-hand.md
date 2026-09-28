---
id: namespaces-by-hand
title: Namespaces by hand
summary: "Namespaces are what make a process a container. Make PID, UTS and network namespaces yourself with `unshare` and `ip`, keep one alive with no process in it, and step into a container's with `nsenter`."
minutes: 18
objectives:
  - List a process's namespaces in /proc and with lsns
  - Create UTS, PID and mount namespaces with unshare, including one that persists without a process
  - Build a network namespace connected to the node with a veth pair
  - Enter a container's namespaces with nsenter, using the node's tools and privileges
sources:
  - title: namespaces(7)
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
  - title: unshare(1)
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: nsenter(1)
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
  - title: pid_namespaces(7)
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
resources:
  - title: "lsns(8)"
    url: https://man7.org/linux/man-pages/man8/lsns.8.html
    kind: reference
    note: "Lists every namespace on the system with its type, its process count and a process in it."
  - title: "Namespaces in operation, part 1 (LWN)"
    url: https://lwn.net/Articles/531114/
    kind: article
    note: "Michael Kerrisk's series on the namespace system calls, with small C programs to run."
  - title: "The 7 most used Linux namespaces"
    url: https://www.redhat.com/en/blog/7-linux-namespaces
    kind: article
    note: "A short tour of each namespace type with the commands to try it."
---

## Seven views of the system

A namespace wraps one global resource so the processes inside it get their own copy. Linux has eight types; a Docker container gets its own of seven by default:

| Namespace | Isolates | In a container |
| --- | --- | --- |
| `pid` | Process IDs | The main process is PID 1 and sees only its own children |
| `net` | Interfaces, addresses, routes, ports, firewall rules | Its own `eth0` and `lo` |
| `mnt` | The mount table | Its own root filesystem |
| `uts` | Hostname and domain name | `--hostname` |
| `ipc` | System V IPC and POSIX message queues | Shared memory only within the container |
| `cgroup` | The view of the cgroup tree | Its own cgroup appears as `/` |
| `time` | The boot and monotonic clocks | The same clocks, with room for offsets |
| `user` | User and group IDs | Only with user namespace remapping, covered in [[security]] |

```diagram namespace-views
One process, two points of view. Namespaces change what it sees, not where it runs.
```

Every process's namespaces are links in `/proc/<pid>/ns`. Two processes are in the same namespace exactly when their links show the same number:

```sh
ls -l /proc/$$/ns
```

```console
lrwxrwxrwx 1 root root 0 cgroup -> cgroup:[4026533914]
lrwxrwxrwx 1 root root 0 ipc -> ipc:[4026533912]
lrwxrwxrwx 1 root root 0 mnt -> mnt:[4026533910]
lrwxrwxrwx 1 root root 0 net -> net:[4026533915]
lrwxrwxrwx 1 root root 0 pid -> pid:[4026533913]
…
```

`lsns` lists every namespace on the node. Start a container and it gains a set of its own:

```sh
docker run -d --name web nginx:alpine
lsns
```

```console
        NS TYPE   NPROCS   PID USER COMMAND
4026533910 mnt        12     1 root /bin/sh /usr/local/bin/sandbox-dockerd supervise
4026533913 pid        12     1 root /bin/sh /usr/local/bin/sandbox-dockerd supervise
…
4026534309 mnt         5  1161 root nginx: master process nginx -g daemon off;
4026534312 pid         5  1161 root nginx: master process nginx -g daemon off;
4026534314 net         5  1161 root nginx: master process nginx -g daemon off;
```

## unshare: new namespaces for one command

`unshare` runs a command in new namespaces. The UTS namespace is the gentlest start: change the hostname inside it and the node's stays the same.

```sh
unshare --uts sh -c 'hostname lab; hostname'
hostname
```

```console
lab
node1
```

A new PID namespace needs two more options. `--fork` runs the command as a child, because the first process started in a new PID namespace becomes its PID 1, and `unshare` itself is already running. `--mount-proc` mounts a fresh `/proc` in a new mount namespace, since `ps` reads `/proc` and the node's copy lists the node's processes.

```sh
unshare --pid --fork --mount-proc sh -c 'echo "I am PID $$"; ps'
```

```console
I am PID 1
PID   USER     TIME  COMMAND
    1 root      0:00 sh -c echo "I am PID $$"; ps
    2 root      0:00 ps
```

The node still sees that process, under its ordinary PID. `/proc/<pid>/status` gives both numbers in `NSpid`, outermost first:

```console
$ grep NSpid /proc/1893/status
NSpid:	1893	1
```

```quiz
id: why-fork
question: "Why does `unshare --pid` need `--fork` to give you a working shell?"
options:
  - text: The first process created in the new PID namespace becomes its PID 1, and unshare is already running, so it has to create a child
    correct: true
  - text: Forking is what copies the node's processes into the new namespace
    why: Nothing is copied. The new namespace starts empty.
  - text: It makes the process run in the background
    why: That is `&`. `--fork` makes unshare wait for the child.
explain: A process never moves into a new PID namespace itself. Its next child is the first one inside.
```

## Namespaces that outlive their processes

A namespace normally disappears with its last process. Bind its `/proc/<pid>/ns/…` file onto an ordinary file and it stays, empty, until you unmount it. `unshare` does that for you when you give the namespace option a file name:

```sh
mkdir -p /root/lab/ns && touch /root/lab/ns/uts
unshare --uts=/root/lab/ns/uts hostname lab-box
nsenter --uts=/root/lab/ns/uts hostname
```

```console
lab-box
```

`hostname lab-box` ran and exited, and the namespace with its hostname is still there. This is how `ip netns` keeps network namespaces, and how Docker keeps a container's network namespace in `/run/docker/netns/`.

```task
id: persistent-uts
title: A hostname with no process
goal: "Create a UTS namespace that persists at `/root/lab/ns/uts`, with the hostname **lab-box**. The node's own hostname must not change."
hints:
  - "The file must exist before unshare can bind the namespace onto it."
  - "`unshare --uts=<file> <command>`"
setup: mkdir -p /root/lab/ns
checks:
  - name: The namespace at /root/lab/ns/uts has hostname lab-box
    run: nsenter --uts=/root/lab/ns/uts hostname
    expect: lab-box
  - name: The node keeps its hostname
    run: '[ "$(hostname)" = "$(cat /etc/hostname)" ] && echo unchanged'
    expect: unchanged
solution: |
  touch /root/lab/ns/uts
  unshare --uts=/root/lab/ns/uts hostname lab-box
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
solution: unshare --pid --fork --mount-proc sleep 4242 &
```

## A network namespace, wired by hand

A new network namespace has nothing but a loopback interface, and even that is down. `ip netns` creates named, persistent ones:

```sh
ip netns add lab
ip netns exec lab ip -br link show lo
```

```console
lo               DOWN           00:00:00:00:00:00 <LOOPBACK>
```

To connect it, create a **veth pair**, two interfaces joined like the ends of a cable, and move one end into the namespace. Docker does exactly this for every container on a bridge network: one end becomes the container's `eth0`, the other is plugged into the bridge.

```sh
ip link add veth-host type veth peer name veth-lab
ip link set veth-lab netns lab
ip addr add 10.200.0.1/24 dev veth-host
ip link set veth-host up
ip netns exec lab ip addr add 10.200.0.2/24 dev veth-lab
ip netns exec lab ip link set veth-lab up
ip netns exec lab ip link set lo up
ping -c 1 10.200.0.2
```

```console
64 bytes from 10.200.0.2: seq=0 ttl=64 time=0.193 ms
```

Deleting the namespace with `ip netns delete lab` destroys `veth-lab` with it, and a veth never lives alone, so `veth-host` goes too.

```task
id: netns-veth
title: Wire a namespace to the node
goal: "Create a network namespace **lab**. Connect it with a veth pair: **veth-host** on the node with `10.200.0.1/24`, and **veth-lab** inside lab with `10.200.0.2/24`. The node must be able to ping `10.200.0.2`."
hints:
  - "`ip link add veth-host type veth peer name veth-lab`, then move veth-lab with `ip link set … netns lab`."
  - "Both ends have to be up."
setup: |
  ip netns delete lab 2>/dev/null
  ip link delete veth-host 2>/dev/null
  true
checks:
  - name: veth-lab has 10.200.0.2/24 inside lab
    run: ip netns exec lab ip -4 -o addr show veth-lab | awk '{print $4}'
    expect: 10.200.0.2/24
  - name: veth-host has 10.200.0.1/24 on the node
    run: ip -4 -o addr show veth-host | awk '{print $4}'
    expect: 10.200.0.1/24
  - name: The node reaches 10.200.0.2
    run: ping -c 1 -W 2 10.200.0.2 >/dev/null && echo reachable
    expect: reachable
solution: |
  ip netns add lab
  ip link add veth-host type veth peer name veth-lab
  ip link set veth-lab netns lab
  ip addr add 10.200.0.1/24 dev veth-host
  ip link set veth-host up
  ip netns exec lab ip addr add 10.200.0.2/24 dev veth-lab
  ip netns exec lab ip link set veth-lab up
```

## nsenter: step into a container

`nsenter` runs a command inside the namespaces of an existing process. Point it at a container's main process and choose which namespaces to enter:

```sh
pid=$(docker inspect -f '{{.State.Pid}}' web)
nsenter -t $pid -u hostname
nsenter -t $pid -n ss -ltn
```

```console
28df1dc75b62
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
```

The second command used the node's `ss`, which the nginx image does not have: only the network namespace was entered, so the node's filesystem was still there. That is the everyday use of `nsenter` on a server: debugging a container's network with the host's tools.

It also keeps the node's privileges. `docker exec` runs inside the container's restrictions, dropped capabilities included, while `nsenter` from the node carries all of root's:

```console
$ docker exec web hostname renamed
hostname: sethostname: Operation not permitted
$ nsenter -t $pid -u hostname renamed
$ docker exec web hostname
renamed
```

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
  docker inspect -f '{{.State.StartedAt}}' web > /root/lab/web-started
checks:
  - name: web sees the hostname renamed
    run: docker exec web hostname
    expect: renamed
  - name: web was not restarted
    run: '[ "$(docker inspect -f "{{.State.StartedAt}}" web)" = "$(cat /root/lab/web-started)" ] && echo same'
    expect: same
solution: nsenter -t $(docker inspect -f '{{.State.Pid}}' web) -u hostname renamed
```

```mistakes Common mistakes
- **`unshare --pid` without `--fork`.** The command runs outside the new namespace, and only its first child lands inside as PID 1. Once that child exits, the namespace has no init, and every later fork fails.
- **`ps` showing the node's processes inside a new PID namespace.** It reads `/proc`, which still belongs to the node until you mount a new one (`--mount-proc`).
- **A veth end with no address, or down.** Both ends need `ip link set … up`, and each end needs an address in the same subnet.
```
