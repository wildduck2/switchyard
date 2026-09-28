---
id: buildx-and-builders
title: Buildx, BuildKit, and builders
summary: "`docker build` is a client for a build server. Learn how Buildx and BuildKit split the work, what a builder and a driver are, how to create and switch builders, and how to build one image for several CPU architectures at once."
minutes: 15
objectives:
  - Explain the split between Buildx, the client, and BuildKit, the build server
  - List, inspect, create, select and remove builders
  - Tell the `docker` driver from the `docker-container` driver, and when each fits
  - Build and push a multi-platform image with `--platform`
sources:
  - title: Docker Build overview
    url: https://docs.docker.com/build/concepts/overview/
  - title: Builders
    url: https://docs.docker.com/build/builders/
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

Every `docker build` you ran so far went through two programs:

- **Buildx** is the client: the `docker build` command itself (a shorthand for `docker buildx build`). It reads your options, sends the context, and shows progress.
- **BuildKit** is the server that actually builds: it parses the Dockerfile, schedules steps in parallel, manages the cache and writes the result.

A **builder** is one BuildKit instance that Buildx can use. Every Docker installation has one called `default`, running inside the Docker daemon itself:

```console
$ docker buildx version
github.com/docker/buildx v0.37.1 0b265a9f62db554fa9aba6dd19e1bd5704bc7d8a
$ docker buildx ls
NAME/NODE     DRIVER/ENDPOINT   STATUS    BUILDKIT   PLATFORMS
default*      docker
 \_ default    \_ default       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

The `*` marks the builder that `docker build` uses when you do not say otherwise.

```diagram buildx-builders
```

## Drivers

How a builder runs is its **driver**:

| Driver | Where BuildKit runs | Good for |
| --- | --- | --- |
| `docker` | inside the Docker daemon | everyday builds; results land straight in the image store |
| `docker-container` | in a container started from `moby/buildkit` | a BuildKit version you choose, the s3 and azblob cache backends, custom BuildKit configuration |
| `kubernetes` | in pods of a Kubernetes cluster | shared build farms |
| `remote` | a BuildKit daemon you run yourself | anything else |

Create a `docker-container` builder, start it right away with `--bootstrap`, and look at it:

```sh
docker buildx create --name learnbuilder --driver docker-container --bootstrap
docker buildx ls
docker ps --filter name=buildx_buildkit
```

```console
$ docker buildx ls
NAME/NODE           DRIVER/ENDPOINT                   STATUS    BUILDKIT   PLATFORMS
learnbuilder        docker-container
 \_ learnbuilder0    \_ unix:///var/run/docker.sock   running   v0.32.2    linux/amd64 (+2), linux/arm64, linux/arm (+2), linux/ppc64le, (3 more)
default*            docker
 \_ default          \_ default                       running   v0.33.0    linux/amd64 (+2), linux/arm64, linux/ppc64le, linux/s390x, (2 more)
```

The builder is an ordinary container named `buildx_buildkit_learnbuilder0`, started from `moby/buildkit:buildx-stable-1`, so its BuildKit version is not the Engine's. Choosing a builder:

- `docker buildx use learnbuilder` makes it the **selected** builder, the one later `docker buildx build` and `docker compose build` commands use, and `docker buildx use default` switches back. Plain `docker build` ignores it: it always uses `default`, unless `--builder` or the `BUILDX_BUILDER` environment variable names another.
- `docker build --builder learnbuilder .` uses it for one build only.
- `docker buildx inspect NAME` shows its details, and `docker buildx rm NAME` removes it.

A `docker-container` builder keeps its results **inside its own container**. To use an image it built, add `--load` (copy it into the image store) or `--push` (send it to a registry); otherwise you get a warning that the result stays in the build cache only.

```quiz
id: builder-store
question: You build with a `docker-container` builder and no output options. Where is the image?
options:
  - In the image store, as with any build
  - text: Only in the builder's cache, unless you add `--load` or `--push`
    correct: true
  - Pushed to Docker Hub
  - Nowhere, the build fails
explain: The builder runs outside the daemon. Its results must be exported explicitly.
```

## One image, several platforms

[[images-and-registries]] showed that one tag can hold builds for several CPU architectures. `--platform` builds them in one go:

```sh
docker buildx build --platform linux/amd64,linux/arm64 -t localhost:5000/learn/multi:1 --push .
docker buildx imagetools inspect localhost:5000/learn/multi:1
```

BuildKit runs the Dockerfile once per platform and pushes an image index. Two things to know:

- Steps that only **copy files** work for any platform. Steps that **run programs** (`RUN`) need either a builder on that architecture or **emulation** through QEMU. Without it, an arm64 `RUN` on an amd64 machine fails with `exec format error`. Docker Desktop includes emulation, and so does the `moby/buildkit` image a `docker-container` builder runs; on other Linux hosts, the `tonistiigi/binfmt` image installs it for the default builder. [[multi-platform-and-cache]] looks at both.
- Emulated builds are slow. Languages that cross-compile, like Go and Rust, can build every platform natively by reading `TARGETARCH`, which Lesson 3 covers.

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

```command
id: use-builder
question: Make the builder named `learnbuilder` the selected builder, for later `docker buildx build` commands.
accept:
  - docker buildx use learnbuilder
  - docker builder use learnbuilder
pattern: '^docker (buildx|builder) use learnbuilder$'
```

```mistakes
- **Forgetting `--load` with a container builder**, then looking for the image in `docker images`.
- **Leaving a test builder selected.** Later `docker buildx build` and `docker compose build` commands silently use it. Check the `*` in `docker buildx ls`.
- **Expecting `docker build` to follow `docker buildx use`.** It keeps using `default`; pass `--builder`, or build with `docker buildx build`.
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
setup: docker buildx rm learnbuilder >/dev/null 2>&1; true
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
id: multi-platform
title: Push a multi-platform image
goal: |
  Start `registry:3` as `registry` on port 5000 if it is not running. In `/root/lab/m05/multi`, create `note.txt` containing `multi`, and a Dockerfile based on `alpine:3.22` that copies it to `/note.txt` and prints it by default. Build it for **linux/amd64 and linux/arm64** in one command and push it as `localhost:5000/learn/multi:1`.
hints:
  - "`--platform linux/amd64,linux/arm64` and `--push`."
  - The Dockerfile only copies files, so no emulation is needed.
setup: docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; docker start registry >/dev/null; sleep 1
checks:
  - name: The registry has an index with amd64 and arm64
    run: |
      curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/multi/manifests/1 | jq -r '.manifests[] | select(.platform.os == "linux") | .platform.os + "/" + .platform.architecture' | sort | tr '\n' ' '
    expect: linux/amd64 linux/arm64
  - name: The native image prints multi
    run: docker run --rm localhost:5000/learn/multi:1
    expect: multi
solution: |
  mkdir -p /root/lab/m05/multi && cd /root/lab/m05/multi
  echo multi > note.txt
  printf 'FROM alpine:3.22\nCOPY note.txt /note.txt\nCMD ["cat", "/note.txt"]\n' > Dockerfile
  docker buildx build --platform linux/amd64,linux/arm64 -t localhost:5000/learn/multi:1 --push .
  cd /root
```
