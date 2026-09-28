---
id: names-tags-and-digests
title: Names, tags, and digests
summary: The same image can go by many names. Learn the full grammar of an image reference, why a tag is only a movable label, what a digest identifies, and how to pin an image so that every deployment runs exactly the same bytes.
minutes: 14
objectives:
  - Take any image reference apart into registry, namespace, repository, tag and digest
  - Add names to an image with `docker tag`, and know that tags are pointers
  - Find an image's digest and run or pull it by digest
  - Choose between tags and digests for development and for deployment
sources:
  - title: "Build, tag, and publish an image: tagging images"
    url: https://docs.docker.com/get-started/docker-concepts/building-images/build-tag-and-publish-an-image/
  - title: "Running containers: image references"
    url: https://docs.docker.com/engine/containers/run/#image-references
  - title: docker image tag
    url: https://docs.docker.com/reference/cli/docker/image/tag/
  - title: "docker image pull: pull an image by digest"
    url: https://docs.docker.com/reference/cli/docker/image/pull/#pull-an-image-by-digest-immutable-identifier
resources:
  - title: "OCI Distribution Specification"
    url: https://github.com/opencontainers/distribution-spec
    kind: spec
    note: "Defines tags and digests on the wire, including the exact characters a tag may contain."
  - title: "OCI Image Format Specification"
    url: https://github.com/opencontainers/image-spec
    kind: spec
    note: "Explains descriptors and digests: why a digest names content and can never point anywhere else."
  - title: "Trusted content on Docker Hub"
    url: https://docs.docker.com/docker-hub/image-library/trusted-content/
    kind: docs
    note: "Official and Verified Publisher namespaces, so you know whose image a name really points to."
  - title: "Docker Hub"
    url: https://hub.docker.com/
    kind: tool
    note: "Every repository page lists its tags with their digests and supported platforms."
---

## The full reference

[[containers-from-zero]] introduced the short version. Here is every part of an image reference:

```text
[REGISTRY[:PORT]/][NAMESPACE/]REPOSITORY[:TAG][@DIGEST]
```

```diagram image-reference
```

| Part | Default | Examples |
| --- | --- | --- |
| Registry host, optional port | `docker.io` | `ghcr.io`, `localhost:5000`, `registry.example.com:8443` |
| Namespace, one or more path parts | `library` on Docker Hub | `grafana`, `dockersamples`, `myorg/team` |
| Repository | none, required | `nginx`, `example-voting-app-vote` |
| Tag | `latest` | `alpine`, `1.29`, `pr-311` |
| Digest | none | `sha256:4bcf…` |

How Docker decides that the first part is a registry: it contains a dot or a colon, or it is `localhost`. So `localhost:5000/learn/app` goes to a registry on your machine, while `learn/app` is the `learn` namespace on Docker Hub.

Two rules trip people up:

- **Repository names are lowercase.** `docker tag alpine Learn/Base:1` fails with `repository name (Base) must be lowercase`. The error names only `Base` because a first part with capital letters counts as a registry host.
- **Tags** may use letters, digits, `_`, `.` and `-`, up to 128 characters, and cannot start with `.` or `-`. No slashes.

```quiz
id: registry-part
question: Which reference is pulled from a registry other than Docker Hub?
options:
  - "`grafana/grafana:12.1`"
  - "`library/alpine`"
  - text: "`ghcr.io/dockersamples/example-voting-app-vote:pr-311`"
    correct: true
  - text: "`myorg/team/app:1.0`"
    why: Without a dot, a colon or `localhost` in the first part, it is a Docker Hub path. Docker Hub only allows one namespace level, so this one would fail.
explain: The first part, `ghcr.io`, contains a dot, so Docker treats it as a registry host.
```

## Tags are pointers

`docker tag SOURCE TARGET` adds another name to an existing image. Nothing is copied: both names point at the same image ID.

```console
$ docker tag alpine:3.22 learn/base:1
$ docker tag alpine:3.22 learn/base:1.0
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' | sort
alpine:3.22 506b153707c2
learn/base:1 506b153707c2
learn/base:1.0 506b153707c2
```

The same is true in a registry. A tag is a label that its owner can move to a new image at any time. `nginx:alpine` today and `nginx:alpine` next month are different images. That is exactly what you want in development (you get fixes) and exactly what you do not want when you need two servers to run the same thing.

```tip Tag conventions
Publishers usually keep several tags on one image: `1.29.1`, `1.29`, `1` and `latest` may all point to the same build. More specific tags move less often. `latest` is just a name, with no promise that it is the newest.
```

## Digests name the content

A **digest** is the SHA-256 hash of an image's manifest (or index, for multi-platform images). Change a single byte in any layer or in the config and the digest changes. So a digest can only ever refer to one exact image.

```console
$ docker image inspect -f '{{json .RepoDigests}}' alpine:3.22
["alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1"]
$ docker images --digests alpine
REPOSITORY   TAG       DIGEST                                                                    IMAGE ID       CREATED       SIZE
alpine       3.22      sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1   4bcff63911fc   3 weeks ago   13.3MB
```

`RepoDigests` lists every name that points to this content, so after `docker tag alpine:3.22 learn/base:1` it holds a `learn/base@sha256:…` entry too, with the same digest. To get the reference for one name, ask `docker images` for that name:

```console
$ docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22
alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
```

Use a digest anywhere you would use a tag, after `@`:

```sh
d=$(docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22)
echo "$d"
docker run --rm "$d" echo pinned
```

When a reference has both, like `alpine:3.22@sha256:…`, the digest decides and the tag is only a comment for humans. That form is popular in deployment files because it stays readable and exact.

```quiz
id: digest-change
question: A publisher rebuilds `app:2.0` with a security fix and pushes it under the same tag. What happens to references by digest to the old build?
options:
  - They now resolve to the new build
  - text: They still resolve to the old build, as long as the registry keeps it
    correct: true
  - They fail until you update the digest
  - They resolve to whichever build is smaller
explain: A digest is computed from the content, so it cannot follow a tag to new content. Pinning gives you repeatability, and you update the digest deliberately to take a fix.
```

```quiz
id: tag-plus-digest
question: What does `docker pull redis:7.4@sha256:9f4e…` download if `7.4` currently points to a different image?
options:
  - The image that `7.4` points to now
  - text: The image with digest `sha256:9f4e…`
    correct: true
  - Both images
  - Nothing, it is an error
explain: When both are given, the digest wins. The tag is kept only as a readable hint.
```

## When to use which

| Situation | Use |
| --- | --- |
| Trying things out, local development | a tag, often a fairly specific one such as `nginx:1.29-alpine` |
| CI builds and production deployments | a digest, or `tag@digest`, so every host runs the same bytes |
| Your own releases | an immutable version tag per build, such as `1.4.2` or a git SHA, plus convenience tags |

```command
id: digests-flag
question: List your local `alpine` images together with their digests.
accept:
  - docker images --digests alpine
  - docker image ls --digests alpine
  - docker images alpine --digests
  - docker image ls alpine --digests
pattern: '^docker (images|image ls) (--digests alpine|alpine --digests)$'
```

```mistakes
- **Assuming `latest` is the newest.** It is a default name. The publisher decides what it points to.
- **Expecting a tag to pin a version forever.** Tags move. Use a digest for repeatable deployments.
- **Uppercase repository names.** They are invalid.
- **Reading `learn/app` as a local image.** Without a registry host it means Docker Hub. A local registry needs `localhost:5000/learn/app`.
```

## Practice

```task
id: fqn
title: Expand a short name
goal: Write the fully qualified reference that the short name `nginx` expands to into `/root/lab/m03/fqn.txt`, including registry, namespace, repository and tag.
hints:
  - Four parts, three defaults.
checks:
  - name: fqn.txt holds the full reference
    run: cat /root/lab/m03/fqn.txt
    expect: docker.io/library/nginx:latest
solution: |
  mkdir -p /root/lab/m03
  echo docker.io/library/nginx:latest > /root/lab/m03/fqn.txt
```

```task
id: by-digest
title: Run an image by its digest
goal: Find the digest reference of `alpine:3.22` (pull it first if needed), then run a container named `by-digest` from that digest reference, printing `pinned`. Keep the container.
hints:
  - "`docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22` prints `alpine@sha256:…`."
checks:
  - name: by-digest was created from a digest reference
    run: docker inspect -f '{{.Config.Image}}' by-digest
    match: 'alpine@sha256:[a-f0-9]{64}'
  - name: It is the digest of alpine:3.22, and it printed pinned
    run: echo "$(docker inspect -f '{{.Config.Image}}' by-digest | grep -c "$(docker images --digests --format '{{.Digest}}' alpine:3.22)") $(docker logs by-digest)"
    expect: 1 pinned
solution: |
  docker pull -q alpine:3.22
  d=$(docker images --digests --format '{{.Repository}}@{{.Digest}}' alpine:3.22)
  docker run --name by-digest "$d" echo pinned
```

```task
id: two-tags
title: One image, three names
goal: Give `alpine:3.22` two more names, `learn/base:1` and `learn/base:1.0`, and confirm that all three share one image ID.
checks:
  - name: learn/base:1 and learn/base:1.0 exist
    run: docker image inspect -f ok learn/base:1 learn/base:1.0 | wc -l
    expect: "2"
  - name: All three names point to the same image
    run: docker image inspect -f '{{.Id}}' alpine:3.22 learn/base:1 learn/base:1.0 | sort -u | wc -l
    expect: "1"
solution: |
  docker tag alpine:3.22 learn/base:1
  docker tag alpine:3.22 learn/base:1.0
  docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}'
```
