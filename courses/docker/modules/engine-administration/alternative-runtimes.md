---
id: alternative-runtimes
title: Alternative container runtimes
summary: "runc is only the default. Follow a container from dockerd to containerd, its shim and the runtime that builds it, then swap that runtime: pick one per container with --runtime, register runc drop-ins and containerd shims in daemon.json, read every error a wrong entry gives, change the default, and run containers under youki, gVisor and Wasmtime, including why the docs' Wasmtime example fails on Docker Engine 29."
minutes: 60
objectives:
  - Follow a container from dockerd to containerd, the shim and runc, and find the files each one keeps
  - Choose a runtime per container with --runtime, and predict which shim binary a runtime name makes containerd look for
  - Register runc drop-in replacements with path and runtimeArgs, and containerd shims with runtimeType and options, and read the errors each mistake gives
  - Change the default runtime, and know which containers a change reaches
  - Run containers under youki and gVisor, know what changes inside and outside them, and why the Wasmtime example fails on Docker Engine 29
sources:
  - title: Alternative container runtimes
    url: https://docs.docker.com/engine/daemon/alternative-runtimes/
  - title: "dockerd: configure container runtimes"
    url: https://docs.docker.com/reference/cli/dockerd/#configure-container-runtimes
  - title: "dockerd: configure the default container runtime"
    url: https://docs.docker.com/reference/cli/dockerd/#configure-the-default-container-runtime
resources:
  - title: Moby runtime configuration source
    url: https://github.com/moby/moby/blob/master/daemon/runtime_unix.go
    kind: tool
    note: "setupRuntimes, wrapRuntime and isPermissibleC8dRuntimeName: every rule and error message quoted here as (from the source)."
  - title: "containerd: runtime v2 and shims"
    url: https://github.com/containerd/containerd/blob/main/core/runtime/v2/README.md
    kind: reference
    note: "How a runtime name such as io.containerd.kata.v2 becomes the binary containerd-shim-kata-v2."
  - title: youki
    url: https://youki-dev.github.io/youki/
    kind: docs
  - title: "gVisor: Docker quick start"
    url: https://gvisor.dev/docs/user_guide/quick_start/docker/
    kind: guide
    note: "gVisor's own way to use runsc with Docker: runsc install, as a runc drop-in."
  - title: runwasi
    url: https://github.com/containerd/runwasi
    kind: tool
    note: "The containerd shims for Wasm runtimes, containerd-shim-wasmtime-v1 among them."
  - title: Kata Containers
    url: https://katacontainers.io/
    kind: docs
---

## Who builds a container

Docker Engine does not start container processes itself. The docs put it in two sentences (from the docs):

> Docker Engine uses containerd for managing the container lifecycle, which includes creating, starting, and stopping containers. By default, containerd uses runc as its container runtime.

```diagram engine-chain
```

`docker info` names the runtimes this daemon knows and the one it uses when you do not choose:

```console runnable
$ docker info 2>/dev/null | grep -E 'Runtimes|Default Runtime|containerd version|runc version|init version'
 Runtimes: io.containerd.runc.v2 runc
 Default Runtime: runc
 containerd version: 1294c24a7da8e5a793ed378161673abe94118892
 runc version: v1.5.1-0-g8f2685a4
 init version: de40ad0
```

- **`Runtimes`**: two names, both built in. `runc` is Docker's name for runc; `io.containerd.runc.v2` is containerd's name for the same shim and binary. Both come from the daemon's code, not from a file (from the source: `stockRuntimes()` maps both to `runc`).
- **`Default Runtime`**: what a container gets when `docker run` has no `--runtime`.
- **`containerd version`** and **`runc version`**: the Git commits of the two programs below dockerd. **`init version`** is `docker-init` (tini), the process `--init` adds.

The JSON form shows what the daemon keeps for each runtime:

```console runnable
$ docker info --format '{{json .Runtimes}}' | jq -c 'map_values(keys)'
{"io.containerd.runc.v2":["path","status"],"runc":["path","status"]}
$ docker info --format '{{json .Runtimes}}' | jq -r '.runc.status["org.opencontainers.runtime-spec.features"]' | jq -c '{ociVersionMin, ociVersionMax, namespaces: .linux.namespaces}'
{"ociVersionMin":"1.0.0","ociVersionMax":"1.3.0","namespaces":["cgroup","ipc","mount","network","pid","time","user","uts"]}
```

- **`path`**: the binary, here `runc`, found on the daemon's `PATH`.
- **`status`**: one key, `org.opencontainers.runtime-spec.features`, a JSON string. The daemon gets it by running `runc features` when it starts or reloads (from the source: `defaultV2ShimConfig` runs `<runtime> features`). It says which OCI spec versions the runtime accepts, **1.0.0** to **1.3.0**, and which namespaces it can make, `time` among them. Remember `time`: it comes back at the end of this lesson.

`runc --version` says the same thing from the binary:

```console runnable
$ runc --version
runc version 1.5.1
commit: v1.5.1-0-g8f2685a4
spec: 1.3.0
go: go1.26.8
libseccomp: 2.6.0
```

### The processes

Start a container and look at the process tree of the node:

```console runnable
$ docker run -d --name r0 busybox:1.37 sleep 1d
f0745d172f0301f0a969c2044cc49f8460b69754c9586584685a4d5364a7869e
$ docker inspect -f '{{.HostConfig.Runtime}}' r0
runc
$ ps -eo pid,ppid,args | grep -E '[d]ockerd|[c]ontainerd|[s]leep 1d' | cut -c1-170
      1       0 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
      7       1 /bin/sh /usr/local/bin/sandbox-dockerd supervise
  80066       7 dockerd
  80075   80066 /usr/bin/containerd --config /var/run/docker/containerd/containerd.toml
  80599       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id f0745d172f0301f0a969c2044cc49f8460b69754c9586584685a4d5364a7869e -address /var/run/docker/containerd/
  80623   80599 sleep 1d
```

- **`HostConfig.Runtime`** is stored with the container when it is created: `runc`, the default.
- **`dockerd`** (80066) started **`containerd`** (80075) as its child, with a configuration file it wrote in `/var/run/docker/containerd`. On a host with a system containerd, dockerd connects to that one instead; the sandbox's dockerd runs its own.
- **`containerd-shim-runc-v2`** (80599) is the shim: one process per container, whose parent is PID 1, not containerd. `-namespace moby` is the containerd namespace every Docker container lives in, `-id` the container's full ID, `-address` containerd's socket.
- **`sleep 1d`** (80623) is the container's process, a child of the shim.
- **runc is not in the list.** The shim runs `runc create` and `runc start`, and runc exits once the process runs. It is started again for each later action: `exec`, `pause`, `kill`, `delete`.

### The files

containerd gives each container a *bundle* folder, the folder an OCI runtime works from:

```console runnable
$ sudo sh -c "cd /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' r0) && ls"
bootstrap.json
config.json
init.pid
log
log.json
options.json
rootfs
runtime
s
shim-binary-path
work
```

- **`config.json`**: the OCI runtime spec dockerd built for this container: the process, mounts, namespaces, cgroups, capabilities, seccomp. This file is all a runtime gets.
- **`rootfs`**: the container's root filesystem, mounted from the image's layers.
- **`init.pid`**: the PID of the container's first process, 80623.
- **`log.json`**: where runc writes its own messages, in JSON (`--log` and `--log-format json` below).
- **`shim-binary-path`**, **`options.json`**, **`runtime`**: which shim runs this container, with which options.
- **`bootstrap.json`**, **`log`**, **`s`**, **`work`**: the shim's address, its log pipe and scratch space.

Three of them, printed:

```console runnable
$ sudo sh -c "cd /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' r0) && cat shim-binary-path; echo; cat options.json; echo; jq -c .linux.namespaces config.json"
/usr/bin/containerd-shim-runc-v2
{"binary_name":"runc","root":"/var/run/docker/runtime-runc"}
[{"type":"mount"},{"type":"network"},{"type":"time"},{"type":"uts"},{"type":"pid"},{"type":"ipc"},{"type":"cgroup"}]
```

- **`options.json`** holds the two options dockerd gave the runc shim: `binary_name`, the runtime binary to call, and `root`, the folder where that runtime keeps its state. The shim adds the namespace to the root, so runc's state is in `/var/run/docker/runtime-runc/moby`.
- **`.linux.namespaces`** in `config.json`: seven namespaces with no `path`, so each is new. `time` is among them: since Docker Engine 29, containers get a private time namespace on kernels that support it (Linux 5.6 and later). The commit that added it (from the source, moby commit d5370d34d3):

  > This patch updates the default OCI spec for containers to use a private time-namespace if the host support it. We do not yet provide options to customize this option

runc's state is where `options.json` says:

```console runnable
$ sudo ls /run/docker/runtime-runc/moby/
4a4b5beddfe0640e9a4708f85841df48d977316abc1815034810b0fbebd17512
$ sudo runc list
ID          PID         STATUS      BUNDLE      CREATED     OWNER
$ sudo runc --root /run/docker/runtime-runc/moby list
ID                                                                 PID         STATUS      BUNDLE                                                                                                                              CREATED                          OWNER
4a4b5beddfe0640e9a4708f85841df48d977316abc1815034810b0fbebd17512   9497        running     /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/4a4b5beddfe0640e9a4708f85841df48d977316abc1815034810b0fbebd17512   2026-09-30T00:50:41.735600803Z   root
```

`sudo runc list` on its own reads runc's default root, `/run/runc`, and finds nothing: Docker's containers are only visible with `--root /run/docker/runtime-runc/moby`. The same holds for every runc command you run by hand against a Docker container.

## Choosing a runtime for one container

`docker run --runtime NAME` (and `docker create --runtime`) picks the runtime for one container. The docs (from the docs):

> You can use any runtime that implements the containerd shim API. Such runtimes ship with a containerd shim, and you can use them without any additional configuration.

> To use a shim with `docker run`, specify the fully qualified name of the runtime as the value to the `--runtime` flag

```diagram runtime-choice
```

### Names the daemon refuses

```console runnable
$ docker run --rm --runtime nope busybox:1.37 true
docker: Error response from daemon: unknown or invalid runtime name: nope

Run 'docker run --help' for more information
$ docker run --rm --runtime /usr/bin/containerd-shim-runc-v2 busybox:1.37 true
docker: Error response from daemon: unknown or invalid runtime name: /usr/bin/containerd-shim-runc-v2

Run 'docker run --help' for more information
$ docker run --rm --runtime .runc.v2 busybox:1.37 true
docker: Error response from daemon: unknown or invalid runtime name: .runc.v2

Run 'docker run --help' for more information
```

A name that is not registered in `daemon.json` is passed to containerd only if it looks like a containerd runtime name. The rule (from the source, `isPermissibleC8dRuntimeName`): no `/` anywhere, and at least one `.` with something before the first one. `nope` has no dot, `.runc.v2` starts with one, and a path has slashes. The comment above the rule says why paths are refused (from the source):

> A runtime name containing slash characters is interpreted by containerd as the path to a runtime binary. If we allowed this, anyone with Engine API access could get containerd to execute an arbitrary binary as root.

### Names that look right but have no shim

```console runnable
$ docker run --rm --runtime io.containerd.kata.v2 busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to start shim: failed to resolve runtime path: runtime "io.containerd.kata.v2" binary not installed "containerd-shim-kata-v2": file does not exist

Run 'docker run --help' for more information
```

`io.containerd.kata.v2` passes the daemon's check, so containerd tries to start its shim, and the error names the binary it looked for: **`containerd-shim-kata-v2`**. containerd builds that name from the last two parts of the runtime name, `kata` and `v2`, and looks for it on its `PATH`.

The two kinds of error come at different times:

```console runnable
$ docker create --name c1 --runtime nope busybox:1.37 true
Error response from daemon: unknown or invalid runtime name: nope
$ docker create --name c1 --runtime io.containerd.kata.v2 busybox:1.37 true >/dev/null && docker start c1
Error response from daemon: failed to create task for container: failed to start shim: failed to resolve runtime path: runtime "io.containerd.kata.v2" binary not installed "containerd-shim-kata-v2": file does not exist
failed to start containers: c1
$ docker rm -f -v c1
c1
```

A bad name is refused by `docker create`; a missing shim is only found by `docker start`, and the container stays behind in `Created`.

### A shim on PATH is all it takes

containerd searches its own `PATH`, the one dockerd gave it:

```console runnable
$ sudo cat /proc/$(pgrep -x containerd)/environ | tr '\0' '\n' | grep ^PATH
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$ ls /usr/bin | grep containerd-shim
containerd-shim-runc-v2
```

To see the rule work without installing anything new, copy the runc shim under another name. `containerd-shim-lab-v1` answers to any runtime name that ends in `lab.v1`:

```console runnable
$ sudo cp /usr/bin/containerd-shim-runc-v2 /usr/local/bin/containerd-shim-lab-v1
$ docker run --rm --runtime io.containerd.lab.v1 busybox:1.37 echo via the lab shim
via the lab shim
$ docker run --rm --runtime lab.v1 busybox:1.37 echo lab.v1 finds it too
lab.v1 finds it too
$ docker run --rm --runtime anything.at.all.lab.v1 busybox:1.37 echo so does this
so does this
```

No `daemon.json`, no restart. The fully qualified form, `io.containerd.lab.v1`, is the convention; `lab.v1` and `anything.at.all.lab.v1` reach the same binary because only the last two parts count.

```console runnable
$ docker run -d --name r1 --runtime io.containerd.lab.v1 busybox:1.37 sleep 1d
ebbf54e69ddaba51cd077ac536447bc61c6e63a4d9897683df4aa3f3cc2e4a11
$ docker inspect -f '{{.HostConfig.Runtime}}' r1
io.containerd.lab.v1
$ ps -eo pid,ppid,args | grep -E '[c]ontainerd-shim|[s]leep 1d' | cut -c1-170
   9962       1 /usr/local/bin/containerd-shim-lab-v1 -namespace moby -id ebbf54e69ddaba51cd077ac536447bc61c6e63a4d9897683df4aa3f3cc2e4a11 -address /var/run/docker/contai
   9986    9962 sleep 1d
$ sudo ls /run/docker/runtime-runc/moby/ /run/containerd/runc/moby/
/run/containerd/runc/moby/:
ebbf54e69ddaba51cd077ac536447bc61c6e63a4d9897683df4aa3f3cc2e4a11

/run/docker/runtime-runc/moby/:
$ docker info --format '{{json .Runtimes}}' | jq -c keys
["io.containerd.runc.v2","runc"]
$ docker rm -f -v r1
r1
```

- **`HostConfig.Runtime`** keeps the name as you typed it.
- The shim process is **`containerd-shim-lab-v1`**.
- runc's state is in **`/run/containerd/runc/moby`**, not Docker's `runtime-runc` folder. A runtime used by name gets no options from dockerd at all, so the runc shim falls back to its own default root. `runc --root /run/docker/runtime-runc/moby list` would not show this container.
- **`docker info` does not list it**: it lists only the two stock runtimes and those in `daemon.json`. A shim used by name is never registered anywhere.

This is how Kata Containers, gVisor's shim and the Wasm shims are meant to be used: install `containerd-shim-<name>-<version>` in a folder on containerd's `PATH`, and pass `--runtime io.containerd.<name>.<version>`.

## Registering a runc drop-in: `path`

Some runtimes have no shim of their own. They take the same command line as runc (`create`, `start`, `kill`, `delete` and the rest), and the runc shim calls them in runc's place. The docs call them drop-in replacements (from the docs):

> You can also use runtimes designed as drop-in replacements for runc. Such runtimes depend on the runc containerd shim for invoking the runtime binary. You must manually register such runtimes in the daemon configuration.

To see exactly what the shim asks of such a runtime, register a runtime that writes down its arguments and then runs runc with them. `runc-logger` is a three-line script:

```console runnable
$ cat /usr/local/bin/runc-logger
#!/bin/sh
# write down how the shim calls the runtime, then run runc with the same arguments
echo "runc-logger $*" >> /home/learner/lab/rt/calls.log
exec /usr/bin/runc "$@"
```

Register it under `runtimes` in `daemon.json`, with a name and a `path`:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "runtimes": {
    "logger": {
      "path": "/usr/local/bin/runc-logger"
    }
  }
}
$ sudo sandbox-dockerd reload
$ docker info 2>/dev/null | grep -E 'Runtimes|Default Runtime'
 Runtimes: io.containerd.runc.v2 logger runc
 Default Runtime: runc
$ docker info --format '{{json .Runtimes}}' | jq -c 'map_values(del(.status))'
{"io.containerd.runc.v2":{"path":"runc"},"logger":{"path":"/usr/local/bin/runc-logger"},"runc":{"path":"runc"}}
```

- **`logger`** is the name you give `--runtime`. Any name works except `runc`, which is taken (see [Entries that stop the daemon](#entries-that-stop-the-daemon)).
- **`path`** is the binary: an absolute path, or a name the daemon finds on its `PATH`, like the stock `runc` entries.
- **`sudo sandbox-dockerd reload`** sends dockerd `SIGHUP`, like `systemctl reload docker` on a systemd host. The docs (from the reference): "After changing the runtimes configuration in the configuration file, you must reload or restart the daemon for changes to take effect". A reload is enough; no container stops.

The daemon's log shows the reload, and the first call the new runtime gets is not for a container at all:

```console runnable
$ grep -E 'signal to reload|Reloaded configuration|reconfiguring' /var/log/dockerd.log | tail -2 | cut -c1-120
time="2026-09-30T01:13:56.625054171Z" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon
time="2026-09-30T01:13:56.646431504Z" level=info msg="Reloaded configuration" config="{\"pidfile\":\"/var/run/docker.pid
$ cat calls.log
runc-logger features
```

**`runc-logger features`**: on every start and reload, dockerd runs each runtime's `features` command and keeps the answer in `status`, the key you saw on the stock runtimes. runc's answer passed through the script, so `logger` has the same features as runc.

### What the shim asks of the runtime

Run a container on `logger`, then print its calls with the container's ID replaced by `<id>`:

```console runnable
$ sudo truncate -s 0 calls.log; docker run --name l1 --runtime logger busybox:1.37 echo via logger
via logger
$ id=$(docker inspect -f "{{.Id}}" l1); sed "s/$id/<id>/g" calls.log
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json create --bundle /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id> --pid-file /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/init.pid <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json start <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json delete <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json delete --force <id>
$ docker rm l1
l1
```

Every call starts with the same three global options, then a command:

| Part | What it is |
| --- | --- |
| `--root /var/run/docker/runtime-runc/moby` | Where the runtime keeps its state: `root` from `options.json`, plus the namespace `moby`. The same folder as for runc. |
| `--log …/<id>/log.json` | The runtime's own log file, in the bundle folder. |
| `--log-format json` | One JSON object per line in that file. |
| `create --bundle …/<id> --pid-file …/<id>/init.pid <id>` | Build the container from the bundle's `config.json` and write its first process's PID to `init.pid`. The process waits. |
| `start <id>` | Let the waiting process run `echo`. |
| `delete <id>` | Remove the stopped container's state. |
| `delete --force <id>` | Called again when the shim cleans up; the container is already gone. |

A container that lives longer meets more commands:

```console runnable
$ sudo truncate -s 0 calls.log; docker run -d --name r2 --runtime logger busybox:1.37 sleep 1d
f1cf67a2aa4c81cabf6d33d27dbf4f947b7cb90d30fab99ce5e9ab7769901386
$ docker exec r2 echo exec works
exec works
$ docker pause r2 && docker unpause r2
r2
r2
$ docker update --cpus 1 r2
r2
$ docker stop -t 1 r2
r2
$ id=$(docker inspect -f "{{.Id}}" r2); sed "s/$id/<id>/g" calls.log | cut -c1-230
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json create --bundle /var/run/docker/containerd/daemon/io.containerd.runtim
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json start <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json exec --process /tmp/runc-process2801943319 --detach --pid-file /var/ru
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json pause <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json resume <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json update --resources=- <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json kill <id> 15
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json kill <id> 9
runc-logger --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json delete <id>
runc-logger --root /var/run/docker/runtime-runc/moby --log /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>/log.json --log-format json delete --force <id>
```

Each Docker command, and the runtime command it became:

| Docker command | Runtime command |
| --- | --- |
| `docker exec r2 echo …` | `exec --process /tmp/runc-process… --detach --pid-file …`: the shim writes the new process's spec to a file in `/tmp` and passes its name. |
| `docker pause` | `pause <id>` |
| `docker unpause` | `resume <id>` |
| `docker update --cpus 1` | `update --resources=- <id>`: `-` means "read the new limits from standard input". |
| `docker stop -t 1` | `kill <id> 15` (SIGTERM); one second later `kill <id> 9` (SIGKILL), because `sleep` ignores SIGTERM as PID 1. |
| the container is gone | `delete <id>`, then `delete --force <id>`. |

This list is the contract a drop-in has to keep: accept runc's global options and these commands with runc's flags. youki and gVisor's `runsc` do.

The runtime got no folder of its own. Its state is in `runtime-runc`, next to runc's:

```console runnable
$ sudo ls /run/docker/
containerd
libnetwork
metrics.sock
netns
plugins
runtime-runc
$ docker rm -f -v r2
r2
```

### Arguments for the runtime: `runtimeArgs`

A drop-in entry may also have `runtimeArgs`, a list of arguments for the runtime binary. Give `logger` two of runc's global options, `--debug` and a different `--root`:

```console runnable
$ jq -c .runtimes /etc/docker/daemon.json
{"logger":{"path":"/usr/local/bin/runc-logger","runtimeArgs":["--debug","--root","/run/lab-root"]}}
$ sudo sandbox-dockerd reload; sleep 1; sudo ls -l /var/lib/docker/runtimes/
total 4
-rwx------ 1 root root 69 Sep 30 01:13 logger.7NMMGF0L6YZFWGBGS832B-PZX5MD7X32NHTMYL7C61KV320W5W70====
$ sudo sh -c 'cat /var/lib/docker/runtimes/logger.*'
#!/bin/sh
/usr/local/bin/runc-logger --debug --root /run/lab-root $@
```

The runc shim has nowhere to put extra arguments, so dockerd writes a **wrapper script** in `/var/lib/docker/runtimes` that runs `path` with the arguments first and the shim's arguments (`$@`) after them. The source says why (from the source, `wrapRuntime`):

> This is needed because the io.containerd.runc.v2 shim has no options for passing extra arguments to the runtime binary.

- **The name** is the runtime's name, a dot, and a hash of the script's content, written in a Base32 alphabet with no vowels. The comment above that alphabet (from the source): "A non-standard Base32 encoding which lacks vowels to avoid accidentally spelling naughty words."
- **The content**: `strings.Join(args, " ")` puts the arguments on one line with spaces between them, and `$@` is not quoted. An argument that contains a space becomes two arguments.
- **`options.json`** now names the wrapper, not `runc-logger`:

```console runnable
$ tail -1 calls.log
runc-logger --debug --root /run/lab-root features
$ docker info --format '{{json .Runtimes.logger}}' | jq -c 'del(.status)'
{"path":"/usr/local/bin/runc-logger","runtimeArgs":["--debug","--root","/run/lab-root"]}
$ sudo truncate -s 0 calls.log; docker run -d --name r3 --runtime logger busybox:1.37 sleep 1d
b6068533583f6925f5fa6db08894c37b8f3bb4ad9a3da1703b54e0a0a06399b6
$ id=$(docker inspect -f "{{.Id}}" r3); sed "s/$id/<id>/g" calls.log | cut -c1-140
runc-logger --debug --root /run/lab-root --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runt
runc-logger --debug --root /run/lab-root --root /var/run/docker/runtime-runc/moby --log /var/run/docker/containerd/daemon/io.containerd.runt
$ sudo ls /run/lab-root
ls: /run/lab-root: No such file or directory
$ sudo sh -c "cd /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' r3) && cat options.json; echo; head -2 log.json | cut -c1-200"
{"binary_name":"/var/lib/docker/runtimes/logger.7NMMGF0L6YZFWGBGS832B-PZX5MD7X32NHTMYL7C61KV320W5W70====","root":"/var/run/docker/runtime-runc"}
{"file":"github.com/opencontainers/runc/libcontainer/exeseal/cloned_binary_linux.go:207","func":"github.com/opencontainers/runc/libcontainer/exeseal.IsCloned","level":"debug","msg":"F_GET_SEALS on /pr
{"file":"github.com/opencontainers/runc/libcontainer/exeseal/cloned_binary_linux.go:232","func":"github.com/opencontainers/runc/libcontainer/exeseal.CloneSelfExe","level":"debug","msg":"runc exeseal: 
```

- **`--debug` worked**: `log.json` now holds runc's debug lines.
- **`--root /run/lab-root` did nothing.** The wrapper puts your arguments first; the shim then adds its own `--root`, and runc keeps the last value it is given. `/run/lab-root` was never created. `runtimeArgs` can add options, but it cannot override one the shim passes: `--root`, `--log` or `--log-format`.
- **`features`** was called through the wrapper too, with your arguments.

### Changing the arguments of a runtime in use

Change `runtimeArgs` while `r3` runs, and reload:

```console runnable
$ jq -c .runtimes /etc/docker/daemon.json
{"logger":{"path":"/usr/local/bin/runc-logger","runtimeArgs":["--debug"]}}
$ sudo sandbox-dockerd reload; sleep 1; sudo ls /var/lib/docker/runtimes/
logger.7NMMGF0L6YZFWGBGS832B-PZX5MD7X32NHTMYL7C61KV320W5W70====
logger.CZ9WGH5WYWFF4T37YF94HJ377HH-1JFWWV4JXSGFWX008ZMM7QCJ====
$ sudo truncate -s 0 calls.log; docker exec r3 true; docker run --rm --runtime logger busybox:1.37 true
$ cut -c1-60 calls.log
runc-logger --debug --root /run/lab-root --root /var/run/doc
runc-logger --debug --root /var/run/docker/runtime-runc/moby
runc-logger --debug --root /var/run/docker/runtime-runc/moby
runc-logger --debug --root /var/run/docker/runtime-runc/moby
runc-logger --debug --root /var/run/docker/runtime-runc/moby
```

Two wrappers now exist, one per content. The `exec` in `r3` (the first line) still runs the **old** wrapper, with `--root /run/lab-root`; the new container (the four lines after it) runs the new one. A container keeps the runtime it was started with: its shim read `options.json` once, at start. The source keeps old wrappers for this reason (from the source):

> Generate a consistent name for the wrapper script derived from the contents so that multiple wrapper scripts can coexist with the same base name. The existing scripts might still be referenced by running containers.

### Removing a runtime

Remove the `runtimes` key and reload:

```console runnable
$ jq -c .runtimes /etc/docker/daemon.json
null
$ sudo sandbox-dockerd reload; sleep 1; docker info --format '{{json .Runtimes}}' | jq -c keys; sudo ls /var/lib/docker/runtimes/
["io.containerd.runc.v2","logger","runc"]
logger.7NMMGF0L6YZFWGBGS832B-PZX5MD7X32NHTMYL7C61KV320W5W70====
logger.CZ9WGH5WYWFF4T37YF94HJ377HH-1JFWWV4JXSGFWX008ZMM7QCJ====
```

**`logger` is still there.** A reload changes the runtimes only when the file has a `runtimes` key; a file without one leaves the daemon's list as it was. The running container carries on as before, and new containers can still use the name:

```console runnable
$ sudo truncate -s 0 calls.log; docker exec r3 echo still running on logger
still running on logger
$ docker stop -t 1 r3
r3
$ sed -E 's/.*--log-format json //; s/[0-9a-f]{64}/<id>/g; s/runc-process[0-9]+/runc-process…/' calls.log | cut -c1-90
exec --process /tmp/runc-process… --detach --pid-file /var/run/docker/containerd/daemon/
kill <id> 15
kill <id> 9
delete <id>
delete --force <id>
$ docker start r3
r3
$ docker inspect -f '{{.HostConfig.Runtime}}' r3
logger
$ docker run --rm --runtime logger busybox:1.37 true
$ docker rm -f -v r3
r3
```

(The `sed` keeps only what comes after `--log-format json`: the command.)

To remove a runtime with a reload, write the key with the runtimes you keep, `{}` for none:

```console runnable
$ jq -c .runtimes /etc/docker/daemon.json
{}
$ sudo sandbox-dockerd reload; sleep 1; docker info --format '{{json .Runtimes}}' | jq -c keys
["io.containerd.runc.v2","runc"]
```

A restart also drops it, and empties the wrapper folder (from the source, `initRuntimesDir`: it "creates a fresh directory where we'll store the runtime scripts", after `os.RemoveAll`):

```console runnable
$ sudo sandbox-dockerd restart >/dev/null; sudo ls -A /var/lib/docker/runtimes/
```

What happens to a container whose runtime is gone? `o1` runs on `logger` with `--restart always`, `o2` was only created. Remove `logger` and restart the daemon:

```console runnable
$ docker run -d --name o1 --runtime logger --restart always busybox:1.37 sleep 1d
48d5d369a45d80e01bf59e2ba947a4b5c914656fdeb6ffa48518f6a78a11b1c0
$ docker create --name o2 --runtime logger busybox:1.37 sleep 1d
18614e6217ddbe810a14dfd5aec8c3802fb581836a89ce7dd2535d0f614129c7
$ jq -c .runtimes /etc/docker/daemon.json; sudo sandbox-dockerd restart >/dev/null; docker info --format '{{json .Runtimes}}' | jq -c keys
null
["io.containerd.runc.v2","runc"]
$ docker ps -a --format '{{.Names}} {{.Status}}'
o2 Created
o1 Exited (128) 2 seconds ago
$ docker start o2
Error response from daemon: unknown or invalid runtime name: logger
failed to start containers: o2
$ docker start o1
Error response from daemon: unknown or invalid runtime name: logger
failed to start containers: o1
$ docker inspect -f '{{.Name}} {{.HostConfig.Runtime}} {{.State.Status}} {{.State.Error}}' o1 o2
/o1 logger exited unknown or invalid runtime name: logger
/o2 logger created 
$ grep -E 'o1|unknown or invalid runtime' /var/log/dockerd.log | tail -3 | cut -c1-220
time="2026-09-30T01:18:28.986329755Z" level=info msg="sbJoin: gwep4 ''->'d48221643b5a', gwep6 ''->''" eid=d48221643b5a ep=o1 net=bridge nid=fb1f809abbb5
time="2026-09-30T01:18:41.449181969Z" level=error msg="failed to start container" container=48d5d369a45d80e01bf59e2ba947a4b5c914656fdeb6ffa48518f6a78a11b1c0 error="unknown or invalid runtime name: logger"
```

- **`o1`** had `--restart always`, and the daemon tried to start it when it came back: the log's `failed to start container` line. It stays `Exited (128)`, and `State.Error` keeps the reason.
- **Both keep `HostConfig.Runtime: logger`.** The name is looked up at every start, and only the names the daemon knows now count. `logger` has no dot, so it is not passed to containerd either (the rule from [Names the daemon refuses](#names-the-daemon-refuses)).
- **The fix** is to register the name again, or to recreate the containers. `docker update` cannot change a container's runtime.

### A `path` that does not exist

The daemon does not check `path` when it loads the file. Two runtimes point at a binary that is not there, one of them with `runtimeArgs`:

```console runnable
$ cat /etc/docker/daemon.json | jq -c .runtimes
{"missing":{"path":"/usr/local/bin/nothing-here"},"missingargs":{"path":"/usr/local/bin/nothing-here","runtimeArgs":["--debug"]}}
$ sudo sandbox-dockerd reload >/dev/null; docker info --format '{{json .Runtimes}}' | jq -c 'map_values(del(.status))'
{"io.containerd.runc.v2":{"path":"runc"},"missing":{"path":"/usr/local/bin/nothing-here"},"missingargs":{"path":"/usr/local/bin/nothing-here","runtimeArgs":["--debug"]},"runc":{"path":"runc"}}
$ docker run --rm --runtime missing busybox:1.37 true
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: unable to retrieve OCI runtime error (open /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/660f20e613aabe14b44052558ded28b4d9a72850a424ddaeb8e569a3de83cb53/log.json: no such file or directory): fork/exec /usr/local/bin/nothing-here: no such file or directory

Run 'docker run --help' for more information
$ docker run --rm --runtime missingargs busybox:1.37 true
docker: Error response from daemon: error while looking up the specified runtime path: exec: "/usr/local/bin/nothing-here": stat /usr/local/bin/nothing-here: no such file or directory

Run 'docker run --help' for more information
$ sandbox-dockerd logs 40 | grep -o 'Failed to run.*nothing-here.*' | tail -2 | cut -c1-200
Failed to run [/usr/local/bin/nothing-here features]: \"\"" error="fork/exec /usr/local/bin/nothing-here: no such file or directory"
Failed to run [/var/lib/docker/runtimes/missingargs.N0R897ZB501YLQZS-Y7HB8TRWGG2GX2S08YPVV-YYY-YS4723960==== features]: \"/var/lib/docker/runtimes/missingargs.N0R897ZB501YLQZS-Y7HB8TRWGG2GX2S08YPVV-YY
```

- **Both entries load.** The only trace is a warning in the daemon's log: `features` failed.
- **`missing`**, without arguments, fails inside the shim. Read the message from the end: `fork/exec /usr/local/bin/nothing-here: no such file or directory` is the cause; before it, the shim says it could not read the runtime's own error from `log.json`, which a runtime that never started never wrote.
- **`missingargs`**, with arguments, fails with a clear message before any shim starts. Only runtimes with a wrapper get this check (from the source, the `PreflightCheck` set for wrappers): "Check that the runtime path actually exists so that we can return a well known error."

Either way, check a new runtime by running one container on it right after the reload.

## Registering a containerd shim: `runtimeType` and `options`

A shim on containerd's `PATH` needs no registration, as you saw. You register one anyway when it lives somewhere else, or when it needs options. The entry has a `runtimeType` instead of a `path` (from the reference):

> `runtimeType` refers to either:
>
> - A fully qualified name of a containerd shim. […]
> - The path of a containerd shim binary.

Five entries, each testing one thing. `/opt/shims/containerd-shim-foobar-v1` is a copy of the runc shim (8015736 bytes, the same size as `containerd-shim-runc-v2`) in a folder that is not on `PATH`, like the docs' `foo` example:

```console runnable
$ ls -l /opt/shims/
total 7828
-rwxr-xr-x 1 root root 8015736 Sep 30 00:51 containerd-shim-foobar-v1
$ cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "runtimes": {
    "foo": {
      "runtimeType": "/opt/shims/containerd-shim-foobar-v1"
    },
    "plain": {
      "runtimeType": "io.containerd.runc.v2"
    },
    "binname": {
      "runtimeType": "io.containerd.runc.v2",
      "options": {
        "BinaryName": "/usr/local/bin/runc-logger"
      }
    },
    "withroot": {
      "runtimeType": "io.containerd.runc.v2",
      "options": {
        "BinaryName": "/usr/local/bin/runc-logger",
        "Root": "/var/run/docker/runtime-runc"
      }
    },
    "typo": {
      "runtimeType": "io.containerd.runc.v2",
      "options": {
        "BinaryNmae": "/usr/local/bin/runc-logger"
      }
    }
  }
}
$ dockerd --validate
configuration OK
$ sudo sandbox-dockerd restart
$ docker info --format '{{json .Runtimes}}' | jq -c 'map_values(del(.status))'
{"binname":{},"foo":{},"io.containerd.runc.v2":{"path":"runc"},"plain":{},"runc":{"path":"runc"},"typo":{},"withroot":{}}
```

`docker info` shows each shim entry as `{}`: the API reports a runtime's `path`, `runtimeArgs` and `status`, and a shim entry has none of them, because the daemon does not run `features` for a shim. `docker info` cannot tell you which shim a name uses; `daemon.json` can.

**`foo`**, a shim by path:

```console runnable
$ docker run -d --name f1 --runtime foo busybox:1.37 sleep 1d
b2a48c18325f18f22cf5ff418e552e2b2f0bff177fb411b454d7162774d94b50
$ ps -eo pid,ppid,args | grep -E '[c]ontainerd-shim|[s]leep 1d' | cut -c1-170
  15856       1 /opt/shims/containerd-shim-foobar-v1 -namespace moby -id b2a48c18325f18f22cf5ff418e552e2b2f0bff177fb411b454d7162774d94b50 -address /var/run/docker/contain
  15881   15856 sleep 1d
$ docker rm -f -v f1
f1
```

containerd starts the path as given. Paths are refused by `--runtime` (the rule you saw earlier) but allowed here, because only the daemon's administrator writes `daemon.json`. The source says so in one line (from the source): "Unlike implicit runtimes, there is no restriction on configuring a shim by path."

**`plain`**, **`binname`**, **`withroot`** and **`typo`**, the runc shim with different options:

```console runnable
$ docker run --rm --runtime plain busybox:1.37 echo via plain
via plain
$ sudo truncate -s 0 calls.log; docker run --rm --runtime binname busybox:1.37 echo via BinaryName
via BinaryName
$ cut -c1-60 calls.log
runc-logger --root /run/containerd/runc/moby --log /var/run/
runc-logger --root /run/containerd/runc/moby --log /var/run/
runc-logger --root /run/containerd/runc/moby --log /var/run/
runc-logger --root /run/containerd/runc/moby --log /run/dock
$ sudo truncate -s 0 calls.log; docker run --rm --runtime withroot busybox:1.37 echo via BinaryName and Root
via BinaryName and Root
$ cut -c1-60 calls.log
runc-logger --root /var/run/docker/runtime-runc/moby --log /
runc-logger --root /var/run/docker/runtime-runc/moby --log /
runc-logger --root /var/run/docker/runtime-runc/moby --log /
runc-logger --root /var/run/docker/runtime-runc/moby --log /
$ sudo truncate -s 0 calls.log; docker run --rm --runtime typo busybox:1.37 echo via typo
via typo
$ wc -l < calls.log
0
```

- **`plain`** has no options, so the shim gets none, like the lab shim earlier: runc from its `PATH`, state in the shim's own default root, `/run/containerd/runc`. It is not the same as the stock `runc` entry, which comes with dockerd's options.
- **`binname`**: `BinaryName` made the shim call `runc-logger`. But the root is `/run/containerd/runc/moby`: with options written by you, dockerd adds nothing, not even its `Root`.
- **`withroot`**: `Root` puts the state back in Docker's folder. `BinaryName` and `Root` are the two options dockerd sets for its own runc entries (from the source, `defaultV2ShimConfig`: `BinaryName`, `Root`, `SystemdCgroup`, `NoPivotRoot`).
- **`typo`**: `BinaryNmae` is not an option. The daemon started, the container ran, and it ran on plain `runc`: zero calls to `runc-logger`. **An unknown option key is dropped without a word.**

Why a typo is silent: dockerd turns `options` into the shim's options type by writing the JSON object out as TOML and reading it back into a Go struct, and the struct has no field for an unknown key. The source (from the source, `shimopts.Generate`):

```text
	var out any
	switch runtimeType {
	case plugins.RuntimeRuncV2:
		out = &runcoptions.Options{}
	case "io.containerd.runhcs.v1":
		out = &runhcsoptions.Options{}
	default:
		out = &runtimeoptions.Options{}
	}
```

with the comment "This is horrible, but we have no other choice. The containerd client can only handle options values which can be marshaled into a typeurl.Any."

- **`io.containerd.runc.v2`** gets runc's options: `BinaryName`, `Root`, `SystemdCgroup` and the others the reference points to in containerd's CRI configuration guide.
- **`io.containerd.runhcs.v1`** is the Windows shim.
- **Every other shim**, including any shim given by path, gets the generic `runtimeoptions` type, which has two fields: **`TypeUrl`** and **`ConfigPath`**. That is why the docs say (from the docs) "For most shims, the supported configuration options are `TypeUrl` and `ConfigPath`": the shim is told the type of its options and a file to read them from. gVisor's example below uses them.

## Entries that stop the daemon

Some `runtimes` mistakes pass `dockerd --validate` and stop the daemon when it starts. The first one is the reference's own example of a `path` entry (from the reference):

```json
{
  "runtimes": {
    "runc": {
      "path": "runc"
    }
  }
}
```

```console runnable
$ cat /etc/docker/daemon.json | jq -c .
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"],"runtimes":{"runc":{"path":"runc"}}}
$ dockerd --validate
configuration OK
$ sudo sandbox-dockerd restart
dockerd exited as it started, three times. See: sandbox-dockerd logs
$ sandbox-dockerd logs 30 | grep -o 'failed to start daemon.*' | tail -1
failed to start daemon: runtime name 'runc' is reserved
```

`--validate` reads the file and checks the keys and their types; the runtime rules run only when the daemon builds its runtimes (from the source, `setupRuntimes`). Each of these files validated as `configuration OK` and stopped the daemon:

| `runtimes` (or `default-runtime`) in the file | Why the daemon does not start |
| --- | --- |
| `{"runc":{"path":"runc"}}` | `failed to start daemon: runtime name 'runc' is reserved` |
| `{"both":{"path":"runc","runtimeType":"io.containerd.runc.v2"}}` | `failed to start daemon: runtime both: cannot configure both path and runtimeType for the same runtime` |
| `{"empty":{}}` | `failed to start daemon: runtime empty: either a runtimeType or a path must be configured` |
| `{"typo":{"pth":"runc"}}` | `failed to start daemon: runtime typo: either a runtimeType or a path must be configured` |
| `{"pathopts":{"path":"runc","options":{"BinaryName":"runc"}}}` | `failed to start daemon: runtime pathopts: options cannot be used with a path runtime` |
| `{"typeargs":{"runtimeType":"io.containerd.runc.v2","runtimeArgs":["--debug"]}}` | `failed to start daemon: runtime typeargs: args cannot be used with a runtimeType runtime` |
| `{"badtype":{"runtimeType":"io.containerd.runc.v2","options":{"BinaryName":5}}}` | `failed to start daemon: runtime badtype: toml: cannot decode TOML float into struct field options.Options.BinaryName of type string` |
| `"default-runtime": "nope"` | `failed to start daemon: specified default runtime 'nope' does not exist` |

- A misspelled **key of the entry** (`pth`) leaves it with neither `path` nor `runtimeType`, so it fails. A misspelled key **inside `options`** (`BinaryNmae`) passes, as you saw.
- **`badtype`** shows the TOML round trip: a JSON number becomes a TOML float, and a float cannot fill a string.
- **`pathopts`** and **`typeargs`**: `options` belongs to shims, `runtimeArgs` to drop-ins.

The same `runc` file sent as a **reload** does not stop anything. The daemon logs the error and keeps its old runtimes:

```console runnable
$ jq -c .runtimes /etc/docker/daemon.json
{"runc":{"path":"runc"}}
$ sudo sandbox-dockerd reload; sleep 1; grep -E 'signal to reload|Reloaded configuration|reconfiguring' /var/log/dockerd.log | tail -3 | cut -c1-140
time="2026-09-30T01:14:08.095113801Z" level=info msg="Got signal to reload configuration" config-file=/etc/docker/daemon.json
time="2026-09-30T01:14:08.095577634Z" level=error msg="Error reconfiguring the daemon" error="runtime name 'runc' is reserved"
time="2026-09-30T01:14:08.095648676Z" level=info msg="Reloaded configuration" config="{\"pidfile\":\"/var/run/docker.pid\",\"data-root\":\"/
$ docker info --format '{{json .Runtimes}}' | jq -c keys
["io.containerd.runc.v2","logger","runc"]
```

`Reloaded configuration` is printed after the error, so read the line before it. `logger`, from the previous file, is still registered. A reload that fails is harmless now and fatal at the next restart, because the broken file is still on disk.

## The default runtime

`default-runtime` names the runtime for containers created without `--runtime`. The docs (from the reference): "You can specify either the name of a fully qualified containerd runtime shim, or the name of a registered runtime."

```console runnable
$ jq -c '{runtimes, "default-runtime"}' /etc/docker/daemon.json
{"runtimes":{"logger":{"path":"/usr/local/bin/runc-logger"}},"default-runtime":"logger"}
$ sudo sandbox-dockerd reload; sleep 1; docker info --format '{{.DefaultRuntime}}'
logger
$ sudo truncate -s 0 calls.log; docker run -d --name d1 busybox:1.37 sleep 1d
e6761b7d784ecc5238c855e2d8d45f3fb9d0d7dcac8dacb567d6b31dfce2802f
$ docker inspect -f '{{.HostConfig.Runtime}}' d1
logger
$ sed -E 's/.*--log-format json //; s/[0-9a-f]{64}/<id>/g; s/runc-process[0-9]+/runc-process…/' calls.log | cut -c1-90
create --bundle /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id> 
start <id>
```

`d1` did not ask for a runtime, yet **`HostConfig.Runtime` is `logger`**: the default is written into the container when it is created. That decides what a change of default reaches. Remove `default-runtime`:

```console runnable
$ jq -c '{runtimes, "default-runtime"}' /etc/docker/daemon.json
{"runtimes":{"logger":{"path":"/usr/local/bin/runc-logger"}},"default-runtime":null}
$ sudo sandbox-dockerd reload; sleep 1; docker info --format '{{.DefaultRuntime}}'
logger
$ sudo sandbox-dockerd restart >/dev/null; docker info --format '{{.DefaultRuntime}}'
runc
$ sudo truncate -s 0 calls.log; docker restart -t 1 d1 && docker inspect -f '{{.HostConfig.Runtime}}' d1
d1
logger
$ sed -E 's/.*--log-format json //; s/[0-9a-f]{64}/<id>/g; s/runc-process[0-9]+/runc-process…/' calls.log | cut -c1-90
create --bundle /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id> 
start <id>
$ sudo truncate -s 0 calls.log; docker run --rm busybox:1.37 echo new containers use runc; wc -l < calls.log
new containers use runc
0
$ docker rm -f -v d1
d1
```

- **A reload without the key keeps the old default**, like the runtimes list. A restart brings back `runc`.
- **`d1` stays on `logger`** after the change: `docker restart d1` ran `create` and `start` through `runc-logger` again. Only new containers get the new default.
- **New containers** use `runc`: no calls.

To change the default with a reload, write the value you want:

```console runnable
$ jq -c '{runtimes, "default-runtime"}' /etc/docker/daemon.json
{"runtimes":{"logger":{"path":"/usr/local/bin/runc-logger"}},"default-runtime":"runc"}
$ sudo sandbox-dockerd reload; sleep 1; docker info --format '{{.DefaultRuntime}}'
runc
```

A shim name works as the default too, with or without a registration. The lab shim from earlier, by name only:

```console runnable
$ cat /etc/docker/daemon.json | jq -c '{"default-runtime"}'
{"default-runtime":"io.containerd.lab.v1"}
$ sudo sandbox-dockerd restart >/dev/null; docker info --format '{{.DefaultRuntime}}'
io.containerd.lab.v1
$ docker run -d --name d2 busybox:1.37 sleep 1d
113ab71995eef425317f3204de4307ef64d5b7adea93e3c49a746893f3d08107
$ docker inspect -f '{{.HostConfig.Runtime}}' d2
io.containerd.lab.v1
$ ps -eo pid,ppid,args | grep -E '[c]ontainerd-shim' | cut -c1-120
  17002       1 /usr/local/bin/containerd-shim-lab-v1 -namespace moby -id 113ab71995eef425317f3204de4307ef64d5b7adea93e3
$ docker rm -f -v d2
d2
```

A shim name is accepted as the default without its binary, because the daemon never checks for it (the check for unregistered names is only the dot rule). Nothing tells you until the first container:

```console runnable
$ cat /etc/docker/daemon.json | jq -c '{"default-runtime"}'
{"default-runtime":"io.containerd.nothing.v1"}
$ dockerd --validate
configuration OK
$ sudo sandbox-dockerd restart; docker info --format '{{.DefaultRuntime}}'
io.containerd.nothing.v1
$ docker run --rm busybox:1.37 echo hello
docker: Error response from daemon: failed to create task for container: failed to start shim: failed to resolve runtime path: runtime "io.containerd.nothing.v1" binary not installed "containerd-shim-nothing-v1": file does not exist

Run 'docker run --help' for more information
$ docker run --rm --runtime runc busybox:1.37 echo hello from runc
hello from runc
```

Every container without `--runtime` fails. `--runtime runc` still works, which is also how you prove the default is the problem.

## `--add-runtime` and `--default-runtime`

Both settings have `dockerd` flags. `--add-runtime` takes `NAME=PATH` and registers a drop-in (from the reference):

```text
      --add-runtime runtime                   Register an additional OCI compatible runtime (default [])
      --default-runtime string                Default OCI runtime for containers (default "runc")
```

A second daemon on the node, with a file that registers `fromfile` and two flags:

```console runnable
$ echo '{"runtimes": {"fromfile": {"path": "runc"}}}' > d3.json && dockerd --validate --config-file d3.json --add-runtime lab=/usr/local/bin/runc-logger --add-runtime 'spaced=runc --debug'
configuration OK
$ docker -H unix:///run/d2.sock info --format '{{json .Runtimes}}' | jq -c 'map_values(del(.status))'
{"fromfile":{"path":"runc"},"io.containerd.runc.v2":{"path":"runc"},"lab":{"path":"/usr/local/bin/runc-logger"},"runc":{"path":"runc"},"spaced":{"path":"runc --debug"}}
$ sudo truncate -s 0 calls.log; docker -H unix:///run/d2.sock run --rm --network none --runtime lab busybox:1.37 echo via --add-runtime; cut -c1-50 calls.log
via --add-runtime
runc-logger --root /run/d2/runtime-runc/moby --log
runc-logger --root /run/d2/runtime-runc/moby --log
runc-logger --root /run/d2/runtime-runc/moby --log
runc-logger --root /run/d2/runtime-runc/moby --log
```

(The second daemon runs with `--exec-root /run/d2` and listens on `/run/d2.sock`, so its runc state is in `/run/d2/runtime-runc/moby`: the root is always under the daemon's exec root.)

- **Runtimes from the file and from the flag add up**: `fromfile` and `lab` are both there. Other options given both ways stop the daemon, as `--default-runtime` shows below.
- **The flag has no arguments.** The reference (from the reference): "Defining runtime arguments via the command line is not supported." `spaced=runc --debug` was accepted, and the whole text after `=` became the `path`:

```console runnable
$ grep -o 'Failed to run.*' d2.log | cut -c1-160
Failed to run [runc --debug features]: \"\"" error="exec: \"runc --debug\": executable file not found in $PATH"
$ docker -H unix:///run/d2.sock run --rm --network none --runtime spaced busybox:1.37 true 2>&1 | cut -c1-250
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: unable to retrieve OCI runtime error (open /run/d2/containerd/daemon/io.containerd.runtime.v2.task/moby/07e8faa38546a8fafb

Run 'docker run --help' for more information
```

A binary named `runc --debug`, space included, does not exist: the same error as the `missing` runtime above.

A flag without `=` is refused (`d2.json` holds `{}`):

```console runnable
$ dockerd --validate --config-file d2.json --add-runtime lab
Status: invalid argument "lab" for "--add-runtime" flag: invalid runtime argument: lab
See 'dockerd --help'., Code: 125
```

`--default-runtime` does not merge. Set it in the file **and** as a flag, and the daemon refuses to start, like any other option given twice:

```console runnable
$ echo '{"default-runtime": "runc"}' > d4.json && dockerd --validate --config-file d4.json --default-runtime io.containerd.runc.v2
unable to configure the Docker daemon with file d4.json: the following directives are specified both as a flag and in the configuration file: default-runtime: (from flag: io.containerd.runc.v2, from file: runc)
```

## youki

youki is an OCI runtime written in Rust, and a drop-in for runc (from the docs):

> youki is a container runtime written in Rust. youki claims to be faster and use less memory than runc, making it a good choice for resource-constrained environments.

The docs send you to youki's setup guide to install it. The project publishes static builds; the node is `aarch64`, and a static build runs on its Ubuntu as on any Linux, so:

```console runnable
$ curl -sSLO https://github.com/youki-dev/youki/releases/download/v0.7.0/youki-0.7.0-aarch64-musl.tar.gz && tar -tzvf youki-0.7.0-aarch64-musl.tar.gz
-rwxr-xr-x runner/runner   6811568 2026-07-25 14:24:08 youki
-rw-r--r-- runner/runner     11173 2026-07-25 14:20:52 README.md
-rw-r--r-- runner/runner     11344 2026-07-25 14:20:52 LICENSE
$ tar -xzf youki-0.7.0-aarch64-musl.tar.gz youki && sudo install -m 755 youki /usr/local/bin/youki && youki --version
youki version: 0.7.0
commit: 0.7.0-94ba653efbb180ce04650f6ae01a8e6bc8f96d92
spec: 1.1.0
rustc: 1.96.0
$ youki info | sed -n '5,12p'
Kernel-Release    6.12.76-linuxkit
Kernel-Version    #1 SMP Sat Jul 11 11:18:11 UTC 2026
Architecture      aarch64
Operating System  Ubuntu 26.04.1 LTS
Cores             4
Total Memory      1972
Cgroup setup      unified
Cgroup mounts
```

- **One binary**, 6.8 MB, linked statically against musl, so it needs nothing from the node's own C library.
- **`spec: 1.1.0`**: youki implements OCI runtime spec 1.1.0; runc says 1.3.0.
- **`youki info`** checks the host: kernel, cgroup setup (`unified` is cgroup v2), and further down, capabilities.

Register it the way the docs do, with a `path`:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "runtimes": {
    "youki": {
      "path": "/usr/local/bin/youki"
    }
  }
}
$ sudo sandbox-dockerd reload >/dev/null; docker info 2>/dev/null | grep -E 'Runtimes|Default Runtime'
 Runtimes: io.containerd.runc.v2 runc youki
 Default Runtime: runc
$ docker info --format '{{json .Runtimes.youki}}' | jq -r '.status["org.opencontainers.runtime-spec.features"]' | jq -c '{ociVersionMin, ociVersionMax, namespaces: .linux.namespaces}'
{"ociVersionMin":"1.0.0","ociVersionMax":"1.1.0","namespaces":["pid","network","uts","ipc","mount","user","cgroup","time"]}
```

The daemon ran `youki features` and kept the answer. `time` is in youki's list: remember that for Wasm.

The docs' test, and a timing against runc:

```console runnable
$ docker run --rm --runtime youki hello-world | head -3
Unable to find image 'hello-world:latest' locally
latest: Pulling from library/hello-world
58dee6a49ef1: Pulling fs layer
c3bdf82c34d1: Download complete
58dee6a49ef1: Download complete
58dee6a49ef1: Pull complete
Digest: sha256:5e23090353324d887c48ad5e5c56d294eab81588df9605b07d1afe895f9cc8f8
Status: Downloaded newer image for hello-world:latest

Hello from Docker!
This message shows that your installation appears to be working correctly.
$ docker run --rm --runtime youki busybox:1.37 echo hello from youki
hello from youki
$ docker run --rm busybox:1.37 echo hello from runc
hello from runc
```

(The pull lines are standard error, which `head` does not cut.) Both `echo` runs took 0.2 s from `docker run` to exit: for one short container, the runtime is a small part of the time.

A running container, from outside:

```console runnable
$ docker run -d --name y1 --runtime youki busybox:1.37 sleep 1d
f84fb6b196c3b502516d4582806120dd7a54a038e61fad2d2089f60580ac8067
$ ps -eo pid,ppid,args | grep -E '[c]ontainerd-shim|[s]leep 1d' | cut -c1-120
  18777       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id f84fb6b196c3b502516d4582806120dd7a54a038e61fad2d208
  18789   18777 sleep 1d
$ sudo sh -c "cd /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' y1) && cat options.json; echo"
{"binary_name":"/usr/local/bin/youki","root":"/var/run/docker/runtime-runc"}
$ sudo ls /run/docker/runtime-runc/moby/$(docker inspect -f '{{.Id}}' y1)/
notify.sock
state.json
youki_config.json
$ sudo youki --root /run/docker/runtime-runc/moby list | cut -c1-12,65-90
ID            PID    STATUS   BUNDLE  
f84fb6b196c3  18789  Running  /run/doc
$ sudo runc --root /run/docker/runtime-runc/moby list 2>&1 | head -3
panic: runtime error: invalid memory address or nil pointer dereference
[signal SIGSEGV: segmentation violation code=0x1 addr=0x40 pc=0xffff86621f2c]
```

- **The shim is `containerd-shim-runc-v2`**, and `options.json` names `youki` as the binary: exactly the drop-in model.
- **The state folder is youki's**: `state.json`, `youki_config.json` and a `notify.sock` (the socket `youki start` uses to tell the waiting process to go), in the same `runtime-runc/moby` folder runc uses.
- **Use each runtime's own tool on its own containers.** `youki list` reads it; `runc list` on the same folder crashes on youki's state files. With several runtimes on one daemon, `runtime-runc/moby` holds folders in different formats.

From inside and through Docker, nothing changes:

```console runnable
$ docker exec y1 cat /proc/self/cgroup
0::/
$ docker top y1
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                18789               18777               0                   00:52               ?                   00:00:00            sleep 1d
$ docker pause y1 && docker ps --format '{{.Names}} {{.Status}}' && docker unpause y1
y1
y1 Up Less than a second (Paused)
y1
```

`docker update` works too, but it shows a rule that surprises people with any runtime:

```console runnable
$ docker update --memory 64m y1
Error response from daemon: Cannot update container f84fb6b196c3b502516d4582806120dd7a54a038e61fad2d2089f60580ac8067: Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time
$ docker update --memory 64m --memory-swap 128m y1 && docker exec y1 cat /sys/fs/cgroup/memory.max
y1
67108864
$ docker run -d --name u1 busybox:1.37 sleep 1d >/dev/null && docker update --memory 64m u1
Error response from daemon: Cannot update container f8601c5067a97f166f9eb13c124c884689998bb699f1af0f9c1afaabfd56eb75: Memory limit should be smaller than already set memoryswap limit, update the memoryswap at the same time
$ docker inspect -f '{{.HostConfig.Memory}} {{.HostConfig.MemorySwap}}' u1 y1
0 0
67108864 134217728
$ docker rm -f -v y1 u1
y1
u1
```

The same error comes from `u1`, on runc. It is the daemon's rule, checked before any runtime is called: a container started without limits has no swap limit to compare with, so a memory limit added later needs `--memory-swap` with it. Once set, youki wrote `memory.max` (64 MiB is 67108864 bytes).

## gVisor

gVisor puts a kernel of its own between the container and the host: the container's system calls go to gVisor's *Sentry*, a program in user space, not to the Linux kernel. Its runtime binary, **runsc**, can work as a runc drop-in, and gVisor also ships a containerd shim, `containerd-shim-runsc-v1`. The docs list gVisor among the runtimes with their own shim; gVisor's own Docker guide uses the drop-in, with `runsc install`. Both are tried here.

### Installing

The single-binary download URL from older instructions is gone for this architecture; the release folder has one archive with everything, and a checksum:

```console runnable
$ curl -sSLO https://storage.googleapis.com/gvisor/releases/release/latest/aarch64/runsc; head -c 200 runsc; echo
<?xml version='1.0' encoding='UTF-8'?><Error><Code>NoSuchKey</Code><Message>The specified key does not exist.</Message><Details>No such object: gvisor/releases/release/latest/aarch64/runsc</Details></
$ curl -sSLO https://storage.googleapis.com/gvisor/releases/release/latest/aarch64/gvisor.tar.bz2 && curl -sSLO https://storage.googleapis.com/gvisor/releases/release/latest/aarch64/gvisor.tar.bz2.sha512 && ls -l gvisor.tar.bz2*
-rw-r--r-- 1 learner learner 153453797 Sep 30 00:53 gvisor.tar.bz2
-rw-r--r-- 1 learner learner       145 Sep 30 00:53 gvisor.tar.bz2.sha512
$ sha512sum -c gvisor.tar.bz2.sha512
gvisor.tar.bz2: OK
$ tar -tjvf gvisor.tar.bz2
-rwxr-xr-x 0/0  41296793 2000-01-01 00:00:00 containerd-shim-runsc-v1
-rwxr-xr-x 0/0 102620704 2000-01-01 00:00:00 runsc
drwxr-xr-x 0/0         0 2000-01-01 00:00:00 gvisor-bin/
-rwxr-xr-x 0/0  65744113 2000-01-01 00:00:00 gvisor-bin/checkpointgofer
-rwxr-xr-x 0/0      1208 2000-01-01 00:00:00 gvisor-bin/gvisor-sentry-prewarmer
-rwxr-xr-x 0/0  49180874 2000-01-01 00:00:00 gvisor-bin/gvisor_sentry
-rwxr-xr-x 0/0      1104 2000-01-01 00:00:00 gvisor-bin/runsc-fd-parking
-rwxr-xr-x 0/0  49873320 2000-01-01 00:00:00 gvisor-bin/runsc-metric-server
$ sudo tar -xjf gvisor.tar.bz2 -C /usr/local/bin && runsc --version
runsc version release-20260921.0
spec: 1.2.1
```

- **`curl -O` saves an error page** under the file's name when the URL is wrong: the `runsc` "binary" was 200-odd bytes of XML. Check what you downloaded before you run it.
- **`sha512sum -c`** reads the expected hash from the `.sha512` file and checks the archive against it.
- The archive holds **`runsc`**, the **shim**, and helpers in `gvisor-bin/`. Extracted into `/usr/local/bin`, all of them are on containerd's `PATH`.

### As a drop-in: `runsc install`

`runsc install` edits `daemon.json` for you:

```console runnable
$ runsc install
2026/09/30 00:53:27 Runtime runsc not found: adding
2026/09/30 00:53:27 Successfully updated config.
$ cat /etc/docker/daemon.json
{
    "hosts": [
        "unix:///var/run/docker.sock"
    ],
    "registry-mirrors": [
        "http://mirror:5000"
    ],
    "runtimes": {
        "runsc": {
            "path": "/usr/local/bin/runsc"
        },
        "youki": {
            "path": "/usr/local/bin/youki"
        }
    }
}
```

It added a `path` entry named `runsc`, kept the other keys and `youki`, and rewrote the whole file with 4-space indents and no newline at the end. It does not reload the daemon; you do.

```console runnable
$ docker run --rm --runtime runsc busybox:1.37 dmesg
[   0.000000] Starting gVisor...
[   0.383213] Mounting deweydecimalfs...
[   0.644974] Feeding the init monster...
[   1.095488] Checking naughty and nice process list...
[   1.262523] Accelerating teletypewriter to 9600 baud...
[   1.628980] Creating cloned children...
[   1.899039] Recruiting cron-ies...
[   2.165080] DeFUSEing fork bombs...
[   2.583151] Searching for socket adapter...
[   3.082752] Synthesizing system calls...
[   3.262723] Constructing home...
[   3.508030] Ready!
$ docker run --rm --runtime runsc busybox:1.37 uname -a
Linux 7160af4dd4ce 4.19.0-gvisor #1 SMP Sun Jan 10 15:06:54 PST 2016 aarch64 GNU/Linux
$ docker run --rm busybox:1.37 uname -a
Linux 0cf3841a0314 6.12.76-linuxkit #1 SMP Sat Jul 11 11:18:11 UTC 2026 aarch64 GNU/Linux
```

- **`dmesg`** prints the Sentry's own boot log, jokes included: the container never reaches the host kernel's log.
- **`uname`** reports the kernel the container talks to: **`4.19.0-gvisor`** is the Sentry, which presents itself as a Linux 4.19; under runc it is the node's **`6.12.76-linuxkit`**. A program that checks the kernel version sees 4.19.
- The whole `dmesg` run took 0.6 s.

### What changes around a gVisor container

```console runnable
$ docker run -d --name g1 --runtime runsc busybox:1.37 sleep 1d
3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
$ ps -eo pid,ppid,args | grep -E '[r]unsc|[c]ontainerd-shim|[s]leep 1d' | cut -c1-200
  19465       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id 3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8 -address /var/run/docker/containerd/containerd.sock
  19484   19465 runsc-gofer --log=/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8/log.json --log-format=json --roo
  19489   19465 runsc-sandbox --root=/var/run/docker/runtime-runc/moby --log=/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a
  19490   19465 /usr/local/bin/gvisor-bin/runsc-fd-parking
$ docker exec g1 ps
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 1d
    2 root      0:00 ps
```

- **No `sleep` on the host.** Under runc, the container's process is a host process you can see with `ps`. Under gVisor the host sees **`runsc-sandbox`** (the Sentry, which runs `sleep` inside itself), **`runsc-gofer`** (which opens files for the sandbox) and **`runsc-fd-parking`**, all children of the usual runc shim.
- **Inside**, `sleep` is PID 1, as always.

Some Docker commands ask the runtime about processes, and get gVisor's answer:

```console runnable
$ docker top g1
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                1                   0                   0                   00:38               ?                   00:00:00            /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
$ docker stats --no-stream --format '{{.Name}} {{.CPUPerc}} {{.MemUsage}}' g1
g1 0.54% 16.22MiB / 1.926GiB
$ docker exec g1 cat /proc/self/cgroup
7:pids:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
6:memory:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
5:job:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
4:devices:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
3:cpuset:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
2:cpuacct:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
1:cpu:/3a4eb20d85d3d8fe3549dc1b41217a52d54f0df27703329724b94a2f99eeeda8
$ sudo runsc --root /run/docker/runtime-runc/moby list | cut -c1-12,65-120
ID             PID         STATUS      BUNDLE                       
3a4eb20d85d3   19489       running     /var/run/docker/containerd/da
$ docker rm -f -v g1
g1
```

- **`docker top` is wrong.** It shows PID **1** of the node, `/sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise`, not `sleep`. `docker top` asks the runtime, through the shim, for the container's PIDs (the `ps` command of a runc-style runtime), then looks those PIDs up in the host's process list. runsc answers with PIDs inside the sandbox, where `sleep` is 1, and PID 1 on the host is the node's init. Use `docker exec … ps` with gVisor.
- **`docker stats`** works: it reads the sandbox's cgroup on the host. The 16 MiB is the whole sandbox's memory, not only `sleep`'s.
- **`/proc/self/cgroup`** inside is the Sentry's own view, in cgroup v1 form (and a `job` controller Linux does not have), even though the node uses cgroup v2 (`0::/` under runc and youki).
- **`runsc list`** with Docker's root lists it; `PID` is the sandbox process on the host.

Networking and published ports work as usual; gVisor runs its own network stack inside the sandbox, fed by the container's network namespace:

```console runnable
$ docker run -d --name g2 --runtime runsc -p 8081:80 busybox:1.37 sh -c 'mkdir /www && echo hello through gVisor > /www/index.html && httpd -f -p 80 -h /www'
63fa62b8f21a2aa7e131235d22f490f5f3bd29b885e6530fcbf1da2c4e1376b2
$ curl -s localhost:8081
hello through gVisor
$ docker exec g2 ip addr show eth0
2: eth0: <UP,LOWER_UP> mtu 1500 
    link/ether 06:ca:78:60:61:b4 brd ff:ff:ff:ff:ff:ff
    inet 172.17.0.2/16 scope global dynamic eth0
$ docker rm -f -v g2
g2
```

### Debug logs through `runtimeArgs`

`runsc install` takes runsc flags after `--` and writes them as `runtimeArgs`, under a name you choose with `--runtime`:

```console runnable
$ runsc install && runsc install --runtime runsc-debug -- --debug --debug-log=/home/learner/lab/rt/runsc-debug/ --strace
2026/09/30 00:57:08 Runtime runsc not found: adding
2026/09/30 00:57:08 Successfully updated config.
2026/09/30 00:57:08 Runtime runsc-debug not found: adding
2026/09/30 00:57:08 Successfully updated config.
$ jq -c .runtimes /etc/docker/daemon.json
{"runsc":{"path":"/usr/local/bin/runsc"},"runsc-debug":{"path":"/usr/local/bin/runsc","runtimeArgs":["--debug","--debug-log=/home/learner/lab/rt/runsc-debug/","--strace"]}}
$ sudo sandbox-dockerd reload; sleep 1; sudo ls /var/lib/docker/runtimes/
runsc-debug.BR0JS60424056PC1WB6R70S6KFL4KKRFDQRTB2NDQCJTBWP14Q40====
runsc-debug.YZS5MZ87P-Z5NDZ064WL1SVKCZCW0-GF--W5LP6JR5Z49BWD5V9J====
$ sudo sh -c 'cat /var/lib/docker/runtimes/runsc-debug.*'
#!/bin/sh
/usr/local/bin/runsc --debug --debug-log=/home/learner/lab/rt/runsc-debug/ $@
#!/bin/sh
/usr/local/bin/runsc --debug --debug-log=/home/learner/lab/rt/runsc-debug/ --strace $@
```

Two wrappers: an earlier `runsc-debug` without `--strace` was registered in this daemon's lifetime, and a reload never deletes a wrapper. New containers use the newest one.

```console runnable
$ docker run --name gd --runtime runsc-debug busybox:1.37 echo with debug logs
with debug logs
$ id=$(docker inspect -f "{{.Id}}" gd); ls /home/learner/lab/rt/runsc-debug/ | sed "s/$id/<id>/"
runsc.log.20260930-005708.169841.features.txt
runsc.log.20260930-005709.265841.boot.txt
runsc.log.20260930-005709.265841.create.txt
runsc.log.20260930-005709.265841.gofer.txt
runsc.log.20260930-005709.332841.start.txt
runsc.log.20260930-005709.380841.delete.txt
runsc.log.20260930-005709.389841.delete.txt
$ grep -h -o 'Args: .*' /home/learner/lab/rt/runsc-debug/*.boot.txt | head -1 | cut -c1-160
Args: [runsc-sandbox --log-format=json --debug-log=/home/learner/lab/rt/runsc-debug/ --strace=true --root=/var/run/docker/runtime-runc/moby --debug=true --log=/var/run/
$ docker rm gd
gd
```

One log file per runsc command, named after it: the `features` call at the reload, then `create`, `boot` (the Sentry) and `gofer` for the container, `start`, and the two `delete` calls you saw from `runc-logger`. The `boot` log's `Args` line shows the flags reached the sandbox, `--strace=true` among them.

### The gVisor shim

The shim is on `PATH` already, so by the rule from the start of this lesson `--runtime io.containerd.runsc.v1` should find it:

```console runnable
$ timeout -s KILL 15 docker run -d --name g3 --runtime io.containerd.runsc.v1 busybox:1.37 sleep 1d; echo exit $?
82635b9bf4c799726272ee6cba97aac00042157d835e98b60e3ef8970201140b
bash: line 1: 20495 Killed                     timeout -s KILL 15 docker run -d --name g3 --runtime io.containerd.runsc.v1 busybox:1.37 sleep 1d
exit 137
$ docker ps -a --format '{{.Names}} {{.Status}}'
g3 Created
$ timeout -s KILL 5 docker inspect -f '{{.State.Status}}' g3; echo exit $?
bash: line 1: 20584 Killed                     timeout -s KILL 5 docker inspect -f '{{.State.Status}}' g3
exit 137
```

`docker run -d` printed the ID (the container was created) and then never returned: `timeout` killed it after 15 s. The container stays `Created`, and `docker inspect` on it hangs too, because the start still holds the container. Look underneath, with the ID from `docker ps`, which does not wait:

```console runnable
$ b=/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker ps -aq --no-trunc -f name=g3); sudo cat $b/shim-binary-path; echo; sudo cat $b/options.json 2>&1
/usr/local/bin/containerd-shim-runsc-v1
cat: /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/82635b9bf4c799726272ee6cba97aac00042157d835e98b60e3ef8970201140b/options.json: No such file or directory
$ sudo ls /run/containerd/runsc/moby/ | sed -E 's/[0-9a-f]{64}/<id>/g'
<id>_sandbox:<id>.lock
<id>_sandbox:<id>.state
null-netns
runsc-<id>.sock
$ sudo runsc --root /run/containerd/runsc/moby list | cut -c1-12,65-100
ID             PID         STATUS      BUNDLE   
82635b9bf4c7   20535       created     /var/run/
$ ps -eo pid,ppid,args | grep -E '[c]ontainerd-shim|[r]unsc' | cut -c1-110
  20514       1 /usr/local/bin/containerd-shim-runsc-v1 -namespace moby -address /var/run/docker/containerd/co
  20531   20514 runsc-gofer --root=/run/containerd/runsc/moby --log=/var/run/docker/containerd/daemon/io.conta
  20535   20514 runsc-sandbox --root=/run/containerd/runsc/moby --log=/var/run/docker/containerd/daemon/io.con
  20537   20514 runsc-fd-parking
```

- The right shim runs, with no options (no `options.json`), and keeps its state in its own root, `/run/containerd/runsc/moby`.
- runsc **created** the container: the sandbox and gofer run, and `runsc list` says `created`. The shim never reported back to containerd, so Docker waits.

A Go program such as this shim prints the stack of every goroutine when it gets `SIGUSR1`; containerd copies the shim's output into the daemon's log:

```console runnable
$ sudo kill -USR1 $(sudo cat /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker ps -aq --no-trunc -f name=g3)/shim.pid); sleep 1; grep 'BEGIN goroutine stack dump' /var/log/dockerd.log | tail -1 | grep -o -E 'runsccmd\.\(\*Runsc\)\.Create|os/exec\.\(\*Cmd\)\.awaitGoroutines|runsccmd\.cmdOutput' | sort -u
os/exec.(*Cmd).awaitGoroutines
runsccmd.(*Runsc).Create
runsccmd.cmdOutput
```

The shim is inside its `Create`, which runs `runsc create` and collects its output (`cmdOutput`), and it is stuck in Go's `awaitGoroutines`: the step that waits for the copying of the child's output to end, after the child has exited. gVisor's own debug log says `runsc create` did exit (below). So the output pipes are still held open, most likely by a process `runsc create` started and left running, and the shim waits for an end of file that never comes. `docker rm -f` waits on the same lock; kill the shim and its children to get the container back:

```console runnable
$ timeout -s KILL 10 docker rm -f g3; echo exit $?
bash: line 1: 20640 Killed                     timeout -s KILL 10 docker rm -f g3
exit 137
$ b=/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker ps -aq --no-trunc -f name=g3); sudo kill -9 $(pgrep -P $(sudo cat $b/shim.pid)) $(sudo cat $b/shim.pid); sleep 1; docker rm -f -v g3
```

The same happens with `--network none`, and with the docs' configured example, which adds options for the shim. The docs' `runsc.toml` is not shown in the docs; this one turns on the shim's and runsc's debug logs, with `%ID%` and `%COMMAND%` filled in by runsc:

```console runnable
$ cat /etc/containerd/runsc.toml
log_path = "/home/learner/lab/rt/runsc-shim/%ID%/shim.log"
log_level = "debug"
[runsc_config]
  debug = "true"
  debug-log = "/home/learner/lab/rt/runsc-shim/%ID%/gvisor.%COMMAND%.log"
$ jq -c .runtimes /etc/docker/daemon.json
{"gvisor":{"runtimeType":"io.containerd.runsc.v1","options":{"TypeUrl":"io.containerd.runsc.v1.options","ConfigPath":"/etc/containerd/runsc.toml"}}}
$ sudo sandbox-dockerd reload; sleep 1; docker info --format '{{json .Runtimes}}' | jq -c 'map_values(del(.status))'
{"gvisor":{},"io.containerd.runc.v2":{"path":"runc"},"runc":{"path":"runc"}}
$ timeout -s KILL 15 docker run -d --name g5 --runtime gvisor busybox:1.37 sleep 1d; echo exit $?
1ad89369884c792340eb9446ca084b01e94c32b6efc90ab44b894d4f1adb7d83
bash: line 1: 20871 Killed                     timeout -s KILL 15 docker run -d --name g5 --runtime gvisor busybox:1.37 sleep 1d
exit 137
$ ls /home/learner/lab/rt/runsc-shim/$(docker ps -aq --no-trunc -f name=g5)/
gvisor.boot.log
gvisor.create.log
gvisor.gofer.log
$ tail -3 /home/learner/lab/rt/runsc-shim/$(docker ps -aq --no-trunc -f name=g5)/gvisor.create.log | cut -c1-200
D0930 00:59:37.650529   20900 urpc.go:435] urpc: unregistering client with FD 18
D0930 00:59:37.698275   20900 container.go:1330] Save container, cid: 1ad89369884c792340eb9446ca084b01e94c32b6efc90ab44b894d4f1adb7d83
I0930 00:59:37.699140   20900 cli.go:317] Exiting with status: 0
```

- **The options reach the shim**: `TypeUrl` and `ConfigPath` are the generic options from `shimopts.Generate`, the shim read `runsc.toml`, and runsc wrote its debug logs where the file said. (`shim.log` was not created.)
- **`runsc create` exited with status 0**, and the container still never started.

This is gVisor release-20260921.0 with Docker Engine 29.8.1 on this node. The drop-in works; the shim did not. For Docker, use `runsc install` as gVisor's guide does, and keep the shim for containerd's CRI (Kubernetes), where it is mainly used.

## Kata Containers

Kata runs each container inside a lightweight virtual machine, with its own kernel. Its shim is `containerd-shim-kata-v2`, which the docs' example `--runtime io.containerd.kata.v2` asks for. A virtual machine needs hardware virtualization, which Linux offers through `/dev/kvm`:

```console runnable
$ ls -l /dev/kvm
ls: /dev/kvm: No such file or directory
```

This node's virtual machine does not offer it, so Kata cannot run here. On a host with `/dev/kvm` (bare metal, or a cloud VM with nested virtualization on), install Kata's shim on containerd's `PATH`, and the name works with no daemon change, like the lab shim.

## Wasmtime: WebAssembly containers

A Wasm container holds a `.wasm` module instead of a Linux program, and a Wasm runtime runs it. The docs' example uses the Wasmtime shim from the runwasi project, `containerd-shim-wasmtime-v1`, and they list three steps: turn on the containerd image store, restart, and put the shim on `PATH`. Then (from the docs):

```console runnable
$ docker run --rm \
 --runtime io.containerd.wasmtime.v1 \
 --platform wasi/wasm32 \
 michaelirwin244/wasm-example
```

### The image store

The node already uses the containerd image store (Docker Engine 29's default for new installs):

```console runnable
$ docker info --format '{{.Driver}} {{json .DriverStatus}}'
overlayfs [["driver-type","io.containerd.snapshotter.v1"]]
```

`overlayfs` with `driver-type` `io.containerd.snapshotter.v1` means containerd's snapshotter stores the images. The classic store says `overlay2`. What the classic store does with this image is at the end of this section.

### The shim

The docs build the shim from runwasi's source with a Rust image. runwasi also publishes release builds, used here (v0.6.1, the latest Wasmtime shim release):

```console runnable
$ curl -sSLO https://github.com/containerd/runwasi/releases/download/containerd-shim-wasmtime/v0.6.1/containerd-shim-wasmtime-aarch64-linux-musl.tar.gz && tar -tzvf containerd-shim-wasmtime-aarch64-linux-musl.tar.gz
drwxr-xr-x runner/runner         0 2026-06-12 16:28:48 ./
-rwxr-xr-x runner/runner  24680016 2026-06-12 16:28:42 ./containerd-shim-wasmtime-v1
-rw------- runner/runner      3344 2026-06-12 16:28:48 ./containerd-shim-wasmtime-v1.pem
-rw------- runner/runner        96 2026-06-12 16:28:48 ./containerd-shim-wasmtime-v1.sig
$ tar -xzf containerd-shim-wasmtime-aarch64-linux-musl.tar.gz ./containerd-shim-wasmtime-v1 && sudo install -m 755 containerd-shim-wasmtime-v1 /usr/local/bin/
$ containerd-shim-wasmtime-v1 -v
containerd-shim-wasmtime-v1:
  Runtime: wasmtime
  Version: 0.6.1
  Revision: 5a8fc8e9ee0df28
```

- **24.7 MB**: the shim contains the whole Wasmtime engine.
- **`.pem`** and **`.sig`**: a certificate and a signature for the binary.
- **`-v`** prints the version. There is no `version` flag, and instead of an error message the shim panics:

```console runnable
$ sudo cp ./containerd-shim-wasmtime-v1 /usr/local/bin/ && containerd-shim-wasmtime-v1 --version

thread 'main' (8132) panicked at /project/crates/containerd-shimkit/src/sandbox/cli.rs:229:38:
called `Result::unwrap()` on an `Err` value: InvalidArgument("flag provided but not defined: -version")
note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace
```

### The image

```console runnable
$ docker pull --platform wasi/wasm32 michaelirwin244/wasm-example
Using default tag: latest
latest: Pulling from michaelirwin244/wasm-example
aca36496ce67: Pulling fs layer
aca36496ce67: Download complete
aca36496ce67: Pull complete
Digest: sha256:1b0714a5af55eed51641792b734115b1db80ccf67d0c8e459aa22c471119f6ef
Status: Downloaded newer image for michaelirwin244/wasm-example:latest
docker.io/michaelirwin244/wasm-example:latest
$ docker image ls michaelirwin244/wasm-example
IMAGE                                 ID             DISK USAGE   CONTENT SIZE   EXTRA
michaelirwin244/wasm-example:latest   1b0714a5af55       4.14MB          891kB        
$ docker image inspect -f '{{.Os}}/{{.Architecture}} {{json .Config.Entrypoint}} {{json .Config.Cmd}} {{json .Config.ExposedPorts}}' michaelirwin244/wasm-example
wasi/wasm32 ["/hello_world.wasm"] null null
$ docker buildx imagetools inspect --raw michaelirwin244/wasm-example | jq -c '{mediaType, config: .config.mediaType, layers: [.layers[] | {mediaType, size}]}'
{"mediaType":"application/vnd.docker.distribution.manifest.v2+json","config":"application/vnd.docker.container.image.v1+json","layers":[{"mediaType":"application/vnd.docker.image.rootfs.diff.tar.gzip","size":889366}]}
```

- **`--platform wasi/wasm32`**: the image's OS is `wasi` (the WebAssembly System Interface) and its architecture `wasm32`. The flag tells `pull`, `create` and `run` which platform to use instead of the node's `linux/arm64`.
- **An ordinary image**: a Docker v2 manifest, one gzip layer of 889366 bytes. Nothing in the format says Wasm except the platform.
- **The entrypoint is `/hello_world.wasm`**, with no command and no ports: a program that prints and exits, not a server.

The layer holds the module and nothing else; Docker adds its usual files when it creates a container:

```console runnable
$ docker create --name wx --platform wasi/wasm32 michaelirwin244/wasm-example >/dev/null && docker export wx | tar -tvf - && docker rm wx
-rwxr-xr-x 0/0         0 2026-09-30 01:00:33 .dockerenv
drwxr-xr-x 0/0         0 2026-09-30 01:00:33 dev/
-rwxr-xr-x 0/0         0 2026-09-30 01:00:33 dev/console
drwxr-xr-x 0/0         0 2026-09-30 01:00:33 dev/pts/
drwxr-xr-x 0/0         0 2026-09-30 01:00:33 dev/shm/
drwxr-xr-x 0/0         0 2026-09-30 01:00:33 etc/
-rwxr-xr-x 0/0         0 2026-09-30 01:00:33 etc/hostname
-rwxr-xr-x 0/0         0 2026-09-30 01:00:33 etc/hosts
lrwxrwxrwx 0/0         0 2026-09-30 01:00:33 etc/mtab -> /proc/mounts
-rwxr-xr-x 0/0         0 2026-09-30 01:00:33 etc/resolv.conf
-rwxr-xr-x 0/0   3238992 2023-07-05 13:44:55 hello_world.wasm
drwxr-xr-x 0/0         0 2026-09-30 01:00:33 proc/
drwxr-xr-x 0/0         0 2026-09-30 01:00:33 sys/
wx
```

### Running it

Without the runtime, runc tries to execute the module as a Linux program:

```console runnable
$ docker run --rm --platform wasi/wasm32 michaelirwin244/wasm-example
exec /hello_world.wasm: exec format error
```

With the docs' command:

```console runnable
$ docker run --rm --runtime io.containerd.wasmtime.v1 --platform wasi/wasm32 michaelirwin244/wasm-example
docker: Error response from daemon: failed to create task for container: failed to create shim task: invalid spec for new user namespace container

Run 'docker run --help' for more information
$ grep -E 'WASM|wasm' /var/log/dockerd.log | tail -2 | cut -c1-160
time="2026-09-30T01:00:32.206037090Z" level=info msg="image pulled" digest="sha256:1b0714a5af55eed51641792b734115b1db80ccf67d0c8e459aa22c471119f6ef" remote="doc
time="2026-09-30T01:00:34.182139133Z" level=info msg="manifest is not in WASM OCI image format"
```

The shim started (the error comes from `failed to create shim task`, a step after the shim is running), and it failed in 0.1 s with **`invalid spec for new user namespace container`**. The container has no user namespace: Docker did not ask for one. The `manifest is not in WASM OCI image format` line is the shim noting the image is an ordinary image, not the error.

### Why: the time namespace

runwasi's shims do not use youki the program; they use youki's library, **libcontainer**, to build the container. runwasi pins it (from the source, runwasi's `Cargo.toml`, the same in the v0.6.1 release and on `main`):

```text
libcontainer = { version = "0.6", default-features = false }
```

In libcontainer 0.6.0, the only 0.6 release, the function that turns a namespace type from `config.json` into a Linux flag has one type it refuses (from the source, `libcontainer-0.6.0/src/namespaces.rs`):

```text
        LinuxNamespaceType::Time => return Err(NamespaceError::NotSupported("time".to_string())),
```

and the user namespace setup, which runs for every container, reads all of the namespaces through that function and wraps any error in its own (from the source, `user_ns.rs`, `UserNamespaceConfig::new` and the error type):

```text
        let namespaces = Namespaces::try_from(linux.namespaces().as_ref())
            .map_err(ValidateSpecError::Namespaces)?;
```

```text
    #[error("invalid spec for new user namespace container")]
    InvalidSpec(#[from] ValidateSpecError),
```

So "invalid spec for new user namespace container" means "this spec has a namespace I do not support", and that namespace is `time`, which Docker Engine 29 now puts in every container's spec, as you saw at the start of this lesson. The node's kernel has time namespaces, and a container gets its own:

```console runnable
$ readlink /proc/self/ns/time
time:[4026533781]
$ docker run --rm busybox:1.37 readlink /proc/self/ns/time
time:[4026533918]
$ docker run --rm busybox:1.37 cat /proc/self/timens_offsets
monotonic           0         0
boottime            0         0
```

Different inode numbers, so a different namespace; the offsets are zero, so the container's clocks read the same as the host's. Docker removes `time` from the spec only on kernels without it (from the source, `oci_linux.go`: "Remove time-namespace if not supported. We can remove this once we drop support for kernel < 5.6."). There is no option to leave it out. youki 0.7.0 itself lists `time` in its features; runwasi's shims have not moved to a libcontainer that does.

### Without the time namespace

To see whether `time` is the only problem, a lab-only wrapper shim removes it from `config.json` before handing over to the real shim. containerd starts a shim in the bundle folder, with `start` among its arguments, after it has written `config.json` there:

```console runnable
$ cat /usr/local/bin/containerd-shim-wasmfix-v1
#!/bin/sh
# lab only: drop the time namespace that Docker 29 asks for and libcontainer 0.6 cannot make.
# containerd starts a shim in the bundle folder, after it has written config.json there
echo "$(pwd) $*" >> /home/learner/lab/rt/wasmfix.log
case " $* " in
  *" start "*) jq '.linux.namespaces |= map(select(.type != "time"))' config.json > config.json.new && mv config.json.new config.json ;;
esac
exec /usr/local/bin/containerd-shim-wasmtime-v1 "$@"
$ timeout -s KILL 30 docker run --rm --runtime io.containerd.wasmfix.v1 --platform wasi/wasm32 michaelirwin244/wasm-example
$ sed -E 's/[0-9a-f]{64}/<id>/g; s/[0-9a-f]{64}/<hash>/g' wasmfix.log | cut -c1-200
/root -info
/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id> -namespace moby -address /var/run/docker/containerd/containerd.sock -publish-binary /usr/bin/containerd -id <id> start
```

- **The log shows how containerd starts a shim**: first `-info`, from containerd's working folder, to ask what the shim is; then `start`, from the bundle folder, with the containerd namespace, containerd's address, the binary to publish events with, and the container ID.
- **The error is gone, and the run never ends.** `timeout` killed `docker run` after 30 s, with nothing printed. The same with `--network none`. A second version of the wrapper also copied the `config.json` it passed on; it had no hooks and six namespaces:

```console runnable
$ jq -c '.hooks, [.linux.namespaces[].type], .process.args, .root' seen.json
null
["mount","network","uts","pid","ipc","cgroup"]
["/hello_world.wasm"]
{"path":"/var/lib/docker/rootfs/overlayfs/033ac3d1530426577706d7c7b1111585ec4850766394ee5e44af00b80c20248d"}
```

While it hangs:

```console runnable
$ docker ps -a --format '{{.ID}} {{.Status}} {{.Command}}'
033ac3d15304 Created "/hello_world.wasm"
$ ps -eo pid,ppid,args | grep '[c]ontainerd-shim-wasmtime' | cut -c1-100
  21985       1 /usr/local/bin/containerd-shim-wasmtime-v1 -namespace moby -id 033ac3d1530426577706d
  21986   21985 /usr/local/bin/containerd-shim-wasmtime-v1 -namespace moby -id 033ac3d1530426577706d
  22000   21985 /usr/local/bin/containerd-shim-wasmtime-v1 -namespace moby -id 033ac3d1530426577706d
  22002   21985 /usr/local/bin/containerd-shim-wasmtime-v1 -namespace moby -id 033ac3d1530426577706d
$ sudo sh -c 'ls /run/containerd/wasmtime/moby/*/'
/run/containerd/wasmtime/moby/033ac3d1530426577706d7c7b1111585ec4850766394ee5e44af00b80c20248d/:
notify.sock
state.json
youki_config.json

/run/containerd/wasmtime/moby/051cfa5374805a95e8bc58341720cf6cb3872556024d1025dfe8c31ae3bb2cfe/:
notify.sock
state.json
youki_config.json

/run/containerd/wasmtime/moby/bd3c6bdfeb2699b92607c43e77fd8fde430d8377c5f2dd6551d581fd188700c5/:
notify.sock
state.json
youki_config.json
$ sudo sh -c "jq -c '{status, pid, created}' /run/containerd/wasmtime/moby/*/state.json"
{"status":"created","pid":22002,"created":"2026-09-30T01:05:35.516670342Z"}
{"status":"created","pid":21826,"created":"2026-09-30T01:01:05.507984758Z"}
{"status":"created","pid":21771,"created":"2026-09-30T01:00:35.402209092Z"}
```

- **The state files are youki's** (`state.json`, `youki_config.json`, `notify.sock`), in the shim's own root, `/run/containerd/wasmtime/moby`.
- **The container was created**: `status` is `created`, and its PID, 22002, is one of the shim's own processes (libcontainer's init process is a copy of the shim, whose thread is named `youki:[2:INIT]`, waiting to be told to start).
- **The shim never answered containerd's create**, as with the gVisor shim, so Docker never sent `start`.
- **Three folders, for one container**: the two others are from earlier attempts whose shims were killed. Nothing removes them.

Killing the shim processes ends the wait; the failed start and `--rm` remove the container:

```console runnable
$ sudo kill -9 $(pgrep -f '^/usr/local/bin/containerd-shim-wasmtime-v1'); sleep 2; docker ps -a --format '{{.ID}} {{.Status}}'
```

With Docker Engine 29.8.1 and runwasi's Wasmtime shim v0.6.1, the docs' example does not run. It needs a runwasi built on a libcontainer that supports time namespaces, and whatever makes the create hang fixed.

### The classic image store

The docs make the containerd image store step 1. With the classic store, the image cannot even be pulled:

```console runnable
$ jq -c .features /etc/docker/daemon.json
{"containerd-snapshotter":false}
$ sudo sandbox-dockerd restart >/dev/null; docker info --format '{{.Driver}}'
overlay2
$ docker pull --platform wasi/wasm32 michaelirwin244/wasm-example
Using default tag: latest
latest: Pulling from michaelirwin244/wasm-example
latest: Pulling from michaelirwin244/wasm-example
operating system is not supported
$ timeout -s KILL 30 docker run --rm --runtime io.containerd.wasmtime.v1 --platform wasi/wasm32 michaelirwin244/wasm-example 2>&1 | cut -c1-300
Unable to find image 'michaelirwin244/wasm-example:latest' locally
latest: Pulling from michaelirwin244/wasm-example
latest: Pulling from michaelirwin244/wasm-example
docker: operating system is not supported

Run 'docker run --help' for more information
```

`operating system is not supported`: the classic store accepts only images for the host's operating system, and `wasi` is not `linux`. The containerd store keeps images of any platform.

## Summary

| You have | Register it | Use it with | Settings |
| --- | --- | --- | --- |
| A containerd shim on containerd's `PATH` (Kata, gVisor's shim, Wasm shims) | Nowhere | `--runtime io.containerd.NAME.VERSION`, which finds `containerd-shim-NAME-VERSION` | None: the shim gets no options |
| A shim anywhere else, or a shim that needs settings | `"runtimes": {"X": {"runtimeType": "<name or path>", "options": {…}}}` | `--runtime X` | `options`: runc's own for `io.containerd.runc.v2` (`BinaryName`, `Root`, …), `TypeUrl` and `ConfigPath` for other shims. Unknown keys are dropped silently |
| A runc drop-in (youki, runsc) | `"runtimes": {"X": {"path": "<binary>", "runtimeArgs": […]}}`, or `dockerd --add-runtime X=<binary>` | `--runtime X` | `runtimeArgs`, through a wrapper script; they come before the shim's own arguments, which win |
| A default for new containers | `"default-runtime": "X"` or `dockerd --default-runtime X` | nothing: written into each new container | Existing containers keep theirs |

- The daemon checks a name at `docker create`: registered names, the two stock names, and names that look like a containerd runtime name (a dot, no slash, not starting with a dot). Anything else is `unknown or invalid runtime name`.
- A missing shim is found only at `docker start`; a missing drop-in binary at `docker start` too, with a clear message only when the entry has `runtimeArgs`.
- `dockerd --validate` checks none of the runtime rules. Test a new entry by reloading and running one container.
- A reload changes the runtimes and the default only when the file has those keys, and a failed reload keeps the old ones. A restart starts from the file.

## Practice

```quiz
id: shim-name
question: "`containerd-shim-lab-v1` is in `/usr/local/bin`. Which of these runs a container with it, with no change to `daemon.json`?"
options:
  - text: "`docker run --runtime lab.v1 busybox true`"
    correct: true
  - text: "`docker run --runtime containerd-shim-lab-v1 busybox true`"
    why: "No dot: the daemon refuses it as `unknown or invalid runtime name`."
  - text: "`docker run --runtime /usr/local/bin/containerd-shim-lab-v1 busybox true`"
    why: "A name with a slash is refused, so that API access cannot run any binary as root through containerd."
  - text: "`docker run --runtime lab busybox true`"
    why: "No dot, and not registered: refused."
explain: "containerd builds the binary name from the last two parts of the runtime name: `lab.v1` and `io.containerd.lab.v1` both give `containerd-shim-lab-v1`."
```

```quiz
id: args-root
question: "A drop-in is registered with `\"runtimeArgs\": [\"--root\", \"/srv/state\"]`. Where does the runtime keep the state of its containers?"
options:
  - text: "In `/var/run/docker/runtime-runc/moby`, as without the argument"
    correct: true
  - text: "In `/srv/state`"
    why: "The wrapper puts your arguments first, and the shim adds its own `--root` after them. The last one wins."
  - text: "In `/srv/state/moby`"
    why: "Your `--root` is followed by the shim's own, so the runtime never uses `/srv/state`."
  - text: "The daemon refuses `--root` in runtimeArgs"
    why: "It checks nothing in `runtimeArgs`; the entry loads."
explain: "`runtimeArgs` adds options to the runtime's command line, but the shim's own `--root`, `--log` and `--log-format` come later and win."
```

```quiz
id: default-reach
question: "`default-runtime` changes from `runc` to `youki`, and the daemon is restarted. Which containers run on youki?"
options:
  - text: "Only containers created after the change"
    correct: true
  - text: "All containers, the next time they start"
    why: "The default is written into `HostConfig.Runtime` when a container is created, and read from there at every start."
  - text: "All running containers, straight away"
    why: "A running container keeps the shim and runtime it started with."
  - text: "Containers started with `--runtime runc` too"
    why: "An explicit `--runtime` always wins over the default."
explain: "Check a container's runtime with `docker inspect -f '{{.HostConfig.Runtime}}'`. To move an old container, recreate it."
```

```quiz
id: typo-option
question: "A shim entry has `\"runtimeType\": \"io.containerd.runc.v2\", \"options\": {\"BinaryNmae\": \"/usr/local/bin/youki\"}`. What happens?"
options:
  - text: "The daemon starts, and containers on this runtime run on plain runc"
    correct: true
  - text: "The daemon refuses to start with an unknown key error"
    why: "The options go through TOML into the shim's options type, and a key with no field is dropped without a word."
  - text: "Containers run on youki"
    why: "`BinaryNmae` is not `BinaryName`; the shim never sees a binary name."
  - text: "`dockerd --validate` reports the typo"
    why: "`--validate` checks none of the runtime rules, and this is not even a rule."
explain: "Test a new shim entry by running a container on it and checking which binary ran."
```

```quiz
id: gvisor-top
question: "A container runs on gVisor's `runsc` as a drop-in. What does `docker top` show?"
options:
  - text: "The wrong process: runsc reports PIDs inside the sandbox, which Docker looks up among the host's processes"
    correct: true
  - text: "The container's processes, as with runc"
    why: "The host has no process for the container's program; it runs inside `runsc-sandbox`."
  - text: "An error: gVisor does not support top"
    why: "It answers, with PIDs from the sandbox."
  - text: "The gofer and sandbox processes"
    why: "Those are what `ps` on the host shows, not what `docker top` prints."
explain: "Use `docker exec <container> ps` to see a gVisor container's processes."
```

```quiz
id: wasm-error
question: "`docker run --runtime io.containerd.wasmtime.v1 --platform wasi/wasm32 …` fails at once with `invalid spec for new user namespace container` on Docker Engine 29. Why?"
options:
  - text: "The shim's libcontainer 0.6 does not support the time namespace that Docker now puts in every spec"
    correct: true
  - text: "The container asked for a user namespace without ID mappings"
    why: "Docker asked for no user namespace. The error type comes from the user namespace code, which reads all the namespaces and meets `time`."
  - text: "The image is not in the Wasm OCI artifact format"
    why: "That is only an info line in the log: the image is an ordinary image, and the shim carries on with it."
  - text: "The classic image store is in use"
    why: "With the classic store the image cannot even be pulled: `operating system is not supported`."
explain: "Docker removes the time namespace only on kernels older than 5.6, and has no option to leave it out."
```

```command
id: run-youki
question: "Run `busybox:1.37` with the command `echo hi` on the runtime registered as `youki`, removing the container when it exits."
accept:
  - docker run --rm --runtime youki busybox:1.37 echo hi
  - docker run --runtime youki --rm busybox:1.37 echo hi
  - docker run --rm --runtime=youki busybox:1.37 echo hi
  - docker run --runtime=youki --rm busybox:1.37 echo hi
pattern: '^docker (container )?run( (--rm|--runtime[ =]youki)){2} busybox:1\.37 echo hi$'
placeholder: docker run …
```

```task
id: audit-runtime
title: Make every new container go through an audit runtime
goal: |
  `~/lab/eng/runc-audit` writes down each call it gets in `~/lab/eng/audit.log`, then runs runc with the same arguments. Register it as a runtime named **audit** and make it the daemon's **default runtime**, in `/etc/docker/daemon.json`, keeping the settings already there. Apply the change without restarting dockerd.

  Then run `busybox:1.37` in the background as **audited**, with the command `sleep 1d` and no `--runtime` flag.
hints:
  - "A drop-in replacement for runc is registered with `path`: `\"runtimes\": {\"audit\": {\"path\": \"~/lab/eng/runc-audit\"}}`."
  - "`default-runtime` is a top-level key, next to `runtimes`."
  - "Both are applied by a reload: `sudo sandbox-dockerd reload`, then wait a second."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  docker rm -f -v audited >/dev/null 2>&1
  rm -f /home/learner/lab/eng/audit.log
  cat > /home/learner/lab/eng/runc-audit <<'EOF'
  #!/bin/sh
  # runc-audit: write down each call, then run runc with the same arguments
  echo "$*" >> /home/learner/lab/eng/audit.log
  exec /usr/bin/runc "$@"
  EOF
  chmod 755 /home/learner/lab/eng/runc-audit
  cat /var/run/docker.pid > /home/learner/lab/eng/.dockerd.pid
checks:
  - name: daemon.json is valid, keeps the mirror and makes audit the default
    run: dockerd --validate --config-file /etc/docker/daemon.json 2>&1 && jq -r '."registry-mirrors"[0], .runtimes.audit.path, ."default-runtime"' /etc/docker/daemon.json
    expect: |-
      configuration OK
      http://mirror:5000
      /home/learner/lab/eng/runc-audit
      audit
  - name: The running daemon has audit as its default
    run: docker info -f '{{.DefaultRuntime}} {{with index .Runtimes "audit"}}{{.Path}}{{end}}'
    expect: audit /home/learner/lab/eng/runc-audit
  - name: dockerd was not restarted
    run: '[ "$(cat /var/run/docker.pid)" = "$(cat /home/learner/lab/eng/.dockerd.pid)" ] && echo same process'
    expect: same process
  - name: audited runs, on audit
    run: docker inspect -f '{{.State.Running}} {{.HostConfig.Runtime}}' audited
    expect: true audit
  - name: runc-audit created it
    run: grep -c "create --bundle .*$(docker inspect -f '{{.Id}}' audited)" /home/learner/lab/eng/audit.log
    expect: "1"
solution: |
  jq '. + {"runtimes": {"audit": {"path": "/home/learner/lab/eng/runc-audit"}}, "default-runtime": "audit"}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd reload
  sleep 1
  docker run -d --name audited busybox:1.37 sleep 1d
```

```exercise
id: register-runtimes
title: Register a drop-in with arguments and a shim outside PATH
prompt: |
  Write the daemon's configuration so that, after a restart:

  - the node's `hosts` and `registry-mirrors` are kept
  - a runtime named **debug-runc** runs `runc` with its `--debug` flag
  - a runtime named **labshim** runs containers with the containerd shim `~/lab/eng/shims/containerd-shim-labshim-v1`, which is not on containerd's `PATH`
  - `runc` stays the default runtime

  The checks restart the daemon and run a container on each runtime.
file: /etc/docker/daemon.json
lang: json
starter: |
  {
    "hosts": ["unix:///var/run/docker.sock"],
    "registry-mirrors": ["http://mirror:5000"]
  }
before: |
  mkdir -p /home/learner/lab/eng/shims
  cp /usr/bin/containerd-shim-runc-v2 /home/learner/lab/eng/shims/containerd-shim-labshim-v1
checks:
  - name: The file is valid and keeps the node's settings
    run: dockerd --validate --config-file /etc/docker/daemon.json 2>&1 && jq -r '.hosts[0], ."registry-mirrors"[0]' /etc/docker/daemon.json
    expect: |-
      configuration OK
      unix:///var/run/docker.sock
      http://mirror:5000
  - name: The daemon starts with both runtimes, and runc as the default
    run: sudo sandbox-dockerd restart >/dev/null 2>&1; docker info -f '{{.DefaultRuntime}}' && docker info -f '{{json .Runtimes}}' | jq -c keys
    expect: |-
      runc
      ["debug-runc","io.containerd.runc.v2","labshim","runc"]
  - name: debug-runc runs containers through a wrapper that adds --debug
    run: docker run --rm --runtime debug-runc busybox:1.37 echo debug-runc works && sudo sh -c 'sed -n 2p /var/lib/docker/runtimes/debug-runc.*'
    expect: |-
      debug-runc works
      runc --debug $@
  - name: labshim runs containers with the shim in ~/lab/eng/shims
    run: docker rm -f -v ex-shim >/dev/null 2>&1; docker run -d --name ex-shim --runtime labshim busybox:1.37 sleep 1d >/dev/null && sudo cat /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' ex-shim)/shim-binary-path
    expect: /home/learner/lab/eng/shims/containerd-shim-labshim-v1
solution: |
  {
    "hosts": ["unix:///var/run/docker.sock"],
    "registry-mirrors": ["http://mirror:5000"],
    "runtimes": {
      "debug-runc": {
        "path": "runc",
        "runtimeArgs": ["--debug"]
      },
      "labshim": {
        "runtimeType": "/home/learner/lab/eng/shims/containerd-shim-labshim-v1"
      }
    }
  }
```

```mistakes Common mistakes
- **Registering `runc` itself, as the reference's example does.** The name is reserved: the daemon does not start, and a reload is refused.
- **Trusting `dockerd --validate` for runtimes.** It says `configuration OK` to every mistake in the table above; only a start or reload applies the rules.
- **Putting `options` on a `path` entry, or `runtimeArgs` on a `runtimeType` entry.** Each belongs to the other kind; the daemon does not start.
- **Misspelling a key inside `options`.** It is dropped silently, and the shim runs with its defaults.
- **Overriding `--root` with `runtimeArgs`.** The shim's own `--root` comes last and wins.
- **Expecting a new default to move existing containers.** The runtime is written into each container when it is created.
- **Deleting the `runtimes` key and reloading to remove a runtime.** A reload without the key keeps the old list; write `"runtimes": {}` or restart.
- **Removing a runtime that containers still use.** They fail to start with `unknown or invalid runtime name`, restart policy or not.
- **Passing arguments in `--add-runtime`.** The whole text after `=` becomes the path.
- **Reading `docker top` for a gVisor container.** It shows host processes with the sandbox's PIDs; use `docker exec … ps`.
- **Following the docs' Wasmtime example on Docker Engine 29.** runwasi's shims cannot create the time namespace that Docker now requests.
```
