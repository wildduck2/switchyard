---
id: what-is-a-container
title: What a container is
summary: A container is not a small virtual machine. It is an ordinary Linux process with its own private view of the system. Once that clicks, everything else in Docker makes sense.
minutes: 12
objectives:
  - Describe a container as an isolated process that shares the host kernel
  - Tell containers apart from virtual machines and from ordinary processes
  - Name the two halves of Docker, the client and the daemon, and check that both work
sources:
  - title: What is a container?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-a-container/
  - title: Docker overview
    url: https://docs.docker.com/get-started/docker-overview/
  - title: Docker Engine security
    url: https://docs.docker.com/engine/security/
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

A typical application has several parts: a web frontend, an API, a database. Each needs specific versions of its runtime and libraries. Install all of that directly on every laptop, CI runner and server, and the versions start to drift. One machine has Node 20, another has Node 22, the database on staging is a minor version ahead of production, and "it works on my machine" becomes a daily conversation.

A **container** packages one part of the application together with everything it needs to run, so it no longer depends on what happens to be installed on the machine. The Docker docs list four properties:

- **Self-contained**: it brings its own files and dependencies.
- **Isolated**: it has minimal influence on the host and on other containers.
- **Independent**: each container is managed on its own. Removing one does not affect the others.
- **Portable**: the same container runs the same way on a laptop, in a data center or in the cloud.

## A container is a process

Here is the idea to hold on to: **a container is a normal Linux process** running on the host's kernel. The host can see it in its process list, like any other program.

What makes it a container is the view it gets. It sees its own filesystem (built from an image), its own network stack and its own process tree. Linux builds that view with two kernel features:

- **Namespaces** give the process its own isolated view of things like process IDs, network interfaces, hostnames and mounted filesystems. A process in one container cannot see or signal processes in another container or on the host.
- **Control groups (cgroups)** account for and limit the resources a process uses, such as memory and CPU.

Docker does not invent any of this. It is a convenient way to ask the kernel for namespaces and cgroups, and to ship the filesystem the process should see.

## Containers and virtual machines

A virtual machine runs a complete operating system, with its own kernel and drivers, on virtualized hardware. That is a lot of overhead when all you want is to isolate one application.

```diagram container-vs-vm
Each VM boots its own guest OS. Containers skip that and share the host's kernel.
```

Because containers share the host's kernel, they start in milliseconds and you can run far more of them on the same hardware. The two are not rivals, though. Cloud servers are usually VMs, and each of those VMs typically runs a container engine hosting many containers.

```quiz
id: shared-kernel
question: What do all containers on the same Linux host share?
options:
  - One root filesystem
  - text: The host's kernel
    correct: true
  - One process tree
  - One network stack
explain: Namespaces give each container its own filesystem view, process tree and network stack. The kernel underneath is the one thing they all share.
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

## How Docker is put together

Docker uses a client and server design:

- `docker` is the **client**, the command line tool you type into.
- `dockerd` is the **daemon**, a long-running server. It builds, runs and distributes containers, and it manages images, containers, networks and volumes.
- The client talks to the daemon through a REST API, usually over a Unix socket at `/var/run/docker.sock`. The client can also talk to a daemon on another machine.

```diagram client-daemon
You type into the client. The daemon does the work and pulls images from a registry.
```

Docker Desktop, for Mac, Windows and Linux, bundles the daemon, the client, Compose and a few more tools into one app. In this course's sandbox, the client and the daemon run in the same Linux container.

## Check that both halves work

`docker version` prints a **Client** section and a **Server** section. The server section comes from the daemon, so if the client cannot reach it, you see the client section followed by an error.

```console
$ docker version
Client: Docker Engine - Community
 Version:           29.4.3
 API version:       1.54
 OS/Arch:           linux/amd64
 Context:           default

Server: Docker Engine - Community
 Engine:
  Version:          29.4.3
  API version:      1.54 (minimum version 1.40)
  ...
```

Try it in your sandbox. The **Run** button types the command into the terminal for you.

```sh
docker version
```

`docker info` summarizes the daemon: how many containers are running or stopped, how many images it has, which storage and logging drivers it uses.

```sh
docker info
```

Both commands accept `--format` with a Go template when you only want one value. You will use this a lot in scripts:

```console
$ docker version --format '{{.Server.Version}}'
29.4.3
```

```quiz
id: version-client-only
question: You run `docker version` and see only a Client section, followed by an error. What is the most likely cause?
options:
  - The image is missing
  - text: The CLI cannot reach the Docker daemon
    correct: true
  - A container crashed
  - Docker Hub is down
explain: The Server section is the daemon's answer. No daemon, no answer. On your own machine that usually means Docker is not running, or your user has no permission to use the socket.
```

## See the isolation for yourself

Run `ps` inside a container. `ps` becomes the container's main process, and because it has its own process namespace, it sees only itself, as PID 1:

```console
$ docker run --name ps-demo alpine ps
PID   USER     TIME  COMMAND
    1 root      0:00 ps
```

Now look from the other side. Start a container that sleeps, then list processes on the host. In the sandbox, the "host" is the sandbox itself:

```console
$ docker run -d --name visible alpine sleep 1000
5e0c3b1f7a2d9c64e8b0a1f3d7c2e9b4a6f8d0c1e3b5a7f9d2c4e6b8a0f1d3c5
$ ps | grep '[s]leep 1000'
 2611 root      0:00 sleep 1000
```

The host sees `sleep 1000` with an ordinary host PID. Inside its container, the same process is PID 1. Isolation works in one direction: the container cannot see out, but the host can see in.

```note The first run downloads alpine
The first `docker run` with an image you do not have yet downloads it. That takes a few seconds; later runs start instantly. Lesson 3 walks through exactly what happens.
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
- **"A container is a lightweight VM with its own kernel."** It shares the host kernel. That is also why a Linux container needs a Linux kernel underneath; Docker Desktop on Mac and Windows runs a small Linux VM for this.
- **Reading `Cannot connect to the Docker daemon` as a problem with your command.** It means the client cannot reach `dockerd`: the daemon is not running, or you have no permission on the socket.
- **Assuming containers are invisible to the host.** The host can see and signal every container process.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**.

```task
id: save-server-version
title: Check the client and the daemon
goal: |
  Save the daemon's version, and nothing else, to `/root/lab/m01/server-version.txt`.

  Create the folder first with `mkdir -p /root/lab/m01`.
hints:
  - "`docker version` accepts `--format '{{.Server.Version}}'` to print a single value."
  - "Redirect the output into the file with `>`."
checks:
  - name: The file holds the daemon version
    run: test "$(cat /root/lab/m01/server-version.txt)" = "$(docker version --format '{{.Server.Version}}')" && echo match
    expect: match
solution: |
  mkdir -p /root/lab/m01
  docker version --format '{{.Server.Version}}' > /root/lab/m01/server-version.txt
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
