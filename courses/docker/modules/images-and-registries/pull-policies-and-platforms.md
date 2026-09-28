---
id: pull-policies-and-platforms
title: Pull policies and platforms
summary: When does Docker contact the registry, and which variant of an image does it download? Learn the three pull policies, how one tag can hold builds for many CPU architectures, and how to ask for a specific platform.
minutes: 13
objectives:
  - Choose between the `missing`, `always` and `never` pull policies for `run` and `create`
  - Explain a multi-platform image as an index of per-platform manifests
  - Pull and inspect a specific platform with `--platform`
  - Know what happens when you run an image built for another CPU
sources:
  - title: "docker container run: set the pull policy"
    url: https://docs.docker.com/reference/cli/docker/container/run/#pull
  - title: docker image pull
    url: https://docs.docker.com/reference/cli/docker/image/pull/
  - title: Multi-platform builds
    url: https://docs.docker.com/build/building/multi-platform/
  - title: docker buildx imagetools inspect
    url: https://docs.docker.com/reference/cli/docker/buildx/imagetools/inspect/
resources:
  - title: "OCI image index"
    url: https://github.com/opencontainers/image-spec/blob/main/image-index.md
    kind: spec
    note: "The document that lists one manifest per platform under a single tag."
  - title: "containerd image store"
    url: https://docs.docker.com/engine/storage/containerd/
    kind: docs
    note: "Why Docker Engine 29 can keep several platforms of one image side by side, and show them with docker image ls --tree."
  - title: "Docker Hub"
    url: https://hub.docker.com/
    kind: tool
    note: "Each tag on a repository page lists the OS and architecture it was built for."
  - title: "binfmt (tonistiigi/binfmt)"
    url: https://github.com/tonistiigi/binfmt
    kind: tool
    note: "Installs QEMU emulators so a host can run images built for other CPUs, slowly."
---

## When Docker pulls

`docker run` and `docker create` look in the local image store first. What happens next depends on the **pull policy**, set with `--pull`:

| Policy | Behaviour |
| --- | --- |
| `missing` (default) | Pull only if the image is not in the local store. |
| `always` | Check the registry every time, and pull if the tag now points to something new. |
| `never` | Never pull. Fail if the image is not local. |

```console
$ docker run --rm --pull always alpine:3.22 true
3.22: Pulling from library/alpine
Digest: sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
Status: Image is up to date for alpine:3.22
$ docker run --pull never busybox:1.36 true
docker: Error response from daemon: No such image: busybox:1.36
```

- `missing` lets you run images you built yourself and never pushed, and saves network traffic.
- `always` makes sure a moving tag like `nginx:alpine` is current. It costs a registry round trip, and it replaces a local image of the same name with the registry's version.
- `never` suits offline machines and reproducible test runs: nothing is fetched behind your back. With `run`, the failure exits with code 125, like any error from Docker itself.

`docker pull -q` pulls quietly and prints only the full reference, which is handy in scripts. `docker pull -a` pulls **every** tag of a repository, which is rarely what you want.

```quiz
id: pull-always-local
question: You built `myapp:dev` locally and never pushed it. What does `docker run --pull always myapp:dev` do?
options:
  - Runs your local build
  - text: Tries to pull `myapp:dev` from Docker Hub first, which fails or replaces your build
    correct: true
  - Rebuilds the image
  - Ignores `--pull` for local images
explain: "`always` contacts the registry no matter what is local. Use the default, `missing`, for images that exist only on your machine."
```

## One tag, many platforms

The same `alpine:3.22` runs on an x86 laptop, an ARM Mac and a Raspberry Pi, even though their CPUs need different machine code. That works because the tag points to an **image index**: a list with one manifest per **platform**, written `os/architecture[/variant]`, such as `linux/amd64` or `linux/arm64/v8`.

```diagram image-anatomy
```

When you pull, Docker picks the entry that matches the daemon's own platform. You can list what a tag offers without pulling anything:

```console
$ docker buildx imagetools inspect alpine:3.22
Name:      docker.io/library/alpine:3.22
MediaType: application/vnd.oci.image.index.v1+json
Digest:    sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1

Manifests:
  Name:        docker.io/library/alpine:3.22@sha256:eafc1edb…
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/amd64

  Name:        docker.io/library/alpine:3.22@sha256:ad59e9f7…
  MediaType:   application/vnd.oci.image.manifest.v1+json
  Platform:    linux/arm64/v8
  …
```

Check your daemon's platform, and the platform of an image you pulled:

```sh
docker version -f '{{.Server.Os}}/{{.Server.Arch}}'
docker image inspect -f '{{.Os}}/{{.Architecture}}' alpine:3.22
```

```quiz
id: index-digest
question: "`docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22` on an amd64 host and on an arm64 host print the same digest. Why?"
options:
  - The two hosts downloaded identical layers
  - text: It is the digest of the multi-platform index, which is the same everywhere
    correct: true
  - Digests ignore the architecture
  - It is a coincidence
explain: The tag points to the index. Each host then fetches its own platform's manifest and layers, which have different digests.
```

## Asking for another platform

`--platform` on `pull`, `run`, `create` and `build` chooses a platform explicitly. With Docker Engine 29's image store, several platforms of one image can live side by side, and `docker image ls --tree` shows them:

```console
$ docker pull -q --platform linux/arm64 busybox:1.37
docker.io/library/busybox:1.37
$ docker image ls --tree busybox
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
busybox:1.37            bdf57e528e45       6.14MB          1.9MB
├─ linux/amd64          66a6306db78b           0B             0B
├─ linux/arm/v5         88132f86ce62           0B             0B
├─ linux/arm/v6         80ddcd89e4e9           0B             0B
├─ linux/arm/v7         91aa2a66a996           0B             0B
├─ linux/arm64/v8       d82c2ab94640       6.14MB          1.9MB
├─ linux/386            a88c21a22c5d           0B             0B
├─ linux/ppc64le        025d95c7d9b6           0B             0B
├─ linux/riscv64        be2e8702261d           0B             0B
└─ linux/s390x          7f0d4675ec87           0B             0B
$ docker image inspect --platform linux/arm64 -f '{{.Os}}/{{.Architecture}}' busybox:1.37
linux/arm64
```

The rows with 0B are platforms the index lists but you have not downloaded.

Running an image built for another CPU only works if the host can **emulate** that CPU. Docker Desktop ships with QEMU emulation. A plain Linux host without it fails with `exec format error`. Emulation works, but it is much slower, so production hosts should run images built for their own architecture. [[buildkit-builds]] builds images for several platforms at once.

```warning Apple Silicon and amd64-only images
Some images are published only for `linux/amd64`. On an ARM Mac, Docker Desktop runs them under emulation and prints a platform warning, or, if they were pushed as an index, refuses to pull them with `no matching manifest` until you add `--platform linux/amd64`. They work, but slowly, and some programs misbehave. Prefer images that list `linux/arm64`.
```

```command
id: pull-arm
question: Pull the `linux/arm64` variant of `alpine:3.22`.
accept:
  - docker pull --platform linux/arm64 alpine:3.22
  - docker pull --platform=linux/arm64 alpine:3.22
  - docker image pull --platform linux/arm64 alpine:3.22
  - docker pull --platform linux/arm64/v8 alpine:3.22
pattern: '^docker (image )?pull --platform[ =]linux/arm64(/v8)? alpine:3\.22$'
```

```mistakes
- **Using `--pull always` with images you only built locally.** It reaches for the registry and fails or overwrites your build.
- **Expecting `--pull never` to fall back to pulling.** It fails, by design.
- **Assuming every image supports your CPU.** Check its platforms before relying on it.
- **Shipping images you only built on an ARM laptop to amd64 servers.** Build for the servers' platform too.
```

## Practice

```task
id: pull-never
title: Refuse to pull
goal: |
  Make sure `busybox:1.36` is **not** in your local image store. Then try to run it with a pull policy that forbids pulling, and save the exit code of `docker run` to `/root/lab/m03/pull-never-exit.txt`.
hints:
  - "`docker run --pull never busybox:1.36 true; echo $? > /root/lab/m03/pull-never-exit.txt`"
setup: docker rmi busybox:1.36 >/dev/null 2>&1; mkdir -p /root/lab/m03; true
checks:
  - name: The run failed with Docker's own exit code
    run: cat /root/lab/m03/pull-never-exit.txt
    expect: "125"
  - name: busybox:1.36 was not pulled
    run: docker image ls -q busybox:1.36 | wc -l
    expect: "0"
solution: |
  docker rmi busybox:1.36 2>/dev/null
  mkdir -p /root/lab/m03
  docker run --pull never busybox:1.36 true; echo $? > /root/lab/m03/pull-never-exit.txt
```

```task
id: native-platform
title: Match the daemon's platform
goal: Pull `redis:alpine` quietly, then write the platform of the image you got, as `os/architecture`, to `/root/lab/m03/platform.txt`. It should match your daemon's platform.
hints:
  - "`docker image inspect -f '{{.Os}}/{{.Architecture}}' redis:alpine`"
checks:
  - name: platform.txt holds os/architecture
    run: cat /root/lab/m03/platform.txt
    match: 'linux/(amd64|arm64|arm|386|ppc64le|s390x|riscv64)'
  - name: It is the daemon's own platform, and the image's
    run: |
      a=$(cat /root/lab/m03/platform.txt); b=$(docker version -f '{{.Server.Os}}/{{.Server.Arch}}'); c=$(docker image inspect -f '{{.Os}}/{{.Architecture}}' redis:alpine)
      [ "$a" = "$b" ] && [ "$a" = "$c" ] && echo match
    expect: match
solution: |
  docker pull -q redis:alpine
  mkdir -p /root/lab/m03
  docker image inspect -f '{{.Os}}/{{.Architecture}}' redis:alpine > /root/lab/m03/platform.txt
```

```task
id: arm-variant
title: Fetch another platform
goal: Pull the `linux/arm64` variant of `busybox:1.37` into your image store, next to the native one. Look at both with `docker image ls --tree busybox`.
hints:
  - "`--platform linux/arm64` on `docker pull`."
checks:
  - name: The linux/arm64 variant of busybox:1.37 is local
    run: docker image inspect --platform linux/arm64 -f '{{.Os}}/{{.Architecture}}' busybox:1.37
    expect: linux/arm64
solution: |
  docker pull --platform linux/arm64 busybox:1.37
  docker image ls --tree busybox
```
