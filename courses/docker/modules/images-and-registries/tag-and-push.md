---
id: tag-and-push
title: Tagging and pushing to a registry
summary: An image on one machine is useful to nobody else. Run your own registry in the sandbox, tag an image for it, push it, look at it through the registry's HTTP API, and pull it back. Then see what changes when the registry is Docker Hub.
minutes: 16
objectives:
  - Run a private registry locally with the `registry:3` image
  - Tag an image for a registry and push it, and read the push output
  - Query a registry's HTTP API for repositories, tags and digests
  - Explain `docker login`, credentials, and why remote registries need HTTPS
sources:
  - title: docker image tag
    url: https://docs.docker.com/reference/cli/docker/image/tag/
  - title: docker image push
    url: https://docs.docker.com/reference/cli/docker/image/push/
  - title: "Build, tag, and publish an image"
    url: https://docs.docker.com/get-started/docker-concepts/building-images/build-tag-and-publish-an-image/
  - title: "dockerd: insecure registries"
    url: https://docs.docker.com/reference/cli/dockerd/#insecure-registries
resources:
  - title: "CNCF Distribution (the registry:3 image)"
    url: https://github.com/distribution/distribution
    kind: tool
    note: "The open source registry you run in this lesson, and its configuration options for storage and auth."
  - title: "OCI Distribution Specification"
    url: https://github.com/opencontainers/distribution-spec
    kind: spec
    note: "The HTTP API you query with curl: /v2/_catalog, tags/list, manifests and blobs."
  - title: "docker login"
    url: https://docs.docker.com/reference/cli/docker/login/
    kind: reference
    note: "Credential stores, helpers and non-interactive login for CI."
  - title: "Docker Hub quickstart"
    url: https://docs.docker.com/docker-hub/quickstart/
    kind: docs
    note: "Create a repository on Docker Hub and push your first image to it."
---

## Your own registry

A registry is a server that stores images and speaks a standard HTTP API. Docker Hub is the default, but anyone can run one. The official open source registry ships as the `registry:3` image and listens on port 5000:

```sh
docker run -d --name registry -p 5000:5000 registry:3
curl -s localhost:5000/v2/_catalog
```

```console
$ curl -s localhost:5000/v2/_catalog
{"repositories":[]}
```

An empty catalog: the registry is up and holds nothing yet.

## Tag, then push

Docker decides **where** to push from the image's name. To push to `localhost:5000`, the name must start with it, so first add such a name with `docker tag`:

```diagram push-pull
```

```sh
docker tag learn/snapshot:1.0 localhost:5000/learn/snapshot:1.0
docker push localhost:5000/learn/snapshot:1.0
```

```console
$ docker push localhost:5000/learn/snapshot:1.0
The push refers to repository [localhost:5000/learn/snapshot]
c6dbbb8c0e91: Pushed
c482d1dab9e3: Pushed
1.0: digest: sha256:03d196005155eb0acb833f8291d0bc456aa8fa17efb9c3996c6c678a552ca39a size: 745
```

Each line is a layer. Push a second tag of the same image and nothing is uploaded again, because the registry already has those blobs:

```console
$ docker tag learn/snapshot:1.0 localhost:5000/learn/snapshot:1.1
$ docker push localhost:5000/learn/snapshot:1.1
c6dbbb8c0e91: Layer already exists
c482d1dab9e3: Layer already exists
1.1: digest: sha256:03d196005155eb0acb833f8291d0bc456aa8fa17efb9c3996c6c678a552ca39a size: 745
```

`docker push --all-tags localhost:5000/learn/snapshot` pushes every local tag of that repository at once.

```tip Pushing an image you pulled
Images you pull are usually multi-platform, but you only downloaded your own platform. When you push one of them, Docker Engine 29 pushes just that platform and says so: `Not all multiplatform-content is present and only the available single-platform image was pushed`. The digest in the registry is then the single-platform manifest's, not the index's.
```

```quiz
id: push-target
question: You run `docker push learn/app:1.0`. Where does it go?
options:
  - To the registry you pushed to last
  - To `localhost:5000`
  - text: "To Docker Hub, into the `learn` namespace"
    correct: true
  - Nowhere, pushes need a registry flag
explain: The registry comes from the name. No registry host means `docker.io`. To push elsewhere, tag the image with that registry's host first.
```

## Looking at the registry directly

The registry API is plain HTTP and JSON, so `curl` is enough:

```sh
curl -s localhost:5000/v2/_catalog
curl -s localhost:5000/v2/learn/snapshot/tags/list
curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/snapshot/manifests/1.0 | grep -i docker-content-digest
```

```console
$ curl -s localhost:5000/v2/learn/snapshot/tags/list
{"name":"learn/snapshot","tags":["1.0","1.1"]}
$ curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/snapshot/manifests/1.0 | grep -i docker-content-digest
Docker-Content-Digest: sha256:03d196005155eb0acb833f8291d0bc456aa8fa17efb9c3996c6c678a552ca39a
```

The same endpoints exist on every registry that follows the OCI Distribution specification: Docker Hub, GitHub Container Registry, Amazon ECR, and others. Most of them require a token first.

```quiz
id: api-tags
question: Which request lists the tags of the repository `learn/snapshot` on the registry at `localhost:5000`?
options:
  - "`GET /v2/_catalog/learn/snapshot`"
  - text: "`GET /v2/learn/snapshot/tags/list`"
    correct: true
  - "`GET /v1/tags/learn/snapshot`"
  - "`GET /learn/snapshot?tags`"
explain: Tags live under `/v2/<name>/tags/list`. `/v2/_catalog` lists repositories.
```

## Pulling it back

To prove the registry has everything, remove your local copy of that name and pull it:

```sh
docker rmi localhost:5000/learn/snapshot:1.0
docker pull localhost:5000/learn/snapshot:1.0
docker run --rm localhost:5000/learn/snapshot:1.0
```

`docker rmi` of a name that shares its image with other names only **untags** it. The layers stay because `learn/snapshot:1.0` still uses them, which is why the pull is instant. On another machine, the same pull would download the layers.

## Real registries: login and HTTPS

Your sandbox registry has no authentication and speaks plain HTTP. Real registries differ in two ways:

- **Authentication.** `docker login` (or `docker login ghcr.io` for another registry) stores a credential, then push and pull use it. On Docker Hub, prefer a personal access token over your password, and in CI pass it with `--password-stdin` so it never appears in the process list or shell history. Credentials are saved in `~/.docker/config.json` or, better, in an OS credential helper.
- **HTTPS.** Docker refuses to talk plain HTTP to a registry, except on loopback addresses (`127.0.0.0/8` and `localhost`), which is why your local registry works. For anything else, put the registry behind TLS. The daemon's `insecure-registries` setting exists, but it turns off the protection that makes pulls trustworthy.

To push to Docker Hub, the name must be `YOUR_USERNAME/REPOSITORY[:TAG]`:

```sh
docker tag learn/snapshot:1.0 your-username/snapshot:1.0
docker login
docker push your-username/snapshot:1.0
```

```quiz
id: why-https
question: "Why does Docker refuse `docker push registry.example.com:5000/app` when that registry speaks plain HTTP?"
options:
  - Port 5000 is reserved
  - text: Non-loopback registries must use HTTPS, so images cannot be tampered with on the way
    correct: true
  - You forgot `docker login`
  - Plain HTTP only works for pulls
explain: Only loopback addresses are trusted without TLS by default. Anything else needs HTTPS, or an explicit and risky `insecure-registries` entry in the daemon's configuration.
```

```mistakes
- **Pushing without tagging for the registry.** The name decides the destination. Without a host, it goes to Docker Hub.
- **Typing a password on the command line.** Use `--password-stdin` or a credential helper.
- **Losing a local registry's images.** They live in the registry container's storage. Removing the container and its volume removes them ([[storage]]).
- **Marking remote registries as insecure** to avoid setting up TLS.
```

## Practice

```task
id: push-snapshot
title: Push to your registry
goal: |
  Run `registry:3` in the background as `registry`, publishing port 5000. Tag `learn/snapshot:1.0` (from the previous lesson) as `localhost:5000/learn/snapshot:1.0` and push it.
hints:
  - No `learn/snapshot:1.0`? Use the button below to recreate it.
  - "`docker tag SOURCE TARGET`, then `docker push TARGET`."
setup: |
  docker image inspect learn/snapshot:1.0 >/dev/null 2>&1 || { docker rm -f snap-src >/dev/null 2>&1; docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt' && docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0 >/dev/null; }
checks:
  - name: The registry is running on port 5000
    run: docker inspect -f '{{.Config.Image}} {{.State.Running}}' registry
    expect: registry:3 true
  - name: The registry lists learn/snapshot with tag 1.0
    run: |
      curl -s localhost:5000/v2/learn/snapshot/tags/list | jq -c '{name, has: (.tags | index("1.0") != null)}'
    expect: '{"name":"learn/snapshot","has":true}'
solution: |
  docker run -d --name registry -p 5000:5000 registry:3
  sleep 2
  docker tag learn/snapshot:1.0 localhost:5000/learn/snapshot:1.0
  docker push localhost:5000/learn/snapshot:1.0
```

```task
id: pull-back
title: Round trip
goal: Remove your local `localhost:5000/learn/snapshot:1.0` name, pull it back from the registry, and run it.
hints:
  - "`docker rmi` only removes that name."
checks:
  - name: The local image came from the registry
    run: docker image inspect -f '{{range .RepoDigests}}{{println .}}{{end}}' localhost:5000/learn/snapshot:1.0 | grep -c '^localhost:5000/learn/snapshot@sha256:'
    expect: "1"
  - name: It still prints committed layer
    run: docker run --rm localhost:5000/learn/snapshot:1.0
    expect: committed layer
solution: |
  docker rmi localhost:5000/learn/snapshot:1.0
  docker pull localhost:5000/learn/snapshot:1.0
  docker run --rm localhost:5000/learn/snapshot:1.0
```

```exercise
id: publish-script
title: A release script
prompt: |
  Write a script that publishes `learn/snapshot:1.0` to the registry at `localhost:5000` as version `$1` **and** as `latest`. For example, `sh publish.sh 2.0` must leave both `localhost:5000/learn/snapshot:2.0` and `localhost:5000/learn/snapshot:latest` in the registry, pointing to the same image.

  Stop at the first error, so a failed push is never reported as success.
file: /root/lab/m03/publish.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: publish.sh VERSION
  set -e
  version="$1"
lint:
  - name: Stops on errors
    match: 'set -e'
  - name: Uses the version argument
    match: '\$\{?(1|version)\}?'
  - name: Tags latest
    match: ':latest'
before: |
  docker image inspect learn/snapshot:1.0 >/dev/null 2>&1 || { docker rm -f snap-src >/dev/null 2>&1; docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt' >/dev/null && docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0 >/dev/null; }
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
  sh /root/lab/m03/publish.sh 2.0 >/dev/null 2>&1
checks:
  - name: The registry has tags 2.0 and latest
    run: curl -s localhost:5000/v2/learn/snapshot/tags/list | jq -r '[.tags[] | select(. == "2.0" or . == "latest")] | sort | join(" ")'
    expect: 2.0 latest
  - name: Both tags point to the same manifest
    run: |
      a=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/snapshot/manifests/2.0 | grep -i docker-content-digest | tr -d '\r')
      b=$(curl -sI -H 'Accept: application/vnd.oci.image.manifest.v1+json, application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/snapshot/manifests/latest | grep -i docker-content-digest | tr -d '\r')
      [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: same
  - name: It fails when the push fails
    run: docker stop registry >/dev/null; if sh /root/lab/m03/publish.sh 9.9 >/dev/null 2>&1; then r=reported-success; else r=failed; fi; docker start registry >/dev/null; echo $r
    expect: failed
solution: |
  #!/bin/sh
  # usage: publish.sh VERSION
  set -e
  version="$1"
  docker tag learn/snapshot:1.0 "localhost:5000/learn/snapshot:$version"
  docker tag learn/snapshot:1.0 localhost:5000/learn/snapshot:latest
  docker push "localhost:5000/learn/snapshot:$version"
  docker push localhost:5000/learn/snapshot:latest
```
