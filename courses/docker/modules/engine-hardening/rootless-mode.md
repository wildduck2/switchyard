---
id: rootless-mode
title: Rootless mode
summary: "Rootless mode runs the Docker daemon and every container as an ordinary user, inside a user namespace, so a breakout or a hostile API call gets that user's rights and no more. Learn what it needs, start a rootless daemon for a new user, read its UID mapping, and meet what it costs: resource limits that need systemd, ports below 1024, and networking done in user space."
minutes: 15
objectives:
  - Explain how a user namespace and a subordinate ID range let a user run dockerd
  - Start a rootless daemon for a user, with its own configuration, data and CLI context
  - Read the UID mapping, and see what container root can and cannot reach on the host
  - Know the limits of rootless mode, and the setting or host change behind each
sources:
  - title: Rootless mode
    url: https://docs.docker.com/engine/security/rootless/
  - title: Rootless mode tips
    url: https://docs.docker.com/engine/security/rootless/tips/
  - title: Rootless mode troubleshooting
    url: https://docs.docker.com/engine/security/rootless/troubleshoot/
resources:
  - title: "Rootless Containers: getting started"
    url: https://rootlesscontaine.rs/getting-started/common/
    kind: guide
    note: "The host settings every rootless container engine needs, distribution by distribution."
  - title: "RootlessKit"
    url: https://github.com/rootless-containers/rootlesskit
    kind: tool
    note: "The tool that creates the user namespace and forwards ports into it."
  - title: "subuid(5)"
    url: https://man7.org/linux/man-pages/man5/subuid.5.html
    kind: reference
    note: "The format of /etc/subuid and /etc/subgid."
---

## A daemon that is not root

From [[security]]: `dockerd` runs as root, so whoever can talk to it is root on the host, and root in a container is the host's UID 0. **Rootless mode** runs the daemon *and* its containers as an ordinary user. A container that breaks out, or a user who mounts `/` into one, gets that user's rights and nothing more.

The next lesson's `userns-remap` also maps container users to unprivileged ones, but keeps the daemon itself as root.

## How it works

The trick is a **user namespace**. Inside one, a process can be UID 0 while the kernel knows it as the user outside. **RootlessKit** creates the namespace as that user, and `dockerd`, `containerd` and every container run inside it:

```diagram rootless-mode
```

One UID is not enough for containers: image files belong to other users, and nginx drops to UID 101. The other IDs come from a **subordinate ID range** that root gives the user in `/etc/subuid`, and for groups in `/etc/subgid`:

```text
dev:100000:65536
```

This line lets `dev` map 65,536 IDs, starting at host UID 100000. Container UID 0 becomes `dev` itself, and every other container UID *n* becomes 100000 + *n* − 1. A user may not map IDs they do not own, so two privileged helpers, `newuidmap` and `newgidmap`, write the mapping after checking the range.

| The host needs | For |
| --- | --- |
| entries in `/etc/subuid` and `/etc/subgid` | the IDs the namespace maps |
| `newuidmap` and `newgidmap` | writing the mapping. Debian and Ubuntu ship them in `uidmap`, Alpine in `shadow-subids` |
| `dockerd-rootless.sh` and `rootlesskit` | starting `dockerd` in the namespace. The `docker-ce-rootless-extras` package has them |
| `slirp4netns` or `pasta` | a network for the namespace, run in user space |
| `XDG_RUNTIME_DIR` | a private folder for the socket and state. systemd creates `/run/user/<uid>` at login |

```quiz
id: host-uid
question: "`/etc/subuid` has `dev:200000:65536`, and dev runs nginx on a rootless daemon. nginx's workers are UID 101 in the container. Which UID does the host see them as?"
options:
  - "101"
  - "1000, dev's own UID"
  - text: "200100"
    correct: true
  - "200101"
explain: "Container UID 0 is dev. Every other UID *n* maps to the start of the range plus *n* − 1: 200000 + 101 − 1 = 200100."
```

## Checking the host

`dockerd-rootless-setuptool.sh`, run as the user, checks the host and sets the daemon up. When something is missing, `check` prints the commands root should run:

```console
$ dockerd-rootless-setuptool.sh check
[ERROR] Missing system requirements. Run the following commands to
[ERROR] install the requirements and run this tool again.
[ERROR] Alternatively iptables checks can be disabled with --skip-iptables .

########## BEGIN ##########
sudo sh -eux <<EOF
# Load nf_tables module
modprobe nf_tables
# Add subuid entry for dev
echo "dev:100000:65536" >> /etc/subuid
# Add subgid entry for dev
echo "dev:100000:65536" >> /etc/subgid
EOF
########## END ##########
```

The `nf_tables` line is a false alarm in the sandbox. The tool looks for the module in `/proc/modules` and in the kernel's list of built-in modules under `/lib/modules`. The sandbox's kernel has `nf_tables` built in, but the node has no `/lib/modules`. So in the sandbox, run the check with `--skip-iptables`, and never run its `modprobe`: the sandbox shares its kernel with the machine Docker runs on.

On a host with systemd, `dockerd-rootless-setuptool.sh install` then:

- writes a user service, `~/.config/systemd/user/docker.service`, and starts it. `systemctl --user start|stop|restart docker` controls it.
- creates a CLI context called `rootless` and switches to it.

`systemctl --user enable docker` starts the service when the user logs in, and `sudo loginctl enable-linger dev` starts it at boot without a login. A system-wide `docker.service` with `User=dev` is not supported.

Without systemd, as in the sandbox, `install` only prints the command that starts the daemon, `dockerd-rootless.sh`. That is what the next section does by hand.

## A rootless daemon in the sandbox

As root, create the user, give it a range, and create the runtime folder that a systemd login would:

```sh
adduser -D dev
echo dev:100000:65536 >> /etc/subuid
echo dev:100000:65536 >> /etc/subgid
install -d -m 700 -o dev -g dev /run/user/1000
```

Then become `dev`:

```sh
su - dev
```

A rootless daemon reads `~/.config/docker/daemon.json`, not `/etc/docker/daemon.json`, so the node's settings do not reach it. Give it the sandbox's Docker Hub cache, then start it:

```sh
mkdir -p ~/.config/docker
echo '{"registry-mirrors": ["http://mirror:5000"]}' > ~/.config/docker/daemon.json
export XDG_RUNTIME_DIR=/run/user/1000
nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &
```

Without `XDG_RUNTIME_DIR`, it stops at once with `XDG_RUNTIME_DIR needs to be set and writable`. Its socket is `$XDG_RUNTIME_DIR/docker.sock`. Point the CLI at it with a context, as `install` would:

```sh
docker context create rootless --docker host=unix:///run/user/1000/docker.sock
docker context use rootless
docker info
```

```console
$ docker info
Client:
 Version:    29.8.1
 Context:    rootless
…
Server:
 Server Version: 29.8.1
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
 Logging Driver: json-file
 Cgroup Driver: none
 Cgroup Version: 2
…
 Security Options:
  seccomp
   Profile: builtin
  rootless
  cgroupns
…
 Docker Root Dir: /home/dev/.local/share/docker
…
 Registry Mirrors:
  http://mirror:5000/
…
WARNING: Running in rootless-mode without cgroups. Systemd is required to enable cgroups in rootless-mode.
```

`rootless` under Security Options is how scripts tell a rootless daemon apart. Its images, containers and volumes live in `~/.local/share/docker`, apart from the node's daemon, which sees none of them.

## What container root can do

In a container, `dev` is root, and the mapping is the one from `/etc/subuid`:

```console
$ docker run --rm alpine cat /proc/self/uid_map
         0       1000          1
         1     100000      65536
```

The first line maps UID 0 to 1000 for one ID, and the second maps 1 onward to 100000 for 65,536 IDs. Files that container root writes to a bind mount belong to `dev` on the host:

```console
$ mkdir ~/out && docker run --rm -v ~/out:/out alpine touch /out/made-by-root
$ ls -ln ~/out
total 0
-rw-r--r--    1 1000     1000             0 Sep 28 10:44 made-by-root
```

What `dev` cannot read, container root cannot either, even with `--privileged`, which only hands out the powers `dev` has inside the namespace:

```console
$ docker run --rm -v /etc/shadow:/s:ro alpine cat /s
cat: can't open '/s': Permission denied
$ docker run --rm --privileged alpine cat /proc/self/uid_map
         0       1000          1
         1     100000      65536
```

With nginx running on 8081, the node's own `ps`, as root, shows it all as `dev`, and nginx's workers as 100100:

```console
$ ps -eo user,pid,comm | grep -E 'USER|dockerd|rootlesskit|slirp4netns|nginx'
USER       PID COMMAND
root         7 sandbox-dockerd
root        58 dockerd
dev       6565 rootlesskit
dev       6627 slirp4netns
dev       6637 dockerd
dev       7016 nginx
100100    7088 nginx
100100    7089 nginx
100100    7090 nginx
100100    7091 nginx
```

Rootless mode protects the host from the daemon, not the daemon from root: root can still use `dev`'s daemon, with `docker -H unix:///run/user/1000/docker.sock ps`.

## What it costs

**Resource limits need systemd.** `--memory`, `--cpus` and `--pids-limit` work only with cgroup v2 and systemd, and `docker info` then shows `Cgroup Driver: systemd`. Otherwise the daemon accepts them, with no error, and ignores them:

```console
$ docker run -d --name mem --memory 64m alpine sleep 300
$ docker inspect -f '{{.HostConfig.Memory}}' mem
67108864
$ docker exec mem cat /sys/fs/cgroup/memory.max
max
```

Even with systemd, a user usually gets only the `memory` and `pids` controllers. To delegate the others, root adds a file and runs `sudo systemctl daemon-reload`:

```ini
# /etc/systemd/system/user@.service.d/delegate.conf
[Service]
Delegate=cpu cpuset io memory pids
```

```quiz
id: memory-limit
question: "On a rootless daemon whose `docker info` shows `Cgroup Driver: none`, you run `docker run --memory 64m app`. What happens?"
options:
  - "The run fails: rootless mode has no memory limits"
  - text: "The container starts and has no memory limit, although `docker inspect` shows 64 MiB"
    correct: true
  - "RootlessKit enforces the limit instead of cgroups"
  - "The limit applies to the whole rootless daemon"
explain: "Without cgroup v2 and systemd, rootless mode ignores cgroup-related flags. The setting is stored, and memory.max stays max."
```

**Ports below 1024 need a host change.** The user cannot bind them, so publishing one fails:

```console
$ docker run -d -p 80:80 nginx:alpine
docker: Error response from daemon: … cannot expose privileged port 80, you can add 'net.ipv4.ip_unprivileged_port_start=80' to /etc/sysctl.conf (currently 1024), or set CAP_NET_BIND_SERVICE on rootlesskit binary, or choose a larger port number (>= 1024): listen tcp4 0.0.0.0:80: bind: permission denied
```

Publish on a port from 1024 up, or change the host as the message says: `sudo setcap cap_net_bind_service=ep $(which rootlesskit)` and a restart of the daemon, or the sysctl. In the sandbox, `-p 80:80` works, because Docker sets `ip_unprivileged_port_start` to 0 in every container, the node included.

**The network runs in user space.** slirp4netns passes the namespace's traffic through a user process, which is slower than a kernel bridge. Container addresses live inside RootlessKit's namespace, so from the host, `curl` to one times out; publish a port instead. And behind a published port, an app sees the bridge's gateway as every client:

```console
$ curl -s http://172.19.0.3:8081 >/dev/null
$ docker logs web | tail -1 | cut -d' ' -f1
172.17.0.1
```

With `"userland-proxy": false` in the daemon's `daemon.json`, RootlessKit passes the real address on, and the same request logs `172.19.0.3`. On some distributions `ping` from a rootless container fails until `net.ipv4.ping_group_range = 0 2147483647` is set on the host; the sandbox's node already allows it.

```command
id: rootless-context
question: "Create a CLI context called `rootless` for the daemon listening on `unix:///run/user/1000/docker.sock`."
accept:
  - docker context create rootless --docker host=unix:///run/user/1000/docker.sock
  - docker context create rootless --docker "host=unix:///run/user/1000/docker.sock"
pattern: '^docker context create rootless --docker ["'']?host=unix:///run/user/1000/docker\.sock["'']?$'
```

```mistakes
- **Running the setup tool or `dockerd-rootless.sh` with `sudo`.** They run as the user. The tool also refuses to run while the user can write `/var/run/docker.sock`, as a member of the `docker` group can, unless you add `--force`.
- **Editing `/etc/docker/daemon.json` for a rootless daemon.** It reads `~/.config/docker/daemon.json`.
- **Becoming the user with `su` or `sudo` on a systemd host.** `systemctl --user` needs a login session with `XDG_RUNTIME_DIR` set. Log in with `ssh`, or `machinectl shell dev@`.
- **Trusting `--memory` and `--cpus` on a rootless daemon without checking `Cgroup Driver`.** With `none`, they are silently ignored.
- **Running the check's `modprobe` line in the sandbox.** The sandbox shares its kernel with the machine Docker runs on.
- **Reaching for a container's IP address from the host.** It is inside RootlessKit's namespace; publish a port.
```

## Practice

```task
id: rootless-dev
title: A rootless daemon for dev
goal: |
  Set up rootless Docker for a new user on node 1:

  - a user `dev`, with the subordinate UID and GID range `100000:65536`
  - `dev`'s own daemon, running as `dev`, with its socket at `/run/user/1000/docker.sock`, pulling through `http://mirror:5000`
  - `dev`'s CLI using a context called `rootless`
  - on that daemon, a container `web` from `nginx:alpine`, published on port 8081

  The node's own daemon must not run `web`.
hints:
  - "As root: `adduser -D dev`, a line `dev:100000:65536` in both `/etc/subuid` and `/etc/subgid`, and `install -d -m 700 -o dev -g dev /run/user/1000`."
  - "As dev, after `su - dev`: write `~/.config/docker/daemon.json`, `export XDG_RUNTIME_DIR=/run/user/1000`, then `nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &`."
  - "`docker context create rootless --docker host=unix:///run/user/1000/docker.sock`, then `docker context use rootless`."
checks:
  - name: dev's daemon runs as dev, in rootless mode
    run: pgrep -u dev -x dockerd >/dev/null && docker -H unix:///run/user/1000/docker.sock info -f '{{json .SecurityOptions}}' | grep -o name=rootless
    expect: name=rootless
  - name: It pulls through the mirror
    run: docker -H unix:///run/user/1000/docker.sock info -f '{{.RegistryConfig.Mirrors}}'
    expect: "[http://mirror:5000/]"
  - name: dev's CLI uses the context rootless
    run: su dev -c 'docker context show'
    expect: rootless
  - name: web runs on dev's daemon, not the node's, and answers on 8081
    run: docker -H unix:///run/user/1000/docker.sock inspect -f '{{.State.Running}} {{.Config.Image}}' web && docker ps -aq -f name=^web$ | wc -l && curl -s localhost:8081 | grep -o 'Welcome to nginx!' | head -1
    expect: |-
      true nginx:alpine
      0
      Welcome to nginx!
  - name: On the host, nginx runs as dev and its workers as 100100
    run: ps -eo user=,comm= | awk '$2 == "nginx" {print $1}' | sort -u | paste -sd' '
    expect: 100100 dev
solution: |
  adduser -D dev
  echo dev:100000:65536 >> /etc/subuid
  echo dev:100000:65536 >> /etc/subgid
  install -d -m 700 -o dev -g dev /run/user/1000
  su - dev
  mkdir -p ~/.config/docker
  echo '{"registry-mirrors": ["http://mirror:5000"]}' > ~/.config/docker/daemon.json
  export XDG_RUNTIME_DIR=/run/user/1000
  nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &
  until docker -H unix:///run/user/1000/docker.sock info >/dev/null 2>&1; do sleep 1; done
  docker context create rootless --docker host=unix:///run/user/1000/docker.sock
  docker context use rootless
  docker run -d --name web -p 8081:80 nginx:alpine
  exit
```

```exercise
id: rootless-config
title: Where dev's daemon keeps its data
prompt: |
  Write `dev`'s rootless `daemon.json` so that its daemon:

  - keeps its data in `/home/dev/docker-data` instead of `~/.local/share/docker`
  - lets apps behind its published ports see the real client address
  - still pulls through `http://mirror:5000`

  The checker creates `dev` if needed, restarts `dev`'s daemon with your file, then runs nginx on port 8089 and requests it through the node's own address. A data root must be on a filesystem overlayfs can use: in the sandbox, keep it under `/home`.
file: /home/dev/.config/docker/daemon.json
lang: json
starter: |
  {
    "registry-mirrors": ["http://mirror:5000"]
  }
lint:
  - name: Sets data-root
    match: '"data-root"\s*:'
  - name: Turns the userland proxy off
    match: '"userland-proxy"\s*:\s*false'
before: |
  id dev >/dev/null 2>&1 || adduser -D dev
  grep -q '^dev:' /etc/subuid || echo dev:100000:65536 >> /etc/subuid
  grep -q '^dev:' /etc/subgid || echo dev:100000:65536 >> /etc/subgid
  install -d -m 700 -o dev -g dev /run/user/1000
  chown -R dev:dev /home/dev
  pgrep -v -u 0 | xargs -r kill -9 2>/dev/null; sleep 1
  su dev -c 'cd; XDG_RUNTIME_DIR=/run/user/1000 nohup dockerd-rootless.sh > ~/dockerd.log 2>&1 &'
  for i in $(seq 1 30); do docker -H unix:///run/user/1000/docker.sock info >/dev/null 2>&1 && break; sleep 1; done
checks:
  - name: dev's daemon keeps its data in /home/dev/docker-data and uses the mirror
    run: docker -H unix:///run/user/1000/docker.sock info -f '{{.DockerRootDir}} {{.RegistryConfig.Mirrors}}'
    expect: /home/dev/docker-data [http://mirror:5000/]
  - name: nginx behind a published port logs the node's own address
    run: |
      H=unix:///run/user/1000/docker.sock
      docker -H $H rm -f probe >/dev/null 2>&1
      docker -H $H run -d --name probe -p 8089:80 nginx:alpine >/dev/null
      a=$(ip -o -4 addr show eth0 | awk '{print $4}' | cut -d/ -f1)
      for i in $(seq 1 20); do curl -s "http://$a:8089" >/dev/null && break; sleep 1; done
      docker -H $H logs probe 2>/dev/null | grep -c "^$a "
    expect: "1"
solution: |
  {
    "registry-mirrors": ["http://mirror:5000"],
    "data-root": "/home/dev/docker-data",
    "userland-proxy": false
  }
```
