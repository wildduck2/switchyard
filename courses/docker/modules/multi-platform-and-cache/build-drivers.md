---
id: build-drivers
title: Build drivers
summary: "A builder's driver decides where BuildKit runs: inside the Docker daemon, in a container, in a BuildKit daemon of your own, or in Kubernetes pods. Learn what the default `docker` driver cannot do, and how to set up the others: the BuildKit image, memory, network and loading of a `docker-container` builder, a `buildkitd.toml` with a registry mirror, a builder's life from creation to removal, and the `remote` and `kubernetes` drivers."
minutes: 32
objectives:
  - Tell what the `docker` driver cannot do, and pick the driver a job needs
  - Create a `docker-container` builder with the BuildKit image, memory, network and loading you choose
  - Configure BuildKit with a `buildkitd.toml`, such as a registry mirror, and check that it is used
  - Start, stop, measure, prune and remove a builder, and keep its cache across a removal
  - Connect to a BuildKit daemon of your own with the `remote` driver, and know what `kubernetes` needs
sources:
  - title: Build drivers
    url: https://docs.docker.com/build/builders/drivers/
  - title: Docker container driver
    url: https://docs.docker.com/build/builders/drivers/docker-container/
  - title: Remote driver
    url: https://docs.docker.com/build/builders/drivers/remote/
  - title: Kubernetes driver
    url: https://docs.docker.com/build/builders/drivers/kubernetes/
  - title: BuildKit configuration
    url: https://docs.docker.com/build/buildkit/configure/
resources:
  - title: "buildkitd.toml reference"
    url: https://github.com/moby/buildkit/blob/master/docs/buildkitd.toml.md
    kind: reference
    note: "Every setting of the BuildKit daemon: registries and mirrors, workers, garbage collection and the network."
  - title: "docker buildx create"
    url: https://docs.docker.com/reference/cli/docker/buildx/create/
    kind: reference
    note: "Every flag for creating a builder, and the link to each driver's `--driver-opt` list."
  - title: "Manage builders"
    url: https://docs.docker.com/build/builders/manage/
    kind: docs
    note: "Creating, listing, switching and removing builders, from the command line and in Docker Desktop."
---

## Four drivers

[[buildkit-builds]] showed that a builder is one BuildKit instance. Its **driver** decides where that instance runs:

```diagram build-drivers
```

The `default` builder uses the `docker` driver, and for everyday builds it is the right one: there is nothing to create, and every result lands in `docker images`. What it cannot change is BuildKit itself:

| | `docker` | `docker-container` | `remote` | `kubernetes` |
| --- | --- | --- | --- | --- |
| BuildKit version | the Engine's | any `moby/buildkit` image | the one you run | any `moby/buildkit` image |
| `buildkitd.toml` | no | yes | yours | yes |
| Result in `docker images` | always | with `--load` | with `--load` | with `--load` |
| Cache backends | inline, local, registry, gha | all of them, s3 and azblob too | all | all |
| More than one instance | no | as many as you like | per daemon | per cluster |
| Its own cache | shared with the Engine | its own volume | the daemon's | the pods' |

### What the `docker` driver can still do

The `docker` driver's local, registry and gha cache need the containerd image store, which Engine 29 uses by default - and with that store it does more than the driver used to. Both of these work on the default builder:

```console runnable
$ docker info -f '{{json .DriverStatus}}'
[["driver-type","io.containerd.snapshotter.v1"]]
$ docker buildx build --platform linux/amd64,linux/arm64 -t drv:multi .
$ echo $?
0
$ docker image ls --tree drv:multi
IMAGE                ID             DISK USAGE   CONTENT SIZE   EXTRA
drv:multi            4ec085317124       17.2MB         7.92MB
├─ linux/amd64       87e15811f569       3.79MB         3.79MB
└─ linux/arm64       887d016b0d92       13.4MB         4.13MB
$ docker buildx build -t 127.0.0.1:5000/drv:1 --push --metadata-file md.json .
$ jq -r '.["containerimage.digest"]' md.json
sha256:3433ff456ae7a3dbc333b969dcefaee3cb135fb46c6bd766573b8b1c494bee79
```

A multi-platform build and a push whose digest comes back in the metadata, both from the driver with nothing created. On the graph-driver image store neither works, and that is where the advice to reach for `docker-container` for multi-platform comes from. Check which store you have before believing a tutorial about it.

What the driver cannot do is anything that needs a different BuildKit or a second instance of this one:

```console runnable
$ docker buildx build --cache-to type=s3,region=us-east-1,bucket=learn -t app .
ERROR: failed to build: failed to solve: unknown cache exporter: "s3"
$ docker buildx build --cache-to type=azblob,account_url=…,name=c -t app .
ERROR: failed to build: failed to solve: unknown cache exporter: "azblob"
$ docker buildx create --name second --driver docker
ERROR: additional instances of driver "docker" cannot be created
```

`s3` and `azblob` are compiled into BuildKit, not into the Engine's copy of it, and no image store changes that. For those, and for a pinned BuildKit version, a `buildkitd.toml` or a cache of its own, create a builder with another driver and pick it per build with `--builder`.

```quiz
id: which-driver
question: 'A CI job must export its build cache to an S3 bucket, and the default builder fails with `unknown cache exporter: "s3"`. What fixes it?'
options:
  - Switch the Engine to the containerd image store
  - text: Create a `docker-container` builder and build with `--builder`
    correct: true
  - Add `--load` to the build
  - Upgrade Docker Engine to a newer BuildKit
explain: The `docker` driver has no s3 or azblob exporter, with either image store and in any version. A `docker-container` builder runs a full BuildKit that has them.
```

## A docker-container builder, set up your way

`docker buildx create` takes the driver's settings as `--driver-opt KEY=VALUE`, one per flag or comma-separated:

```sh runnable
docker buildx create --name small --driver docker-container \
  --driver-opt image=moby/buildkit:v0.33.0 \
  --driver-opt memory=1g \
  --driver-opt default-load=true \
  --bootstrap
```

| Option | What it does |
| --- | --- |
| `image=moby/buildkit:v0.33.0` | pins the BuildKit version, instead of `moby/buildkit:buildx-stable-1` |
| `memory=1g`, `cpu-quota=50000` | limits the BuildKit container, like the same `docker run` flags |
| `default-load=true` | loads every result into `docker images`, as if each build had `--load` |
| `network=host` | runs BuildKit on the host's network, so `localhost` and host names mean the same as on the host |

`docker buildx inspect` shows the options, and the container shows their effect:

```console runnable
$ docker buildx inspect small
Name:          small
Driver:        docker-container
Last Activity: 2026-09-28 09:33:40 +0000 UTC

Nodes:
Name:                  small0
Endpoint:              unix:///var/run/docker.sock
Driver Options:        default-load="true" image="moby/buildkit:v0.33.0" memory="1g"
Status:                running
BuildKit daemon flags: --allow-insecure-entitlement=network.host
BuildKit version:      v0.33.0
Platforms:             linux/arm64, linux/amd64, linux/amd64/v2, linux/riscv64, linux/ppc64le, linux/s390x, linux/386, linux/arm/v7, linux/arm/v6
$ docker inspect buildx_buildkit_small0 -f '{{.Config.Image}} {{.HostConfig.Memory}}'
moby/buildkit:v0.33.0 1073741824
```

Those last two are worth seeing from the other side. A second builder, created with the loading and the limit but no pinned image:

```console runnable
$ docker buildx create --name dl --driver docker-container \
    --driver-opt default-load=true --driver-opt memory=1g --bootstrap
$ docker buildx inspect dl | grep -E 'Driver Options|Status|BuildKit version'
Driver Options:        default-load="true" memory="1g"
Status:                running
BuildKit version:      v0.33.1
$ docker inspect buildx_buildkit_dl0 -f '{{.Config.Image}} {{.HostConfig.Memory}} {{.HostConfig.Privileged}}'
moby/buildkit:buildx-stable-1 1073741824 true
```

Three things in that output:

- **`buildx-stable-1` resolved to `v0.33.1`.** Without `image=` you get whatever that tag points at the day the builder is created, and the tag moves. A pipeline that must not have BuildKit change under it pins `image=`.
- **`memory=1g` is a cgroup**, not a smaller machine. BuildKit still reads the host's `MemTotal`, and is killed if it crosses the limit:

  ```console runnable
  $ docker exec buildx_buildkit_dl0 sh -c 'grep MemTotal /proc/meminfo; cat /sys/fs/cgroup/memory.max'
  MemTotal:        2019912 kB
  1073741824
  ```

- **`Privileged: true`.** Every `docker-container` builder runs privileged, because BuildKit mounts and unmounts as it builds. Creating one is giving that container root on the host, which is why who may run `docker buildx create` matters as much as who may run `docker run` ([[engine-hardening]]).

### Where the result goes

The `docker-container` driver builds into its own cache and nowhere else, and says so:

```console runnable
$ docker buildx build --builder small -t app:1 .
WARNING: No output specified with docker-container driver. Build result will only remain in the build cache. To push result image into registry use --push or to load image into docker use --load
$ docker image ls -q app:1
$ docker buildx build --builder small --load -t app:1 .
$ docker image ls -q app:1
267e230b39cc
```

Exit `0` both times - a build with no output is not an error, which is what makes that warning easy to miss in a CI log. The `dl` builder above, with `default-load=true`, needs neither the flag nor the warning: the same build prints no warning at all and the tag is in `docker images` afterwards.

One caution when comparing builders: the same `Dockerfile`, loaded from a container builder and built on the default builder, does **not** give the same image ID, because an unpinned build records its own timestamps ([[buildkit-builds]]):

Here `s:fromc` was loaded from the container builder and `s:fromd` built on the default one, from the same directory, seconds apart:

```console runnable
$ docker image inspect s:fromc -f '{{.Id}} {{index .RootFS.Layers 1}}'
sha256:085c39863720… sha256:4d5a786d7e7d…
$ docker image inspect s:fromd -f '{{.Id}} {{index .RootFS.Layers 1}}'
sha256:d62534523379… sha256:5add13ecad49…
```

Three layers each, four history rows each, different digests. Compare builders by what they can do, not by the digests they produce.

Options are fixed when the builder is created. Creating it again under the same name fails, so to change one, remove the builder and create it anew:

```console runnable
$ docker buildx create --name small --driver docker-container --driver-opt memory=2g
ERROR: existing instance for "small" but no append mode, specify the node name to make changes for existing instances
```

## Each builder keeps its own cache

This is the cost of a second builder, and the reason not to create one per build. The same context, never built before, through three builders:

```console runnable
$ docker buildx build --builder bk2 -t s:1 .      # 7s, no CACHED steps
$ docker buildx build --builder bk2 -t s:1 .      # 1s, 2 CACHED
$ docker buildx build -t s:2 .                    # 4s, no CACHED  ← the default builder
$ docker buildx build -t s:2 .                    # 0s, 2 CACHED
$ docker buildx build --builder bk3 -t s:3 .      # 8s, no CACHED  ← a second container builder
```

| Run | Builder | Time | `CACHED` steps |
| --- | --- | --- | --- |
| 1 | `bk2`, new | 7s | 0 |
| 2 | `bk2` again | 1s | 2 |
| 3 | default, after `bk2` built it | 4s | **0** |
| 4 | default again | 0s | 2 |
| 5 | `bk3`, new | 8s | **0** |

Nothing crosses. Run 3 is the one to notice: `bk2` had just built those exact layers and the default builder still started from nothing. Each holds its own copy:

```console runnable
$ docker buildx du --builder bk2 | tail -1
Total:		13.36MB
$ docker buildx du --builder bk3 | tail -1
Total:		13.36MB
$ docker buildx du | tail -1
Total:		8.342MB
```

And a prune reaches exactly one of them:

```console runnable
$ docker buildx prune --builder bk2 -af
Total:	13.36MB
$ docker buildx du --builder bk2 | tail -1
Total:		0B
$ docker buildx du --builder bk3 | tail -1
Total:		13.36MB
```

So `docker buildx prune -af` is not "empty the build cache" - it empties **the current builder's**. To reclaim everything, loop over `docker buildx ls`. The way to make builders share work is not a shared volume but a registry cache, `--cache-to type=registry`, which the next lesson covers.

`du --verbose` says what each record is, which is how you tell a context upload from a layer:

```console runnable
$ docker buildx du --builder bk2 --verbose | head -10
ID:           yzfc2snfmrefx31u02d8jyw82
Created at:   2026-10-08 15:51:21.50986418 +0000 UTC
Mutable:      true
Reclaimable:  true
Shared:       false
Size:         4.096kB
Description:  local source for context
Usage count:  4
Last used:    Less than a second ago
Type:         source.local
```

`Type` distinguishes `source.local` (the context sent from the client), `regular` (a layer BuildKit produced) and `frontend`; `Shared: true` means another record references the same blob, so removing this one reclaims nothing.

## Configuring BuildKit

Driver options set up the container. BuildKit's own settings live in a **`buildkitd.toml`**, given with `--buildkitd-config` at creation. The file most teams need names a registry mirror, because a `docker-container` builder does not read the daemon's `daemon.json` and so ignores the mirror that [[engine-administration]] sets up there:

```toml
[registry."docker.io"]
  mirrors = ["mirror:5000"]

[registry."mirror:5000"]
  http = true
```

```sh runnable
docker buildx create --name fast --driver docker-container \
  --driver-opt network=host \
  --buildkitd-config buildkitd.toml --bootstrap
```

Buildx copies the file into the builder. `docker buildx inspect` prints the copy at the end:

```console runnable
$ docker buildx inspect fast | sed -n '/^File#/,$p'
File#buildkitd.toml:
 > [registry]
 > [registry.'docker.io']
 > mirrors = ['mirror:5000']
 > 
 > [registry.'mirror:5000']
 > http = true
 > 
```

A copy means that editing the file later changes nothing: remove the builder and create it again.

A mirror that does not work **never fails the build**. BuildKit logs the error, tries the next host, which is Docker Hub itself, and the build succeeds as before, only without the mirror. The builder's log is the only place that shows it. Without `http = true`, BuildKit speaks HTTPS to a plain-HTTP mirror:

```console runnable
$ docker logs buildx_buildkit_nohttp0 2>&1 | grep -o 'trying next host.*HTTPS client'
trying next host" error="failed to do request: Head \"https://mirror:5000/v2/library/busybox/manifests/1.36?ns=docker.io\": http: server gave HTTP response to HTTPS client
```

And without `network=host`, the BuildKit container asks a public DNS server for a name only the host knows:

```console runnable
$ docker logs buildx_buildkit_nohost0 2>&1 | grep -o 'trying next host.*no such host'
trying next host" error="failed to do request: Head \"http://mirror:5000/v2/library/busybox/manifests/1.36?ns=docker.io\": dial tcp: lookup mirror on 8.8.8.8:53: no such host
```

```quiz
id: silent-mirror
question: A builder was created with a `buildkitd.toml` naming a mirror, and builds still succeed. How do you know the mirror is used?
options:
  - Builds would fail if it were not
  - "`docker buildx inspect` shows the file"
  - text: The builder's log has no `trying next host` errors for the mirror
    correct: true
  - "`docker info` lists it under Registry Mirrors"
explain: A mirror that cannot be reached is skipped in silence. Inspect only proves the file was copied, and `docker info` shows the daemon's mirrors, which this builder does not use.
```

## A builder's life

A `docker-container` builder moves through three states, and `docker buildx ls` shows which:

```console runnable
$ docker buildx create --name idle --driver docker-container
idle
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT                   STATUS     BUILDKIT   PLATFORMS
idle          docker-container
 \_ idle0      \_ unix:///var/run/docker.sock   inactive
default*      docker
 \_ default    \_ default                       running    v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

- **inactive**: created, but nothing runs yet. There is no container at all - `docker ps -a` has no `buildx_buildkit_idle0` - and anything that needs BuildKit fails:

  ```console runnable
  $ docker buildx du --builder idle
  ERROR: driver not running
  $ echo $?
  1
  ```

  The first build, `docker buildx inspect --bootstrap idle`, or `--bootstrap` at creation pulls the image and starts the container.
- **running**: the container `buildx_buildkit_idle0` is up, and `docker buildx ls` says `running`.
- **stopped**: after `docker buildx stop idle`, where `ls` says `stopped` and `docker inspect buildx_buildkit_idle0 -f '{{.State.Status}}'` says `exited`. The next build starts it again, with its cache intact:

  ```console runnable
  $ docker buildx stop idle
  $ docker buildx build --builder idle -t app:1 .
  $ docker inspect buildx_buildkit_idle0 -f '{{.State.Status}}'
  running
  $ docker buildx du --builder idle | tail -1
  Total:		13.38MB
  ```

  A stop is not a loss: the cache is in the volume, not in the container.

The builder's cache lives in a volume named after the node, `buildx_buildkit_idle0_state`. Manage it per builder:

| Command | Does |
| --- | --- |
| `docker buildx du --builder idle` | lists the cache records and their size |
| `docker buildx prune --builder idle -af` | empties the cache |
| `docker buildx rm idle` | removes the container and the volume, and forgets the builder |
| `docker buildx rm --keep-state idle` | keeps the volume, so a builder created again under that name starts with a warm cache |

```console runnable
$ docker buildx du --builder lab | tail -1
Total:		6.168MB
$ docker buildx rm --keep-state lab
lab removed
$ docker buildx create --name lab --driver docker-container --bootstrap >/dev/null 2>&1
$ docker buildx du --builder lab | tail -1
Total:		6.168MB
```

What `--keep-state` keeps is the volume, and only the volume. Measured around a removal, on a builder holding 13.38MB:

| After | `buildx ls` lists it | container | `…_state` volume | `du` once recreated |
| --- | --- | --- | --- | --- |
| `rm --keep-state idle` | no | gone | **kept** | `Total: 13.38MB` |
| `rm idle` | no | gone | gone | `Total: 0B` |

The builder is forgotten either way - the name disappears from `docker buildx ls` and `--builder idle` stops working - so `--keep-state` is not "keep the builder". It is "leave the cache on disk for the next builder with this exact node name". Create it under a different name and the volume is an orphan that `docker volume prune` will not touch, because it is not dangling: nothing references it, but `docker volume ls` still shows it. Remove it by name.

```command
id: keep-state
question: Remove the builder named `lab`, but keep its build cache for the next builder called `lab`.
accept:
  - docker buildx rm --keep-state lab
  - docker buildx rm lab --keep-state
  - docker builder rm --keep-state lab
pattern: '^docker (buildx|builder) rm (--keep-state lab|lab --keep-state)$'
```

## A BuildKit daemon of your own

The **remote** driver connects to a BuildKit daemon that you start and look after. It can run anywhere: on this host, a bigger machine, or a service in your CI. Here it is a container listening on a TCP port:

```sh runnable
docker run -d --name remote-bk --privileged --network host \
  moby/buildkit:v0.33.0 --addr tcp://127.0.0.1:1234
docker buildx create --name remote --driver remote tcp://127.0.0.1:1234 --bootstrap
```

```console runnable
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT            STATUS    BUILDKIT   PLATFORMS
remote        remote
 \_ remote0    \_ tcp://127.0.0.1:1234   running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
default*      docker
 \_ default    \_ default                running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

A `remote` builder behaves like a container one for everything that matters, including `--load` back into this Engine, its own `du`, and a build history:

```console runnable
$ docker buildx build --builder remote -t app:1 .
$ docker image ls -q app:1 | wc -l
0
$ docker buildx build --builder remote --load -t app:1 .
$ docker image ls -q app:1 | wc -l
1
$ docker buildx du --builder remote | tail -1
Total:		13.38MB
$ docker buildx history ls --builder remote
BUILD ID                    NAME      STATUS      CREATED AT               DURATION
8a4969h55gu9q3uqxw01hxos3   app       Completed   Less than a second ago   0.4s
xtnxzohexkdrmicwmntakh95z   app       Completed   3 seconds ago            3.1s
```

The result travels back over the same connection `--load` would use locally, so a remote daemon on another machine means the image crosses the network twice: context up, image back. The history is the daemon's, not buildx's, which is why it survives `docker buildx rm` and why two teams pointing at one daemon see each other's builds.

- Buildx only knows the address, so removing the builder does not touch the daemon:

  ```console runnable
  $ docker buildx rm remote
  $ docker inspect remote-bk -f '{{.State.Status}}'
  running
  ```

  Stop it yourself.
- Anyone who reaches that port can build, as root. On `127.0.0.1` that is only this host. Across a network, start `buildkitd` with `--tlscacert`, `--tlscert` and `--tlskey`, and give the builder `--driver-opt cacert=…,cert=…,key=…`.
- `docker buildx history ls --builder remote` lists the builds that daemon ran.

The **kubernetes** driver runs BuildKit as a Deployment in a cluster, found through your kubeconfig. `--driver-opt namespace=build,replicas=3` picks the namespace and the number of pods. By default a build goes to the pod its context path hashes to, so builds of one project keep hitting the same cache (`loadbalance=sticky`). Without a cluster, creating one fails right away:

```console runnable
$ docker buildx create --name kube --driver kubernetes
ERROR: failed to initialize builder kube (kube0): cannot determine Kubernetes namespace, specify manually: invalid configuration: no configuration has been provided, try setting KUBERNETES_MASTER environment variable
```

## Several machines in one builder

A builder can have several **nodes**, each on its own endpoint: another Docker context, or another address. Give each node the platforms it builds natively, and a multi-platform build sends every platform to its own machine, with no emulation:

```sh runnable
docker buildx create --name multi --node amd --platform linux/amd64 amd-host
docker buildx create --name multi --append --node arm --platform linux/arm64 arm-host
```

Here `amd-host` and `arm-host` are Docker contexts, which [[contexts-api-and-plugins]] shows how to create. Platforms set with `--platform` get a `*` in `docker buildx ls`. Two nodes cannot share an endpoint, and the failed append leaves the first node in place:

```console runnable
$ docker buildx create --name multi --node a --driver docker-container --platform linux/amd64
multi
$ docker buildx create --name multi --append --node b --driver docker-container --platform linux/arm64
ERROR: invalid duplicate endpoint unix:///var/run/docker.sock
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT                   STATUS     BUILDKIT   PLATFORMS
multi         docker-container
 \_ a          \_ unix:///var/run/docker.sock   inactive              linux/amd64*
default*      docker
 \_ default    \_ default                       running    v0.33.0    linux/amd64 (+2), linux/arm64, …
```

`linux/amd64*` is the starred platform: the `*` marks what `--platform` declared, not what the node can actually do. Nothing checks the claim, so a node declared `linux/amd64` on an arm64 machine will accept amd64 builds and emulate them, slowly and silently - which is the failure mode this feature exists to avoid. Two nodes need two endpoints, which in practice means two machines.

```mistakes
- **Expecting a `docker-container` builder to use the mirror in `daemon.json`.** It has its own `buildkitd.toml`.
- **Trusting a mirror because builds succeed.** A broken mirror is skipped in silence; read the builder's log.
- **Forgetting `http = true` for a plain-HTTP mirror, or `network=host` for a name only the host resolves.**
- **Editing `buildkitd.toml` and expecting the builder to notice.** Buildx copied it at creation; create the builder again.
- **Removing a builder and losing a cache you wanted.** Use `--keep-state`.
- **Leaving a `remote` daemon on a TCP port without TLS**, where others can reach it.
- **Creating a builder per job.** Each one starts with an empty cache, including a second builder on the same host; share work with `--cache-to type=registry`, not with more builders.
- **Reading `docker buildx prune -af` as "empty the build cache".** It empties the current builder's. Loop over `docker buildx ls` to reclaim everything.
- **Not noticing `WARNING: No output specified`.** The build exits `0` and the image is nowhere; `--load`, `--push` or `default-load=true` fixes it.
- **Assuming `--keep-state` keeps the builder.** It keeps only the state volume; the builder is still forgotten, and the volume is reused only by a new node with the same name.
- **Reaching for `docker-container` for multi-platform without checking the image store.** With Engine 29's containerd store the `docker` driver builds multi-platform and pushes by digest; `s3` and `azblob` cache are what it really cannot do.
```

## Practice

```exercise
id: fast-mirror
title: A mirror that is really used
prompt: |
  The builder `fast` should pull Docker Hub images through this sandbox's mirror at `mirror:5000`, which speaks plain HTTP. With this `buildkitd.toml`, its builds work, but they quietly go to Docker Hub. Fix the file.

  The checker creates `fast` again from your file, with `--driver-opt network=host`, builds `~/lab/mp/drv/Dockerfile.bb` through it, and reads the builder's log.
file: /home/learner/lab/mp/drv/buildkitd.toml
lang: toml
starter: |
  [registry."docker.io"]
    mirrors = ["mirror:5000"]
lint:
  - name: The mirror's own registry section allows plain HTTP
    match: '^\s*http\s*=\s*true'
setup: docker pull -q moby/buildkit:buildx-stable-1 >/dev/null
before: |
  cd /home/learner/lab/mp/drv
  printf 'FROM busybox:1.36\nRUN echo built > /stamp\nCMD ["cat","/stamp"]\n' > Dockerfile.bb
  docker buildx rm fast >/dev/null 2>&1
  docker buildx create --name fast --driver docker-container --driver-opt network=host --buildkitd-config buildkitd.toml --bootstrap >/dev/null 2>&1
checks:
  - name: A build through fast works
    run: cd /home/learner/lab/mp/drv && docker buildx build --builder fast -q --no-cache -f Dockerfile.bb . >/dev/null 2>&1 && echo built
    expect: built
  - name: BuildKit did not skip the mirror
    run: docker logs buildx_buildkit_fast0 2>&1 | grep -c 'trying next host'
    expect: "0"
solution: |
  [registry."docker.io"]
    mirrors = ["mirror:5000"]

  [registry."mirror:5000"]
    http = true
```

```task
id: small
title: A builder with limits
goal: |
  Create and start a builder named `small` with the `docker-container` driver. It runs BuildKit `moby/buildkit:v0.33.0`, may use at most 1 GiB of memory, and loads every result into `docker images` without `--load`. Leave `default` as the selected builder.
hints:
  - Three `--driver-opt` flags, plus `--bootstrap`.
  - "`image=moby/buildkit:v0.33.0`, `memory=1g` and `default-load=true`."
setup: docker buildx rm small >/dev/null 2>&1; docker pull -q moby/buildkit:v0.33.0 >/dev/null; true
checks:
  - name: small's container runs BuildKit v0.33.0 with 1 GiB of memory
    run: docker inspect buildx_buildkit_small0 -f '{{.Config.Image}} {{.HostConfig.Memory}} {{.State.Status}}'
    expect: moby/buildkit:v0.33.0 1073741824 running
  - name: small loads its results by default
    run: docker buildx inspect small | grep -o 'default-load="true"'
    expect: default-load="true"
  - name: default is still the selected builder
    run: docker buildx inspect | awk '/^Name:/{print $2; exit}'
    expect: default
solution: |
  docker buildx create --name small --driver docker-container \
    --driver-opt image=moby/buildkit:v0.33.0 \
    --driver-opt memory=1g \
    --driver-opt default-load=true \
    --bootstrap
```

```task
id: remote
title: Build on your own BuildKit
goal: |
  Start `moby/buildkit:v0.33.0` as a privileged container named `remote-bk` on the host network, listening on `tcp://127.0.0.1:1234`. Connect a builder named `remote` to it with the `remote` driver, and build `~/lab/mp/remote` through it into `drv:remote` in `docker images`.
hints:
  - "`docker run -d --name remote-bk --privileged --network host moby/buildkit:v0.33.0 --addr tcp://127.0.0.1:1234`"
  - "`docker buildx create --name remote --driver remote tcp://127.0.0.1:1234`"
  - A remote builder keeps its results unless you add `--load`.
setup: |
  docker rm -f remote-bk >/dev/null 2>&1; docker buildx rm remote >/dev/null 2>&1
  docker pull -q moby/buildkit:v0.33.0 >/dev/null
  mkdir -p /home/learner/lab/mp/remote
  printf 'FROM busybox:1.36\nRUN echo remote > /stamp\nCMD ["cat","/stamp"]\n' > /home/learner/lab/mp/remote/Dockerfile
  true
checks:
  - name: remote-bk runs BuildKit v0.33.0 on the host network
    run: docker inspect remote-bk -f '{{.Config.Image}} {{.HostConfig.NetworkMode}} {{.State.Status}}'
    expect: moby/buildkit:v0.33.0 host running
  - name: The builder remote uses the remote driver at tcp://127.0.0.1:1234
    run: docker buildx inspect remote | awk '/^Driver:/{print $2} /^Endpoint:/{print $2}'
    expect: |-
      remote
      tcp://127.0.0.1:1234
  - name: remote-bk ran a build
    run: docker buildx history ls --builder remote | grep -q Completed && echo yes
    expect: yes
  - name: drv:remote prints remote
    run: docker run --rm drv:remote
    expect: remote
solution: |
  docker run -d --name remote-bk --privileged --network host moby/buildkit:v0.33.0 --addr tcp://127.0.0.1:1234
  sleep 2
  docker buildx create --name remote --driver remote tcp://127.0.0.1:1234 --bootstrap
  docker buildx build --builder remote --load -t drv:remote /home/learner/lab/mp/remote
```
