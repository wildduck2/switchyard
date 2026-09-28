---
id: engine-architecture
title: The Engine's moving parts
summary: "`docker run` is handled by five programs, not one. Find each of them in the process tree, talk to the Engine's API without the CLI, and keep containers running while the daemon restarts."
minutes: 16
objectives:
  - Trace `docker run` through the CLI, dockerd, containerd, the shim and runc
  - Find a container's shim and explain why it outlives dockerd
  - Call the Engine API over its Unix socket with curl
  - Turn on live restore so containers survive a daemon restart
sources:
  - title: Docker overview
    url: https://docs.docker.com/get-started/docker-overview/
  - title: Live restore
    url: https://docs.docker.com/engine/daemon/live-restore/
  - title: Docker Engine API
    url: https://docs.docker.com/reference/api/engine/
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
---

## One command, five programs

[[containers-from-zero]] split Docker into a client and a daemon. Look closer and the daemon side is several programs, each with one job:

| Program | Job |
| --- | --- |
| `docker` | The CLI. It turns your command into HTTP requests to the Engine API. |
| `dockerd` | The Engine. It serves the API and owns images, networks, volumes and builds. |
| `containerd` | Runs containers for dockerd: their lifecycle, and the image and snapshot stores underneath. |
| `containerd-shim-runc-v2` | One per container. It stays running beside the container, holds its output and collects its exit code. |
| `runc` | The OCI runtime. It creates the namespaces and cgroups, starts the process, and exits. |

```diagram engine-chain
docker run passes through five programs. Only the shim and the container itself keep running.
```

The split is deliberate. dockerd is big and changes often. containerd is smaller and stable, and Kubernetes uses it directly without Docker. runc does one thing, following an open standard you will read in the next lesson.

## See the chain

Start a container, then print every process as a tree:

```sh
docker run -d --name web nginx:alpine
ps -e -o pid,ppid,args --forest
```

```console
  PID  PPID COMMAND
    1     0 /bin/sh /usr/local/bin/sandbox-dockerd supervise
   12     1  \_ docker-init -- dockerd
   33    12  |   \_ dockerd
   47    33  |       \_ /usr/local/bin/containerd --config /var/run/docker/containerd/containerd.toml
  412     1  \_ /usr/local/bin/containerd-shim-runc-v2 -namespace moby -id 6f54f083a56c… -address /var/run/docker/containerd/containerd.sock
  436   412      \_ nginx: master process nginx -g daemon off;
  470   436          \_ nginx: worker process
```

Read it from the top:

- **dockerd** runs under `docker-init`, a tiny init process. PID 1 here is the sandbox's own supervisor, which restarts dockerd when a lesson asks it to.
- **containerd** is a child of dockerd. When no containerd is configured, dockerd starts its own, with its socket under `/var/run/docker/containerd/`. On a typical Linux server, containerd is a separate systemd service instead, and dockerd connects to it.
- **The shim** is not a child of containerd. It detaches as it starts, so its parent becomes PID 1. That is what lets containerd and dockerd stop without taking the container down.
- **nginx**, the container, is the shim's child. Its PID on the node is 436. Inside the container it is PID 1.
- **runc** is missing. It set the container up, started nginx and exited.

```note Your sandbox node is a container too
Each node runs its own Docker Engine inside a container, which is why PID 1 is a sandbox script and not systemd. It is also why commands you start from the terminal show a parent PID of 0: their parent is outside the node's PID namespace. None of this changes how the Engine works.
```

`docker version` names the version of each piece:

```sh
docker version --format '{{range .Server.Components}}{{.Name}} {{.Version}}{{"\n"}}{{end}}'
```

```console
Engine 29.8.1
containerd v2.3.5
runc 1.5.1
docker-init 0.19.0
```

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
explain: runc reads the bundle, creates namespaces and cgroups, starts the process and exits. Nothing of runc stays running.
```

## The API underneath

Every `docker` command is an HTTP request to dockerd. The daemon listens on a Unix socket, `/var/run/docker.sock`, and `curl` can talk to it directly:

```sh
curl -s --unix-socket /var/run/docker.sock http://localhost/version | jq '{Version, ApiVersion, MinAPIVersion}'
```

```console
{
  "Version": "29.8.1",
  "ApiVersion": "1.56",
  "MinAPIVersion": "1.40"
}
```

The host name in the URL is ignored; the socket decides where the request goes. The API is versioned: a path like `/v1.56/containers/json` pins a version, and the daemon still accepts clients as old as `MinAPIVersion`. The CLI negotiates the highest version both sides know.

`docker ps` is `GET /containers/json`:

```sh
curl -s --unix-socket /var/run/docker.sock http://localhost/containers/json | jq -r '.[] | "\(.Names[0]) \(.State) \(.Image)"'
```

```console
/web running nginx:alpine
```

```warning The socket is root
Anyone who can write to `/var/run/docker.sock` can start a privileged container and own the host. Treat access to it, and to any TCP port the API listens on, as root access. [[security]] covers protecting it.
```

```command
id: api-ping
question: "Using curl, call the Engine API's `/_ping` endpoint over the daemon's Unix socket."
accept:
  - curl --unix-socket /var/run/docker.sock http://localhost/_ping
  - curl -s --unix-socket /var/run/docker.sock http://localhost/_ping
pattern: '^curl( -s)? --unix-socket /var/run/docker\.sock http://[a-z.]+/(v1\.[0-9]+/)?_ping$'
placeholder: curl …
```

## Why the shim exists

Each container gets its own shim, and the shim is what makes the other daemons replaceable:

- It keeps the container's stdin, stdout and stderr open, so `docker logs` and `docker attach` still work after dockerd restarts.
- It waits for the container's process and records its exit code, so nothing is lost if containerd is down at that moment.
- It is the container's parent, so the process never becomes an orphan of a daemon that went away.

```task
id: find-shim
title: Find a container's shim
goal: "Container **web** is running. Write the PID of its shim, the process that is web's parent on the node, to `/root/lab/uth/shim.pid`."
hints:
  - "`docker inspect -f '{{.State.Pid}}' web` gives web's main process as the node sees it."
  - "`ps -o ppid= -p <pid>` prints a process's parent."
setup: |
  mkdir -p /root/lab/uth
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web nginx:alpine >/dev/null
checks:
  - name: The file holds web's parent PID
    run: '[ "$(cat /root/lab/uth/shim.pid)" = "$(awk ''{print $4}'' /proc/$(docker inspect -f "{{.State.Pid}}" web)/stat)" ] && echo match'
    expect: match
  - name: That process is containerd-shim-runc-v2
    run: tr '\0' ' ' < /proc/$(cat /root/lab/uth/shim.pid)/cmdline
    match: '/usr/local/bin/containerd-shim-runc-v2 .*'
solution: |
  ps -o ppid= -p $(docker inspect -f '{{.State.Pid}}' web) | tr -d ' ' > /root/lab/uth/shim.pid
```

## Restarting the daemon without stopping containers

By default, when dockerd stops, it stops every container first. Upgrading Docker or changing a setting that needs a restart therefore means downtime for everything on the host.

**Live restore** changes that. With `"live-restore": true` in `/etc/docker/daemon.json`, dockerd leaves containers running when it stops and reconnects to them when it starts again. The shims are what make it possible.

In the sandbox, `sandbox-dockerd` controls the daemon, the way `systemctl` does on a server:

| Sandbox | On a systemd host |
| --- | --- |
| `sandbox-dockerd restart` | `sudo systemctl restart docker` |
| `sandbox-dockerd stop`, `start` | `sudo systemctl stop docker`, `start docker` |
| `sandbox-dockerd reload` | `sudo systemctl reload docker`, which sends dockerd SIGHUP |

Watch what survives a stop with live restore on. Here `web` publishes a port:

```console
$ sandbox-dockerd stop
$ ps -o pid,ppid,args | grep -E "dockerd|containerd|nginx: master"
 1137     1 /usr/local/bin/containerd-shim-runc-v2 -namespace moby -id 4edf78fbf71e…
 1161  1137 nginx: master process nginx -g daemon off;
$ wget -qO- -T 2 http://localhost:8080
wget: can't connect to remote host: Connection refused
$ sandbox-dockerd start
$ docker inspect -f '{{.State.Pid}}' web
1161
```

dockerd and the containerd it started are gone, yet the shim and nginx keep running, and after the start nginx has the same PID. The published port did not answer while dockerd was down, though: the `docker-proxy` processes that forward it are dockerd's children. Live restore keeps containers alive, not every path to them.

```tip The daemon that stops decides
Live restore has to be active in the daemon that is stopping. Edit `daemon.json` and restart straight away, and the old daemon, still without live restore, stops your containers on its way out. `live-restore` is one of the options a reload applies, so reload first, then restart.
```

Live restore applies to standalone containers. Swarm services are managed by the swarm and are not covered by it.

```task
id: live-restore
title: Restart the daemon under a running container
goal: "Container **keeper** runs `sleep 3000`. Turn on live restore in `/etc/docker/daemon.json`, then restart dockerd with `sandbox-dockerd restart`. keeper must keep running as the same process."
hints:
  - "`jq '. + {\"live-restore\": true}'` adds the key and keeps the rest of the file."
  - "A restart runs the old configuration's shutdown. Apply the change with `sandbox-dockerd reload` first."
  - "If keeper stopped, press the button to prepare the task again: it starts a new keeper."
setup: |
  mkdir -p /root/lab/uth
  sandbox-dockerd config-reset
  docker rm -f keeper >/dev/null 2>&1
  docker run -d --name keeper alpine sleep 3000 >/dev/null
  docker inspect -f '{{.State.Pid}}' keeper > /root/lab/uth/keeper.pid
  cat /var/run/docker.pid > /root/lab/uth/dockerd.pid
checks:
  - name: daemon.json turns live restore on
    run: jq -r '."live-restore"' /etc/docker/daemon.json
    expect: "true"
  - name: The running daemon has it
    run: docker info -f '{{.LiveRestoreEnabled}}'
    expect: "true"
  - name: dockerd was restarted
    run: '[ "$(cat /var/run/docker.pid)" != "$(cat /root/lab/uth/dockerd.pid)" ] && echo restarted'
    expect: restarted
  - name: keeper runs as the same process as before
    run: '[ "$(docker inspect -f "{{.State.Pid}}" keeper)" = "$(cat /root/lab/uth/keeper.pid)" ] && docker inspect -f "{{.State.Running}}" keeper'
    expect: "true"
solution: |
  jq '. + {"live-restore": true}' /etc/docker/daemon.json > /tmp/daemon.json && mv /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd reload
  sandbox-dockerd restart
```

```mistakes Common mistakes
- **Restarting right after editing daemon.json.** The stopping daemon still has the old setting and stops the containers. Reload first.
- **Expecting published ports to keep working while dockerd is down.** The containers run, but the port forwarding comes back only with the daemon.
- **Looking for runc in `ps`.** It is gone as soon as the container starts. The shim is what stays.
```
