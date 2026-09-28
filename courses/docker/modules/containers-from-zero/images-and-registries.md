---
id: images-and-registries
title: Images, containers, and registries
summary: Every container starts from an image, and images come from registries. Learn what each of the three is, how an image name is put together, and how to pull images by name and tag.
minutes: 14
objectives:
  - Explain the difference between an image and a container
  - Explain the difference between a registry and a repository
  - Read a full image reference and know what the defaults are
  - Pull, list and inspect images
sources:
  - title: What is an image?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-an-image/
  - title: What is a registry?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-a-registry/
  - title: docker image pull
    url: https://docs.docker.com/reference/cli/docker/image/pull/
resources:
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Explore an image layer by layer and see which files each layer adds, changes or wastes."
  - title: "Docker Hub"
    url: https://hub.docker.com/
    kind: tool
    note: "Search images, read their tags and check which ones are Docker Official Images."
  - title: "Trusted content on Docker Hub"
    url: https://docs.docker.com/docker-hub/image-library/trusted-content/
    kind: docs
    note: "What the Official, Verified Publisher and Sponsored OSS badges mean, and why they matter when picking an image."
  - title: "OCI Image Format Specification"
    url: https://github.com/opencontainers/image-spec
    kind: spec
    note: "The standard behind image manifests, layers and configs. Every registry and runtime speaks it."
  - title: "OCI Distribution Specification"
    url: https://github.com/opencontainers/distribution-spec
    kind: spec
    note: "The HTTP API registries implement, so any client can push and pull from any registry."
---

## Images

An **image** is a standardized package with everything needed to run a container: files, binaries, libraries and configuration, such as which command to run by default. The Docker overview calls it a read-only template for creating containers.

Two principles matter more than anything else about images:

1. **Images are immutable.** Once built, an image never changes. To change something, you make a new image, often by adding your changes on top of an existing one.
2. **Images are made of layers.** Each layer is a set of filesystem changes: files added, changed or removed. Layers are what let you build on other people's work, for example start from the official Python image and add only your code.

## Containers

A **container** is a runnable instance of an image. When Docker creates a container, it adds a thin read-write layer on top of the image's read-only layers. Everything the container writes goes into that layer, and it is thrown away when the container is removed ([[storage]] shows how to keep data).

```diagram image-layers
Many containers can run from one image. The image itself is never modified by them.
```

That is why you can start ten containers from one image and they do not interfere: each has its own writable layer, and they all share the same read-only layers underneath.

```quiz
id: image-immutable
question: Which statement about images is true?
options:
  - text: An image changes whenever a container based on it writes a file
    why: Container writes go to that container's own writable layer.
  - text: An image is an immutable set of layers; changes produce a new image
    correct: true
  - text: An image can only run one container at a time
  - text: A full copy of the image is stored inside each container
    why: The image layers are shared, not copied.
explain: Images are immutable and layered. Containers add their own thin writable layer on top.
```

## Registries and repositories

A **registry** is a central place to store and share images. It can be public or private. **Docker Hub** is the default public registry: when you do not name a registry, Docker uses Docker Hub. Others include Amazon ECR, Azure Container Registry, Google Artifact Registry, GitHub Container Registry and Harbor, and you can run your own.

A registry holds many **repositories**. A repository is a collection of related images, usually the versions of one project, told apart by **tags**. The registry `docker.io` holds the repository `library/nginx`, and that repository contains tags such as `alpine` and `latest`.

```quiz
id: registry-vs-repository
question: What is the relationship between a registry and a repository?
options:
  - They are two names for the same thing
  - A repository contains registries
  - text: A registry contains repositories, and a repository contains tagged images
    correct: true
  - A registry is a single image version
explain: The registry is the service, for example Docker Hub. Repositories group related images, and tags tell those images apart.
```

## Reading an image name

A full image reference has the shape `[HOST[:PORT]/]PATH[:TAG]`, and every part except the repository name has a default:

```diagram image-reference
```

- No host means `docker.io`, which is Docker Hub.
- On Docker Hub, the path is `[NAMESPACE/]REPOSITORY`. No namespace means `library`, the namespace for Docker Official Images.
- No tag means `latest`.

So `nginx` means `docker.io/library/nginx:latest`, and `docker/welcome-to-docker` means `docker.io/docker/welcome-to-docker:latest`.

Every image also has a **digest**, `sha256:` followed by a long hash of its content. A tag is a movable label: a publisher can point `latest` at a new build tomorrow. A digest always means exactly the same bytes. [[images-and-registries]] uses digests to pin images.

```tip Pick images you can trust
Docker Hub marks trusted content: **Docker Official Images** (curated, the usual starting point), **Docker Hardened Images** (minimal and security focused), **Verified Publisher** images from vetted companies, and **Sponsored Open Source** projects. Check the namespace before you pull. `ngnix` is not `nginx`.
```

```quiz
id: expand-redis
question: What does the image name `redis` expand to?
options:
  - "`hub.docker.com/redis:stable`"
  - text: "`docker.io/library/redis:latest`"
    correct: true
  - "`docker.io/redis/redis:latest`"
  - "`library/redis:1`"
explain: No registry means docker.io, no namespace means library, no tag means latest.
```

## Pulling and listing images

`docker pull NAME[:TAG]` downloads an image. Each `Pull complete` line is one layer arriving:

```console
$ docker pull alpine:3.22
3.22: Pulling from library/alpine
9824c27679d3: Pull complete
Digest: sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
Status: Downloaded newer image for alpine:3.22
docker.io/library/alpine:3.22
```

Without a tag, Docker says so and uses `latest`:

```console
$ docker pull busybox
Using default tag: latest
latest: Pulling from library/busybox
80bfbb8a41a2: Pull complete
Digest: sha256:37f7b378a29ceb4c551b1b5582e27747b855bbfaa73fa11914fe0df028dc581f
Status: Downloaded newer image for busybox:latest
docker.io/library/busybox:latest
```

`docker image ls`, or its older alias `docker images`, lists what you have locally. The Docker 29 CLI prints a compact table; older versions, and options such as `--digests`, print the classic `REPOSITORY TAG IMAGE ID CREATED SIZE` columns:

```console
$ docker image ls
IMAGE              ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22        4bcff63911fc       13.3MB         3.8MB
busybox:latest     37f7b378a29c       6.46MB         2.2MB
```

The table layout changes between versions, so scripts should ask for exactly what they need with `-q` (IDs only) or `--format`:

```console
$ docker image ls -q alpine:3.22
4bcff63911fc
$ docker image ls --format '{{.Repository}}:{{.Tag}}'
alpine:3.22
busybox:latest
```

`docker image history` shows an image's layers and the build step that created each one. Add `--no-trunc` to see the full text:

```console
$ docker image history --format '{{.CreatedBy}}' nginx:alpine | head -4
CMD ["nginx" "-g" "daemon off;"]
STOPSIGNAL SIGQUIT
EXPOSE map[80/tcp:{}]
ENTRYPOINT ["/docker-entrypoint.sh"]
```

```quiz
id: pull-complete
question: In `docker pull` output, what does each `Pull complete` line stand for?
options:
  - A container
  - text: One layer of the image
    correct: true
  - A tag
  - A registry mirror
explain: Images download layer by layer, and each line tracks one layer.
```

```quiz
id: digest-stable
question: Which identifier always refers to exactly the same image content?
options:
  - text: The tag `latest`
    why: Publishers move tags to newer images all the time.
  - The repository name
  - text: The digest `sha256:…`
    correct: true
  - The container name
explain: A digest is computed from the content itself, so it cannot point anywhere else. Tags are labels that can move.
```

```mistakes
- **Believing a running container changes its image.** Writes go to the container's writable layer. The image stays exactly as it was.
- **Assuming `latest` means newest.** It is only the default tag name. The publisher decides what it points to.
- **Mixing up `docker rm` and `docker rmi`.** `rm` removes containers; `rmi` (or `docker image rm`) removes images.
- **Comparing `DISK USAGE` with the download size.** It counts the compressed layers plus their unpacked copies; `CONTENT SIZE` is close to what was downloaded.
```

## Practice

```task
id: pull-two
title: Pull by tag and by default tag
goal: Pull `alpine` with the tag `3.22`, and pull `busybox` without giving a tag. The button below removes any copies you already have, so you see the pulls happen.
setup: docker rmi -f alpine:3.22 busybox:latest >/dev/null 2>&1; true
hints:
  - "`docker pull IMAGE:TAG` pulls a specific tag."
  - "Leaving the tag out pulls `latest`."
checks:
  - name: alpine:3.22 is in the local image store
    run: docker image ls -q alpine:3.22 | wc -l
    expect: "1"
  - name: busybox:latest is in the local image store
    run: docker image ls -q busybox:latest | wc -l
    expect: "1"
solution: |
  docker pull alpine:3.22
  docker pull busybox
```

```task
id: nginx-history
title: Read an image's history
goal: |
  Pull `nginx:alpine`, then save the build steps behind its layers, one per line and not truncated, to `/root/lab/m01/nginx-history.txt`.
hints:
  - "`docker image history` has `--no-trunc` and `--format '{{.CreatedBy}}'`."
  - "Create the folder with `mkdir -p /root/lab/m01` if it does not exist yet."
checks:
  - name: The file lists nginx's build steps, including its default command
    run: grep -c 'CMD \["nginx"' /root/lab/m01/nginx-history.txt
    match: '[1-9]\d*'
solution: |
  mkdir -p /root/lab/m01
  docker pull nginx:alpine
  docker image history --no-trunc --format '{{.CreatedBy}}' nginx:alpine > /root/lab/m01/nginx-history.txt
```
