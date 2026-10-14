---
id: pull-policies-and-platforms
title: Pull policies and platforms
summary: "Decide when an image is pulled and which platform runs: every value of `--pull` for `docker run` and `docker create` with real errors and exit codes, every Compose `pull_policy` (including two the docs don't list, and a documented `latest` rule that didn't happen), the daemon's platform and its two names, pulling, inspecting and running other platforms under emulation, `DOCKER_DEFAULT_PLATFORM`, and removing one platform's content."
minutes: 34
objectives:
  - Choose between the `missing`, `always` and `never` pull policies, and predict the error and exit code of each failure
  - Use Compose's `pull_policy` values, including `daily`, `every_<duration>` and `--pull` on `docker compose up`
  - Find the daemon's platform and tell Go's architecture names from the kernel's
  - Pull, inspect and run a chosen platform with `--platform` or `DOCKER_DEFAULT_PLATFORM`
  - See which platforms of an index have content locally, and remove one with `docker image rm --platform`
  - Explain why `docker image rm --no-prune` has nothing to do on the containerd store, where no untagged parent is left behind
sources:
  - title: "docker container run: set the pull policy"
    url: https://docs.docker.com/reference/cli/docker/container/run/#pull
  - title: "Compose file reference: pull_policy"
    url: https://docs.docker.com/reference/compose-file/services/#pull_policy
  - title: "docker image rm: remove specific platforms"
    url: https://docs.docker.com/reference/cli/docker/image/rm/#platform
  - title: docker image pull
    url: https://docs.docker.com/reference/cli/docker/image/pull/
  - title: Multi-platform builds
    url: https://docs.docker.com/build/building/multi-platform/
resources:
  - title: "OCI image spec: image index"
    url: https://github.com/opencontainers/image-spec/blob/main/image-index.md
    kind: spec
    note: "The platform object (os, architecture, variant) that --platform matches against."
  - title: "Go's GOOS and GOARCH values"
    url: https://go.dev/doc/install/source#environment
    kind: reference
    note: "Where the architecture names amd64, arm64, s390x and the others come from."
  - title: "QEMU user-mode emulation"
    url: https://www.qemu.org/docs/master/user/main.html
    kind: tool
    note: "The emulator that runs another architecture's programs on your CPU."
---

Two decisions happen before every container starts: **is the image pulled** (or is the local copy used), and **which platform's image** out of a multi-platform index. This lesson goes through every pull policy of `docker run`, `docker create` and Compose, then platforms: what the daemon is, what `--platform` and `DOCKER_DEFAULT_PLATFORM` choose, running another architecture under emulation, and keeping or removing one platform's content. Everything runs on Docker 29.8.1 with the containerd image store, on an arm64 machine.

## `--pull`: the three policies

"Use the `--pull` flag to set the image pull policy when creating (and running) the container" (from the docs, *docker container run*). Its values (from the docs):

| Value | Description |
| --- | --- |
| `missing` (default) | "Pull the image if it was not found in the image cache, or use the cached image otherwise." |
| `never` | "Do not pull the image, even if it's missing, and produce an error if the image does not exist in the image cache." |
| `always` | "Always perform a pull before creating the container." |

### `never`

```console runnable
$ docker image ls busybox:1.36; docker run --rm --pull never busybox:1.36 true; echo "exit $?"
IMAGE   ID             DISK USAGE   CONTENT SIZE   EXTRA
docker: Error response from daemon: No such image: busybox:1.36

Run 'docker run --help' for more information
exit 125
```

`busybox:1.36` isn't here: `image ls` prints only its header. `--pull never` refuses to fetch it: `No such image`, and exit code **125**, the code `docker run` uses for its own errors (rather than the container's).

### `missing`, the default

```console runnable
$ docker run --rm busybox:1.36 echo ran
Unable to find image 'busybox:1.36' locally
1.36: Pulling from library/busybox
821d9dafb26d: Pulling fs layer
f015501df97a: Download complete
821d9dafb26d: Download complete
821d9dafb26d: Pull complete
Digest: sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662
Status: Downloaded newer image for busybox:1.36
ran
```

With no `--pull`, the image is pulled because it's missing: `Unable to find image 'busybox:1.36' locally`, then a normal pull, then the container runs. "When creating (and running) a container from an image, the daemon checks if the image exists in the local image cache. If the image is missing, an error is returned to the CLI, allowing it to initiate a pull" (from the docs): the *CLI* pulls, after the daemon said no.

A second `docker run busybox:1.36` would use the local copy without asking any registry, even if the tag has moved since.

### `always`

```console runnable
$ docker run --rm --pull always busybox:1.36 echo ran
1.36: Pulling from library/busybox
Digest: sha256:73aaf090f3d85aa34ee199857f03fa3a95c8ede2ffd4cc2cdb5b94e566b11662
Status: Image is up to date for busybox:1.36
ran
```

`always` asks the registry every time. The tag still points to the same digest, so `Status: Image is up to date` and nothing is downloaded, but the registry was asked.

`always` has a trap with images you built yourself and haven't pushed: "pulling the image overwrites the existing image in the image cache" (from the docs). Or the pull fails:

```console runnable
$ docker run --rm --pull always localhost:5000/learn/local:1; echo "exit $?"; docker run --rm localhost:5000/learn/local:1
docker: Error response from daemon: failed to resolve reference "localhost:5000/learn/local:1": failed to do request: Head "https://localhost:5000/v2/learn/local/manifests/1": dial tcp [::1]:5000: connect: connection refused

Run 'docker run --help' for more information
exit 125
local build
```

`localhost:5000/learn/local:1` was built here; there's no registry at `localhost:5000`. `--pull always` tried anyway: `connection refused`, exit 125, and no container, although the image is right here. Without `--pull` it ran.

### Bad values and `docker create`

```console runnable
$ docker run --rm --pull sometimes busybox:1.36 true; echo "exit $?"
docker: invalid pull option: 'sometimes': must be one of "always", "missing" or "never"

Run 'docker run --help' for more information
exit 125
```

Only three values exist: `must be one of "always", "missing" or "never"`.

```console runnable
$ docker create --pull never --name pc busybox:1.36 >/dev/null && echo created; docker rm pc >/dev/null; docker rmi busybox:1.36 >/dev/null; docker create --pull never --name pc busybox:1.36; echo "exit $?"
created
Error response from daemon: No such image: busybox:1.36
exit 1
```

`docker create` takes the same flag. With the image present, `--pull never` creates the container; after `docker rmi`, it fails with `No such image`. Note the exit code: **1**, not 125. `create` and `run` report the same error with different codes.

## Compose's `pull_policy`

A Compose service's `pull_policy` "defines the decisions Compose makes when it starts to pull images" (from the docs, *Compose file reference*). Its values (from the docs):

- **`always`**: "Compose always pulls the image from the registry."
- **`never`**: "Compose doesn't pull the image from a registry and relies on the platform cached image. If there is no cached image, a failure is reported."
- **`missing`**: "Compose pulls the image only if it's not available in the platform cache. This is the default option if you are not also using the Compose Build Specification. `if_not_present` is considered an alias for this value for backward compatibility. The `latest` tag is always pulled even when the `missing` pull policy is used."
- **`build`**: "Compose builds the image. Compose rebuilds the image if it's already present."
- **`daily`**, **`weekly`**: "Compose checks the registry for image updates if the last pull took place more than 24 hours ago" (or 7 days).
- **`every_<duration>`**: the same, with a duration in `w`, `d`, `h`, `m` and `s`, for example `every_12h`.

Every one of them, with Compose v5.5.1:

```console runnable
$ cd /home/learner/lab/pp && cat compose.yaml && docker compose up 2>&1 | tail -2; echo "exit ${PIPESTATUS[0]}"
name: pp
services:
  never:
    image: busybox:1.36
    pull_policy: never
    command: echo never
 service:never:1 Error response from daemon: No such image: busybox:1.36
Error response from daemon: No such image: busybox:1.36
exit 1
```

`never`, with no `busybox:1.36` here: `No such image`, and `docker compose up` exits 1.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: never/pull_policy: missing/' compose.yaml && docker compose up 2>&1 | grep -E 'Pull|never-1'
 Image busybox:1.36 Pulling
 821d9dafb26d Pulling fs layer 0B
 821d9dafb26d Pull complete 0B
 Image busybox:1.36 Pulled
 Container pp-never-1 Creating
 Container pp-never-1 Created
Attaching to never-1
 Container pp-never-1 Starting
never-1  | never
 Container pp-never-1 Started

never-1 exited with code 0
```

`missing`: pulled (`Image busybox:1.36 Pulling`, then `Pulled`), then the container ran and printed `never` (the service is still called `never`, from the first test).

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: missing/pull_policy: always/' compose.yaml && docker compose up 2>&1 | grep -E 'Pull|never-1'
 Image busybox:1.36 Pulling
 Image busybox:1.36 Pulled
Attaching to never-1
 Container pp-never-1 Starting
never-1  | never
 Container pp-never-1 Started

never-1 exited with code 0
```

`always`: `Pulling` and `Pulled` again, although the image was pulled seconds ago. No layer lines this time: the registry had nothing new.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: always/pull_policy: daily/' compose.yaml && docker compose up 2>&1 | grep -E 'Pull|never-1'; docker compose up 2>&1 | grep -E 'Pull|never-1'
Attaching to never-1
 Container pp-never-1 Starting
never-1  | never
 Container pp-never-1 Started

never-1 exited with code 0
Attaching to never-1
 Container pp-never-1 Starting
never-1  | never
 Container pp-never-1 Started

never-1 exited with code 0
```

`daily`, twice: no pull either time. The last pull was seconds ago, less than 24 hours.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: daily/pull_policy: sometimes/' compose.yaml && docker compose up 2>&1 | tail -1
validating /home/learner/lab/pp/compose.yaml: services.never.pull_policy 'sometimes' does not match pattern '^(always|never|build|if_not_present|missing|refresh|daily|weekly|every_([0-9]+[wdhms])+)$'
```

`sometimes` isn't a value: Compose validates the file and prints the full list it accepts as a regular expression. Two values aren't in the docs' list: **`if_not_present`** (the alias) and **`refresh`**.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: refresh/pull_policy: every_5s/' compose.yaml && docker compose up 2>&1 | grep -E 'Pull|Image'; echo ---; docker compose up 2>&1 | grep -E 'Pull|Image'; sleep 6; echo '--- 6s later'; docker compose up 2>&1 | grep -E 'Pull|Image'
---
--- 6s later
 Image busybox:1.36 Pulling
 Image busybox:1.36 Pulled
```

`refresh` pulled on both runs, like `always`.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: every_5s/pull_policy: build/' compose.yaml && docker compose up 2>&1 | tail -2
 Container pp-web-1 Started

web-1 exited with code 0
```

`every_5s`: the first two runs didn't pull, because the `refresh` pull a moment ago was under 5 seconds old. Six seconds later it pulled. Compose remembers when it last pulled each image.

```console runnable
$ cd /home/learner/lab/pp && docker compose down 2>&1 | tail -1; docker image ls --tree alpine:3.22 | grep -c s390x; docker pull -q --platform linux/s390x alpine:3.22; docker image inspect --platform linux/s390x -f '{{.Os}}/{{.Architecture}}' alpine:3.22; docker image ls --tree alpine:3.22 | grep -E 'arm64|s390x'
 Network pp_default Removed
1
docker.io/library/alpine:3.22
linux/s390x
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
└─ linux/s390x          5fd1c1a839a5       12.7MB         3.64MB
```

`build` on a service with no `build:` section: there's nothing to build, and Compose started the container from the local image.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: sometimes/pull_policy: never/' compose.yaml && docker compose up --pull always 2>&1 | grep -E 'Pull|never-1'; docker compose down 2>&1 | tail -1
 Image busybox:1.36 Pulling
 Image busybox:1.36 Pulled
Attaching to never-1
 Container pp-never-1 Starting
never-1  | never
 Container pp-never-1 Started

never-1 exited with code 0
 Network pp_default Removed
```

`docker compose up --pull always` overrides the file: the service says `never`, and Compose pulled.

### `latest` and `missing`

The docs say "the `latest` tag is always pulled even when the `missing` pull policy is used". Tested:

```console runnable
$ cd /home/learner/lab/pp && cat compose.yaml && docker compose up 2>&1 | grep -E 'Pull|Image'; echo ---; docker compose up 2>&1 | grep -E 'Pull|Image'
name: pp
services:
  web:
    image: busybox
    pull_policy: missing
    command: echo up
---
```

`image: busybox` is `busybox:latest`, and `busybox:latest` is already here. Two runs with `pull_policy: missing`: no `Pulling` line either time. On Compose v5.5.1, `latest` isn't pulled when it's present.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/image: busybox/image: busybox:1.36/' compose.yaml && docker compose up 2>&1 | grep -E 'Pull|Image'; echo ---; docker compose up 2>&1 | grep -E 'Pull|Image'
 Image busybox:1.36 Pulling
 821d9dafb26d Pulling fs layer 0B
 821d9dafb26d Pull complete 0B
 Image busybox:1.36 Pulled
---
```

The same file with `busybox:1.36`, which isn't here: pulled once, and not again.

```quiz
id: pull-default
question: "You run `docker run nginx:1.29` on a machine that pulled `nginx:1.29` last month. Since then the tag was moved to a new build. What runs?"
options:
  - The new build, because `docker run` checks the registry first
  - text: "The old build, because the default policy `missing` only pulls an image that isn't present"
    correct: true
  - An error, until you run `docker pull`
  - Whichever build is smaller
explain: "`missing` never contacts the registry when the name exists locally. Use `--pull always`, or `docker pull` first, to take the new build."
```

```quiz
id: pull-always-local
question: "You built `myapp:dev` locally and never pushed it. What does `docker run --pull always myapp:dev` do?"
options:
  - Runs the local image, because a pull isn't needed
  - text: Tries to pull `docker.io/library/myapp:dev` first, and fails if the registry doesn't have it
    correct: true
  - Pushes the image, then runs it
  - Ignores `--pull` for local images
explain: "`always` means a pull before every create. A name that isn't in any registry fails the pull, and no container is created."
```

```quiz
id: create-exit
question: "`docker create --pull never` and `docker run --pull never`, for an image that isn't present. Which exit codes?"
options:
  - 125 and 125
  - text: 1 and 125
    correct: true
  - 0 and 125
  - 1 and 1
explain: "Both print `No such image`. `docker run` uses 125 for its own errors; `docker create` exits with 1."
```

## Platforms

A **platform** is an OS, an architecture and sometimes a variant: `linux/amd64`, `linux/arm64/v8`, `linux/arm/v7`. A multi-platform tag points to an index with one manifest per platform (*Names, tags, and digests*).

```console runnable
$ docker info -f '{{.OSType}}/{{.Architecture}}'; docker version -f '{{.Server.Os}}/{{.Server.Arch}}'
linux/aarch64
linux/arm64
```

The daemon's platform, two ways:

- **`docker info`**: `OSType` `linux` and `Architecture` `aarch64`: the kernel's own name for the CPU, as `uname -m` prints it.
- **`docker version`**: `Os` `linux` and `Arch` `arm64`: Go's name, the one image platforms use.

Same CPU, two names. An image platform is always the Go name.

### What's on disk

```console runnable
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       13.4MB         4.21MB
├─ linux/amd64          3e9b4b680bfc           0B             0B
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

Eight platforms in the index; only `linux/arm64/v8` has content here. When you pull without `--platform`, Docker pulls the daemon's own platform.

```console runnable
$ docker pull --platform linux/amd64 alpine:3.22
3.22: Pulling from library/alpine
53f8f5e03afd: Pulling fs layer
0629b44bdb87: Download complete
b2e1ce860133: Download complete
53f8f5e03afd: Download complete
53f8f5e03afd: Pull complete
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine:3.22
docker.io/library/alpine:3.22
```

`--platform linux/amd64` pulls the amd64 manifest, config and layer (`53f8f5e03afd`). `Status: Image is up to date for alpine:3.22`: the *index* didn't change, so the tag is "up to date", even though a layer was downloaded.

```console runnable
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       26.3MB         8.09MB
├─ linux/amd64          3e9b4b680bfc       12.8MB         3.79MB
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

Two platforms with content now: amd64 12.8MB on disk (3.79MB of content), arm64 13.3MB. The top line adds them up: 26.3MB on disk.

```console runnable
$ docker image inspect -f '{{.Architecture}}' alpine:3.22; docker image inspect --platform linux/amd64 -f '{{.Architecture}} {{.Size}}' alpine:3.22
arm64
amd64 12759852
```

A plain `inspect` shows the daemon's platform, `arm64`. `--platform linux/amd64` shows the other one: `amd64`, 12,759,852 bytes. "If the image or the server is not multi-platform capable, the command will error out if the platform does not match" (from the docs, *docker image inspect*).

### Running another platform

```console runnable
$ docker run --rm alpine:3.22 uname -m; docker run --rm --platform linux/amd64 alpine:3.22 uname -m; echo "exit $?"
aarch64
x86_64
exit 0
```

The default is the native image: `aarch64`. `--platform linux/amd64` runs the amd64 image: `x86_64`, on an arm64 CPU, and exit code 0. Docker Desktop sets up emulation of other architectures in its VM, so x86_64 programs run on this arm64 CPU, slower than native ones. [[multi-platform-and-cache]] shows how emulation works.

```console runnable
$ DOCKER_DEFAULT_PLATFORM=linux/amd64 docker run --rm alpine:3.22 uname -m; echo "exit $?"
x86_64
exit 0
```

`DOCKER_DEFAULT_PLATFORM` is an environment variable the CLI reads: the platform for every command that has a `--platform` flag and wasn't given one. Here `docker run` picked amd64 without a flag. Handy in a shell or CI job that must build or run another platform, and a surprise when it's set and forgotten.

```console runnable
$ docker run --rm --platform linux/s390x alpine:3.22 uname -m; echo "exit $?"
Unable to find image 'alpine:3.22' locally
3.22: Pulling from library/alpine
6c1c1a646e51: Pulling fs layer
3be918537baf: Download complete
2f72b7b458a4: Download complete
6c1c1a646e51: Download complete
6c1c1a646e51: Pull complete
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine:3.22
s390x
exit 0
```

`--platform linux/s390x`: `Unable to find image 'alpine:3.22' locally`, although `alpine:3.22` is right here. The tag exists, but not with s390x content, so `missing` counts it as missing and pulls the s390x layers. Then the IBM mainframe build of alpine ran: `s390x`.

### Removing one platform

`docker image rm --platform` "allows you to specify which platform variants of the image to remove" (from the docs, *docker image rm*). And: "Removing a specific platform removes the image from all images that reference the same content, and requires the `--force` option to be used. Omitting the `--force` option produces a warning, and the remove is canceled" (from the docs).

```console runnable
$ docker image rm --platform linux/amd64 alpine:3.22; docker image ls --tree alpine:3.22
Error response from daemon: Content will be removed from all images referencing this variant. Use —-force to force delete.
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7         39MB         11.8MB
├─ linux/amd64          3e9b4b680bfc       12.8MB         3.79MB
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5       12.7MB         3.64MB
```

Canceled, as documented, with the docs' own message, typo and all: `Use —-force` (an em dash and a hyphen). The tree shows three platforms with content: amd64, arm64 and s390x, 39MB.

```console runnable
$ docker image rm --platform linux/amd64 --force alpine:3.22 && docker image rm --platform linux/s390x --force alpine:3.22; docker image ls --tree alpine:3.22 | grep -E 'alpine|amd64|arm64|s390x'
Deleted: sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
Deleted: sha256:5fd1c1a839a5c24fe563cb20862fca94368fa229800ad960bdc22fe166b06d6c
alpine:3.22             5291449c3df7       13.6MB         4.38MB
├─ linux/amd64          3e9b4b680bfc           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

With `--force`: `Deleted:` with the manifest's digest, and the tree shows `0B` for amd64 and s390x again. The tag and the index are still here; only those platforms' content is gone. "You can pass multiple platforms either by passing the `--platform` flag multiple times, or by passing a comma-separated list of platforms to remove" (from the docs).

### The removal flag with nothing left to do

`docker image rm` also takes `--no-prune`, described in its help as "Do not delete untagged
parents". It is from the graph-driver era, when an image recorded a parent image and removing one
could cascade into the untagged parents it had been built on. Build a parent and a child and the
containerd store answers differently:

```console runnable
$ printf 'FROM alpine:3.22\nRUN echo from-parent > /1\n' > Dockerfile.par
$ printf 'FROM par:1\nRUN echo from-child > /2\n' > Dockerfile.chi
$ docker build -q -t par:1 -f Dockerfile.par . >/dev/null && docker build -q -t chi:1 -f Dockerfile.chi . >/dev/null
$ docker image rm par:1
Untagged: par:1
Deleted: sha256:1873c949c80ebfb062cf68fafc5cceafe4ca2abbf55a803b4cd3bff2b651d6f9
$ docker images -f dangling=true -q | wc -l
0
$ docker run --rm chi:1 sh -c 'cat /1 /2'
from-parent
from-child
```

The parent's image record is **gone**, not kept around untagged - `dangling=true` matches nothing -
and the child still runs, including the file that came from the parent's own layer. Removing the
child next, with the flag and without it, is the same both ways:

```console runnable
$ docker image rm chi:1; docker images -f dangling=true -q | wc -l
Untagged: chi:1
Deleted: sha256:c23ed50aa2d517189731e92c6944fcadc3ec7d491557452b66618b959151475f
0
$ docker image rm --no-prune chi:1; docker images -f dangling=true -q | wc -l
Untagged: chi:1
Deleted: sha256:6505d5519b5c38988ad6cb4b9c0688adba9936e00f170904a82c5672e9eb7273
0
```

(The digests differ because the pair was rebuilt between the two removals; an image's config
carries a creation timestamp, so a rebuild of the same `Dockerfile` is a new image ID.)

Nothing is orphaned for `--no-prune` to protect. Layers here are content addressed by digest and
held by every image whose manifest lists them, so the child's layers outlived their parent's
deletion on their own account, with no parent chain in between - [[under-the-hood]] takes that
store apart with `ctr`. The flag is accepted, changes nothing on this Engine, and is worth
recognising as a graph-driver leftover rather than a knob to reach for.

```console runnable
$ cd /home/learner/lab/pp && sed -i 's/pull_policy: missing/pull_policy: refresh/' compose.yaml && docker compose up 2>&1 | grep -E 'Pull|Image'; echo ---; docker compose up 2>&1 | grep -E 'Pull|Image'
 Image busybox:1.36 Pulling
 Image busybox:1.36 Pulled
---
 Image busybox:1.36 Pulling
 Image busybox:1.36 Pulled
```

The same s390x content, pulled back: `docker pull -q --platform linux/s390x` prints only the reference, and `inspect --platform linux/s390x` now answers `linux/s390x`. Before the pull, `grep -c s390x` already found `1` line: the tree always lists every platform of the index, with or without content.

```quiz
id: s390x-pull
question: "`alpine:3.22` is present for arm64. What does `docker run --platform linux/s390x alpine:3.22 uname -m` do?"
options:
  - Fails, because the image is present but for another platform
  - Runs the arm64 image and prints `aarch64`
  - text: "Pulls the s390x content (the policy is `missing`, and it is missing), then runs it under emulation and prints `s390x`"
    correct: true
  - Converts the arm64 image to s390x
explain: "`missing` is checked per platform. The index lists s390x, so Docker pulls its manifest and layers, and emulation runs them."
```

```quiz
id: arch-names
question: "`docker info` says `aarch64`, `docker version` says `arm64`. Which one belongs in `--platform`?"
options:
  - "`linux/aarch64`"
  - text: "`linux/arm64`"
    correct: true
  - Either one
  - Neither, `--platform` takes a CPU model
explain: "`aarch64` is the kernel's name (`uname -m`); image platforms use Go's names: `amd64`, `arm64`, `arm`, `386`, `ppc64le`, `s390x`, `riscv64`."
```

```command
id: pull-never-cmd
question: Run `alpine:3.22` with the command `true` and auto-removal, but never pull it, even if it's missing.
accept:
  - docker run --rm --pull never alpine:3.22 true
  - docker run --pull never --rm alpine:3.22 true
  - docker run --rm --pull=never alpine:3.22 true
  - docker container run --rm --pull never alpine:3.22 true
pattern: '^docker (container )?run (--rm --pull[ =]never|--pull[ =]never --rm) alpine:3\.22 true$'
```

```command
id: rm-platform-cmd
question: Remove only the `linux/amd64` content of `alpine:3.22`, without the confirmation error.
accept:
  - docker image rm --platform linux/amd64 --force alpine:3.22
  - docker image rm --force --platform linux/amd64 alpine:3.22
  - docker rmi --platform linux/amd64 --force alpine:3.22
  - docker image rm --platform linux/amd64 -f alpine:3.22
pattern: '^docker (image rm|rmi) ((--platform[ =]linux/amd64) (--force|-f)|(--force|-f) (--platform[ =]linux/amd64)) alpine:3\.22$'
```

```mistakes
- **Expecting `docker run` to update an image.** The default is `missing`: a present tag is never checked. Pull, or use `--pull always`.
- **`--pull always` with a local-only image.** The pull fails and no container is created.
- **Trusting `latest` to be refreshed by Compose.** With `missing` it wasn't, on Compose v5.5.1, although the docs say so.
- **Using `aarch64` or `x86_64` in `--platform`.** Platforms use `arm64` and `amd64`.
- **Forgetting `DOCKER_DEFAULT_PLATFORM`.** Every command without `--platform` follows it, and runs emulated.
- **Removing a platform without `--force`.** It's refused with a warning; the content stays.
```

## Practice

```task
id: pull-never
title: Refuse to pull
goal: |
  Make sure `busybox:1.36` is **not** in your local image store. Then try to run it with a pull policy that forbids pulling, and save the exit code of `docker run` to `~/lab/m03/pull-never-exit.txt`.
hints:
  - "`docker run --pull never busybox:1.36 true; echo $? > ~/lab/m03/pull-never-exit.txt`"
setup: docker rmi busybox:1.36 >/dev/null 2>&1; mkdir -p /home/learner/lab/m03; true
checks:
  - name: The run failed with Docker's own exit code
    run: cat /home/learner/lab/m03/pull-never-exit.txt
    expect: "125"
  - name: busybox:1.36 was not pulled
    run: docker image ls -q busybox:1.36 | wc -l
    expect: "0"
solution: |
  docker rmi busybox:1.36 2>/dev/null
  mkdir -p /home/learner/lab/m03
  docker run --pull never busybox:1.36 true; echo $? > /home/learner/lab/m03/pull-never-exit.txt
```

```task
id: native-platform
title: Match the daemon's platform
goal: Pull `redis:alpine` quietly, then write the platform of the image you got, as `os/architecture`, to `~/lab/m03/platform.txt`. It should match your daemon's platform.
hints:
  - "`docker image inspect -f '{{.Os}}/{{.Architecture}}' redis:alpine`"
checks:
  - name: platform.txt holds os/architecture
    run: cat /home/learner/lab/m03/platform.txt
    match: 'linux/(amd64|arm64|arm|386|ppc64le|s390x|riscv64)'
  - name: It is the daemon's own platform, and the image's
    run: |
      a=$(cat /home/learner/lab/m03/platform.txt); b=$(docker version -f '{{.Server.Os}}/{{.Server.Arch}}'); c=$(docker image inspect -f '{{.Os}}/{{.Architecture}}' redis:alpine)
      [ "$a" = "$b" ] && [ "$a" = "$c" ] && echo match
    expect: match
solution: |
  docker pull -q redis:alpine
  mkdir -p /home/learner/lab/m03
  docker image inspect -f '{{.Os}}/{{.Architecture}}' redis:alpine > /home/learner/lab/m03/platform.txt
```

```task
id: other-platform
title: Fetch another platform
goal: Pull the `linux/s390x` content of `alpine:3.22` into your image store, next to the native one, and look at both with `docker image ls --tree alpine:3.22`.
setup: docker image rm --platform linux/s390x --force alpine:3.22 >/dev/null 2>&1; docker pull -q alpine:3.22 >/dev/null; true
hints:
  - "`--platform linux/s390x` on `docker pull`."
checks:
  - name: The linux/s390x content of alpine:3.22 is local
    run: docker image inspect --platform linux/s390x -f '{{.Os}}/{{.Architecture}}' alpine:3.22
    expect: linux/s390x
  - name: The native content is still there
    run: docker image inspect -f '{{.Os}}/{{.Architecture}}' alpine:3.22 | grep -c -v s390x
    expect: "1"
solution: |
  docker pull --platform linux/s390x alpine:3.22
  docker image ls --tree alpine:3.22
```

```task
id: drop-platform
title: Remove one platform
goal: "`alpine:3.22` here has content for your own platform and for `linux/s390x`. Remove only the s390x content. `alpine:3.22` must still work on your own platform."
setup: docker pull -q alpine:3.22 >/dev/null; docker pull -q --platform linux/s390x alpine:3.22 >/dev/null
hints:
  - "`docker image ls --tree alpine:3.22` shows which platforms have content."
  - "`docker image rm --platform` needs `--force`."
checks:
  - name: The s390x content is gone, and the platform is still listed with 0B
    run: docker image ls --tree alpine:3.22 | grep 'linux/s390x' | awk '{print $4}'
    expect: 0B
  - name: The native image still runs
    run: docker run --rm --pull never alpine:3.22 echo ok
    expect: ok
solution: |
  docker image rm --platform linux/s390x --force alpine:3.22
```
