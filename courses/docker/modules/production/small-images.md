---
id: small-images
title: Small and lean images
summary: Smaller images pull faster, start faster, cost less to store, and contain fewer things that can be vulnerable. Learn where image size really comes from, how to find the heavy layers, and the handful of techniques that remove most of it, from choosing the base image to multi-stage builds.
minutes: 14
objectives:
  - Find where the size of an image comes from with `docker history` and `docker image inspect`
  - "Choose a base image: full distribution, Alpine, slim, distroless or scratch"
  - Keep temporary files out of layers by creating and deleting them in one `RUN`
  - Ship only the build result with a multi-stage build
sources:
  - title: Building best practices
    url: https://docs.docker.com/build/building/best-practices/
  - title: "Building best practices: choose the right base image"
    url: https://docs.docker.com/build/building/best-practices/#choose-the-right-base-image
resources:
  - title: "Building best practices: don't install unnecessary packages"
    url: https://docs.docker.com/build/building/best-practices/#dont-install-unnecessary-packages
    kind: docs
    note: "Fewer packages: smaller, faster, and less to patch."
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Explore each layer and see wasted space, such as files added and deleted later."
  - title: "distroless images"
    url: https://github.com/GoogleContainerTools/distroless
    kind: tool
    note: "Runtime-only base images for statically and dynamically linked applications."
  - title: "Docker Hardened Images"
    url: https://docs.docker.com/dhi/
    kind: docs
    note: "Minimal bases with SBOMs, from Docker."
---

## Where size comes from

An image's size is the sum of its layers. Two commands show which ones matter:

```sh
docker image inspect -f '{{.Size}}' app:1
docker history --format '{{.Size}}\t{{.CreatedBy}}' app:1
```

Usually a few layers dominate: the base image, a package install, dependencies, and anything copied in without a `.dockerignore`.

## The base image

| Base | Size (roughly) | Notes |
| --- | --- | --- |
| `debian`, `ubuntu` | 30 to 80 MB | full package manager and shell, glibc |
| `*-slim` variants | trimmed Debian | fewer packages, same glibc |
| `alpine` | about 8 MB | musl libc and BusyBox; most things work, some native modules need care |
| distroless | a few MB plus a runtime | no shell, no package manager |
| `scratch` | 0 | only for static binaries ([[buildkit-builds]]) |

Language images come in the same flavors: `python:3.12` versus `python:3.12-slim` versus `python:3.12-alpine`. Pick the smallest one your application runs on reliably, and test it.

## Temporary files never belong in a layer

Every `RUN` becomes a layer. A file created in one `RUN` and deleted in the next is still in the first layer:

```dockerfile
RUN dd if=/dev/urandom of=/big bs=1M count=20
RUN rm /big                     # the 20 MB are still in the image
```

Create, use and delete in **one** step:

```dockerfile
RUN dd if=/dev/urandom of=/big bs=1M count=20 && sha256sum /big > /big.sha && rm /big
```

The same rule gives the common package manager patterns: `apk add --no-cache ...` on Alpine, and `apt-get update && apt-get install -y --no-install-recommends ... && rm -rf /var/lib/apt/lists/*` on Debian, all in one `RUN`. Cache mounts from [[buildkit-builds]] are even better for build-time caches.

```quiz
id: rm-layer
question: A Dockerfile downloads a 200 MB archive in one RUN, extracts it, and deletes it in the next RUN. How much does the archive add to the image?
options:
  - Nothing, it was deleted
  - text: 200 MB, because the first layer still contains it
    correct: true
  - 100 MB, because layers are compressed
  - It depends on the storage driver
explain: Download, extract and delete in the same RUN, or use a multi-stage build.
```

## Multi-stage: ship only the result

The strongest technique is to not ship the build environment at all ([[buildkit-builds]]). Compilers, dependency caches, source code and test tools stay in a build stage; the final stage copies the result:

```dockerfile
FROM alpine:3.22 AS build
RUN head -c 30000000 /dev/urandom > toolchain.bin && sha256sum toolchain.bin | cut -c1-16 > /artifact.txt

FROM alpine:3.22
COPY --from=build /artifact.txt /artifact.txt
CMD ["cat", "/artifact.txt"]
```

Other habits that add up:

- a `.dockerignore` that keeps `.git`, `node_modules`, build output and local data out of the context ([[writing-dockerfiles]])
- no editors, debuggers or `curl` "just in case"; use a debug sidecar ([[debugging]])
- one application per image

```quiz
id: smallest-base
question: A Go program compiled as a static binary needs no shell or libraries. What is the smallest base for its final stage?
options:
  - "`alpine`"
  - "`debian:slim`"
  - text: "`scratch`"
    correct: true
  - "`golang`"
explain: Add CA certificates or time zone data by copying them in if the program needs them.
```

```command
id: history-size-cmd
question: Show the size and the creating instruction of every layer of `app:1`, separated by a tab.
accept:
  - docker history --format '{{.Size}}\t{{.CreatedBy}}' app:1
  - docker image history --format '{{.Size}}\t{{.CreatedBy}}' app:1
  - docker history --format "{{.Size}}\t{{.CreatedBy}}" app:1
pattern: '^docker (image )?history --format[ =](''|")\{\{\.Size\}\}\\t\{\{\.CreatedBy\}\}(''|") app:1$'
```

```mistakes
- **Deleting files in a later `RUN`** and expecting a smaller image.
- **Build tools in the runtime image.** Use a multi-stage build.
- **A large base image by default.** Start small and add only what fails.
- **Choosing the smallest base without testing**, then chasing musl or missing-library bugs in production.
```

## Practice

```task
id: lean
title: The 20 MB that should not be there
goal: |
  `/root/lab/m11/lean/Dockerfile` creates a 20 MB file in one `RUN` and deletes it in the next. Fix it so the file never lands in a layer, keeping the `CMD`, and build it as `lean:1.0`. The button below writes the original Dockerfile.
setup: |
  mkdir -p /root/lab/m11/lean && cd /root/lab/m11/lean
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big bs=1M count=20\nRUN rm /big\nCMD ["echo", "lean ok"]\n' > Dockerfile
checks:
  - name: lean:1.0 runs
    run: docker run --rm lean:1.0
    expect: lean ok
  - name: It is less than 5 MB bigger than alpine:3.22
    run: '[ "$(docker image inspect -f "{{.Size}}" lean:1.0)" -lt "$(( $(docker image inspect -f "{{.Size}}" alpine:3.22) + 5000000 ))" ] && echo lean'
    expect: lean
solution: |
  cd /root/lab/m11/lean
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big bs=1M count=20 && rm /big\nCMD ["echo", "lean ok"]\n' > Dockerfile
  docker build -t lean:1.0 .
  cd /root
```

```exercise
id: slim-build
title: Keep the toolchain out
prompt: |
  This Dockerfile needs a 30 MB "toolchain" to produce a tiny artifact, and ships both. Rewrite it so the final image contains only the artifact on top of `alpine:3.22`, still printing it by default.

  The checker compares the size with `alpine:3.22` and searches the image for the toolchain.
file: /root/lab/m11/slim/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  WORKDIR /build
  RUN head -c 30000000 /dev/urandom > toolchain.bin
  RUN sha256sum toolchain.bin | cut -c1-16 > /artifact.txt
  CMD ["cat", "/artifact.txt"]
lint:
  - name: Uses a build stage
    match: '^FROM .* AS '
checks:
  - name: It prints a 16-character artifact
    run: cd /root/lab/m11/slim && docker build -q -t slim:check . >/dev/null && docker run --rm slim:check
    match: '[0-9a-f]{16}'
  - name: It is less than 1 MB bigger than alpine:3.22
    run: '[ "$(docker image inspect -f "{{.Size}}" slim:check)" -lt "$(( $(docker image inspect -f "{{.Size}}" alpine:3.22) + 1000000 ))" ] && echo slim'
    expect: slim
  - name: The toolchain is nowhere in the image
    run: docker run --rm slim:check sh -c 'find / -name toolchain.bin -not -path "/proc/*" 2>/dev/null | wc -l'
    expect: "0"
solution: |
  FROM alpine:3.22 AS build
  WORKDIR /build
  RUN head -c 30000000 /dev/urandom > toolchain.bin && sha256sum toolchain.bin | cut -c1-16 > /artifact.txt

  FROM alpine:3.22
  COPY --from=build /artifact.txt /artifact.txt
  CMD ["cat", "/artifact.txt"]
```
