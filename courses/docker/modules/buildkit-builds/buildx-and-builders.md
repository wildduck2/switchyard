---
id: buildx-and-builders
title: Buildx, BuildKit, and builders
summary: "`docker build` is a client for a build server. Learn what Buildx sends to BuildKit, how to read `docker buildx ls` and `inspect`, how to create, select and remove builders, which builder each command really uses, how to get results out of a container builder, and how to build one image for several CPU architectures."
minutes: 35
objectives:
  - Explain the split between Buildx, the client, and BuildKit, the build server, and show that BuildKit asks only for the files a build uses
  - Read every column of `docker buildx ls` and every field of `docker buildx inspect`
  - Create, bootstrap, select, stop and remove builders, and read the files Buildx keeps about them
  - Predict which builder `docker build`, `docker buildx build`, Compose, Bake, `--builder` and `BUILDX_BUILDER` use
  - Get results out of a `docker-container` builder with `--load` or `--push`, and explain why `localhost` fails inside it
  - Build, inspect and run a multi-platform image
sources:
  - title: Docker Build overview
    url: https://docs.docker.com/build/concepts/overview/
  - title: Builders
    url: https://docs.docker.com/build/builders/
  - title: Manage builders
    url: https://docs.docker.com/build/builders/manage/
  - title: Build drivers
    url: https://docs.docker.com/build/builders/drivers/
  - title: Multi-platform builds
    url: https://docs.docker.com/build/building/multi-platform/
resources:
  - title: "BuildKit"
    url: https://github.com/moby/buildkit
    kind: tool
    note: "The build engine itself: its design, frontends, exporters and the buildkitd configuration file."
  - title: "Buildx"
    url: https://github.com/docker/buildx
    kind: tool
    note: "The client plugin behind docker build, with Bake and builder management."
  - title: docker buildx ls
    url: https://docs.docker.com/reference/cli/docker/buildx/ls/
    kind: reference
    note: "The columns, `--format` fields and `--no-trunc`."
  - title: docker buildx create
    url: https://docs.docker.com/reference/cli/docker/buildx/create/
    kind: reference
    note: "Every option for a new builder: driver, driver options, platforms, nodes and the BuildKit configuration."
  - title: docker buildx use
    url: https://docs.docker.com/reference/cli/docker/buildx/use/
    kind: reference
    note: "Selecting a builder, with `--global` and `--default`."
  - title: docker buildx rm
    url: https://docs.docker.com/reference/cli/docker/buildx/rm/
    kind: reference
    note: "Removing builders, with `--keep-state`, `--keep-daemon` and `--all-inactive`."
  - title: "Docker CLI source: how docker build reaches Buildx"
    url: https://github.com/docker/cli/blob/master/cmd/docker/builder.go
    kind: reference
    note: "The code that turns `docker build`, `docker image build`, `docker builder` and `docker bake` into Buildx commands and sets `BUILDX_BUILDER`."
  - title: "Buildx source: docker buildx ls"
    url: https://github.com/docker/buildx/blob/master/commands/ls.go
    kind: reference
    note: "How the PLATFORMS column is shortened to four groups."
  - title: "Docker container driver"
    url: https://docs.docker.com/build/builders/drivers/docker-container/
    kind: docs
    note: "Options for the driver you use in this lesson: image, network, cache and buildkitd configuration."
  - title: "binfmt (tonistiigi/binfmt)"
    url: https://github.com/tonistiigi/binfmt
    kind: tool
    note: "Registers QEMU emulators so a builder can run RUN steps for other CPU architectures."
---

## A client and a server

Every `docker build` you ran so far went through two programs (from the docs):

> Docker Build implements a client-server architecture, where:
>
> - Client: Buildx is the client and the user interface for running and managing builds.
> - Server: BuildKit is the server, or builder, that handles the build execution.

Buildx is a Docker CLI **plugin**, a separate program the `docker` command calls. `docker info` lists it with its path:

```console runnable
$ docker buildx version
github.com/docker/buildx v0.37.1 0b265a9f62db554fa9aba6dd19e1bd5704bc7d8a
$ docker info --format '{{range .ClientInfo.Plugins}}{{if eq .Name "buildx"}}{{.Name}} {{.Version}} {{.Path}}{{end}}{{end}}'
buildx v0.37.1 /usr/local/libexec/docker/cli-plugins/docker-buildx
```

- `github.com/docker/buildx` is the program, `v0.37.1` its release and the long hex string the Git commit it was built from.
- A file named `docker-buildx` in a `cli-plugins` folder is what makes `docker buildx` a command. The `docker` binary itself knows nothing about building.

`docker build` is a shortcut for `docker buildx build`. Its own help says so in the first line:

```console runnable
$ docker build --help | head -4
Usage:  docker buildx build [OPTIONS] PATH | URL | -

Start a build

```

The Docker CLI turns four commands into Buildx commands before it runs the plugin (from the source, `cmd/docker/builder.go`):

| You type | The plugin runs |
| --- | --- |
| `docker build …` | `docker buildx build …` |
| `docker image build …` | `docker buildx build …` |
| `docker builder …` | `docker buildx …` |
| `docker bake …` | `docker buildx bake …` |

So `docker builder --help` is the Buildx help, with every builder command:

```console runnable
$ docker builder --help | sed -n "1,30p"
Usage:  docker buildx [OPTIONS] COMMAND

Extended build capabilities with BuildKit

Options:
      --builder string   Override the configured builder instance
                         (default "default")
  -D, --debug            Enable debug logging

Management Commands:
  dap         Start debug adapter protocol compatible debugger
  history     Commands to work on build records
  imagetools  Commands to work on images in registry
  policy      Commands for working with build policies

Commands:
  bake        Build from a file
  build       Start a build
  create      Create a new builder instance
  dial-stdio  Proxy current stdio streams to builder instance
  du          Disk usage
  inspect     Inspect current builder instance
  ls          List builder instances
  prune       Remove build cache
  rm          Remove one or more builder instances
  stop        Stop builder instance
  use         Set the current builder instance
  version     Show buildx version information

Run 'docker buildx COMMAND --help' for more information on a command.
```

Look at `(default "default")` under `--builder`. The same line in `docker buildx --help` has no default:

```console runnable
$ docker buildx --help | sed -n 5,8p
Options:
      --builder string   Override the configured builder instance
  -D, --debug            Enable debug logging

```

That difference is the whole story of the "Which builder a command uses" section below.

### What crosses from client to server

The client sends BuildKit a request, and BuildKit asks back for what it needs (from the docs):

> The build request includes:
>
> - The Dockerfile
> - Build arguments
> - Export options
> - Caching options

> If the build requires resources from the client, such as local files or build secrets, BuildKit requests the resources that it needs from Buildx.
>
> This is one way in which BuildKit is more efficient compared to the legacy builder used in earlier versions of Docker. BuildKit only requests the resources that the build needs when they're needed. The legacy builder, in comparison, always takes a copy of the local filesystem.

The resources it can ask for are local build contexts, build secrets, SSH sockets and registry tokens (from the docs). You can watch the difference. Take this Dockerfile:

```dockerfile
FROM alpine:3.22
COPY note.txt /note.txt
CMD ["cat", "/note.txt"]
```

Its folder also holds a 20 MB file the Dockerfile never uses:

```console runnable
$ ls -la
total 19548
drwxr-xr-x 2 learner learner     4096 Oct 13 08:59 .
drwxr-xr-x 3 learner learner     4096 Oct 13 08:59 ..
-rw-r--r-- 1 learner learner       66 Oct 13 08:59 Dockerfile
-rw-r--r-- 1 learner learner 20000000 Oct 13 08:59 big.bin
-rw-r--r-- 1 learner learner        6 Oct 13 08:59 note.txt
$ docker buildx build --builder default --progress=plain --no-cache -t bb:ctx . 2>&1 | grep -E "^#[34] "
#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s
#4 [internal] load build context
#4 transferring context: 41B done
#4 DONE 0.0s
```

- Step `#3` asks for `.dockerignore`. There is none, so 2 bytes cross.
- Step `#4` is the build context. BuildKit knew from the Dockerfile that only `note.txt` is copied, so it asked for that file alone: 41 bytes, the 6-byte file and the metadata sent with it. `big.bin` never left the folder.

The legacy builder, still reachable with `DOCKER_BUILDKIT=0`, sends everything first:

```console runnable
$ DOCKER_BUILDKIT=0 docker build -t bb:legacy . 2>&1 | head -5
DEPRECATED: The legacy builder is deprecated and will be removed in a future release.
            BuildKit is currently disabled; enable it by removing the DOCKER_BUILDKIT=0
            environment-variable.

Sending build context to Docker daemon     20MB
```

`Sending build context to Docker daemon 20MB` is the whole folder, sent before the first instruction runs.

```diagram buildx-builders
```

## Builders

A **builder** is one BuildKit instance Buildx can use (from the docs):

> Docker Engine automatically creates a builder that becomes the default backend for your builds. This builder uses the BuildKit library bundled with the daemon. This builder requires no configuration.
>
> The default builder is directly bound to the Docker daemon and its context. If you change the Docker context, your `default` builder refers to the new Docker context.

`docker buildx ls` lists them:

```console runnable
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT   STATUS    BUILDKIT   PLATFORMS
default*      docker
 \_ default    \_ default       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

Each builder takes one line, and each of its **nodes** (the BuildKit daemons behind it) one indented `\_` line below. A builder can have several nodes, for example one per CPU architecture, which [[multi-platform-and-cache]] builds.

| Column | On the builder line | On a node line |
| --- | --- | --- |
| NAME/NODE | the builder's name; `*` marks the **selected** builder | the node's name |
| DRIVER/ENDPOINT | the driver: how BuildKit runs | where Buildx reaches it: `default` is the Docker context of that name, `unix:///var/run/docker.sock` the Docker socket |
| STATUS | empty, or `error` | `running`, `inactive` (created, never started), `stopped` or `error` |
| BUILDKIT | empty | the BuildKit version of that node |
| PLATFORMS | empty | the platforms the node can build, shortened |

The PLATFORMS column is shortened by a rule in Buildx's source (`truncPlatforms(pfs, 4)` in `commands/ls.go`):

- Platforms are grouped by OS and architecture, in the order `linux/amd64`, `linux/arm64`, `linux/arm`, `linux/ppc64le`, `linux/s390x`, `linux/riscv64`, `linux/mips64`, and at most **4 groups** are shown.
- A group with one entry shows it. A group with several shows `NAME (+N)`, where **N is the number of entries in the group**, not the number of extra ones.
- `(N more)` counts the platforms not shown.

`--no-trunc` shows the full list:

```console runnable
$ docker buildx ls --no-trunc
NAME/NODE     DRIVER/ENDPOINT   STATUS    BUILDKIT   PLATFORMS
default*      docker
 \_ default    \_ default       running   v0.33.0    linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386
```

Seven platforms. `linux/amd64` and `linux/amd64/v2` form one group, `linux/amd64 (+2)`. Then `linux/arm64`, `linux/ppc64le` and `linux/s390x` fill the four groups, so `linux/riscv64` and `linux/386` are left out: `(2 more)`. `linux/arm64` comes first in the full list because it is this machine's own platform. The others are platforms Docker Desktop can emulate.

`--format` takes a Go template with the fields `Name`, `DriverEndpoint`, `Status`, `Buildkit`, `Platforms` and `LastActivity`, or `json` for one JSON object per builder:

```console runnable
$ docker buildx ls --format '{{.Name}}|{{.DriverEndpoint}}|{{.Status}}|{{.Buildkit}}'
learnbuilder|docker-container||
learnbuilder0|unix:///var/run/docker.sock|running|v0.32.2
default|docker||
default|default|running|v0.33.0
$ docker buildx ls --format json | jq -c '{Name, Driver, Current, Nodes: [.Nodes[]? | {Name, Endpoint, Status, Version}]}'
{"Name":"learnbuilder","Driver":"docker-container","Current":true,"Nodes":[{"Name":"learnbuilder0","Endpoint":"unix:///var/run/docker.sock","Status":"running","Version":"v0.32.2"}]}
{"Name":"default","Driver":"docker","Current":false,"Nodes":[{"Name":"default","Endpoint":"default","Status":"running","Version":"v0.33.0"}]}
```

A template prints the node lines too, without the `\_` indent. In JSON, `Current` replaces the `*`.

### Inspecting a builder

`docker buildx inspect NAME` shows one builder in full, or the selected one without a name:

```console runnable
$ docker buildx inspect default
Name:   default
Driver: docker

Nodes:
Name:             default
Endpoint:         default
Status:           running
BuildKit version: v0.33.0
Platforms:        linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386
Labels:
 org.mobyproject.buildkit.worker.containerd.namespace: moby
 org.mobyproject.buildkit.worker.containerd.uuid:      6cb2cae9-…
 org.mobyproject.buildkit.worker.executor:             containerd
 org.mobyproject.buildkit.worker.hostname:             node1
 org.mobyproject.buildkit.worker.moby.host-gateway-ip: 172.17.0.1
 org.mobyproject.buildkit.worker.network:              host
 org.mobyproject.buildkit.worker.selinux.enabled:      false
 org.mobyproject.buildkit.worker.snapshotter:          overlayfs
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 2.96GiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
…
```

- **Name, Driver**: the builder. **Nodes** lists each node with its **Name**, **Endpoint**, **Status**, **BuildKit version** and **Platforms** (full, never shortened here).
- **Labels** are what the BuildKit worker reports about itself:
  - `containerd.namespace: moby` and `executor: containerd`: this BuildKit stores images in the Engine's containerd, in its `moby` namespace, and starts `RUN` steps through containerd. The `uuid` identifies that worker.
  - `hostname: node1`: the Engine's host name.
  - `moby.host-gateway-ip: 172.17.0.1`: the address `host-gateway` means in `--add-host` during a build.
  - `network: host`, `selinux.enabled: false`, `snapshotter: overlayfs`: the worker's network setting, SELinux, and the snapshotter that unpacks layers.
- **GC Policy** rules are the order in which BuildKit deletes old cache on its own. Rule 0 drops build contexts, cache mounts and Git checkouts unused for 48 hours once they pass 2.96 GiB. Rule 1 drops anything unused for 1440 hours (60 days), and rules 2 and 3 cap the total. [[multi-platform-and-cache]] reads every field and changes them.

The `network: host` label does not mean a `RUN` step shares the host's network. A step printing its own addresses on the default builder gets a fresh address on the default bridge network, `172.17.0.2`, not the host's `eth0` or `docker0`:

```console runnable
$ ip -o -4 addr | awk '{print $2, $4}'
lo 127.0.0.1/8
eth0 172.19.0.3/16
docker0 172.17.0.1/16
$ docker build --progress=plain --build-arg X=1 . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ "
#5 0.454 lo 127.0.0.1/8
#5 0.454 eth0 172.17.0.2/16
```

(The Dockerfile was `FROM alpine:3.22`, `ARG X` and `RUN ip -o -4 addr | awk "{print \$2, \$4}"`.)

## Drivers

How a builder runs is its **driver** (from the docs):

> - `docker`: uses the BuildKit library bundled into the Docker daemon.
> - `docker-container`: creates a dedicated BuildKit container using Docker.
> - `kubernetes`: creates BuildKit pods in a Kubernetes cluster.
> - `remote`: connects directly to a manually managed BuildKit daemon.

| Driver | Where BuildKit runs | Good for |
| --- | --- | --- |
| `docker` | inside the Docker daemon | everyday builds; results land straight in the image store |
| `docker-container` | in a container started from `moby/buildkit` | a BuildKit version you choose, the s3 and azblob cache backends, custom BuildKit configuration |
| `kubernetes` | in pods of a Kubernetes cluster | shared build farms |
| `remote` | a BuildKit daemon you run yourself | anything else |

The `default` builder always uses the `docker` driver, and there is only ever one per Docker context. [[multi-platform-and-cache]] compares the drivers feature by feature and configures each.

## Creating a builder

`docker buildx create` makes a new builder and prints its name:

```console runnable
$ docker buildx create --name learnbuilder
learnbuilder
$ docker buildx ls
NAME/NODE           DRIVER/ENDPOINT                   STATUS     BUILDKIT   PLATFORMS
learnbuilder        docker-container
 \_ learnbuilder0    \_ unix:///var/run/docker.sock   inactive
default*            docker
 \_ default          \_ default                       running    v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

- No `--driver` was given (from the docs): "Buildx uses the `docker-container` driver by default if you omit the `--driver` flag."
- Its one node is named after the builder with a `0` added, `learnbuilder0`, and reaches Docker through its socket.
- It is `inactive`: nothing runs yet, so there is no BuildKit version or platform list.
- It is not selected: the `*` stays on `default`.

The docs say you "can only inspect a builder if the builder is active". It works on an inactive one too, it just has less to show:

```console runnable
$ docker buildx inspect learnbuilder
Name:          learnbuilder
Driver:        docker-container
Last Activity: 2026-09-29 18:53:30 +0000 UTC

Nodes:
Name:                  learnbuilder0
Endpoint:              unix:///var/run/docker.sock
Status:                inactive
BuildKit daemon flags: --allow-insecure-entitlement=network.host
```

- **Last Activity** is the last time Buildx used the builder: here, its creation.
- **BuildKit daemon flags** are passed to `buildkitd` when the container starts. `--allow-insecure-entitlement=network.host` is always added by this driver, so that a build may ask for `RUN --network=host`.

`--bootstrap` starts it (on `create` or `inspect`). The first start pulls the BuildKit image and creates the container:

```console runnable
$ docker buildx inspect --bootstrap learnbuilder 2>&1
#1 [internal] booting buildkit
#1 pulling image moby/buildkit:buildx-stable-1
#1 pulling image moby/buildkit:buildx-stable-1 6.2s done
#1 creating container buildx_buildkit_learnbuilder0
#1 creating container buildx_buildkit_learnbuilder0 0.8s done
#1 DONE 8.1s
Name:          learnbuilder
Driver:        docker-container
Last Activity: 2026-09-29 18:53:30 +0000 UTC

Nodes:
Name:                  learnbuilder0
Endpoint:              unix:///var/run/docker.sock
Status:                running
BuildKit daemon flags: --allow-insecure-entitlement=network.host
BuildKit version:      v0.32.2
Platforms:             linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386, linux/arm/v7, linux/arm/v6
Labels:
 org.mobyproject.buildkit.worker.executor:         oci
 org.mobyproject.buildkit.worker.hostname:         d1176c22cb37
 org.mobyproject.buildkit.worker.network:          host
 org.mobyproject.buildkit.worker.oci.process-mode: sandbox
 org.mobyproject.buildkit.worker.selinux.enabled:  false
 org.mobyproject.buildkit.worker.snapshotter:      overlayfs
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 488.3MiB
…
```

Compare it with `default`:

- **BuildKit version: v0.32.2**, not the Engine's v0.33.0. It is whatever `moby/buildkit:buildx-stable-1` held when it was pulled - and `buildx-stable-1` is a **moving tag**, so this number is the one reading in this lesson that will not match yours. The capture above is from an earlier pull of it; the image on the node now answers differently:

  ```console runnable
  $ docker run --rm --entrypoint buildkitd moby/buildkit:buildx-stable-1 --version
  buildkitd github.com/moby/buildkit v0.33.1 8c91502cf280bd70a0c50912ce251c46a8881d9f
  $ docker image inspect moby/buildkit:buildx-stable-1 -f '{{.Created}}'
  2026-09-30T11:59:04.151945586Z
  ```

  Check your own with that command rather than trusting a captured digit. What does not move is the
  point: a `docker-container` builder runs BuildKit from an **image**, on its own release schedule,
  while the `docker` driver runs the one compiled into the Engine. The two versions are unrelated,
  and after `docker pull moby/buildkit:buildx-stable-1` the container one can get ahead of the
  Engine's - as it has here, v0.33.1 against v0.33.0.
- **Platforms** adds `linux/arm/v7` and `linux/arm/v6`. The `moby/buildkit` image carries its own QEMU emulators.
- **Labels**: `executor: oci` means BuildKit runs `RUN` steps with runc itself, inside its container, and `oci.process-mode: sandbox` that each step gets its own process namespace. `hostname` is the container's ID. There is no containerd namespace: this BuildKit has its own store, not the Engine's.
- **GC Policy**: other numbers, because a standalone BuildKit works out its own defaults (from the source, `cmd/buildkitd/config`): 512 MB (488.3 MiB) for rule 0; a reserved space of 10% of the disk but at most 10 GB (9.313 GiB); a maximum of 80% of the disk but at most 100 GB (93.13 GiB); and 20% of the disk kept free (41.91 GiB here).

The builder is an ordinary container, with a volume for its state:

```console runnable
$ docker ps --filter name=buildx_buildkit --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}'
NAMES                           IMAGE                           STATUS
buildx_buildkit_learnbuilder0   moby/buildkit:buildx-stable-1   Up Less than a second
$ docker volume ls
DRIVER    VOLUME NAME
local     buildx_buildkit_learnbuilder0_state
$ docker inspect buildx_buildkit_learnbuilder0 --format '{{range .Mounts}}{{.Type}} {{.Name}} -> {{.Destination}}{{println}}{{end}}{{.HostConfig.Privileged}}'
volume buildx_buildkit_learnbuilder0_state -> /var/lib/buildkit
true
```

- The container is named `buildx_buildkit_` plus the node name.
- `/var/lib/buildkit`, BuildKit's whole store (cache, snapshots, build records), is the volume `buildx_buildkit_learnbuilder0_state`.
- It runs **privileged**, because BuildKit starts containers of its own for every `RUN`.

A `RUN` step on this builder shares the BuildKit container's network. The same `ip addr` step prints the container's own address:

```console runnable
$ docker build --builder learnbuilder --progress=plain --build-arg X=1 . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ "
#5 0.057 lo 127.0.0.1/8
#5 0.057 eth0 172.17.0.2/16
$ docker inspect buildx_buildkit_learnbuilder0 --format '{{.NetworkSettings.Networks.bridge.IPAddress}}'
172.17.0.2
```

Three more things `create` does:

```console runnable
$ docker buildx create
elastic_shockley
$ docker buildx create --name learnbuilder
ERROR: existing instance for "learnbuilder" but no append mode, specify the node name to make changes for existing instances
$ docker buildx create --driver docker
ERROR: additional instances of driver "docker" cannot be created
```

- Without `--name`, Buildx makes up a name, like a container's.
- A name already in use is refused. `--append` adds a node to an existing builder instead, which [[multi-platform-and-cache]] uses.
- You cannot create a `docker` builder. The one per context is all there is (from the docs): "You can't manually create new `docker` builders".

### Taking a node back out

`--leave` is the inverse of `--append`: it removes one node from a builder and leaves the builder
and its other nodes alone. It needs both names, and refuses every ambiguous case:

```console runnable
$ docker buildx create --name lv --leave
ERROR: leave requires node name
$ docker buildx create --node lv-a --leave
ERROR: leave requires instance name
$ docker buildx create --name lv --node nope --leave
ERROR: node "nope" not found for lv
$ docker buildx create --name nosuch --node n --leave
ERROR: failed to find instance "nosuch" for leave
```

Each of those exits **1**. Watching it succeed needs a builder with two nodes, and two nodes cannot
share an endpoint, so below two BuildKit daemons listen on different ports and the `remote` driver
joins them into one builder:

```console runnable
$ docker run -d --name bk1 --privileged -p 127.0.0.1:1234:1234 moby/buildkit:buildx-stable-1 --addr tcp://0.0.0.0:1234
$ docker run -d --name bk2 --privileged -p 127.0.0.1:1235:1235 moby/buildkit:buildx-stable-1 --addr tcp://0.0.0.0:1235
$ docker buildx create --name lv --driver remote --node lv-a tcp://127.0.0.1:1234
lv
$ docker buildx create --name lv --append --driver remote --node lv-b tcp://127.0.0.1:1235
lv
$ docker buildx ls | grep -E 'NAME|lv'
NAME/NODE     DRIVER/ENDPOINT            STATUS    BUILDKIT   PLATFORMS
lv            remote
 \_ lv-a       \_ tcp://127.0.0.1:1234   running   v0.33.1    linux/amd64 (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
 \_ lv-b       \_ tcp://127.0.0.1:1235   running   v0.33.1    linux/amd64 (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
```

`--append` prints the builder's name again rather than the node's, and both nodes come up
`running`. Now take one out:

```console runnable
$ docker buildx create --name lv --node lv-b --leave
$ echo $?
0
$ docker buildx ls | grep -E 'NAME|lv'
NAME/NODE     DRIVER/ENDPOINT            STATUS    BUILDKIT   PLATFORMS
lv            remote
 \_ lv-a       \_ tcp://127.0.0.1:1234   running   v0.33.1    linux/amd64 (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
```

A successful `--leave` prints **nothing** and the node is gone from the list. The builder survives
on one node, and `bk2` is still running: `--leave` forgets a node, it does not stop what the node
was. Removing the last node is refused, and the error names the command to use instead:

```console runnable
$ docker buildx create --name lv --node lv-a --leave
ERROR: can not leave last node, do you want to rm instance instead?
```

A builder always has at least one node. `--leave` thins a multi-node builder; `docker buildx rm`
is what removes the builder itself.

## Where Buildx keeps builders

Builders live on the **client**, in `~/.docker/buildx`, not in the daemon:

```console runnable
$ ls ~/.docker/buildx
activity  current  defaults  instances
$ ls ~/.docker/buildx/instances; cat ~/.docker/buildx/instances/learnbuilder | jq .
learnbuilder
{
  "Name": "learnbuilder",
  "Driver": "docker-container",
  "Nodes": [
    {
      "Name": "learnbuilder0",
      "Endpoint": "unix:///var/run/docker.sock",
      "Platforms": null,
      "DriverOpts": null,
      "Flags": [
        "--allow-insecure-entitlement=network.host"
      ],
      "Files": null
    }
  ],
  "Dynamic": false
}
```

- `instances/` has one JSON file per builder you created: its driver and, per node, the endpoint, the platforms and driver options you set (`null` for none), the `buildkitd` flags and the configuration files to copy in.
- `activity/` holds the Last Activity times.
- `current` records the selected builder:

```console runnable
$ cat ~/.docker/buildx/current | jq .
{
  "Key": "unix:///var/run/docker.sock",
  "Name": "",
  "Global": false
}
```

`Key` is the Docker endpoint the choice belongs to, `Name` the selected builder (empty means the context's own builder, `default`), and `Global` whether the choice holds for every context.

Because all of this is client-side, another machine, or another user on the same machine, does not see your builders. The `default` builder is never in `instances/`: Buildx makes one for every Docker context on the fly.

## Choosing a builder

`docker buildx use` changes the selected builder:

```console runnable
$ docker buildx use learnbuilder
$ cat ~/.docker/buildx/current | jq .
{
  "Key": "unix:///var/run/docker.sock",
  "Name": "learnbuilder",
  "Global": false
}
$ docker buildx ls
NAME/NODE           DRIVER/ENDPOINT                   STATUS    BUILDKIT   PLATFORMS
learnbuilder*       docker-container
 \_ learnbuilder0    \_ unix:///var/run/docker.sock   running   v0.32.2    linux/amd64 (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
default             docker
 \_ default          \_ default                       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

The `*` moved. (The PLATFORMS rule again: `linux/amd64 (+2)`, `linux/arm64`, `linux/arm (+2)` for v7 and v6, `linux/ppc64le` fill four groups, and s390x, riscv64 and 386 make `(3 more)`.)

Now, which builder does each command use? Every build prints it in its first line, `#0 building with …`:

```console runnable
$ docker buildx build --progress=plain -t bb:buildx . 2>&1 | grep -E "^#0|WARNING"
#0 building with "learnbuilder" instance using docker-container driver
WARNING: No output specified with docker-container driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
$ docker build --progress=plain -t bb:build . 2>&1 | grep -E "^#0|WARNING"
#0 building with "default" instance using docker driver
$ BUILDX_BUILDER=learnbuilder docker build --progress=plain -t bb:env . 2>&1 | grep -E "^#0|WARNING"
#0 building with "learnbuilder" instance using docker-container driver
WARNING: No output specified with docker-container driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
```

`docker buildx build` followed the selection. `docker build` did not (from the docs):

> The `docker build` command always defaults to using the default builder that comes bundled with the Docker Engine, to ensure backwards compatibility with older versions of the Docker CLI. The `docker buildx build` command, on the other hand, checks whether you've set a different builder as the default builder before it sends your build to BuildKit.

The mechanism is in the Docker CLI: when it forwards one of its four shortcuts to Buildx, and neither `--builder` nor `BUILDX_BUILDER` is set, it adds `BUILDX_BUILDER=<current context>` to the plugin's environment. That is the `(default "default")` you saw in `docker builder --help`. The comment in the source gives the reason:

> If build subcommand is forwarded, user would expect "docker build" to always create a local docker image (default context builder). This is for better backward compatibility in case where a user could switch to a docker container builder with "docker buildx --use foo" which does not --load by default.

It applies to all four shortcuts, not just `docker build`. With `learnbuilder` still selected:

```console runnable
$ docker buildx inspect | head -1
Name:          learnbuilder
$ docker builder inspect | head -1
Name:          default
$ docker image build --progress=plain . 2>&1 | grep "^#0"
#0 building with "default" instance using docker driver
$ docker bake --progress=plain 2>&1 | grep "^#0"
#0 building with "default" instance using docker driver
$ docker buildx bake --progress=plain 2>&1 | grep "^#0"
#0 building with "learnbuilder" instance using docker-container driver
```

So `docker builder prune` and `docker builder du` also work on `default`, whatever is selected. Compose goes through Buildx's Bake without the shortcut, so it follows the selection. Its progress has no `#0` line, but the export steps show the builder: `importing to docker` and `sending tarball` come from a container builder, `naming to` from `default`:

```console runnable
$ docker buildx use learnbuilder
$ docker compose --progress=plain build --no-cache 2>&1 | grep -E "exporting to|sending tarball|naming to|importing"
#8 importing to docker
#9 exporting to oci image format
#9 sending tarball 0.1s done
$ docker buildx use default
$ docker compose --progress=plain build --no-cache 2>&1 | grep -E "exporting to|sending tarball|naming to|importing"
#8 exporting to image
#8 naming to docker.io/library/bb:compose done
$ BUILDX_BUILDER=learnbuilder docker compose --progress=plain build --no-cache 2>&1 | grep -E "exporting to|sending tarball|naming to|importing"
#8 importing to docker
#9 exporting to oci image format
#9 sending tarball 0.1s done
```

(The Compose file had one service, `app`, with `build: .` and `image: bb:compose`.) Compose loads the result into the image store on its own, so there is no warning.

`--builder` beats `BUILDX_BUILDER`, which beats the selection:

```console runnable
$ BUILDX_BUILDER=hostnet docker buildx build --progress=plain . 2>&1 | grep "^#0"
#0 building with "hostnet" instance using docker-container driver
$ BUILDX_BUILDER=hostnet docker buildx build --builder default --progress=plain . 2>&1 | grep "^#0"
#0 building with "default" instance using docker driver
```

```diagram builder-choice
```

A name that does not exist fails everywhere:

```console runnable
$ docker buildx inspect nope
ERROR: no builder "nope" found
$ docker build --builder nope . 2>&1 | tail -2
ERROR: no builder "nope" found
$ docker buildx use nope
ERROR: failed to find instance "nope": open /home/learner/.docker/buildx/instances/nope: no such file or directory
```

The last error shows where `use` looked: the `instances/` folder.

```command
id: use-builder
question: Make the builder named `learnbuilder` the selected builder, for later `docker buildx build` commands.
accept:
  - docker buildx use learnbuilder
  - docker builder use learnbuilder
pattern: '^docker (buildx|builder) use learnbuilder$'
```

### Contexts and --global

Every Docker context brings its own `docker`-driver builder, named after the context:

```console runnable
$ docker context create other --docker host=unix:///var/run/docker.sock
other
Successfully created context "other"
$ docker buildx ls | cut -c1-80
NAME/NODE           DRIVER/ENDPOINT                   STATUS    BUILDKIT   PLATF
learnbuilder*       docker-container
 \_ learnbuilder0    \_ unix:///var/run/docker.sock   running   v0.32.2    linux
default             docker
 \_ default          \_ default                       running   v0.33.0    linux
other               docker
 \_ other            \_ other                         running   v0.33.0    linux
$ docker buildx rm other
failed to remove other: context builder cannot be removed, run `docker context rm other` to remove this context
ERROR: failed to remove one or more builders
```

A selection normally belongs to one endpoint, the `Key` in `current`. `docker buildx use --global` (help: "Builder persists context changes") makes it hold after `docker context use` too:

```console runnable
$ docker buildx use --global learnbuilder
$ cat ~/.docker/buildx/current | jq -c .
{"Key":"unix:///var/run/docker.sock","Name":"learnbuilder","Global":true}
$ docker context use other
Current context is now "other"
other
$ docker buildx inspect | head -2
Name:          learnbuilder
Driver:        docker-container
$ docker context use default
default
Current context is now "default"
$ docker context rm other
other
$ docker buildx use default
$ cat ~/.docker/buildx/current | jq -c .
{"Key":"unix:///var/run/docker.sock","Name":"","Global":false}
```

`docker buildx use default` writes an empty `Name`: back to the context's own builder.

The other flag, `--default` (help: "Set builder as default for current context"), also writes the choice to a file in `defaults/`, named after a hash of the endpoint:

```console runnable
$ ls ~/.docker/buildx/defaults
$ docker buildx use --default learnbuilder
$ ls ~/.docker/buildx/defaults; cat ~/.docker/buildx/defaults/* 2>/dev/null; echo; cat ~/.docker/buildx/current
13c4025c96f36e94b348
learnbuilder
{"Key":"unix:///var/run/docker.sock","Name":"learnbuilder","Global":false}
```

Buildx reads `current` first (from the source, `store/store.go`): a `Global` choice always wins, and a choice whose `Key` is the current endpoint comes next. Only when `current` belongs to another endpoint does it look in `defaults/` for this one. So `--default` is what brings a builder back after you switch to another context and return. Any `docker buildx use` without `--default` deletes that endpoint's file again.

## Getting results out of a container builder

The warning above is the key difference between the drivers. A `docker-container` builder has its own store inside its volume. The image it built exists only there:

```console runnable
$ docker images --format '{{.Repository}}:{{.Tag}}' | grep ^bb
bb:build
bb:load
```

`bb:buildx` and `bb:env`, built by `learnbuilder`, are missing. `bb:build` came from `default`, which writes straight into the image store. `bb:load` came from `learnbuilder` with `--load`:

```console runnable
$ docker buildx build --progress=plain --no-cache --load -t bb:loaded . 2>&1 | tail -12
#6 [2/2] COPY note.txt /note.txt
#6 DONE 0.0s

#7 importing to docker
#7 DONE 0.0s

#8 exporting to oci image format
#8 exporting layers 0.0s done
#8 exporting manifest sha256:b6dae5a3b3e098f894da2d91395d7f71cc704babb7526bbceee64a1b2776c9ab done
#8 exporting config sha256:4450ac1ff0d003257add0aeef6729fc2690d2176bee1a8017cfba84a7461f721 done
#8 sending tarball 0.1s done
#8 DONE 0.1s
```

`--load` is `--output type=docker`. BuildKit packs the image as a tar archive (`exporting to oci image format`) and streams it to Buildx (`sending tarball`), which hands it to the Engine as a `docker load` would (`importing to docker`). The two steps run at the same time, so their numbers can look out of order. The exporters lesson of this module has every output type.

`--push` sends the result to a registry instead. But from inside the container, `localhost` is the container:

```console runnable
$ docker buildx build --builder learnbuilder --platform linux/amd64,linux/arm64 -t localhost:5000/learn/multi:2 --push . 2>&1 | tail -3
 > exporting to image:
------
ERROR: failed to build: failed to solve: failed to push localhost:5000/learn/multi:2: failed to do request: Head "http://localhost:5000/v2/learn/multi/blobs/sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a": dial tcp [::1]:5000: connect: connection refused
```

- BuildKit used plain `http://` without being told: it treats `localhost` registries as insecure.
- `[::1]:5000` refused the connection, because the registry listens on the host's port 5000, not the BuildKit container's.
- The same push from `default` works, since that BuildKit runs in the daemon, on the host.

A builder created with `--driver-opt network=host` runs its container on the host's network, and the push works:

```console runnable
$ docker buildx create --name hostnet --driver-opt network=host --bootstrap 2>&1 | tail -1
hostnet
$ docker buildx build --builder hostnet --platform linux/amd64,linux/arm64 -t localhost:5000/learn/multi:2 --push . 2>&1 | grep -E "^#0|pushing" | head -3
#0 building with "hostnet" instance using docker-container driver
#10 pushing layers 0.0s done
#10 pushing manifest for localhost:5000/learn/multi:2@sha256:f70d8fdc1c26e8e790bc438651af2444dc8779a8e7012fe630dbf216efdb2242 0.1s done
```

`docker buildx inspect` shows the option on the node:

```console runnable
$ docker buildx inspect pushbuilder
Name:          pushbuilder
Driver:        docker-container
Last Activity: 2026-09-29 19:01:00 +0000 UTC

Nodes:
Name:                  pushbuilder0
Endpoint:              unix:///var/run/docker.sock
Driver Options:        network="host"
Status:                inactive
BuildKit daemon flags: --allow-insecure-entitlement=network.host
```

[[multi-platform-and-cache]] covers the other driver options.

```quiz
id: builder-store
question: You build with a `docker-container` builder and no output options. Where is the image?
options:
  - In the image store, as with any build
  - text: Only in the builder's cache, unless you add `--load` or `--push`
    correct: true
  - Pushed to Docker Hub
  - Nowhere, the build fails
explain: The builder runs outside the daemon, with a store of its own. Its results must be exported explicitly, and the build warns you.
```

```quiz
id: localhost-push
question: "`docker buildx build --builder learnbuilder --push -t localhost:5000/app .` fails with `dial tcp [::1]:5000: connect: connection refused`, but the registry is up on the host's port 5000. Why?"
options:
  - The registry needs TLS
  - text: "`learnbuilder` runs in its own container, where `localhost` is that container, not the host"
    correct: true
  - A `docker-container` builder cannot push
  - "`--push` needs `--load` too"
explain: "The push is made by BuildKit, from inside its container. Create the builder with `--driver-opt network=host`, or push from the `default` builder."
```

## Talking to a builder directly

Every command so far asked Buildx to build something. `dial-stdio` asks it for the connection instead, and hands that connection to you:

```console runnable
$ docker buildx dial-stdio --help

Usage:  docker buildx dial-stdio

Proxy current stdio streams to builder instance

Options:
      --builder string    Override the configured builder instance
  -D, --debug             Enable debug logging
      --platform string   Target platform: this is used for node selection
      --progress string   Set type of progress output ("auto", "plain",
                          "rawjson", "tty"). Use plain to show container
                          output (default "none")
```

It resolves the builder, dials it however that driver requires — a container, a Kubernetes pod, a remote address — and then copies bytes between that connection and its own standard input and output. What comes back is BuildKit's gRPC API, raw:

```console runnable
$ docker buildx dial-stdio < /dev/null | od -c | head -4
0000000  \0  \0   $ 004  \0  \0  \0  \0  \0  \0 005  \0 020  \0  \0  \0
0000020 003  \0  \0  \0 372  \0 006  \0 020 001   @  \0 001  \0  \0 020
0000040  \0  \0 004  \0 020  \0  \0  \0  \t  \0  \0  \0 001
0000055
```

Forty-five bytes, and they are not noise. gRPC is HTTP/2, and an HTTP/2 connection opens with a SETTINGS frame: nine bytes of header, then the payload. `\0 \0 $` is the length, `0x24`, thirty-six; `004` is the frame type, SETTINGS; then four bytes of flags and stream id, all zero. Thirty-six bytes is six settings of six bytes each. Closing stdin ended it, so this is the whole of what a client gets before it says anything — which is also why `dial-stdio` is useless from a terminal and exactly right as the transport under a program.

`--progress plain` puts the dialling itself on stderr, where it does not corrupt the stream:

```console runnable
$ docker buildx dial-stdio --progress plain < /dev/null > /dev/null
#0 builder: default

#1 Proxying to builder
#1 Dialing builder done
#1 DONE 0.0s
```

The default is `none` for the obvious reason: anything on stdout that is not the connection would break whatever is reading it.

`--platform` picks among a builder's nodes rather than demanding a platform:

```console runnable
$ docker buildx dial-stdio --platform linux/s390x < /dev/null > /dev/null
$ echo $?
0
```

That succeeds here, and it is worth knowing why it is not evidence of much: `docker buildx ls` lists `linux/s390x` among the default builder's platforms, through emulation. The flag selects a node from the ones the builder has; with one node, it always selects that node.

A builder that does not exist is the one failure it reports plainly:

```console runnable
$ docker buildx dial-stdio --builder nosuchbuilder < /dev/null > /dev/null
ERROR: no builder "nosuchbuilder" found
$ echo $?
1
```

Nothing on stdout, the message on stderr, and a non-zero status — the three things a program wrapping this needs. Measure that status without a pipe, incidentally: `dial-stdio … | head` reports `head`'s success and tells you nothing about the dial.

You would use this to drive BuildKit from your own code with the Go client, or to put a builder at the far end of a transport Buildx does not know about, such as a tunnel you have already opened. `docker system dial-stdio`, in the plugins module, is the same idea aimed at the Engine API rather than at BuildKit.

## Stopping and removing builders

`docker buildx stop` stops the container and keeps everything. The next build starts it again:

```console runnable
$ docker buildx stop learnbuilder
$ docker buildx ls | head -3
NAME/NODE           DRIVER/ENDPOINT                   STATUS    BUILDKIT   PLATFORMS
learnbuilder*       docker-container
 \_ learnbuilder0    \_ unix:///var/run/docker.sock   stopped
$ docker ps -a --filter name=buildx_buildkit --format '{{.Names}} {{.Status}}'
buildx_buildkit_learnbuilder0 Exited (1) Less than a second ago
$ docker buildx build --progress=plain -t bb:again . 2>&1 | grep -E "^#0|booting|^#1 "
#0 building with "learnbuilder" instance using docker-container driver
#1 [internal] booting buildkit
#1 starting container buildx_buildkit_learnbuilder0
#1 starting container buildx_buildkit_learnbuilder0 0.4s done
#1 DONE 0.4s
```

This time the boot step says `starting container`, not `pulling image` and `creating container`.

`docker buildx rm` removes a builder: the container, its state volume and its file in `instances/`. The docs add: "If you remove your currently selected builder, the default `docker` builder is automatically selected. You can't remove the default builder."

```console runnable
$ docker buildx rm elastic_shockley
elastic_shockley removed
$ docker buildx create --name second --use
second
$ docker buildx rm
 removed
$ cat ~/.docker/buildx/current | jq -c .
{"Key":"unix:///var/run/docker.sock","Name":"second","Global":false}
$ docker buildx ls | cut -c1-60
NAME/NODE           DRIVER/ENDPOINT                   STATUS
learnbuilder        docker-container
 \_ learnbuilder0    \_ unix:///var/run/docker.sock   runnin
default*            docker
 \_ default          \_ default                       runnin
$ docker buildx rm default
failed to remove default: context builder cannot be removed, run `docker context rm default` to remove this context
ERROR: failed to remove one or more builders
```

- `--use` on `create` selects the new builder at once.
- `docker buildx rm` with no name removes the **selected** builder. It prints ` removed` with an empty name, because it removes "the current one" rather than a name you gave.
- `current` still names `second`, but that builder no longer exists, so Buildx falls back to the context's builder: `default*`.
- `default` is the context's builder, and only `docker context rm` removes a context.

The other `rm` options:

| Option | Does |
| --- | --- |
| `--keep-state` | keeps the `…_state` volume, so a builder created again under the same name starts with the old cache |
| `--keep-daemon` | keeps the BuildKit container running and only forgets the builder |
| `--all-inactive` | removes every builder that is not running; add `--force` (`-f`) to skip the question |

```console runnable
$ docker buildx du --builder learnbuilder | tail -2
Reclaimable:	13.36MB
Total:		13.36MB
$ docker buildx rm --keep-state learnbuilder
learnbuilder removed
$ docker volume ls
DRIVER    VOLUME NAME
local     buildx_buildkit_learnbuilder0_state
$ docker buildx create --name learnbuilder --bootstrap 2>&1 | tail -2
#1 DONE 2.9s
learnbuilder
$ docker buildx du --builder learnbuilder | tail -2
Reclaimable:	13.36MB
Total:		13.36MB
$ docker buildx create --name idle1
idle1
$ docker buildx rm --all-inactive --force
idle1 removed
```

The recreated `learnbuilder` found its 13.36 MB of cache in the kept volume. `--all-inactive` removed only `idle1`, which had never started. [[multi-platform-and-cache]] follows a builder's cache further, with `du` and `prune`.

Delete a builder with `docker buildx rm`, not by removing its container: Buildx would keep the file in `instances/`, and the next build would create the container again.

## One image, several platforms

[[images-and-registries]] showed that one tag can hold builds for several CPU architectures (from the docs):

> Multi-platform images have a different structure than single-platform images. Single-platform images contain a single manifest that points to a single configuration and a single set of layers. Multi-platform images contain a manifest list, pointing to multiple manifests, each of which points to a different configuration and set of layers.

Storing such an image locally needs the containerd image store (from the docs): "Docker Desktop and Docker Engine 29.0+ use the containerd image store by default, which supports multi-platform images out of the box." With it, the `default` builder builds several platforms and keeps them all. This Engine uses it: its storage driver is `overlayfs`, the containerd snapshotter, where the classic store would say `overlay2`.

```console runnable
$ docker info --format '{{.Driver}} {{.Architecture}}'
overlayfs aarch64
$ docker build --platform linux/amd64,linux/arm64 -t bb:multi . 2>&1 | tail -4
#10 naming to docker.io/library/bb:multi
#10 naming to docker.io/library/bb:multi done
#10 unpacking to docker.io/library/bb:multi 0.0s done
#10 DONE 0.6s
$ docker image ls --tree bb:multi
IMAGE                ID             DISK USAGE   CONTENT SIZE   EXTRA
bb:multi             47b5026f4b6d       17.1MB         7.92MB
├─ linux/amd64       4eb4d12d01b0       3.79MB         3.79MB
└─ linux/arm64       65e17d954e60       13.3MB         4.12MB

```

- `--platform` takes a comma-separated list. BuildKit runs the Dockerfile once per platform, each time with that platform's `alpine:3.22`.
- `--tree` shows the index and one line per platform manifest. CONTENT SIZE is the compressed layers, DISK USAGE adds the unpacked copy. Only `linux/arm64`, this machine's platform, was unpacked, so only it is bigger on disk.

`docker run` picks the variant for the host. `--platform` picks another, which runs only under emulation (Docker Desktop provides it):

```console runnable
$ docker run --rm bb:multi
multi
$ docker run --rm --platform linux/amd64 --entrypoint uname bb:multi -m
x86_64
$ docker run --rm --entrypoint uname bb:multi -m
aarch64
```

With a registry running on port 5000, `--push` sends the whole index:

```console runnable
$ docker buildx build --platform linux/amd64,linux/arm64 -t localhost:5000/learn/multi:1 --push . 2>&1 | grep -E "^#0|pushing|DONE [0-9.]+s$" | tail -6
#7 DONE 0.1s
#10 pushing layers
#10 pushing layers 0.2s done
#10 pushing manifest for localhost:5000/learn/multi:1@sha256:a419f2ed617d62c7607278b9ef7bf8e6e9bdf45cfa10e7d41095cbe06b78bf60
#10 pushing manifest for localhost:5000/learn/multi:1@sha256:a419f2ed617d62c7607278b9ef7bf8e6e9bdf45cfa10e7d41095cbe06b78bf60 0.1s done
#10 DONE 0.6s
$ docker buildx imagetools inspect localhost:5000/learn/multi:1
Name:      localhost:5000/learn/multi:1
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:a419f2ed617d62c7607278b9ef7bf8e6e9bdf45cfa10e7d41095cbe06b78bf60

Manifests:
  Name:        localhost:5000/learn/multi:1@sha256:4eb4d12d01b0832b7869191fd8196aad75d9e4142569894d811851588691cb0c
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64

  Name:        localhost:5000/learn/multi:1@sha256:65e17d954e6045a2ba1c42eee39613463fa46c8271bef53212088661526e0636
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64

  Name:        localhost:5000/learn/multi:1@sha256:e6da4359f461e962dd56a416a296c237bf2d02b0b31a190187c27128063c6fde
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.type:   attestation-manifest
    vnd.docker.reference.digest: sha256:4eb4d12d01b0832b7869191fd8196aad75d9e4142569894d811851588691cb0c

  Name:        localhost:5000/learn/multi:1@sha256:e010e933c299ac53ea4ab5672ebe40e80282af4c1196a12f185d745ec03ae496
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    unknown/unknown
  Annotations:
    vnd.docker.reference.digest: sha256:65e17d954e6045a2ba1c42eee39613463fa46c8271bef53212088661526e0636
    vnd.docker.reference.type:   attestation-manifest
```

- `imagetools inspect` reads the registry, not the image store. `MediaType` and `Digest` at the top are the index, the digest the push printed.
- The first two manifests are the images, with the same IDs `--tree` showed (`4eb4d12d01b0`, `65e17d954e60`): the same build, pushed.
- The two `unknown/unknown` entries are **attestation manifests**, provenance about how each image was built. `vnd.docker.reference.digest` names the image each one describes. `docker run` ignores them. The supply-chain module reads them.

A `docker-container` builder builds several platforms just as well, and with the containerd image store `--load` keeps them all:

```console runnable
$ docker buildx build --builder learnbuilder --platform linux/amd64,linux/arm64 --load -t bb:multiload . 2>&1 | tail -3

#11 importing to docker
#11 DONE 0.0s
$ docker image ls --tree bb:multiload
IMAGE                ID             DISK USAGE   CONTENT SIZE   EXTRA
bb:multiload         adf95d06dd4f       26.1MB         7.92MB
├─ linux/amd64       15e5823c2d0c       12.8MB         3.79MB
└─ linux/arm64       aa144c970855       13.3MB         4.12MB
```

With the classic store, only a `docker-container` builder can build several platforms, and only `--push` keeps the result (from the docs): "the resulting images aren't loaded into your Docker Engine image store. You can push them to a container registry directly".

Two things to know about the Dockerfile:

- Steps that only **copy files** work for any platform. Steps that **run programs** (`RUN`) need a builder node of that architecture or **emulation** through QEMU. Without it, an arm64 `RUN` on an amd64 machine fails with `exec format error`. The docs: "official BuildKit releases bundle QEMU user-mode emulators, so in most cases you don't need to install QEMU manually", and Docker Desktop includes emulation for the `default` builder. On other Linux hosts, the `tonistiigi/binfmt` image registers QEMU for the `default` builder. [[multi-platform-and-cache]] looks at both, and at builders with one native node per architecture.
- Emulated builds are slow (from the docs): "Emulation with QEMU can be much slower than native builds, especially for compute-heavy tasks like compilation and compression or decompression." Languages that cross-compile, like Go and Rust, can build every platform natively by reading `TARGETARCH`, which the multi-stage lesson of this module covers.

```quiz
id: multi-run
question: An amd64 Linux host without emulation builds `--platform linux/amd64,linux/arm64`. Which Dockerfile can succeed?
options:
  - text: "`FROM alpine:3.22` and `COPY app.sh /`"
    correct: true
  - "`FROM alpine:3.22` and `RUN apk add curl`"
  - Any Dockerfile, BuildKit converts the binaries
  - None, multi-platform builds need Docker Desktop
explain: Copying files needs no CPU emulation. Running arm64 programs does.
```

```quiz
id: which-builder
question: "`learnbuilder` is selected with `docker buildx use`. Which of these builds with `default`?"
options:
  - "`docker buildx build .`"
  - "`docker compose build`"
  - text: "`docker build .`"
    correct: true
  - "`docker buildx bake`"
explain: "The Docker CLI forwards `docker build`, `docker image build`, `docker builder` and `docker bake` to Buildx with `BUILDX_BUILDER` set to the current context, unless you pass `--builder` or set the variable yourself. `docker buildx …` and Compose read the selection."
```

```mistakes
- **Forgetting `--load` with a container builder**, then looking for the image in `docker images`.
- **Leaving a test builder selected.** Later `docker buildx build` and `docker compose build` commands silently use it. Check the `*` in `docker buildx ls`.
- **Expecting `docker build` to follow `docker buildx use`.** It keeps using the context's builder; pass `--builder`, or build with `docker buildx build`.
- **Running `docker builder prune` to empty a container builder's cache.** `docker builder …` works on `default`. Use `docker buildx prune --builder NAME`.
- **Pushing to `localhost:5000` from a `docker-container` builder.** `localhost` is the BuildKit container. Use `--driver-opt network=host`.
- **Expecting `RUN` steps to work for other architectures without emulation.**
- **Deleting the `buildx_buildkit_…` container by hand.** Use `docker buildx rm`, so Buildx forgets the builder too.
```

## Practice

```task
id: learnbuilder
title: Create a second builder
goal: |
  Create a builder named `learnbuilder` that uses the `docker-container` driver, and start it right away. Leave `default` as the active builder.
hints:
  - "`docker buildx create --name learnbuilder --driver docker-container --bootstrap`"
  - Without `--use`, the new builder is not selected.
setup: docker buildx rm learnbuilder >/dev/null 2>&1; docker buildx use default; true
checks:
  - name: learnbuilder uses the docker-container driver
    run: docker buildx inspect learnbuilder | awk '/^Driver:/{print $2; exit}'
    expect: docker-container
  - name: Its BuildKit container is running
    run: docker ps --filter name=buildx_buildkit_learnbuilder0 --format '{{.State}}'
    expect: running
  - name: default is still the active builder
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: default
solution: |
  docker buildx rm learnbuilder 2>/dev/null
  docker buildx create --name learnbuilder --driver docker-container --bootstrap
  docker buildx ls
```

```task
id: loadbuild
title: Load an image from a selected builder
goal: |
  Create a `docker-container` builder named `learnbuilder` and make it the **selected** builder. Then build `~/lab/m05/load` (the Dockerfile is there) **with `learnbuilder`** and get the result into the image store as `loaded:1`. Leave `learnbuilder` selected.
hints:
  - "`docker buildx create --name learnbuilder --use`"
  - "`docker build` would use `default` whatever is selected. `docker buildx build` follows the selection."
  - "A container builder keeps the image to itself unless you add `--load`."
setup: |
  docker buildx rm learnbuilder >/dev/null 2>&1; docker buildx use default
  docker rmi loaded:1 >/dev/null 2>&1
  mkdir -p /home/learner/lab/m05/load && cd /home/learner/lab/m05/load
  printf 'loaded by a container builder\n' > note.txt
  printf 'FROM alpine:3.22\nCOPY note.txt /note.txt\nCMD ["cat", "/note.txt"]\n' > Dockerfile
  true
checks:
  - name: learnbuilder is the selected builder
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: learnbuilder
  - name: learnbuilder uses the docker-container driver
    run: docker buildx inspect learnbuilder | awk '/^Driver:/{print $2; exit}'
    expect: docker-container
  - name: loaded:1 is in the image store and prints its note
    run: docker run --rm loaded:1
    expect: loaded by a container builder
  - name: learnbuilder built it
    run: docker buildx history ls --builder learnbuilder --format '{{.Name}} {{.Status}}' | grep -c '^load Completed$'
    expect: "1"
solution: |
  docker buildx create --name learnbuilder --use
  cd /home/learner/lab/m05/load
  docker buildx build --load -t loaded:1 .
  cd ~
  docker buildx ls
```

```task
id: multi-platform
title: Push a multi-platform image
goal: |
  Start `registry:3` as `registry` on port 5000 if it is not running. In `~/lab/m05/multi`, create `note.txt` containing `multi`, and a Dockerfile based on `alpine:3.22` that copies it to `/note.txt` and prints it by default. Build it for **linux/amd64 and linux/arm64** in one command and push it as `localhost:5000/learn/multi:1`.
hints:
  - "`--platform linux/amd64,linux/arm64` and `--push`."
  - The Dockerfile only copies files, so no emulation is needed.
  - "Build with the `default` builder: a `docker-container` builder's `localhost` is its own container."
setup: docker buildx use default; docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; docker start registry >/dev/null; sleep 1
checks:
  - name: The registry has an index with amd64 and arm64
    run: |
      curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/multi/manifests/1 | jq -r '.manifests[] | select(.platform.os == "linux") | .platform.os + "/" + .platform.architecture' | sort | tr '\n' ' '
    expect: linux/amd64 linux/arm64
  - name: The native image prints multi
    run: docker run --rm localhost:5000/learn/multi:1
    expect: multi
solution: |
  mkdir -p /home/learner/lab/m05/multi && cd /home/learner/lab/m05/multi
  echo multi > note.txt
  printf 'FROM alpine:3.22\nCOPY note.txt /note.txt\nCMD ["cat", "/note.txt"]\n' > Dockerfile
  docker buildx build --builder default --platform linux/amd64,linux/arm64 -t localhost:5000/learn/multi:1 --push .
  cd ~
```

```task
id: hostpush
title: Push from a container builder
goal: |
  Start `registry:3` as `registry` on port 5000 if it is not running. Create a `docker-container` builder named `pushbuilder` that can reach the registry at `localhost:5000`, and use it to build `~/lab/m05/push` (the Dockerfile is there) and push it as `localhost:5000/learn/hostpush:1`. Leave `default` as the selected builder.
hints:
  - "A plain container builder fails with `dial tcp [::1]:5000: connect: connection refused`."
  - "`--driver-opt network=host` puts the BuildKit container on the host's network."
  - "`docker buildx build --builder pushbuilder --push -t …`"
setup: |
  docker buildx rm pushbuilder >/dev/null 2>&1; docker buildx use default
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; docker start registry >/dev/null; sleep 1
  mkdir -p /home/learner/lab/m05/push && cd /home/learner/lab/m05/push
  printf 'pushed by pushbuilder\n' > note.txt
  printf 'FROM alpine:3.22\nCOPY note.txt /note.txt\nCMD ["cat", "/note.txt"]\n' > Dockerfile
  true
checks:
  - name: pushbuilder is a docker-container builder on the host network
    run: |
      docker buildx inspect pushbuilder | awk -F': *' '/^Driver:/{d=$2} /^Driver Options:/{o=$2} END{print d, o}'
    expect: docker-container network="host"
  - name: The registry has learn/hostpush:1
    run: |
      curl -s -o /dev/null -w '%{http_code}' -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/hostpush/manifests/1
    expect: "200"
  - name: pushbuilder built it
    run: docker buildx history ls --builder pushbuilder --format '{{.Name}} {{.Status}}' | grep -c '^push Completed$'
    expect: "1"
  - name: default is still the selected builder
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: default
  - name: The pushed image prints its note
    run: docker run --rm --pull always localhost:5000/learn/hostpush:1
    expect: pushed by pushbuilder
solution: |
  docker buildx create --name pushbuilder --driver-opt network=host
  cd /home/learner/lab/m05/push
  docker buildx build --builder pushbuilder -t localhost:5000/learn/hostpush:1 --push .
  cd ~
```
