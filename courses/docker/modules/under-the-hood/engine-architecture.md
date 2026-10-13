---
id: engine-architecture
title: The Engine's moving parts
summary: "`docker run` is handled by five programs, not one. Find each in the process tree, read the sockets and protocols between them, follow one container through API requests, Engine events and containerd events, then freeze and kill each piece to see what keeps running: a frozen containerd hangs `docker ps`, a killed shim takes its container down, a killed containerd is replaced in ten seconds, and live restore keeps containers alive only if both daemons agree."
minutes: 45
objectives:
  - "Name the five programs behind `docker run` and find each of them, with `docker-proxy` and `docker-init`, in the process tree"
  - "Read the containerd configuration dockerd writes, and the socket and protocol between each pair of programs"
  - "Follow one `docker run` through Engine API requests, Engine events and containerd events and their payloads"
  - "Inspect a container from containerd's and runc's side with `ctr` and `runc --root`, and find its shim, its socket and its output pipes"
  - "Predict what happens when dockerd, containerd or a shim is frozen or killed, and why dockerd takes about ten seconds to replace its containerd"
  - "Turn on live restore without downtime, and explain why a daemon started without it stops the containers that survived"
  - "Call the Engine API over its Unix socket with curl, and read its version limits"
sources:
  - title: Docker overview
    url: https://docs.docker.com/get-started/docker-overview/
  - title: Live restore
    url: https://docs.docker.com/engine/daemon/live-restore/
  - title: Docker Engine API
    url: https://docs.docker.com/reference/api/engine/
  - title: "dockerd reference: daemon configuration file"
    url: https://docs.docker.com/reference/cli/dockerd/#daemon-configuration-file
resources:
  - title: "containerd runtime v2 and shims"
    url: https://github.com/containerd/containerd/blob/main/core/runtime/v2/README.md
    kind: reference
    note: "How containerd talks to a shim, and why each container gets its own long-running shim process."
  - title: "runc"
    url: https://github.com/opencontainers/runc
    kind: tool
    note: "The low-level runtime that turns an OCI bundle into a running process, used by containerd underneath Docker."
  - title: "Implementing a container runtime shim (Ivan Velichko)"
    url: https://iximiuz.com/en/posts/implementing-container-runtime-shim/
    kind: article
    note: "Builds a shim step by step, which makes clear what the shim is for: stdio, exit codes and reparenting."
  - title: "Journey from containerization to orchestration and beyond"
    url: https://iximiuz.com/en/posts/journey-from-containerization-to-orchestration-and-beyond/
    kind: article
    note: "A map of the whole stack, from runc up through containerd, Docker and Kubernetes."
  - title: "Moby: daemon/internal/containerd/server/supervisor/remote_daemon.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/internal/containerd/server/supervisor/remote_daemon.go
    kind: reference
    note: "How dockerd writes containerd.toml, starts containerd, health-checks it and starts a new one."
  - title: "Moby: daemon/daemon.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/daemon.go
    kind: reference
    note: "The restore at startup, where a daemon without live restore shuts down containers containerd still runs."
  - title: "Moby: daemon/list.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/list.go
    kind: reference
    note: "How docker ps builds its list, and the image lookup each container gets."
  - title: "containerd: client/client.go"
    url: https://github.com/containerd/containerd/blob/v2.3.5/client/client.go
    kind: reference
    note: "IsServing, the health check dockerd uses, which waits for the connection to be ready."
---

## One command, five programs

[[containers-from-zero]] split Docker into a client and a daemon. The docs put it this way: "Docker uses a client-server architecture. The Docker client talks to the Docker daemon, which does the heavy lifting of building, running, and distributing your Docker containers" (from the docs). Look closer and the daemon side is several programs, each with one job:

| Program | Job |
| --- | --- |
| `docker` | The CLI. It turns your command into HTTP requests to the Engine API. |
| `dockerd` | The Engine. It serves the API and owns images, networks, volumes and builds. |
| `containerd` | Runs containers for dockerd: their lifecycle, and the image and snapshot stores underneath. |
| `containerd-shim-runc-v2` | One per container. It stays beside the container, holds its output and collects its exit code. |
| `runc` | The OCI runtime. It creates the namespaces and cgroups, starts the process, and exits. |

Two helpers come with them: `docker-proxy`, which forwards a published port, and `docker-init`, a tiny init process that `--init` puts in a container.

```diagram engine-chain
docker run passes through five programs. Only the shim and the container itself keep running.
```

The split is deliberate. dockerd is big and changes often. containerd is smaller and stable, and Kubernetes uses it without Docker. runc does one thing, following an open standard you read in *The OCI specs, by hand*.

## See the chain

Container `web` runs nginx with `-p 8080:80`. Every process on the node, as a tree, without the lines of the script that ran the commands:

```console runnable
$ ps -e -o pid,ppid,args --forest | grep -v -e u1.sh -e 'ps -e' -e 'grep -v'
    PID    PPID COMMAND
      1       0 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
      7       1 /bin/sh /usr/local/bin/sandbox-dockerd supervise
     20       7  \_ /bin/sh /usr/local/bin/sandbox-editor supervise
     25      20  |   \_ /opt/openvscode-server/node /usr/local/lib/sandbox/sandbox-editor.cjs
     69      25  |       \_ /opt/openvscode-server/node /opt/openvscode-server/out/server-main.js --host 127.0.0.1 --port 8091 …
   4505       7  \_ dockerd
   4513    4505      \_ /usr/bin/containerd --config /var/run/docker/containerd/containerd.toml
   5821    4505      \_ /usr/bin/docker-proxy -proto tcp -host-ip 0.0.0.0 -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
   5826    4505      \_ /usr/bin/docker-proxy -proto tcp -host-ip :: -host-port 8080 -container-ip 172.17.0.2 -container-port 80 -use-listen-fd
     49       1 sshd: /usr/sbin/sshd -E /var/log/sshd.log [listener] 0 of 10-100 startups
     54       1 node /usr/local/bin/github-api
   5782       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id b2cc34b57b313080f36c867231d02c7f2b1954b1e7d1a89b948b77e9408aa600 -address /var/run/docker/containerd/containerd.sock
   5806    5782  \_ nginx: master process nginx -g daemon off;
   5868    5806      \_ nginx: worker process
   5869    5806      \_ nginx: worker process
   5870    5806      \_ nginx: worker process
   5871    5806      \_ nginx: worker process
```

Read it from the top:

- **`docker-init -- /usr/local/bin/sandbox-dockerd supervise`**, PID 1: the node's own init. The sandbox node is itself a container, and `sandbox-dockerd` is the script that starts dockerd and restarts it when a lesson asks. On a server, PID 1 is systemd. `ps --forest` prints PID 1's children without the `\_` branch.
- **`dockerd`** (4505): the Engine, a child of `sandbox-dockerd`.
- **`containerd --config /var/run/docker/containerd/containerd.toml`** (4513): a child of dockerd. When no containerd is configured, dockerd starts its own with a configuration file it writes. Docker's Linux packages run containerd as a systemd service of its own instead, and `docker.service` points dockerd at it with `--containerd=/run/containerd/containerd.sock` (*systemd and upgrades* in [[engine-administration]]).
- **`docker-proxy ... -host-port 8080 -container-ip 172.17.0.2 -container-port 80`**: two, one for IPv4 (`0.0.0.0`) and one for IPv6 (`::`). They are dockerd's children; *Publishing a port* in [[containers-from-zero]] reads their flags.
- **`containerd-shim-runc-v2 -namespace moby -id b2cc34b5... -address ...`** (5782): the shim. Its parent is **PID 1**, not containerd: it detaches as it starts, which is what lets containerd and dockerd stop without taking the container down. `-namespace moby` is the containerd namespace Docker uses, `-id` the full container ID, `-address` containerd's socket.
- **`nginx: master process`** (5806): the container's first process, a child of the shim. Inside the container it is PID 1. Its four workers are its children.
- **runc** is missing. It set the container up, started nginx and exited.
- **`sandbox-editor`** with VS Code's server under it, **`sshd`** and **`node /usr/local/bin/github-api`** are the sandbox's own services.

`docker version` names the version of each piece:

```console runnable
$ docker version --format '{{range .Server.Components}}{{.Name}} {{.Version}}{{"\n"}}{{end}}'
Engine 29.8.1
containerd v2.3.5
runc 1.5.1
docker-init 0.19.0
```

`docker info` has the Git commit of each, and where dockerd finds containerd:

```console runnable
$ docker info --format 'init: {{.InitBinary}} | containerd {{.ContainerdCommit.ID}} | runc {{.RuncCommit.ID}} | init {{.InitCommit.ID}}'; docker info --format '{{.DefaultRuntime}} {{json .Containerd}}'
init: docker-init | containerd 1294c24a7da8e5a793ed378161673abe94118892 | runc v1.5.1-0-g8f2685a4 | init de40ad0
runc {"Address":"/var/run/docker/containerd/containerd.sock","Namespaces":{"Containers":"moby","Plugins":"plugins.moby"}}
```

- **`init: docker-init`**: the binary `--init` uses, **`de40ad0`** its commit.
- **`containerd 1294c24...`**, **`runc v1.5.1-0-g8f2685a4`**: the commits of the two programs below dockerd.
- **`runc`**: the default runtime, used when `docker run` has no `--runtime`. [[engine-administration]] adds others in *Alternative container runtimes*.
- **`"Address":"/var/run/docker/containerd/containerd.sock"`**: containerd's socket.
- **`"Containers":"moby"`**, **`"Plugins":"plugins.moby"`**: the containerd namespaces for containers and for Engine plugins. A namespace keeps one client's containers, images and snapshots apart from another's on the same containerd.

## How the programs talk

The configuration dockerd wrote for its containerd:

```console runnable
$ sudo cat /var/run/docker/containerd/containerd.toml
version = 2
root = '/var/lib/docker/containerd/daemon'
state = '/var/run/docker/containerd/daemon'
temp = ''
disabled_plugins = ['io.containerd.grpc.v1.cri', 'io.containerd.cri.v1.images', 'io.containerd.cri.v1.runtime', 'io.containerd.podsandbox.controller.v1.podsandbox']
required_plugins = []
oom_score = 0
imports = []

[debug]
level = ''
format = 'text'
log_trace_id = false
address = '/var/run/docker/containerd/containerd-debug.sock'

[cgroup]
path = ''

[grpc]
address = '/var/run/docker/containerd/containerd.sock'
max_recv_message_size = 16777216
max_send_message_size = 16777216
```

- **`version = 2`**: the configuration format of containerd 1. containerd 2 uses version 3 and converts this one each time it starts, with a warning you will see in its log below. The source says why: `Version: 2, // FIXME(thaJeztah): update to v3 when we drop support for containerd v1.` (from the source, `remote_daemon.go`).
- **`root`**: `/var/lib/docker/containerd/daemon`, where containerd keeps what must survive a reboot: content, snapshots, its metadata database.
- **`state`**: `/var/run/docker/containerd/daemon`, on a temporary filesystem, for what lives only while the node runs: sockets and bundles.
- **`temp = ''`**, **`oom_score = 0`**, **`imports = []`**, **`[cgroup] path = ''`**: defaults written out. containerd keeps the kernel's out-of-memory score and its own cgroup.
- **`disabled_plugins`**: the four CRI plugins, containerd's interface for Kubernetes, are off. dockerd is the only client.
- **`[debug] address`**: a second socket for debugging. **`level = ''`** leaves containerd's log level to the default, and its log goes to dockerd's log, because dockerd started it.
- **`[grpc] address`**: the socket clients use. **`max_recv_message_size`** and **`max_send_message_size`**, 16777216 bytes, 16 MiB per message.

The sockets on the node:

```console runnable
$ sudo ls -l /var/run/docker.sock /var/run/docker/containerd/
srw-rw---- 1 root docker    0 Oct  5 16:28 /var/run/docker.sock

/var/run/docker/containerd/:
total 16
drwxr-xr-x 2 root root 4096 Oct  5 16:30 b2cc34b57b313080f36c867231d02c7f2b1954b1e7d1a89b948b77e9408aa600
srw-rw---- 1 root root    0 Oct  5 16:28 containerd-debug.sock
-rw-r--r-- 1 root root    4 Oct  5 16:28 containerd.pid
srw-rw---- 1 root root    0 Oct  5 16:28 containerd.sock
srw-rw---- 1 root root    0 Oct  5 16:28 containerd.sock.ttrpc
-rw------- 1 root root  590 Oct  5 16:28 containerd.toml
drwx--x--x 5 root root 4096 Oct  5 02:14 daemon
```

- **`srw-rw---- root docker /var/run/docker.sock`**: dockerd's API socket. The `s` is a socket; members of the group `docker` can write to it, which is the same as being root ([[security]]).
- **`containerd.sock`** and **`containerd.sock.ttrpc`**: containerd's two servers. gRPC is the full protocol its clients use; ttrpc is a smaller one, for the shims.
- **`containerd-debug.sock`**, **`containerd.pid`**, **`containerd.toml`**: the debug socket, the PID file dockerd watches, and the file above.
- **`b2cc34b5...`**: a folder named after the container ID. It holds the container's output pipes, read further on.

Each shim has its own socket, written in its bundle's `bootstrap.json` (the container ID was saved in `~/lab/uth/web.id`):

```console runnable
$ sudo cat /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(cat /home/learner/lab/uth/web.id)/bootstrap.json; echo
{"version":3,"address":"unix:///run/containerd/s/499b9f66c530fd4981ad087c7a2907f4d1a69ae68f433760ffe85daff4eac731","protocol":"ttrpc"}
```

**`unix:///run/containerd/s/499b9f66...`**, protocol **`ttrpc`**, **`version` 3** of the shim protocol. containerd sends the shim its orders over this socket: start, kill, exec, delete. Who listens on each socket, from `ss`, the socket statistics tool (`-x` Unix sockets, `-l` listening, `-p` the process):

```console runnable
$ sudo ss -xlp | grep -E 'docker.sock|containerd|/s/' | awk '{print $5, $NF}' | cut -c1-120
/var/run/docker/containerd/containerd.sock.ttrpc users:(("containerd",pid=4513,fd=4))
/var/run/docker/containerd/containerd.sock users:(("containerd",pid=4513,fd=11))
/var/run/docker/containerd/containerd-debug.sock users:(("containerd",pid=4513,fd=12))
/run/containerd/s/499b9f66c530fd4981ad087c7a2907f4d1a69ae68f433760ffe85daff4eac731 users:(("containerd-shim",pid=5782,fd
/var/run/docker.sock users:(("dockerd",pid=4505,fd=7))
```

**`containerd`** (4513) listens on its three sockets, **`containerd-shim`** (5782) on its own, **`dockerd`** (4505) on `docker.sock`. One shim socket per running container:

```console runnable
$ ss -xl | grep -E '/s/' | wc -l; sudo ls /run/containerd/s/
1
499b9f66c530fd4981ad087c7a2907f4d1a69ae68f433760ffe85daff4eac731
```

Put together:

| From | To | Protocol | Socket |
| --- | --- | --- | --- |
| `docker` | `dockerd` | HTTP (the Engine API) | `/var/run/docker.sock` |
| `dockerd` | `containerd` | gRPC | `/var/run/docker/containerd/containerd.sock` |
| `containerd` | the shim | ttrpc | `/run/containerd/s/<hash>` |
| the shim | `containerd` | ttrpc (events) | `containerd.sock.ttrpc` |
| the shim | `runc` | command line | none: the shim runs the binary |

## One docker run, three layers

dockerd logs each API request in debug mode. A copy of the original `daemon.json` was saved as `daemon.orig`; debug goes on with a reload, so nothing restarts:

```console runnable
$ jq '. + {"debug": true}' /home/learner/lab/uth/daemon.orig | sudo tee /etc/docker/daemon.json >/dev/null && sudo sandbox-dockerd reload; sleep 1; docker info --format '{{.Debug}}'
true
```

At the same time, containerd's own event stream was recorded in the background:

```bash runnable
sudo ctr -n moby events > /home/learner/lab/uth/events.txt &
```

`ctr` is containerd's command-line client; the sandbox's `ctr` points at dockerd's containerd (*Talking to containerd directly* shows how). Its socket and the folders under `/run/docker` and `/run/containerd` are root's, so `ctr`, `runc` and `ls` on them run with `sudo` in this lesson. Then one short container:

```console runnable
$ docker run --rm --name once alpine:3.22 echo hello
hello
```

What the CLI asked dockerd, from the log, with the container ID cut to `<id>`:

```console runnable
$ tail -n +$(($(cat /home/learner/lab/uth/n)+1)) /var/log/dockerd.log | sed -nE 's/.*msg="handling ([A-Z]+) request".*request-url="?([^" ]*).*/\1 \2/p' | sed -E 's/[0-9a-f]{64}/<id>/'
HEAD /_ping
HEAD /_ping
POST /v1.56/containers/create?name=once
POST /v1.56/containers/<id>/attach?stderr=1&stdout=1&stream=1
POST /v1.56/containers/<id>/wait?condition=removed
POST /v1.56/containers/<id>/start
```

- **`HEAD /_ping`**, twice: the CLI checks the daemon and learns its API version before anything else.
- **`POST /v1.56/containers/create?name=once`**: creating the container. `/v1.56` pins the API version both sides agreed on. The image, the command and every option travel in the request body.
- **`POST .../attach?stderr=1&stdout=1&stream=1`**: the CLI connects to the output before the container starts, so no line is lost.
- **`POST .../wait?condition=removed`**: it asks to be told when the container is gone, because of `--rm`. Without `--rm` the condition is `next-exit`.
- **`POST .../start`**: only now does the container start.

The same run in Docker's events:

```console runnable
$ docker events --since $(cat /home/learner/lab/uth/t0) --until $(date -u +%Y-%m-%dT%H:%M:%S) --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}'
container create once
container attach once
network connect bridge
container start once
network disconnect bridge
container die once
container destroy once
```

**`create`**, **`attach`**, **`network connect bridge`**, **`start`**, then **`network disconnect`**, **`die`** and **`destroy`**, the last because of `--rm`. And one layer down, in containerd's:

```console runnable
$ awk '{print $5, $6}' /home/learner/lab/uth/events.txt
moby /snapshot/prepare
moby /snapshot/commit
moby /snapshot/prepare
moby /containers/create
moby /tasks/create
moby /tasks/start
moby /tasks/exit
moby /tasks/delete
moby /containers/delete
moby /snapshot/remove
moby /snapshot/remove
```

- **`/snapshot/prepare`**, **`/snapshot/commit`**, **`/snapshot/prepare`**: dockerd made the container's filesystem from the image: a small `-init` layer, committed, and the writable layer on top of it. *Storage drivers and snapshotters* in [[storage]] reads these snapshots.
- **`/containers/create`**: a container record in containerd: metadata only, nothing runs.
- **`/tasks/create`**, **`/tasks/start`**: a *task* is a running process in containerd's words. Create starts a shim, which runs `runc create`; start runs `runc start`.
- **`/tasks/exit`**, **`/tasks/delete`**, **`/containers/delete`**, **`/snapshot/remove`** twice: `echo` ended, and `--rm` removed everything.

Three of those events in full:

```console runnable
$ grep -E '/tasks/(create|start|exit) ' /home/learner/lab/uth/events.txt | cut -d' ' -f7- | sed -E 's/[0-9a-f]{64}/<id>/g'
{"container_id":"<id>","bundle":"/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>","io":{"stdout":"/var/run/docker/containerd/<id>/<id>-stdout","stderr":"/var/run/docker/containerd/<id>/<id>-stderr"},"pid":6153}
{"container_id":"<id>","pid":6153}
{"container_id":"<id>","id":"<id>","pid":6153,"exited_at":{"seconds":1791217813,"nanos":555413551}}
```

- **`"bundle":".../io.containerd.runtime.v2.task/moby/<id>"`**: the folder runc works from, with the container's `config.json`.
- **`"io":{"stdout":"/var/run/docker/containerd/<id>/<id>-stdout", ...}`**: the output pipes, in the folder named after the container seen in the socket listing.
- **`"pid":6153`**: the container's process, the same in all three events.
- The exit event has no `exit_status` field: its value was 0, and zero values are left out. A non-zero one appears further down.

dockerd's side of the conversation is in its log under `module=libcontainerd`, its containerd client:

```console runnable
$ tail -n +$(($(cat /home/learner/lab/uth/n)+1)) /var/log/dockerd.log | grep -E 'module=libcontainerd' | sed -E 's/^time="[^"]*" //; s/[0-9a-f]{64}/<id>/g'
level=debug msg="bundle dir created" bundle=/var/run/docker/containerd/<id> module=libcontainerd namespace=moby root=/var/lib/docker/rootfs/overlayfs/<id>
level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/create
level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/start
level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/exit
level=debug msg=event module=libcontainerd namespace=moby topic=/tasks/delete
level=info msg="received task-delete event from containerd" container=<id> module=libcontainerd namespace=moby topic=/tasks/delete type="*events.TaskDelete"
```

**`bundle dir created`**: dockerd's own folder for the container, with **`root=/var/lib/docker/rootfs/overlayfs/<id>`**, the root filesystem it mounted. Then the task events it received. Debug was then turned off with a reload of `"debug": false`; deleting the key and reloading would leave it on, as *Configuring the daemon with daemon.json* in [[engine-administration]] shows.

## containerd's view

`ctr` lists the namespaces and what each holds:

```console runnable
$ sudo ctr namespaces ls; for ns in moby moby_history; do echo "$ns: $(sudo ctr -n $ns containers ls -q | wc -l) containers, $(sudo ctr -n $ns images ls -q | wc -l) images, $(sudo ctr -n $ns content ls -q | wc -l) blobs"; done
NAME         LABELS
moby
moby_history
moby: 1 containers, 3 images, 31 blobs
moby_history: 0 containers, 0 images, 0 blobs
```

**`moby`** holds Docker's containers, images and content (**31 blobs**: the layers, configs and manifests of three images). **`moby_history`** exists but is empty here. `plugins.moby` from `docker info` does not appear, because no Engine plugin has been installed.

Containers and tasks:

```console runnable
$ sudo ctr -n moby containers ls; sudo ctr -n moby tasks ls; docker inspect -f '{{.State.Pid}}' web
CONTAINER                                                           IMAGE                             RUNTIME
b2cc34b57b313080f36c867231d02c7f2b1954b1e7d1a89b948b77e9408aa600    docker.io/library/nginx:alpine    io.containerd.runc.v2
TASK                                                                PID     STATUS
b2cc34b57b313080f36c867231d02c7f2b1954b1e7d1a89b948b77e9408aa600    5806    RUNNING
5806
```

- **`CONTAINER ... docker.io/library/nginx:alpine ... io.containerd.runc.v2`**: containerd knows the container by Docker's full ID, with the image's full name and the shim to run it with.
- **`TASK ... 5806 RUNNING`**: the task, with the same PID that `docker inspect` gives.

The container's record:

```console runnable
$ sudo ctr -n moby containers info $(cat /home/learner/lab/uth/web.id) | jq -c '{Runtime: .Runtime.Name, Snapshotter, SnapshotKey, Image, labels: (.Labels|keys)}'
{"Runtime":"io.containerd.runc.v2","Snapshotter":"","SnapshotKey":"","Image":"docker.io/library/nginx:alpine","labels":["com.docker/engine.bundle.path"]}
```

- **`"Runtime":"io.containerd.runc.v2"`**: the shim's name. containerd turns it into the binary `containerd-shim-runc-v2`.
- **`"Snapshotter":""`**, **`"SnapshotKey":""`**: empty. dockerd mounts the root filesystem itself and passes its path in the spec, so containerd does not manage the container's filesystem.
- **`com.docker/engine.bundle.path`**: a label with dockerd's bundle folder.

*containerd without Docker* goes further with `ctr`.

## The shim and runc

The folder named after the container holds two files:

```console runnable
$ sudo ls -l /var/run/docker/containerd/$(cat /home/learner/lab/uth/web.id)/ | sed -E 's/[0-9a-f]{64}/<id>/g'
total 0
prwx------ 1 root root 0 Oct  5 16:37 <id>-stderr
prwx------ 1 root root 0 Oct  5 16:37 <id>-stdout
```

**`prwx------`**: the `p` means a named pipe, a FIFO. The container's stdout and stderr flow into them through the shim, and dockerd reads them and hands each line to the logging driver.

runc keeps the state of each container in the folder dockerd gave it, `/run/docker/runtime-runc/moby`, and can report it:

```console runnable
$ sudo runc --root /run/docker/runtime-runc/moby state $(cat /home/learner/lab/uth/web.id) | sed -E 's/[0-9a-f]{64}/<id>/g'; echo
{
  "ociVersion": "1.3.0",
  "id": "<id>",
  "pid": 8234,
  "status": "running",
  "bundle": "/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>",
  "rootfs": "/var/lib/docker/rootfs/overlayfs/<id>",
  "created": "2026-10-05T16:37:45.37175251Z",
  "owner": ""
}
```

- **`"ociVersion": "1.3.0"`**: the version of the runtime spec this container was created with.
- **`"pid": 8234`**, **`"status": "running"`**: read from the kernel when asked. runc runs only for the command; nothing of it stays running.
- **`"bundle"`**, **`"rootfs"`**: the folder with `config.json`, and the filesystem dockerd mounted.

Without `--root`, runc looks in its default folder. With a container `web` running (the first line is nginx's stop signal, used further down):

```console runnable
$ docker image inspect -f '{{.Config.StopSignal}}' nginx:alpine; sudo runc list; echo "runc list: $?"
SIGQUIT
ID          PID         STATUS      BUNDLE      CREATED     OWNER
runc list: 0
```

**`runc list`** prints only its header, and exits 0: nothing there. Docker's folder has the container:

```console runnable
$ sudo runc --root /run/docker/runtime-runc/moby list | cut -c1-14,65-
ID               PID         STATUS      BUNDLE                                                                                                                              CREATED                          OWNER
ae05dc4fb090c2   11343       running     /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/ae05dc4fb090c26fa8ea6816f4e8cbc5c2579f7ea58fecbe11db046443bf9e7a   2026-10-05T16:43:04.064525422Z   root
```

**`ae05dc4fb090c2`** is the start of a container ID, then the PID, the status and the bundle. `runc ps` lists the container's processes from its cgroup; `docker top` gives the same:

```console runnable
$ sudo runc --root /run/docker/runtime-runc/moby ps $(cat /home/learner/lab/uth/web.id); docker top web -o pid,ppid,user,args
UID        PID  PPID  C STIME TTY          TIME CMD
root      8234  8210  3 16:37 ?        00:00:00 nginx: master process nginx -g daemon off;
101       8299  8234  0 16:37 ?        00:00:00 nginx: worker process
101       8300  8234  0 16:37 ?        00:00:00 nginx: worker process
101       8301  8234  0 16:37 ?        00:00:00 nginx: worker process
101       8302  8234  0 16:37 ?        00:00:00 nginx: worker process
PID                 PPID                USER                COMMAND
8234                8210                root                nginx: master process nginx -g daemon off;
8299                8234                101                 nginx: worker process
8300                8234                101                 nginx: worker process
8301                8234                101                 nginx: worker process
8302                8234                101                 nginx: worker process
```

**`8234`** with parent **`8210`**, the shim, and the four workers as user **`101`**, nginx's user.

```quiz
id: container-parent
question: On the node, which process is the parent of a container's main process?
options:
  - text: dockerd
    why: dockerd asks containerd to run containers. It is not in their process tree.
  - text: containerd
    why: containerd starts a shim per container, and the shim is the container's parent.
  - text: The container's shim, containerd-shim-runc-v2
    correct: true
  - text: runc
    why: runc exits as soon as the container has started.
explain: The shim is started for each container and detaches from containerd, so the container keeps a parent while dockerd and containerd restart.
```

```quiz
id: runc-role
question: What does runc do after it starts a container's process?
options:
  - text: It exits
    correct: true
  - text: It stays as the container's parent to forward signals
    why: That is the shim's job.
  - text: It streams the container's logs to dockerd
    why: The shim holds the container's output.
explain: runc reads the bundle, creates namespaces and cgroups, starts the process and exits. Each later action, such as kill or delete, runs it again.
```

## Taking the stack apart

Each layer can be stopped on its own. `kill -STOP` freezes a process without ending it, and `kill -CONT` lets it go on.

### Freezing dockerd

```console runnable
$ sudo kill -STOP $(cat /var/run/docker.pid); grep State /proc/$(cat /var/run/docker.pid)/status; wget -qO- -T 3 http://localhost:8080 | grep -o '<title>.*</title>'; timeout 5 docker ps; echo "docker ps: $?"; sudo kill -CONT $(cat /var/run/docker.pid)
State:	T (stopped)
<title>Welcome to nginx!</title>
docker ps: 124
```

- **`State: T (stopped)`**: dockerd is frozen.
- **`<title>Welcome to nginx!</title>`**: the container still serves on port 8080. The `docker-proxy` processes are separate programs, and they kept forwarding.
- **`docker ps: 124`**: the CLI waited for an answer that never came, and `timeout` ended it after 5 seconds. 124 is the exit code `timeout` gives when the time runs out.

Resumed, dockerd answers as if nothing happened:

```console runnable
$ docker ps --format '{{.Names}} {{.Status}}'
web Up 5 seconds
```

### Freezing containerd

A container `short` runs `sh -c 'sleep 4; exit 7'`, and containerd is frozen while it ends:

```console runnable
$ C=$(pgrep -x containerd); sudo kill -STOP $C; date +%T; grep State /proc/$C/status; wget -qO- -T 3 http://localhost:8080 | grep -o '<title>.*</title>'; timeout 5 docker ps; echo "docker ps: $?"; sleep 3; date +%T; ps -e -o pid,ppid,stat,args | grep -E '[s]leep 4|[s]him.*'$(cut -c1-12 /home/learner/lab/uth/short.id) | cut -c1-100; sudo kill -CONT $C
16:37:52
State:	T (stopped)
<title>Welcome to nginx!</title>
docker ps: 124
16:38:00
   8397       1 Sl   /usr/bin/containerd-shim-runc-v2 -namespace moby -id efac1521910f2d87d9f5506e9c
```

- **`16:37:52`** to **`16:38:00`**: containerd was frozen for 8 seconds.
- **`<title>Welcome to nginx!</title>`**: running containers do not need containerd.
- **`docker ps: 124`**: `docker ps` waited too. On the containerd image store, listing containers asks the image service whether each container's image name still resolves to the same image (from the source, `daemon/list.go`):

```go
	// If these match, there's nothing to refresh.
	if s.Image == s.ImageID {
		return &c
	}

	// Check if the image reference still resolves to the same digest.
	img, err := daemon.imageService.GetImage(ctx, s.Image, imagebackend.GetImageOpts{})
```

`GetImage` reads containerd's image store, and containerd was frozen.

- **`containerd-shim-runc-v2 ... -id efac1521...`** with no `sleep 4` line: `short`'s process ended at about 16:37:55, and its shim is still there, holding the exit status for a containerd that could not take it.

After the resume:

```console runnable
$ timeout 20 docker inspect -f '{{.State.Status}} {{.State.ExitCode}} {{.State.FinishedAt}}' short; grep /tasks/exit /home/learner/lab/uth/events.txt | cut -d' ' -f2,7- | sed -E 's/[0-9a-f]{64}/<id>/g'
exited 7 2026-10-05T16:37:55.309573417Z
16:37:55.310305542 {"container_id":"<id>","id":"<id>","pid":8423,"exit_status":7,"exited_at":{"seconds":1791218275,"nanos":309573417}}
```

- **`exited 7`**: the exit code arrived.
- **`2026-10-05T16:37:55.309573417Z`**: the time it ended, recorded by the shim during the freeze, not when Docker heard of it.
- **`"exit_status":7`**: the event the shim had kept, delivered once containerd ran again.

### Killing a shim

A second nginx container, `victim`; its shim is killed with `SIGKILL`:

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' victim); S=$(ps -o ppid= -p $P | tr -d ' '); echo "nginx $P, shim $S"; sudo kill -9 $S; sleep 3; docker inspect -f '{{.State.Status}} {{.State.ExitCode}} {{.State.Error}}' victim; sudo ctr -n moby tasks ls; ps -e -o pid,ppid,args | grep '[n]ginx: master'
nginx 8574, shim 8549
exited 137
TASK                                                                PID     STATUS
c61d290eae032c5c729c7ae9f04f681d9f5a5586721ebd83e23a8f102d21177b    8234    RUNNING
   8234    8210 nginx: master process nginx -g daemon off;
```

- **`exited 137`**: the container is gone. 137 is 128 + 9, `SIGKILL`.
- **`ctr -n moby tasks ls`**: only `web`'s task is left.
- **`8234 ... nginx: master process`**: only `web`'s nginx is left; `victim`'s nginx went with its shim.

containerd noticed and cleaned up:

```console runnable
$ tail -n +$(($(cat /home/learner/lab/uth/n)+1)) /var/log/dockerd.log | sed -E 's/^time="[^"]*" //; s/[0-9a-f]{64}/<id>/g' | cut -c1-170
level=info msg="shim disconnected" id=<id> namespace=moby
level=info msg="cleaning up after shim disconnected" id=<id> namespace=moby
level=info msg="cleaning up dead shim" id=<id> namespace=moby
level=info msg="received task-delete event from containerd" container=<id> module=libcontainerd namespace=moby topic=/tasks/delete type="*events.TaskDelete"
level=warning msg="failed to get task status while checking for duplicate exit event" container=<id> error="NotFound: task <id> not found"
level=warning msg="failed to delete container from containerd" container=<id> error="NotFound: task <id> not found"
```

**`shim disconnected`**, **`cleaning up dead shim`**: containerd lost the ttrpc connection, then killed the container's processes and deleted its runc state. dockerd got the task delete and marked the container exited. The two warnings are dockerd asking about a task that containerd had already deleted.

```console runnable
$ sudo ls -l /run/containerd/s/ | sed -E 's/[0-9a-f]{64}/<hash>/'; ss -xl | grep -c /run/containerd/s/
total 0
srw------- 1 root root 0 Oct  5 16:37 <hash>
srw------- 1 root root 0 Oct  5 16:38 <hash>
1
```

Two socket files, but only **1** listening: the dead shim left its socket behind in `/run/containerd/s`. The container can start again, with a new shim and a new socket:

```console runnable
$ docker start victim >/dev/null; docker inspect -f '{{.State.Status}} {{.State.Pid}}' victim; sudo ls /run/containerd/s/ | wc -l
running 8726
2
```

The shim is the container's lifeline: when it dies, so does the container.

### Killing containerd

containerd is killed; the loop waits until a new one answers:

```console runnable
$ C=$(pgrep -x containerd); sudo kill -9 $C; T0=$(date +%s); for i in $(seq 1 60); do N=$(pgrep -x containerd); [ -n "$N" ] && [ "$N" != "$C" ] && sudo ctr version >/dev/null 2>&1 && break; sleep 0.5; done; echo "containerd $C killed, containerd $N serving after $(($(date +%s)-T0)) s"
containerd 7852 killed, containerd 8855 serving after 10 s
```

**`serving after 10 s`**. The container did not notice:

```console runnable
$ sudo ctr -n moby tasks ls; timeout 20 docker inspect -f '{{.State.Pid}}' web; wget -qO- -T 3 http://localhost:8080 | grep -o '<title>.*</title>'
TASK                                                                PID     STATUS
c61d290eae032c5c729c7ae9f04f681d9f5a5586721ebd83e23a8f102d21177b    8234    RUNNING
8234
<title>Welcome to nginx!</title>
```

**`8234 RUNNING`**: the new containerd found the task, with the same PID, and nginx still serves. But dockerd's own connection was not back yet:

```console runnable
$ timeout 20 docker exec web nginx -v
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
```

**`connection refused`**, though containerd was serving. dockerd's gRPC connection failed while containerd was down, and gRPC dials again only after a pause that grows with each failure. Until then every call fails at once with the last error it saw. Retried once a second:

```console runnable
$ T0=$(date +%s); until timeout 20 docker exec web nginx -v 2>/dev/null; do sleep 1; done; echo "exec works after $(($(date +%s)-T0)) more s"
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
Unavailable: connection error: desc = "transport: Error while dialing: dial unix /var/run/docker/containerd/containerd.sock: connect: connection refused"
exec works after 6 more s
```

Six more failures, then **`exec works after 6 more s`**. dockerd's log tells the whole story:

```console runnable
$ tail -n +$(($(cat /home/learner/lab/uth/n)+1)) /var/log/dockerd.log | grep -v -e 'loading plugin' -e 'skip loading plugin' | sed -E 's/^time="[^"]*" //; s/[0-9a-f]{64}/<id>/g' | cut -c1-170
level=error msg="containerd did not exit successfully" binary=/usr/bin/containerd error="signal: killed" module=supervisor pid=7852
level=error msg="Failed to get event" error="rpc error: code = Unavailable desc = error reading from server: EOF" module=libcontainerd namespace=moby
level=info msg="Waiting for containerd to be ready to restart event processing" module=libcontainerd namespace=moby
level=error msg="Failed to get event" error="rpc error: code = Unavailable desc = error reading from server: EOF" module=libcontainerd namespace=plugins.moby
level=info msg="Waiting for containerd to be ready to restart event processing" module=libcontainerd namespace=plugins.moby
level=info msg="started new containerd process" address=/var/run/docker/containerd/containerd.sock binary=/usr/bin/containerd module=supervisor pid=8855
level=warning msg="Configuration migrated from version 2, use `containerd config migrate` to avoid migration" t="92µs"
level=info msg="starting containerd" revision=1294c24a7da8e5a793ed378161673abe94118892 version=v2.3.5
level=warning msg="failed check for fsverity support" error="enable fsverity failed: operation not supported" path=/var/lib/docker/containerd/daemon/io.containerd.content
level=info msg="metadata content store policy set" policy=shared
level=info msg="built-in NRI default validator is disabled"
level=info msg="runtime interface created"
level=info msg="created NRI interface"
level=info msg="connecting to shim <id>" address="unix:///run/containerd/s/<id>" namespace=moby protocol=ttrpc version=3
level=info msg=serving... address=/var/run/docker/containerd/containerd.sock.ttrpc
level=info msg="starting GRPC server" address=/var/run/docker/containerd/containerd.sock gid=0 uid=0
level=info msg=serving... address=/var/run/docker/containerd/containerd.sock
level=info msg=serving... address=/var/run/docker/containerd/containerd-debug.sock
level=info msg="containerd successfully booted in 0.069071s"
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
level=error msg="Error running exec <id> in container: Unavailable: connection error: desc = \"transport: Error while dialing: dial unix /var/run/docker/containerd/contai
```

- **`containerd did not exit successfully ... signal: killed`**: dockerd saw its child die.
- **`Failed to get event`**, **`Waiting for containerd to be ready to restart event processing`**: the event streams for both namespaces broke.
- **`started new containerd process`**: about ten seconds later, dockerd started a new one.
- **`Configuration migrated from version 2`**: the format warning from `containerd.toml`.
- **`connecting to shim <id>`**: the new containerd found the running shim through its socket and took it back. This is why the shim is a separate process.
- **`starting containerd`** to **`successfully booted in 0.069071s`**: containerd's own log, which goes to dockerd's. `failed check for fsverity support` is a feature this filesystem lacks.
- **`Error running exec`**, seven times: the first `docker exec` and the six retries.

The ten seconds come from dockerd's watch loop for its containerd (from the source, `daemon/internal/containerd/server/supervisor/remote_daemon.go`):

```go
		if client != nil {
			tctx, cancel := context.WithTimeout(ctx, healthCheckTimeout)
			_, err := client.IsServing(tctx)
			cancel()
			if err == nil {
				if !started {
					close(r.daemonStartCh)
					started = true
				}

				transientFailureCount = 0

				select {
				case <-r.daemonWaitCh:
				case <-ctx.Done():
				}

				// Set a small delay in case there is a recurring failure (or bug in this code)
				// to ensure we don't end up in a super tight loop.
				delay = 500 * time.Millisecond
				continue
			}

			r.logger.WithFields(log.Fields{
				"error":   err,
				"pid":     r.daemonPid,
				"retries": transientFailureCount,
			}).Debug("daemon is not responding")

			transientFailureCount++
			if transientFailureCount < maxConnectionRetryCount || process.Alive(r.daemonPid) {
				delay = time.Duration(transientFailureCount) * 200 * time.Millisecond
				continue
			}
			_ = client.Close()
			client = nil
		}

		if process.Alive(r.daemonPid) {
			r.logger.WithField("pid", r.daemonPid).Info("killing and restarting containerd")
			r.killDaemon()
		}

```

- **`client.IsServing(tctx)`**: a health check with a timeout, `healthCheckTimeout`, 3 seconds. It waits for the connection to be ready instead of failing at once (from the source, containerd's `client/client.go`):

```go
func (c *Client) IsServing(ctx context.Context) (bool, error) {
	c.connMu.Lock()
	if c.conn == nil {
		c.connMu.Unlock()
		return false, fmt.Errorf("no grpc connection available: %w", errdefs.ErrUnavailable)
	}
	c.connMu.Unlock()
	r, err := c.HealthService().Check(ctx, &grpc_health_v1.HealthCheckRequest{}, grpc.WaitForReady(true))
	if err != nil {
		return false, err
	}
	return r.Status == grpc_health_v1.HealthCheckResponse_SERVING, nil
}
```

`grpc.WaitForReady(true)` makes a check against a dead socket take the whole 3 seconds.

- **`<-r.daemonWaitCh`**: once healthy, the loop waits for the process to exit. It does not keep polling, which is why a frozen containerd was waited for, not replaced.
- **`transientFailureCount < maxConnectionRetryCount`**: after an exit, three failed checks (`maxConnectionRetryCount` is 3) before **`r.daemonPid = -1`**, which starts a new containerd on the next pass. Three checks of 3 seconds, plus pauses of 500, 200 and 400 milliseconds, make the ten seconds.
- **`process.Alive(r.daemonPid)`**: a containerd that is alive but not answering is never killed here.

```task
id: find-shim
title: Find a container's shim
goal: "Container **web** is running. Write the PID of its shim, the process that is web's parent on the node, to `~/lab/uth/shim.pid`."
hints:
  - "`docker inspect -f '{{.State.Pid}}' web` gives web's main process as the node sees it."
  - "`ps -o ppid= -p <pid>` prints a process's parent."
setup: |
  mkdir -p /home/learner/lab/uth
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web nginx:alpine >/dev/null
checks:
  - name: The file holds web's parent PID
    run: '[ "$(cat /home/learner/lab/uth/shim.pid)" = "$(awk ''{print $4}'' /proc/$(docker inspect -f "{{.State.Pid}}" web)/stat)" ] && echo match'
    expect: match
  - name: That process is containerd-shim-runc-v2
    run: tr '\0' ' ' < /proc/$(cat /home/learner/lab/uth/shim.pid)/cmdline
    match: '/usr/bin/containerd-shim-runc-v2 .*'
solution: |
  ps -o ppid= -p $(docker inspect -f '{{.State.Pid}}' web) | tr -d ' ' > /home/learner/lab/uth/shim.pid
```

```task
id: shim-socket
title: Find a shim's socket
goal: "Container **api** is running. Write the path of the Unix socket its shim listens on, such as `/run/containerd/s/...`, without `unix://`, to `~/lab/uth/shim.sock`."
hints:
  - "The bundle is `/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<full container ID>`."
  - "Its `bootstrap.json` has the shim's `address`. `sudo jq -r .address` prints it; the folder is root's."
setup: |
  mkdir -p /home/learner/lab/uth
  docker rm -f api >/dev/null 2>&1
  docker run -d --name api nginx:alpine >/dev/null
checks:
  - name: The file holds api's shim address
    run: '[ "unix://$(cat /home/learner/lab/uth/shim.sock)" = "$(sudo jq -r .address /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f "{{.Id}}" api)/bootstrap.json)" ] && echo match'
    expect: match
  - name: A shim listens on it
    run: sudo ss -xlp | grep -F "$(cat /home/learner/lab/uth/shim.sock) " | grep -o '"containerd-shim"'
    expect: '"containerd-shim"'
solution: |
  sudo jq -r .address /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' api)/bootstrap.json | sed 's|^unix://||' > /home/learner/lab/uth/shim.sock
```

## Restarting the daemon without stopping containers

"By default, when the Docker daemon terminates, it shuts down running containers" (from the docs). With the default configuration:

```console runnable
$ docker info --format '{{.LiveRestoreEnabled}}'; sudo sandbox-dockerd restart; docker ps -a --format '{{.Names}} {{.Status}}'
false
web Exited (0) 2 seconds ago
```

**`false`**, then **`Exited (0)`**: the restart stopped `web`. dockerd sent the image's stop signal, `SIGQUIT` (the first line of the `runc list` capture in *The shim and runc*), and on it nginx finishes its requests and exits with 0.

**Live restore** keeps containers running while the daemon is away: "You can configure the daemon so that containers remain running if the daemon becomes unavailable. This functionality is called _live restore_" (from the docs). The setting is `"live-restore": true`, and a reload applies it:

```console runnable
$ jq '. + {"live-restore": true}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json && sudo sandbox-dockerd reload; sleep 1; docker info --format '{{.LiveRestoreEnabled}}'
true
```

In the sandbox, `sandbox-dockerd` controls the daemon the way `systemctl` does on a server, and like it takes `sudo`: `sudo sandbox-dockerd reload` is `sudo systemctl reload docker` (a `SIGHUP` to dockerd), and `stop`, `start` and `restart` match too. With `web` started again, the daemon is stopped:

```console runnable
$ docker inspect -f '{{.State.Pid}} {{.NetworkSettings.Networks.bridge.IPAddress}}' web; sudo sandbox-dockerd stop
9847 172.17.0.2
```

```console runnable
$ ps -e -o pid,ppid,args --forest | grep -E '[d]ockerd|[c]ontainerd|[n]ginx: master|[d]ocker-proxy' | cut -c1-110
      1       0 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
      7       1 /bin/sh /usr/local/bin/sandbox-dockerd supervise
   9823       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id c099623b2125890b62a66df4e38aa4354ca
   9847    9823  \_ nginx: master process nginx -g daemon off;
```

dockerd and the containerd it started are gone, and so are both `docker-proxy` processes, which were dockerd's children. The shim (9823, its parent PID 1) and **`nginx: master process`** (9847) still run. Which address still answers:

```console runnable
$ curl -sS -m 3 http://localhost:8080 | grep -o '<title>.*</title>'; curl -sS -m 3 http://172.17.0.2 | grep -o '<title>.*</title>'
curl: (7) Failed to connect to localhost port 8080 after 0 ms: Could not connect to server
<title>Welcome to nginx!</title>
```

- **`localhost:8080`**: **`Could not connect to server`**. The published port went with `docker-proxy`. (`curl -sS` here, not `wget -q`: GNU `wget -q` says nothing when it fails.)
- **`172.17.0.2`**: the container's own address on the bridge still answers. The network stays; only the paths dockerd runs are gone.

```console runnable
$ sudo sandbox-dockerd start; docker inspect -f '{{.State.Pid}} {{.State.Status}}' web; wget -qO- -T 3 http://localhost:8080 | grep -o '<title>.*</title>'
9847 running
<title>Welcome to nginx!</title>
```

**`9847 running`**: the new daemon found the same process, and the port works again.

Both daemons decide. The stopping one keeps containers only if its own configuration has live restore. The starting one checks again: `config-reset` puts back the default `daemon.json` and restarts:

```console runnable
$ sudo sandbox-dockerd config-reset; docker info --format '{{.LiveRestoreEnabled}}'; docker inspect -f '{{.State.Pid}} {{.State.Status}}' web
false
0 exited
```

The stopping daemon had live restore, so `web` survived the stop. Then **`false`**, **`0 exited`**: the new daemon, without live restore, stopped it as it started (from the source, `daemon/daemon.go`):

```go
					alive = status != containerd.Stopped
					if !alive {
						logger(c).Debug("cleaning up dead container process")
						es, err = tsk.Delete(context.Background())
						if err != nil && !cerrdefs.IsNotFound(err) {
							logger(c).WithError(err).Error("failed to delete task from containerd")
							return
						}
					} else if !cfg.LiveRestoreEnabled {
						logger(c).Debug("shutting down container considered alive by containerd")
						if err := daemon.shutdownContainer(c); err != nil && !cerrdefs.IsNotFound(err) {
							baseLogger.WithError(err).Error("error shutting down container")
							return
						}
						status = containerd.Stopped
						alive = false
						c.ResetRestartManager(false)
					}
```

`alive` is true for a container whose task containerd still runs (its status is not `Stopped`); a dead one has its task deleted. For a live one, **`!cfg.LiveRestoreEnabled`** shuts it down.

While the daemon is away, nothing reads the container's output pipes. "If the daemon is down for a long time, running containers may fill up the FIFO log the daemon normally reads. A full log blocks containers from logging more data. The default buffer size is 64K" (from the docs). A container that writes more than that waits on its next write until a daemon comes back.

To turn live restore on without downtime, reload first, then restart. *Restarting the daemon safely* in [[engine-administration]] goes further: the shutdown timeout, restart policies, how much a container can log while the daemon is away, upgrades and Swarm.

```task
id: live-restore
title: Restart the daemon under a running container
goal: "Container **keeper** runs `sleep 3000`. Turn on live restore in `/etc/docker/daemon.json`, then restart dockerd with `sudo sandbox-dockerd restart`. keeper must keep running as the same process."
hints:
  - "`jq '. + {\"live-restore\": true}'` adds the key and keeps the rest of the file."
  - "A restart runs the old configuration's shutdown. Apply the change with `sudo sandbox-dockerd reload` first."
  - "If keeper stopped, press the button to prepare the task again: it starts a new keeper."
setup: |
  mkdir -p /home/learner/lab/uth
  sudo sandbox-dockerd config-reset
  docker rm -f keeper >/dev/null 2>&1
  docker run -d --name keeper alpine sleep 3000 >/dev/null
  docker inspect -f '{{.State.Pid}}' keeper > /home/learner/lab/uth/keeper.pid
  cat /var/run/docker.pid > /home/learner/lab/uth/dockerd.pid
checks:
  - name: daemon.json turns live restore on
    run: jq -r '."live-restore"' /etc/docker/daemon.json
    expect: "true"
  - name: The running daemon has it
    run: docker info -f '{{.LiveRestoreEnabled}}'
    expect: "true"
  - name: dockerd was restarted
    run: '[ "$(cat /var/run/docker.pid)" != "$(cat /home/learner/lab/uth/dockerd.pid)" ] && echo restarted'
    expect: restarted
  - name: keeper runs as the same process as before
    run: '[ "$(docker inspect -f "{{.State.Pid}}" keeper)" = "$(cat /home/learner/lab/uth/keeper.pid)" ] && docker inspect -f "{{.State.Running}}" keeper'
    expect: "true"
solution: |
  jq '. + {"live-restore": true}' /etc/docker/daemon.json > /tmp/daemon.json && sudo cp /tmp/daemon.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
  sudo sandbox-dockerd restart
```

## The API underneath

Every `docker` command is an HTTP request like the ones in the debug log, and `curl` can send them over the same socket (`--unix-socket`):

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/version | jq '{Version, ApiVersion, MinAPIVersion}'
{
  "Version": "29.8.1",
  "ApiVersion": "1.56",
  "MinAPIVersion": "1.40"
}
```

- **`Version`**: the Engine's version, 29.8.1.
- **`ApiVersion`**: `1.56`, the newest API version it speaks, the one in the `/v1.56/` paths of the debug log.
- **`MinAPIVersion`**: `1.40`, the oldest it still accepts.

`docker ps` is `GET /containers/json`:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/containers/json | jq -r '.[] | "\(.Names[0]) \(.State) \(.Image)"'
/web running nginx:alpine
```

The host name in the URL is never resolved; the socket decides where the request goes. A version older than `MinAPIVersion` in the path is refused:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://anything/_ping; echo; curl -s --unix-socket /var/run/docker.sock http://localhost/v1.30/_ping; echo
OK
{"message":"client version 1.30 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version"}
```

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/v1.30/version | jq -c .
{"message":"client version 1.30 is too old. Minimum supported API version is 1.40, please upgrade your client to a newer version"}
```

**`OK`** for `http://anything/_ping`. For `/v1.30/`, even `_ping`: **`client version 1.30 is too old. Minimum supported API version is 1.40`**. *What a container is* in [[containers-from-zero]] calls more of the API this way.

```command
id: api-ping
question: "Using curl, call the Engine API's `/_ping` endpoint over the daemon's Unix socket."
accept:
  - curl --unix-socket /var/run/docker.sock http://localhost/_ping
  - curl -s --unix-socket /var/run/docker.sock http://localhost/_ping
pattern: '^curl( -s)? --unix-socket /var/run/docker\.sock http://[a-z.]+/(v1\.[0-9]+/)?_ping$'
placeholder: curl …
```

```warning The socket is root
Anyone who can write to `/var/run/docker.sock` can start a privileged container and own the host. Treat access to it, and to any TCP port the API listens on, as root access. [[security]] covers protecting it.
```
```mistakes Common mistakes
- **Restarting right after editing daemon.json.** The stopping daemon still has the old setting and stops the containers. Reload first.
- **Turning live restore off and restarting, expecting survivors to stay.** The daemon that starts decides too: without live restore it stops every container it finds still running.
- **Expecting published ports to keep working while dockerd is down.** The containers run and answer on their own addresses, but `docker-proxy` goes with the daemon.
- **Looking for runc in `ps`.** It is gone as soon as the container starts. The shim is what stays.
- **Calling `runc list` without `--root`.** Docker's containers are in `/run/docker/runtime-runc/moby`; the default folder is empty.
- **Reading a hung `docker ps` as a dead daemon.** If containerd is stuck, `docker ps` waits on the image store. Check containerd too.
- **Killing a shim to "restart" a container.** The container dies with it, exit code 137.
```
