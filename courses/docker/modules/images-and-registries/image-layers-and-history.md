---
id: image-layers-and-history
title: Layers and history
summary: An image is not one big file. It is a stack of read-only layers plus a small configuration document. Learn to read both, to tell which build step produced which layer, and why layers make images cheap to store, share and download.
minutes: 14
objectives:
  - Explain a layer as a set of filesystem changes, and why layers never change once built
  - Read an image's layers and configuration with `docker image inspect`
  - Read `docker image history`, including `<missing>` rows and 0 B steps
  - See how images share layers, and what that saves on disk and on the network
sources:
  - title: Understanding the image layers
    url: https://docs.docker.com/get-started/docker-concepts/building-images/understanding-image-layers/
  - title: docker image history
    url: https://docs.docker.com/reference/cli/docker/image/history/
  - title: docker image inspect
    url: https://docs.docker.com/reference/cli/docker/image/inspect/
resources:
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Browse an image layer by layer, see the files each one adds or changes, and spot wasted space."
  - title: "OCI Image Format Specification"
    url: https://github.com/opencontainers/image-spec
    kind: spec
    note: "The formal definition of layers, diff IDs, image configs and manifests."
  - title: "Storage drivers"
    url: https://docs.docker.com/engine/storage/drivers/
    kind: docs
    note: "How Docker stacks layers into one filesystem with copy-on-write, and what that costs when containers write a lot."
  - title: "containerd image store"
    url: https://docs.docker.com/engine/storage/containerd/
    kind: docs
    note: "The image store Docker Engine 29 uses by default, and why image IDs and sizes look different from older versions."
---

## An image is a stack of changes

Think of how an image is built: start from a base system, install a runtime, copy in some files, set a default command. Each step that changes files produces a **layer**: a record of exactly which files were added, modified or deleted by that step. The image is those layers in order, plus a **configuration** that holds everything that is not a file: the default command, environment variables, exposed ports, the user, and a history of how it was built.

When a container starts, Docker stacks the layers on top of each other into one view of the filesystem and adds a thin writable layer for the container. You saw that picture in [[containers-from-zero]]:

```diagram image-layers
```

Two properties follow from this design, and both matter every day:

- **Layers are immutable.** Once built, a layer never changes. A container that "deletes" a file from the image only hides it in its own writable layer.
- **Layers are shared.** A layer is identified by the digest of its content. If ten images start from the same Alpine base, that base is stored once and downloaded once. Pulling a second image based on it only fetches the layers you do not have yet.

```quiz
id: layer-immutable
question: A container deletes `/usr/share/doc` from its image. What happens to the image's layers?
options:
  - The layer that contains `/usr/share/doc` is rewritten without it
  - text: Nothing. The deletion is recorded in the container's writable layer
    correct: true
  - Docker creates a new image version automatically
  - Every container from that image loses the files
explain: Image layers are read-only. The container's own layer records a "whiteout" that hides the files from that container only.
```

## Looking inside with docker image inspect

`docker image inspect` prints an image's full metadata as JSON. It is long, so pick fields with a template:

```sh
docker image inspect -f '{{.Os}}/{{.Architecture}}' nginx:alpine
docker image inspect -f '{{len .RootFS.Layers}} layers' nginx:alpine
docker image inspect -f '{{json .Config.Cmd}} {{json .Config.ExposedPorts}}' nginx:alpine
docker image inspect -f '{{json .RootFS.Layers}}' alpine:3.22
```

```console
$ docker image inspect -f '{{.Os}}/{{.Architecture}}' nginx:alpine
linux/amd64
$ docker image inspect -f '{{len .RootFS.Layers}} layers' nginx:alpine
8 layers
$ docker image inspect -f '{{json .RootFS.Layers}}' alpine:3.22
["sha256:418dccb7d85a63a6aa574439840f7a6fa6fd2321b3e2394568a317735e867d35"]
```

The fields you will use most:

| Field | What it holds |
| --- | --- |
| `.Id` | The image ID. With the containerd image store (the default in Docker Engine 29), it is the digest of the image index or manifest |
| `.RepoTags` and `.RepoDigests` | The names that point to this image, and the digests it was pulled by |
| `.Config` | Everything a container inherits: `Cmd`, `Entrypoint`, `Env`, `User`, `WorkingDir`, `ExposedPorts`, `Labels` |
| `.Os`, `.Architecture` | The platform the image was built for |
| `.RootFS.Layers` | The layers, bottom first, as digests of their **uncompressed** content |

The layer digests here differ from the short IDs you see while pulling: a registry stores and sends layers **compressed**, and names each compressed blob by its own digest. Both identify the same layer content.

## Reading the history

`docker image history` lists the build steps that made an image, newest first:

```console
$ docker image history nginx:alpine
IMAGE          CREATED       CREATED BY                                      SIZE      COMMENT
92885b5a2758   2 weeks ago   CMD ["nginx" "-g" "daemon off;"]                0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   STOPSIGNAL SIGQUIT                              0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   EXPOSE map[80/tcp:{}]                           0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   ENTRYPOINT ["/docker-entrypoint.sh"]            0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   COPY 30-tune-worker-processes.sh /docker-ent…   16.4kB    buildkit.dockerfile.v0
<missing>      2 weeks ago   RUN /bin/sh -c set -x     && addgroup -g 101…   41.2MB    buildkit.dockerfile.v0
<missing>      2 weeks ago   ENV NGINX_VERSION=1.29.1                        0B        buildkit.dockerfile.v0
<missing>      3 weeks ago   CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      3 weeks ago   ADD alpine-minirootfs-3.22.1-x86_64.tar.gz /…   8.51MB    buildkit.dockerfile.v0
```

How to read it:

- **Rows with a size** added files and produced a layer. Here the Alpine base is 8.51 MB and the nginx install is 41.2 MB.
- **0B rows** only changed the configuration (`CMD`, `ENV`, `EXPOSE`…). They are part of the history but add no layer.
- **`<missing>`** in the IMAGE column is normal for images you pulled. Those intermediate steps were built on someone else's machine and exist only as history entries, not as images you can run.
- The bottom rows come from the **base image**. You can see exactly where `alpine` ends and the nginx part begins.

`--no-trunc` shows full commands, and `--format` picks columns. `--human=false` prints sizes in bytes, which is easier to sort in scripts:

```sh
docker image history --no-trunc --format '{{.CreatedBy}}' nginx:alpine | head -3
docker image history --human=false --format '{{.Size}}\t{{.CreatedBy}}' nginx:alpine | sort -n | tail -1
```

```warning History can leak secrets
Every command a Dockerfile runs is written into the history, and anyone who pulls the image can read it. A password passed as a build argument or typed into a `RUN` line is visible to them. [[buildkit-builds]] shows how to use secrets during a build without leaving them behind.
```

```quiz
id: history-0b
question: "In `docker image history`, a row shows `ENV APP_PORT=8080` with a size of 0B. What does that mean?"
options:
  - The step failed
  - text: The step changed only the image configuration, so it added no layer
    correct: true
  - The layer was compressed to nothing
  - The environment variable is empty
explain: Instructions like `ENV`, `CMD` and `EXPOSE` edit the config, not the filesystem.
```

```quiz
id: missing-rows
question: Why does the IMAGE column show `<missing>` for most rows of an image you pulled?
options:
  - The layers failed to download
  - text: Those intermediate steps were built elsewhere and exist only as history, not as local images
    correct: true
  - The image is corrupt and should be pulled again
  - The registry hides them for security
explain: Only the final image travels with a pull. The history remembers each step, but there is no separate image for them.
```

## Sharing in practice

Because layers are content-addressed, sharing happens automatically. `docker system df -v` shows, per image, how much of its size is **shared** with other images and how much is **unique** to it:

```sh
docker system df -v | head -8
```

The same idea speeds up pulls, as you saw with `Already exists` lines in [[containers-from-zero]], and builds, which reuse unchanged layers from a cache ([[writing-dockerfiles]]). It is also why a good Dockerfile puts rarely changing steps first: every image built on top of them can share them.

```command
id: count-layers
question: Print only the number of layers in `redis:alpine`, using `docker image inspect` and a template.
accept:
  - docker image inspect -f '{{len .RootFS.Layers}}' redis:alpine
  - docker image inspect --format '{{len .RootFS.Layers}}' redis:alpine
  - docker inspect -f '{{len .RootFS.Layers}}' redis:alpine
  - docker image inspect -f "{{len .RootFS.Layers}}" redis:alpine
pattern: '^docker (image )?inspect (-f|--format)[ =]([''"])\{\{ ?len \.RootFS\.Layers ?\}\}\3 redis:alpine$'
```

```mistakes
- **Expecting a container's changes to alter its image.** They live in the container's writable layer only.
- **Counting history rows as layers.** 0B rows add no layer. Count `.RootFS.Layers` instead.
- **Treating `<missing>` as an error.** It is normal for pulled images.
- **Putting secrets in build commands.** The history keeps them forever.
```

## Practice

```task
id: count-nginx-layers
title: Count the layers
goal: Pull `nginx:alpine` if you do not have it, and save the number of layers it has, just the number, to `/root/lab/m03/layers.txt`.
hints:
  - "`mkdir -p /root/lab/m03` first."
  - "`len .RootFS.Layers` in a template counts them."
checks:
  - name: layers.txt holds the right number
    run: n=$(docker image inspect -f '{{len .RootFS.Layers}}' nginx:alpine) && [ -n "$n" ] && test "$(cat /root/lab/m03/layers.txt)" = "$n" && echo match
    expect: match
solution: |
  docker pull -q nginx:alpine
  mkdir -p /root/lab/m03
  docker image inspect -f '{{len .RootFS.Layers}}' nginx:alpine > /root/lab/m03/layers.txt
```

```task
id: redis-cmd
title: Save an image's default command
goal: Pull `redis:alpine` if you do not have it, and save its default command, as JSON, to `/root/lab/m03/redis-cmd.json`.
hints:
  - "`json .Config.Cmd` in a template prints it as JSON."
checks:
  - name: redis-cmd.json is valid JSON whose first element is redis-server
    run: jq -r '.[0]' /root/lab/m03/redis-cmd.json
    expect: redis-server
  - name: It matches the image
    run: test "$(jq -c . /root/lab/m03/redis-cmd.json)" = "$(docker image inspect -f '{{json .Config.Cmd}}' redis:alpine)" && echo match
    expect: match
solution: |
  docker pull -q redis:alpine
  mkdir -p /root/lab/m03
  docker image inspect -f '{{json .Config.Cmd}}' redis:alpine > /root/lab/m03/redis-cmd.json
```

```exercise
id: biggest-layer
title: Find the biggest layer
prompt: |
  Write a script that takes an image name and prints the **size in bytes** of its largest layer, a space, and the build step that created it, on one line. For example:

  `8510000 ADD alpine-minirootfs-3.22.1-x86_64.tar.gz / # buildkit`

  Use the full, untruncated command.
file: /root/lab/m03/biggest-layer.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: biggest-layer.sh IMAGE
  image="$1"
lint:
  - name: Reads the image history
    match: 'docker (image )?history'
  - name: Asks for sizes in bytes
    match: '--human=false|-H=false|--human false'
before: docker pull -q nginx:alpine >/dev/null 2>&1; docker pull -q redis:alpine >/dev/null 2>&1; true
checks:
  - name: The size is right for nginx:alpine
    run: test "$(sh /root/lab/m03/biggest-layer.sh nginx:alpine | cut -d' ' -f1)" = "$(docker image history --human=false --format '{{.Size}}' nginx:alpine | sort -n | tail -1)" && echo match
    expect: match
  - name: The size is right for redis:alpine
    run: test "$(sh /root/lab/m03/biggest-layer.sh redis:alpine | cut -d' ' -f1)" = "$(docker image history --human=false --format '{{.Size}}' redis:alpine | sort -n | tail -1)" && echo match
    expect: match
  - name: The line also names the build step, untruncated
    run: out=$(sh /root/lab/m03/biggest-layer.sh nginx:alpine); rest=${out#* }; [ "$out" != "$rest" ] && [ -n "$rest" ] && ! echo "$rest" | grep -q '…' && echo named
    expect: named
solution: |
  #!/bin/sh
  # usage: biggest-layer.sh IMAGE
  image="$1"
  docker image history --no-trunc --human=false --format '{{.Size}} {{.CreatedBy}}' "$image" | sort -n | tail -1
```
