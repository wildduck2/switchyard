---
id: what-is-a-container
title: What a container is
summary: "A container is not a small virtual machine: it is an ordinary Linux process with its own view of the system. See it on a real engine: docker version and docker info field by field, the REST API on the socket, one process with two PIDs, its seven namespaces, its cgroup and memory limit, and a container ended by the host kernel without Docker."
minutes: 30
objectives:
  - Describe a container as an isolated process that shares the host kernel
  - Tell containers apart from virtual machines and from ordinary processes
  - Name the two halves of Docker, the client and the daemon, check that both work, and read docker version and docker info
  - Call the Docker API on its socket without the CLI
  - Find a container's process from the host and compare its namespaces and cgroup with the host's
sources:
  - title: What is a container?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-a-container/
  - title: Docker overview
    url: https://docs.docker.com/get-started/docker-overview/
  - title: Docker Engine security
    url: https://docs.docker.com/engine/security/
  - title: docker version
    url: https://docs.docker.com/reference/cli/docker/version/
  - title: docker system info
    url: https://docs.docker.com/reference/cli/docker/system/info/
resources:
  - title: "Containers From Scratch (Liz Rice, GOTO 2018)"
    url: https://www.youtube.com/watch?v=8fi7uSYlOdc
    kind: video
    note: "Builds a container in about 70 lines of Go, live on stage. The clearest way to see that a container is just a process with namespaces."
  - title: "What even is a container: namespaces and cgroups"
    url: https://jvns.ca/blog/2016/10/10/what-even-is-a-container/
    kind: article
    note: "Julia Evans explains the two kernel features behind containers in plain language."
  - title: "Learning Containers From The Bottom Up"
    url: https://iximiuz.com/en/posts/container-learning-path/
    kind: guide
    note: "A learning path from Linux processes up to images, runtimes and orchestrators, by Ivan Velichko."
  - title: "namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/namespaces.7.html
    kind: reference
    note: "The kernel manual page for the isolation primitive: PID, network, mount, UTS, IPC, user and cgroup namespaces."
  - title: "cgroups(7)"
    url: https://man7.org/linux/man-pages/man7/cgroups.7.html
    kind: reference
    note: "How Linux groups processes to account for and limit CPU, memory and I/O. Docker's resource limits sit on top of this."
  - title: "Namespaces in operation, part 1"
    url: https://lwn.net/Articles/531114/
    kind: article
    note: "Michael Kerrisk's LWN series on namespaces, with small C programs you can run."
  - title: "OCI Runtime Specification"
    url: https://github.com/opencontainers/runtime-spec
    kind: spec
    note: "The open standard that defines what running a container means, implemented by runc underneath Docker."
---

## The problem containers solve

"Imagine you're developing a killer web app that has three main components - a React frontend, a Python API, and a PostgreSQL database. If you wanted to work on this project, you'd have to install Node, Python, and PostgreSQL" (from the docs, *What is a container?*). Then every laptop, CI runner and server needs the same versions, and they drift: one machine has Node 20, another Node 22, staging runs a newer database than production, and "it works on my machine" becomes a daily conversation.

"Simply put, containers are isolated processes for each of your app's components" (from the docs). The docs list four properties:

- **Self-contained**: "Each container has everything it needs to function with no reliance on any pre-installed dependencies on the host machine."
- **Isolated**: "they have minimal influence on the host and other containers, increasing the security of your applications."
- **Independent**: "Each container is independently managed. Deleting one container won't affect any others."
- **Portable**: "The container that runs on your development machine will work the same way in a data center or anywhere in the cloud!"

This lesson checks every part of that on a real engine, Docker 29.8.1: the client and the daemon, the API between them, and a container seen from inside and from outside, down to its namespaces and its cgroup.

## Containers and virtual machines

"A VM is an entire operating system with its own kernel, hardware drivers, programs, and applications. Spinning up a VM only to isolate a single application is a lot of overhead. A container is simply an isolated process with all of the files it needs to run. If you run multiple containers, they all share the same kernel" (from the docs).

```diagram container-vs-vm
Each VM boots its own guest OS. Containers skip that and share the host's kernel.
```

The two work together: "in a cloud environment, the provisioned machines are typically VMs. However, instead of provisioning one machine to run one application, a VM with a container runtime can run multiple containerized applications" (from the docs). Your sandbox is an example, as `docker info` shows below.

## How Docker is put together

"Docker uses a client-server architecture. The Docker client talks to the Docker daemon, which does the heavy lifting of building, running, and distributing your Docker containers. ... The Docker client and daemon communicate using a REST API, over UNIX sockets or a network interface" (from the docs, *Docker overview*).

- **`docker`**, the client: "When you use commands such as `docker run`, the client sends these commands to `dockerd`, which carries them out."
- **`dockerd`**, the daemon: it "listens for Docker API requests and manages Docker objects such as images, containers, networks, and volumes."

```diagram client-daemon
You type into the client. The daemon does the work and pulls images from a registry.
```

### docker version: both halves

```console runnable
$ docker version
Client: Docker Engine - Community
 Version:           29.8.1
 API version:       1.56
 Go version:        go1.26.8
 Git commit:        4a63305
 Built:             Tue Sep 15 16:25:19 2026
 OS/Arch:           linux/arm64
 Context:           default

Server: Docker Engine - Community
 Engine:
  Version:          29.8.1
  API version:      1.56 (minimum version 1.40)
  Go version:       go1.26.8
  Git commit:       464cd50
  Built:            Tue Sep 15 16:25:19 2026
  OS/Arch:          linux/arm64
  Experimental:     false
 containerd:
  Version:          v2.3.5
  GitCommit:        1294c24a7da8e5a793ed378161673abe94118892
 runc:
  Version:          1.5.1
  GitCommit:        v1.5.1-0-g8f2685a4
 docker-init:
  Version:          0.19.0
  GitCommit:        de40ad0
```

Two sections, from two programs:

- **`Client: Docker Engine - Community`**: the `docker` CLI you typed, from the same Docker Engine packages as the daemon. `Version` 29.8.1; `API version` 1.56, the version of the REST API it speaks; `Go version`, `Git commit` and `Built`, how the binary was made; `OS/Arch` `linux/arm64`, the platform the client runs on; `Context` `default`, which daemon it talks to (contexts are in [[contexts-api-and-plugins]]).
- **`Server: Docker Engine - Community`**: the daemon's answer. `Engine` is `dockerd` itself, version 29.8.1, `API version: 1.56 (minimum version 1.40)`: it serves API 1.56 and still accepts clients that speak versions down to 1.40. `Experimental: false`: experimental features are off.
- **`containerd`**, **`runc`**, **`docker-init`**: three more programs the daemon uses. `dockerd` asks **containerd** to run containers, containerd uses **runc** to create each one, and **docker-init** is the small init process that `docker run --init` puts in a container as PID 1. [[under-the-hood]] follows that chain step by step.

When the client can't reach a daemon:

```console runnable
$ DOCKER_HOST=unix:///tmp/nothing.sock docker version; echo "exit $?"
Client: Docker Engine - Community
 Version:           29.8.1
 API version:       1.56
 Go version:        go1.26.8
 Git commit:        4a63305
 Built:             Tue Sep 15 16:25:19 2026
 OS/Arch:           linux/arm64
 Context:           default
failed to connect to the docker API at unix:///tmp/nothing.sock; check if the path is correct and if the daemon is running: dial unix /tmp/nothing.sock: connect: no such file or directory
exit 1
```

`DOCKER_HOST` points the client at another address, here a socket that doesn't exist. The client section prints, then `failed to connect to the docker API at unix:///tmp/nothing.sock; check if the path is correct and if the daemon is running`, and exit code 1. A missing **Server** section always means the same thing: the client works, the daemon is not reachable.

### The socket and the API

```console runnable
$ ls -l /var/run/docker.sock
srw-rw---- 1 root docker 0 Oct 13 07:19 /var/run/docker.sock
```

The default address is the Unix socket `/var/run/docker.sock`: the `s` at the start of the mode means socket. Its owner is `root` and its group `docker`, with read and write for both (`rw-rw----`). You are in the `docker` group (`id` lists it), which is why your `docker` commands reach the daemon without `sudo`. Anyone who can write to this socket controls the daemon: *The daemon's attack surface* in [[security]] shows what that means.

The client is only one way to call the API. `curl` can call it too:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/version | jq '{Version, ApiVersion, MinAPIVersion, Os, Arch, KernelVersion}'
{
  "Version": "29.8.1",
  "ApiVersion": "1.56",
  "MinAPIVersion": "1.40",
  "Os": "linux",
  "Arch": "arm64",
  "KernelVersion": "6.12.76-linuxkit"
}
```

`--unix-socket` sends the HTTP request to the socket instead of a TCP port, and `GET /version` returns the JSON that `docker version` formats. `jq` picks six fields: the engine `Version`, the `ApiVersion` and `MinAPIVersion`, `Os` and `Arch`, and the `KernelVersion` the daemon runs on.

### Asking for one value

```console runnable
$ docker version --format 'client {{.Client.Version}}, server {{.Server.Version}}, API {{.Server.APIVersion}}'
client 29.8.1, server 29.8.1, API 1.56
```

`--format` takes a **Go template**. `{{.Client.Version}}` and `{{.Server.Version}}` are fields of the same data the full output shows. Scripts use this instead of reading the table, and you will use it all through the course.

### docker info: the daemon in detail

```console runnable
$ docker info
Client: Docker Engine - Community
 Version:    29.8.1
 Context:    default
 Debug Mode: false
 Plugins:
  agent: Docker AI Agent Runner (Docker Inc.)
    Version:  v1.145.0
    Path:     /usr/local/libexec/docker/cli-plugins/docker-agent
  buildx: Docker Buildx (Docker Inc.)
    Version:  v0.37.1
    Path:     /usr/libexec/docker/cli-plugins/docker-buildx
  compose: Docker Compose (Docker Inc.)
    Version:  v5.5.1
    Path:     /usr/libexec/docker/cli-plugins/docker-compose
  mcp: Docker MCP Plugin (Docker Inc.)
    Version:  v0.44.1
    Path:     /usr/local/libexec/docker/cli-plugins/docker-mcp
  model: Docker Model Runner (Docker Inc.)
    Version:  v1.2.6
    Path:     /usr/local/libexec/docker/cli-plugins/docker-model

Server:
 Containers: 0
  Running: 0
  Paused: 0
  Stopped: 0
 Images: 2
 Server Version: 29.8.1
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
 Logging Driver: json-file
 Cgroup Driver: cgroupfs
 Cgroup Version: 2
 Plugins:
  Volume: local
  Network: bridge host ipvlan macvlan null overlay
  Log: awslogs fluentd gcplogs gelf journald json-file local splunk syslog
 CDI spec directories:
  /etc/cdi
  /var/run/cdi
 Swarm: inactive
 Runtimes: io.containerd.runc.v2 runc
 Default Runtime: runc
 Init Binary: docker-init
 containerd version: 1294c24a7da8e5a793ed378161673abe94118892
 runc version: v1.5.1-0-g8f2685a4
 init version: de40ad0
 Security Options:
  seccomp
   Profile: builtin
  cgroupns
 Kernel Version: 6.12.76-linuxkit
 Operating System: Ubuntu 26.04.1 LTS (containerized)
 OSType: linux
 Architecture: aarch64
 CPUs: 4
 Total Memory: 1.926GiB
 Name: node1
 ID: 2251cad0-71a3-4418-b419-924f4ee9c3c8
 Docker Root Dir: /var/lib/docker
 Debug Mode: false
 Experimental: false
 Insecure Registries:
  ::1/128
  127.0.0.0/8
 Registry Mirrors:
  http://mirror:5000/
 Live Restore Enabled: false
 Firewall Backend: iptables
  EnableUserlandProxy: true
  UserlandProxyPath: /usr/bin/docker-proxy
```

The **Client** part:

- **`Version`**, **`Context`**, **`Debug Mode`**: the CLI's version, the context in use, and whether `-D` debug output is on.
- **`Plugins`**: CLI plugins, extra commands installed as separate programs: `docker buildx`, `docker compose`, `docker agent`, `docker mcp` and `docker model`, each with its version and the file it runs from.

The **Server** part, line by line:

- **`Containers: 0`**, split into `Running`, `Paused` and `Stopped`; **`Images: 2`**.
- **`Server Version: 29.8.1`**.
- **`Storage Driver: overlayfs`**, `driver-type: io.containerd.snapshotter.v1`: images and container filesystems are stored by containerd's overlayfs snapshotter, the **containerd image store** ([[storage]] covers it).
- **`Logging Driver: json-file`**: where a container's output goes by default (lesson 6, *Background containers, logs, and exec*).
- **`Cgroup Driver: cgroupfs`**, **`Cgroup Version: 2`**: how the daemon manages control groups (below).
- **`Plugins`**: the drivers built in, for volumes (`local`), networks (`bridge`, `host`, `ipvlan`, `macvlan`, `null`, `overlay`) and logs.
- **`CDI spec directories`**: where Container Device Interface files are read from, for devices such as GPUs.
- **`Swarm: inactive`**: this engine is not part of a swarm ([[swarm-fundamentals]]).
- **`Runtimes`**, **`Default Runtime: runc`**: the programs that can create containers, and the one used unless `--runtime` says otherwise.
- **`Init Binary: docker-init`**, and the `containerd`, `runc` and `init` versions, as git commits.
- **`Security Options`**: `seccomp` with the `builtin` profile, a filter on system calls; `cgroupns`, every container gets its own cgroup namespace (both in [[security]]).
- **`Kernel Version: 6.12.76-linuxkit`**: the kernel every container on this engine runs on. `linuxkit` is the Linux VM that Docker Desktop runs on a Mac or Windows machine.
- **`Operating System: Ubuntu 26.04.1 LTS (containerized)`**: the daemon itself runs **in a container**. Your sandbox is a container on Docker Desktop, with its own Docker engine inside, and that VM runs both.
- **`OSType: linux`**, **`Architecture: aarch64`**, **`CPUs: 4`**, **`Total Memory: 1.926GiB`**: what the kernel reports (`aarch64` is the kernel's name for what Docker calls `arm64`).
- **`Name: node1`**, **`ID`**: the engine's host name and a unique ID.
- **`Docker Root Dir: /var/lib/docker`**: where the daemon keeps its data.
- **`Debug Mode`**, **`Experimental`**: both off.
- **`Insecure Registries`**: addresses where plain HTTP is allowed; **`Registry Mirrors`**: this lab's pull-through cache, which serves Docker Hub images to your sandbox (*Tagging and pushing to a registry* in [[images-and-registries]]).
- **`Live Restore Enabled: false`**: containers stop when the daemon stops ([[engine-administration]]).
- **`Firewall Backend: iptables`**, `EnableUserlandProxy`, `UserlandProxyPath`: how published ports are wired (lesson 7, *Publishing a port*).

```console runnable
$ docker info --format '{{.ServerVersion}} {{.Containers}} {{.Images}} {{.Driver}} {{.CgroupVersion}}'
29.8.1 0 2 overlayfs 2
```

The same `--format` works here: the server version, 0 containers, 2 images, the storage driver and the cgroup version.

```quiz
id: version-client-only
question: You run `docker version` and see only a Client section, followed by `failed to connect to the docker API`. What is the most likely cause?
options:
  - The image is missing
  - text: The CLI cannot reach the Docker daemon
    correct: true
  - A container crashed
  - Docker Hub is down
explain: The Server section is the daemon's answer. No daemon, no answer. On your own machine that usually means Docker isn't running, `DOCKER_HOST` points somewhere wrong, or your user has no permission on the socket.
```

```quiz
id: what-is-socket
question: What is `/var/run/docker.sock`?
options:
  - The daemon's log file
  - text: The Unix socket where the daemon serves its REST API
    correct: true
  - A container's network interface
  - The image store
explain: The client sends HTTP requests to it. `curl --unix-socket /var/run/docker.sock http://localhost/version` talks to the daemon without the CLI.
```

## A container is a process

"Docker uses a technology called `namespaces` to provide the isolated workspace called the container. When you run a container, Docker creates a set of namespaces for that container" (from the docs, *Docker overview*). Start with the view from inside:

```console runnable
$ docker run --name ps-demo alpine ps
PID   USER     TIME  COMMAND
    1 root      0:00 ps
```

`ps` is the container's only process, so it lists itself, as **PID 1**. It has its own process namespace: the processes of the sandbox, and of other containers, don't exist for it.

### The view from outside

```console runnable
$ docker run -d --name visible alpine sleep 1000
94978798999ef9dfb1192d6d04b93ce0615770059560ebc70adbaba8d279789c
```

`-d` runs the container in the background and prints its ID (lesson 6 covers it). Now the sandbox's own process list:

```console runnable
$ ps -e -o pid,user,args | grep '[s]leep 1000'
   1939 root     sleep 1000
```

The same `sleep 1000` is an ordinary process of the sandbox, PID 1939, owned by `root`. `-e` lists every process, not only the ones started from your terminal. `grep '[s]leep 1000'` matches `sleep 1000` but not the `grep` command itself, whose arguments contain `[s]leep`.

```console runnable
$ docker top visible
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                1939                1914                0                   07:29               ?                   00:00:00            sleep 1000
```

`docker top` lists a container's processes with their **host** PIDs: `1939`, and its parent `1914`, the `containerd-shim` process that watches the container.

```console runnable
$ docker inspect -f '{{.State.Pid}}' visible; docker exec visible ps
1939
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 1000
    7 root      0:00 ps
```

`docker inspect -f '{{.State.Pid}}'` prints the host PID, `1939`. `docker exec` runs a second process in the container, here `ps`, and in there the same `sleep` is PID 1 and `ps` is PID 7. One process, two PIDs: one in each namespace. Isolation works in one direction: the container can't see out, the host sees in.

### The namespaces

Every process's namespaces are listed in `/proc/<pid>/ns`, each as a link whose target names the namespace by an inode number. Only the process's owner and root can read those links, and the container's process belongs to `root`, so its side needs `sudo`:

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' visible); for n in pid net mnt uts ipc cgroup user; do echo "$n sandbox=$(readlink /proc/self/ns/$n) container=$(sudo readlink /proc/$P/ns/$n)"; done
pid sandbox=pid:[4026533512] container=pid:[4026533651]
net sandbox=net:[4026533515] container=net:[4026533772]
mnt sandbox=mnt:[4026533509] container=mnt:[4026533647]
uts sandbox=uts:[4026533510] container=uts:[4026533648]
ipc sandbox=ipc:[4026533511] container=ipc:[4026533649]
cgroup sandbox=cgroup:[4026533514] container=cgroup:[4026533652]
user sandbox=user:[4026531837] container=user:[4026531837]
```

- **`pid`**: process IDs. Different: the container has its own PID 1.
- **`net`**: network interfaces, addresses, routes and ports. Different.
- **`mnt`**: the mounted filesystems, so the container sees its own `/`. Different.
- **`uts`**: the host name. Different.
- **`ipc`**: shared memory and message queues. Different.
- **`cgroup`**: the view of the cgroup tree. Different.
- **`user`**: user and group IDs. **The same**: by default `root` in a container is `root` on the host (user namespaces are in [[engine-hardening]]).

What each namespace changes:

```console runnable
$ hostname; docker exec visible hostname
node1
94978798999e
```

**uts**: the sandbox is `node1`; the container's host name is its short ID, `94978798999e`.

```console runnable
$ ip -4 -o addr show | awk '{print $2, $4}'; echo --; docker exec visible ip -4 -o addr show | awk '{print $2, $4}'
lo 127.0.0.1/8
eth0 172.19.0.3/16
docker0 172.17.0.1/16
--
lo 127.0.0.1/8
eth0 172.17.0.2/16
```

**net**: the sandbox has `eth0` and `docker0`, the bridge Docker creates; the container has its own `lo` and its own `eth0`, `172.17.0.2`, on that bridge ([[networking]]).

```console runnable
$ ls -d /var/lib/docker; docker exec visible ls -d /var/lib/docker
/var/lib/docker
ls: /var/lib/docker: No such file or directory
```

**mnt**: `/var/lib/docker` exists in the sandbox, not in the container. The container's `/` is the image's filesystem.

```console runnable
$ uname -r; docker exec visible uname -r
6.12.76-linuxkit
6.12.76-linuxkit
```

And the one thing they share: the **kernel**. `uname -r` prints `6.12.76-linuxkit` in both. A container never boots a kernel of its own, which is why a Linux container needs a Linux kernel: Docker Desktop runs one in a small VM.

### Control groups

Namespaces decide what a process can see. **Control groups** (cgroups) count and limit what it can use: CPU, memory, I/O, the number of processes.

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' visible); cat /proc/$P/cgroup; docker exec visible cat /proc/1/cgroup
0::/docker/94978798999ef9dfb1192d6d04b93ce0615770059560ebc70adbaba8d279789c
0::/
```

From the sandbox, the container's process is in the cgroup `/docker/94978798999e…`, named after the container's full ID. From inside, the same cgroup is `/`: the cgroup namespace (`cgroupns` in `docker info`) shows the container its own cgroup as the root.

```console runnable
$ docker exec visible cat /sys/fs/cgroup/memory.max; docker run --rm --memory 64m alpine cat /sys/fs/cgroup/memory.max
max
67108864
```

`memory.max` is the cgroup's memory limit. Without options, `max`: no limit at all. With `--memory 64m`, `67108864` bytes, 64 × 1024 × 1024: the kernel stops the container from using more ([[configuring-containers]]).

### The host can signal it too

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' visible); sudo kill $P; sleep 1; docker inspect -f '{{.State.Status}}' visible; sudo kill -9 $P; sleep 1; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' visible
running
exited 137
```

`sudo kill $P` sends `SIGTERM` to the container's process from the sandbox (it belongs to `root`, so signalling it takes `sudo`), and nothing happens: the container is still `running`. A PID 1 ignores every signal it has no handler for, and `sleep` has none (lesson 4, *Listing, stopping, starting, and removing*, comes back to this). `sudo kill -9` sends `SIGKILL`, which can't be ignored: the container is `exited`, with exit code **137**, 128 + 9. Docker didn't stop it; the kernel killed a process, and Docker saw its container end.

```quiz
id: shared-kernel
question: What do all containers on the same Linux host share?
options:
  - One root filesystem
  - text: The host's kernel
    correct: true
  - One process tree
  - One network stack
explain: "`uname -r` prints the same kernel inside and outside. Namespaces give each container its own filesystem, process tree, host name and network stack."
```

```quiz
id: namespaces-vs-cgroups
question: Which Linux feature gives a container its own isolated **view** of processes and networking?
options:
  - text: cgroups
    why: cgroups measure and limit resources such as memory and CPU. They do not hide anything.
  - text: namespaces
    correct: true
  - text: seccomp
    why: seccomp filters which system calls a process may make. It is a security layer on top, covered in [[security]].
  - text: A hypervisor
    why: Hypervisors run virtual machines, which containers do not need.
explain: Namespaces isolate what a process can see. cgroups limit how much it can use.
```

```quiz
id: two-pids
question: "`docker top web` shows a process with PID 1939, but `docker exec web ps` shows the same process as PID 1. Why?"
options:
  - One of the commands is wrong
  - text: The container has its own PID namespace; 1939 is the host's number for the process, 1 is the container's
    correct: true
  - The container restarted in between
  - "`docker top` counts threads"
explain: A process has a PID in every PID namespace it is visible in. The host sees all of them; the container sees only its own.
```

```quiz
id: why-more-containers
question: Why can one server run many more containers than virtual machines?
options:
  - Containers use no memory
  - Containers do not need an image
  - text: Containers share the host kernel instead of each booting a full operating system
    correct: true
  - Containers cannot use the network
explain: A VM carries a whole operating system and kernel. A container is an isolated process with only the files it needs.
```

```mistakes
- **"A container is a lightweight VM with its own kernel."** It shares the host kernel; `uname -r` is the same inside and out. That is also why Docker Desktop runs a Linux VM on Mac and Windows.
- **Reading `failed to connect to the docker API` as a problem with your command.** It means the client can't reach `dockerd`: the daemon isn't running, `DOCKER_HOST` points somewhere else, or you have no permission on the socket.
- **Assuming containers are invisible to the host.** The host sees every container process, with its own PIDs, and can signal it.
- **Assuming a container has resource limits.** Without options, `memory.max` is `max`: a container can use all the memory the host has.
- **Thinking root in a container is a different user.** Without user namespaces, the user namespace is the host's.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**.

```task
id: save-server-version
title: Check the client and the daemon
goal: |
  Save the daemon's version, and nothing else, to `~/lab/m01/server-version.txt`.

  Create the folder first with `mkdir -p ~/lab/m01`.
hints:
  - "`docker version` accepts `--format '{{.Server.Version}}'` to print a single value."
  - "Redirect the output into the file with `>`."
checks:
  - name: The file holds the daemon version
    run: test "$(cat /home/learner/lab/m01/server-version.txt)" = "$(docker version --format '{{.Server.Version}}')" && echo match
    expect: match
solution: |
  mkdir -p /home/learner/lab/m01
  docker version --format '{{.Server.Version}}' > /home/learner/lab/m01/server-version.txt
```

```task
id: ps-demo
title: Look from the inside
goal: Run `ps` in a new `alpine` container named `ps-demo`, and confirm it sees exactly one process, with PID 1.
hints:
  - "`docker run --name NAME IMAGE COMMAND` runs COMMAND in a new container."
checks:
  - name: A container named ps-demo ran ps
    run: docker inspect -f '{{index .Config.Cmd 0}}' ps-demo
    expect: ps
  - name: It saw one process, and that process was PID 1
    run: docker logs ps-demo | awk 'NR>1' | wc -l; docker logs ps-demo | awk 'NR==2{print $1}'
    match: '1\n1'
solution: docker run --name ps-demo alpine ps
```

```task
id: visible-from-host
title: Look from the outside
goal: Start a container named `visible` from `alpine` that runs `sleep 1000` in the background (use `-d`). Then find that `sleep` process in the sandbox's own process list with `ps`.
hints:
  - "`-d` goes before the image name: `docker run -d --name visible alpine sleep 1000`."
  - "`ps | grep '[s]leep 1000'` shows it. The brackets stop grep from matching itself."
checks:
  - name: The container is running
    run: docker inspect -f '{{.State.Running}}' visible
    expect: "true"
  - name: The host can see its process
    run: pgrep -f 'sleep 1000' | wc -l
    match: '[1-9]\d*'
solution: |
  docker run -d --name visible alpine sleep 1000
  ps | grep '[s]leep 1000'
```

```task
id: kill-from-host
title: End a container without Docker
goal: |
  The button below starts a container named `target` running `sleep 1d`. Stop it **without any docker command that stops, kills or removes it**: find its process on the sandbox and kill it there.
setup: docker rm -f target >/dev/null 2>&1; docker run -d --name target alpine sleep 1d >/dev/null
hints:
  - "`docker inspect -f '{{.State.Pid}}' target` prints the host PID."
  - "Plain `kill` sends SIGTERM, which a PID 1 without a handler ignores. `kill -9` can't be ignored."
checks:
  - name: target exited from SIGKILL
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' target
    expect: exited 137
  - name: Docker never sent it a signal
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=target --filter event=kill --format '{{.Action}}' | wc -l
    expect: "0"
solution: |
  kill -9 $(docker inspect -f '{{.State.Pid}}' target)
  docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' target
```
