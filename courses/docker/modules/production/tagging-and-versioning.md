---
id: tagging-and-versioning
title: Tagging and versioning
summary: Tags are how people talk about images, and digests are how machines stay sure. Learn a tagging scheme that gives users convenient moving tags and deployments immutable ones, label images with where they came from, push every tag at once, and deploy by digest when it must never change.
minutes: 13
objectives:
  - Tag one build with several semantic version tags
  - Explain why `latest` and other moving tags are wrong for deployments
  - Add OCI labels for version, source and revision
  - Push all tags at once, and run an image by its digest
sources:
  - title: Build, tag, and publish an image
    url: https://docs.docker.com/get-started/docker-concepts/building-images/build-tag-and-publish-an-image/
  - title: "Building best practices: pin base image versions"
    url: https://docs.docker.com/build/building/best-practices/#pin-base-image-versions
  - title: "docker image push: --all-tags"
    url: https://docs.docker.com/reference/cli/docker/image/push/#all-tags
resources:
  - title: "Semantic Versioning"
    url: https://semver.org/
    kind: spec
    note: "MAJOR.MINOR.PATCH, and what each number promises."
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: spec
    note: "The standard org.opencontainers.image.* keys for labels and annotations."
  - title: "docker/metadata-action"
    url: https://github.com/docker/metadata-action
    kind: tool
    note: "Generates tags and OCI labels from Git refs in GitHub Actions."
  - title: "Dockerfile reference: LABEL"
    url: https://docs.docker.com/reference/dockerfile/#label
    kind: reference
    note: "Metadata as key-value pairs, readable with docker image inspect."
---

## Moving tags and fixed tags

Release `1.4.2` of an application gets several tags on the **same** image:

```sh
docker build \
  -t localhost:5000/shop-api:1.4.2 \
  -t localhost:5000/shop-api:1.4 \
  -t localhost:5000/shop-api:1 \
  .
```

- `1.4.2` never moves. It always means this build.
- `1.4` moves to each new patch release: "the latest 1.4, with fixes".
- `1` moves to each new minor release: "the latest compatible version".
- `latest` usually means "the newest build of anything", which is fine for trying things and dangerous for deployments.

```diagram tag-scheme
```

Users pick the level of change they accept. Deployments should pin the most precise tag, or better, the digest: a server that restarts and pulls `:1` may come back with different code than its neighbors.

```quiz
id: latest-deploy
question: Why is deploying `myapp:latest` risky?
options:
  - latest images are slower
  - text: The tag moves, so different servers or restarts can run different code
    correct: true
  - latest is not allowed in production
  - It skips the image cache
explain: Deploy an exact version tag or a digest.
```

## Labels: where did this come from?

OCI defines standard label keys, so tools can read them:

```dockerfile
ARG VERSION=dev
ARG REVISION=unknown
LABEL org.opencontainers.image.version=$VERSION \
      org.opencontainers.image.revision=$REVISION \
      org.opencontainers.image.source=https://github.com/example/shop-api
```

```console
$ docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' localhost:5000/shop-api:1
1.4.2
```

When a container misbehaves at 3 a.m., the revision label tells you exactly which commit it runs.

## Pushing and pinning

```console
$ docker push --all-tags localhost:5000/shop-api
$ curl -s localhost:5000/v2/shop-api/tags/list
{"name":"shop-api","tags":["1","1.4","1.4.2"]}
```

Every image has a **manifest digest**. Once the image is pushed, `name@digest` names exactly those bytes, on any host, and never moves:

```console
$ docker images --digests --format '{{.Repository}}@{{.Digest}}' localhost:5000/shop-api:1.4.2
localhost:5000/shop-api@sha256:9e928cebac6bf519517b9b30dec3474fdfea658d7d2cf8ba4e94d1cc78f7417b
$ docker run --rm localhost:5000/shop-api@sha256:9e928ceb...
shop-api
```

```quiz
id: tag-moves
question: You release 1.4.3 and push the tags 1.4.3, 1.4 and 1. What does `shop-api:1.4.2` now refer to?
options:
  - text: The same image as before; only 1.4 and 1 moved
    correct: true
  - The new 1.4.3 image
  - Nothing, it was deleted
  - The previous minor version
explain: Exact version tags are never reused.
```

```command
id: push-all-cmd
question: Push every local tag of the repository `localhost:5000/shop-api`.
accept:
  - docker push --all-tags localhost:5000/shop-api
  - docker push -a localhost:5000/shop-api
  - docker image push --all-tags localhost:5000/shop-api
pattern: '^docker (image )?push (--all-tags|-a) localhost:5000/shop-api$'
```

```mistakes
- **Deploying `latest`** or other moving tags.
- **Reusing a version tag** for a different build. Consumers cache it and never see the change.
- **No labels**, so nobody can tell which commit an image came from.
- **Tagging by hand** in CI. Generate tags from Git tags and commits.
```

## Practice

```task
id: shop-api
title: A release with three tags
goal: |
  The button below starts `registry:3` on port 5000. In `/root/lab/m11/shop-api`, write a Dockerfile `FROM alpine:3.22` that labels the image with `org.opencontainers.image.version` from a build argument `VERSION` and prints `shop-api` by default. Build version **1.4.2** tagged `localhost:5000/shop-api:1.4.2`, `:1.4` and `:1`, and push all tags at once.
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: The label says 1.4.2
    run: docker image inspect -f '{{index .Config.Labels "org.opencontainers.image.version"}}' localhost:5000/shop-api:1
    expect: 1.4.2
  - name: The registry has all three tags on one digest
    run: 'curl -s localhost:5000/v2/shop-api/tags/list | jq -r ''.tags | sort | join(",")''; for t in 1 1.4 1.4.2; do curl -sI -H ''Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json'' localhost:5000/v2/shop-api/manifests/$t | grep -i docker-content-digest; done | sort -u | wc -l'
    expect: |-
      1,1.4,1.4.2
      1
solution: |
  mkdir -p /root/lab/m11/shop-api && cd /root/lab/m11/shop-api
  printf 'FROM alpine:3.22\nARG VERSION=dev\nLABEL org.opencontainers.image.version=$VERSION\nCMD ["echo", "shop-api"]\n' > Dockerfile
  docker build --build-arg VERSION=1.4.2 -t localhost:5000/shop-api:1.4.2 -t localhost:5000/shop-api:1.4 -t localhost:5000/shop-api:1 .
  docker push --all-tags localhost:5000/shop-api
  cd /root
```

```exercise
id: release-script
title: A release script
prompt: |
  Write `release.sh VERSION`, for versions like `2.3.1`. It builds the Dockerfile in `/root/lab/m11/release` with the build argument `VERSION`, tags the image `localhost:5000/notes:X.Y.Z`, `:X.Y` and `:X`, and pushes all of them.

  The checker releases 2.3.1, then 2.4.0, and checks where each tag points.
file: /root/lab/m11/release.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: release.sh X.Y.Z
  set -e
  v="$1"
lint:
  - name: Uses the build argument
    match: '--build-arg[ =]VERSION'
before: |
  mkdir -p /root/lab/m11/release && cd /root/lab/m11/release
  printf 'FROM alpine:3.22\nARG VERSION=dev\nLABEL org.opencontainers.image.version=$VERSION\nRUN echo $VERSION > /version\nCMD ["cat", "/version"]\n' > Dockerfile
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
checks:
  - name: Releasing 2.3.1 and then 2.4.0 works
    run: sh /root/lab/m11/release.sh 2.3.1 >/dev/null 2>&1 && sh /root/lab/m11/release.sh 2.4.0 >/dev/null 2>&1 && curl -s localhost:5000/v2/notes/tags/list | jq -r '.tags | sort | join(",")'
    expect: 2,2.3,2.3.1,2.4,2.4.0
  - name: 2 and 2.4 point to 2.4.0, 2.3 stays at 2.3.1
    run: for t in 2 2.4 2.3; do docker run --rm --pull always localhost:5000/notes:$t 2>/dev/null; done
    expect: |-
      2.4.0
      2.4.0
      2.3.1
solution: |
  #!/bin/sh
  # usage: release.sh X.Y.Z
  set -e
  v="$1"
  minor="${v%.*}"
  major="${v%%.*}"
  r=localhost:5000/notes
  docker build --build-arg VERSION="$v" -t "$r:$v" -t "$r:$minor" -t "$r:$major" /root/lab/m11/release
  docker push "$r:$v"
  docker push "$r:$minor"
  docker push "$r:$major"
```
