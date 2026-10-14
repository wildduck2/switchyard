---
id: tag-and-push
title: Tagging and pushing to a registry
summary: "Push to a registry of your own on a real engine: tag for the registry, push, and read the result back with the registry's HTTP API (catalog, tags, manifest HEAD and GET, config blob), match every pushed blob to the index, see `Already exists` and cross-repository mounts, push all tags, move a tag and pull it back, read the errors (missing names, plain HTTP and the loopback exception), and push a single platform without its index."
minutes: 35
objectives:
  - Tag an image for a registry and predict where a push goes from the name alone
  - Read a registry with its HTTP API, from /v2/ to a manifest, its digest and a blob
  - Say what a push sends, and explain Already exists and Mounted from
  - Push several tags, move one, and keep the others in step
  - Fix the common push and pull errors, including HTTPS against a plain HTTP registry
  - Push a single platform, and know what it leaves out
sources:
  - title: docker image push
    url: https://docs.docker.com/reference/cli/docker/image/push/
  - title: docker image tag
    url: https://docs.docker.com/reference/cli/docker/image/tag/
  - title: "Build, tag, and publish an image"
    url: https://docs.docker.com/get-started/docker-concepts/building-images/build-tag-and-publish-an-image/
  - title: "Distribution registry: deploying a registry server"
    url: https://distribution.github.io/distribution/about/deploying/
resources:
  - title: "OCI Distribution Specification"
    url: https://github.com/opencontainers/distribution-spec/blob/main/spec.md
    kind: spec
    note: "The /v2/ endpoints this lesson calls: manifests, blobs, tags/list and cross-repository mounts."
  - title: "CNCF Distribution"
    url: https://github.com/distribution/distribution
    kind: tool
    note: "The source of the registry:3 image."
  - title: "dockerd: insecure registries"
    url: https://docs.docker.com/reference/cli/dockerd/#insecure-registries
    kind: reference
    note: "When Docker falls back to plain HTTP, and the risks of allowing it."
---

"Use `docker image push` to share your images to the Docker Hub registry or to a self-hosted one" (from the docs, *docker image push*). A push never chooses where to go: the image's **name** does (*Names, tags, and digests*). This lesson runs a registry of its own, `registry:3`, and pushes to it on Docker 29.8.1: what goes over the wire, blob by blob, read back with the registry's HTTP API; pushing several tags, moving one, and pulling back; the errors you meet (missing repositories and tags, plain HTTP, a platform that isn't there); and pushing one platform only. Nothing here touches Docker Hub.

## A registry of your own

```console runnable
$ docker run -d --name registry -p 5000:5000 registry:3 >/dev/null && sleep 1 && curl -s -i localhost:5000/v2/ | tr -d '\r' | grep -E '^(HTTP|Docker-Distribution|Content-Length)|^\{'
HTTP/1.1 200 OK
Content-Length: 2
Docker-Distribution-Api-Version: registry/2.0
{}
```

`registry:3` is the open-source registry (the CNCF Distribution project), published on port 5000. `GET /v2/` is the API's base endpoint: `200 OK` with an empty JSON object `{}`, and a `Docker-Distribution-Api-Version: registry/2.0` header. A client asks this first, to learn that a registry speaks the v2 API and whether it needs a login. This one needs none.

## Tag for the registry, then push

```console runnable
$ cd /home/learner/lab/tp && docker build -q -t learn/app:1 . >/dev/null && docker image inspect -f {{.RepoTags}} learn/app:1
[learn/app:1]
```

`learn/app:1` is a local build. Pushed as it is, the name means `docker.io/learn/app`: Docker Hub. To go to `localhost:5000`, the image needs a name that starts with it:

```console runnable
$ docker tag learn/app:1 localhost:5000/learn/app:1 && docker push localhost:5000/learn/app:1
The push refers to repository [localhost:5000/learn/app]
015c1589d5f1: Pushed
54f87802de95: Pushed
44136fa355b3: Pushed
16fc4f52163f: Pushed
1: digest: sha256:a7b105ee8ae5a55ef222c1f1fd729a43f6f3b183ebe1fa9edf2c10e2c86b21b4 size: 855
```

`docker tag` adds that name; `docker push` sends it:

- **`The push refers to repository [localhost:5000/learn/app]`**: the registry is `localhost:5000`, the repository `learn/app`.
- **Four `Pushed` lines**: four blobs, each named by the first 12 characters of its digest (*What a push sends*, below, says which is which).
- **`1: digest: sha256:a7b105ee… size: 855`**: the tag, the digest of what it now points to, and that object's size: 855 bytes, the image index.

"Progress bars are shown during docker push, which show the uncompressed size. The actual amount of data that's pushed will be compressed before sending, so the uploaded size will not be reflected by the progress bar" and "By default the Docker daemon will push five layers of an image at a time" (from the docs).

### Reading the registry with its API

```console runnable
$ curl -s localhost:5000/v2/_catalog; curl -s localhost:5000/v2/learn/app/tags/list
{"repositories":["learn/app"]}
{"name":"learn/app","tags":["1"]}
```

- **`/v2/_catalog`**: every repository in the registry: `learn/app`.
- **`/v2/learn/app/tags/list`**: the tags of one repository: `1`.

```console runnable
$ curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/app/manifests/1 | tr -d '\r' | grep -E '^(HTTP|Content-Type|Content-Length|Docker-Content-Digest)'
HTTP/1.1 200 OK
Content-Length: 855
Content-Type: application/vnd.oci.image.index.v1+json
Docker-Content-Digest: sha256:a7b105ee8ae5a55ef222c1f1fd729a43f6f3b183ebe1fa9edf2c10e2c86b21b4
```

`HEAD /v2/<name>/manifests/<tag>` asks about a manifest without downloading it. The `Accept` header lists the formats the client understands:

- **`Content-Type`**: `application/vnd.oci.image.index.v1+json`. The tag points to an image index.
- **`Content-Length`**: 855, the `size` from the push.
- **`Docker-Content-Digest`**: `sha256:a7b105ee…`, the digest from the push. The registry computed it from the bytes it stored.

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/app/manifests/1 | jq -c '.mediaType, (.manifests[] | {platform, digest: .digest[0:19], type: .annotations["vnd.docker.reference.type"]})'
"application/vnd.oci.image.index.v1+json"
{"platform":{"architecture":"arm64","os":"linux"},"digest":"sha256:17695462b80b","type":null}
{"platform":{"architecture":"unknown","os":"unknown"},"digest":"sha256:e3da06805aa5","type":"attestation-manifest"}
```

The index itself: the `arm64` image manifest, and an `attestation-manifest` for platform `unknown/unknown`. A push sends the provenance attestation BuildKit attached to the build (*Image provenance and scanning basics* in [[security]]).

```console runnable
$ M=$(curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/app/manifests/1 | jq -r '.manifests[0].digest'); curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/app/manifests/$M | jq -c '(.config | {mediaType, digest: .digest[0:19], size}), (.layers[] | {mediaType, digest: .digest[0:19], size})'
{"mediaType":"application/vnd.oci.image.config.v1+json","digest":"sha256:d1c0ddb3b8f5","size":995}
{"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","digest":"sha256:16fc4f52163f","size":4123084}
{"mediaType":"application/vnd.oci.image.layer.v1.tar+gzip","digest":"sha256:54f87802de95","size":107}
```

The arm64 manifest, fetched by its digest: a config of 995 bytes and two layers: `16fc4f52163f`, alpine (4,123,084 bytes), and `54f87802de95`, the `RUN echo v1` layer (107 bytes).

```console runnable
$ M=$(curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' localhost:5000/v2/learn/app/manifests/1 | jq -r '.manifests[0].digest'); C=$(curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/app/manifests/$M | jq -r '.config.digest'); curl -s localhost:5000/v2/learn/app/blobs/$C | jq -c '{architecture, os, config: {Cmd: .config.Cmd}, history: [.history[].created_by]}'
{"architecture":"arm64","os":"linux","config":{"Cmd":["cat","/version"]},"history":["ADD alpine-minirootfs-3.22.6-aarch64.tar.gz / # buildkit","CMD [\"/bin/sh\"]","RUN /bin/sh -c echo v1 > /version # buildkit","CMD [\"cat\" \"/version\"]"]}
```

`GET /v2/<name>/blobs/<digest>` returns any blob. This is the config: `arm64`, `linux`, the `Cmd`, and the four history steps: alpine's two and this Dockerfile's two.

### What a push sends

The same build again, pushed to a fresh registry, with each pushed blob matched to the objects the index points to:

```console runnable
$ docker push localhost:5000/learn/app:1
The push refers to repository [localhost:5000/learn/app]
16fc4f52163f: Pushed
97bfc6140ba9: Pushed
44136fa355b3: Pushed
54f87802de95: Pushed
1: digest: sha256:8b18a50daea31ac2f06d013d9d84dab9b481a331c2bd341a3a4b72b948a7eb0e size: 855
```

```console runnable
$ R=localhost:5000/v2/learn/app; A='Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json'; for M in $(curl -s -H "$A" $R/manifests/1 | jq -r '.manifests[].digest'); do echo "manifest $(echo $M | cut -c8-19):"; curl -s -H "$A" $R/manifests/$M | jq -r '"  config " + .config.digest[7:19] + " " + .config.mediaType, (.layers[] | "  layer  " + .digest[7:19] + " " + .mediaType)'; done
manifest 17695462b80b:
  config d1c0ddb3b8f5 application/vnd.oci.image.config.v1+json
  layer  16fc4f52163f application/vnd.oci.image.layer.v1.tar+gzip
  layer  54f87802de95 application/vnd.oci.image.layer.v1.tar+gzip
manifest 4e15789c2212:
  config 44136fa355b3 application/vnd.oci.empty.v1+json
  layer  97bfc6140ba9 application/vnd.in-toto+json
```

- **`16fc4f52163f`** and **`54f87802de95`**: the image's two layers.
- **`97bfc6140ba9`**: the attestation's layer, an `in-toto+json` document (the provenance).
- **`44136fa355b3`**: the attestation manifest's config, `application/vnd.oci.empty.v1+json`: the empty JSON object `{}` that OCI uses when an artifact needs no config.

The image config `d1c0ddb3b8f5`, the two manifests and the index have no line of their own, but they were sent: the registry serves each of them in the captures above.

```console runnable
$ docker tag localhost:5000/learn/app:1 localhost:5000/learn/app:again && docker push localhost:5000/learn/app:again
The push refers to repository [localhost:5000/learn/app]
97bfc6140ba9: Already exists
44136fa355b3: Already exists
54f87802de95: Layer already exists
16fc4f52163f: Layer already exists
again: digest: sha256:8b18a50daea31ac2f06d013d9d84dab9b481a331c2bd341a3a4b72b948a7eb0e size: 855
```

The same image under another tag: every blob is `Already exists` or `Layer already exists` in the repository, so nothing is uploaded. Only the new tag is written, with the **same digest**.

```console runnable
$ docker tag localhost:5000/learn/app:1 localhost:5000/other/copy:1 && docker push localhost:5000/other/copy:1
The push refers to repository [localhost:5000/other/copy]
44136fa355b3: Mounted from learn/app
54f87802de95: Mounted from learn/app
16fc4f52163f: Mounted from learn/app
97bfc6140ba9: Mounted from learn/app
1: digest: sha256:8b18a50daea31ac2f06d013d9d84dab9b481a331c2bd341a3a4b72b948a7eb0e size: 855
```

Another repository on the same registry: `Mounted from learn/app`. The client asks the registry to link the blobs it already has into `other/copy` instead of uploading them again: a **cross-repository mount**. The digest is the same once more: same content, same digest, whatever the name.

```console runnable
$ docker image ls --tree localhost:5000/learn/app:1
IMAGE                        ID             DISK USAGE   CONTENT SIZE   EXTRA
localhost:5000/learn/app:1   8b18a50daea3       13.3MB         4.13MB
└─ linux/arm64               17695462b80b       13.3MB         4.12MB
```

`--tree` on the pushed name: the index (`8b18a50daea3`, the digest of the push) and one platform, `linux/arm64` (`17695462b80b`). The attestation isn't listed: it isn't a platform.

## Several tags, moving tags, pulling back

```console runnable
$ docker tag learn/app:1 localhost:5000/learn/app:latest && docker tag learn/app:1 localhost:5000/learn/app:1.0 && docker push -q --all-tags localhost:5000/learn/app; curl -s localhost:5000/v2/learn/app/tags/list
localhost:5000/learn/app
{"name":"learn/app","tags":["1","1.0","latest"]}
```

`--all-tags` (`-a`) "push all tags of an image to the repository" (from the docs): every local tag of `localhost:5000/learn/app`, here `1`, `1.0` and `latest`. `-q` (`--quiet`) prints only the repository name. The registry now has three tags.

```console runnable
$ cd /home/learner/lab/tp && sed -i 's/v1/v2/' Dockerfile && docker build -q -t localhost:5000/learn/app:1 . >/dev/null && docker push -q localhost:5000/learn/app:1 && docker rmi localhost:5000/learn/app:1 learn/app:1 >/dev/null; docker run --rm localhost:5000/learn/app:1
localhost:5000/learn/app:1
Unable to find image 'localhost:5000/learn/app:1' locally
1: Pulling from learn/app
617d29492a50: Pulling fs layer
44136fa355b3: Already exists
617d29492a50: Already exists
3abe24b14c1e: Download complete
617d29492a50: Pull complete
Digest: sha256:6600646888e10c7d86a0a9cad091b37bf95225a873bfc6658c9440ba259fe321
Status: Downloaded newer image for localhost:5000/learn/app:1
v2
```

The `Dockerfile` now says `v2`; the build is tagged `localhost:5000/learn/app:1` and pushed, which **moves** tag `1` in the registry to the new build. Then both local names are removed, and `docker run` pulls tag `1` back from the registry and prints `v2`. Most of the content was still on disk from the build a moment ago, so the pull lists it as `Already exists`.

```console runnable
$ docker image ls --digests --format '{{.Repository}}:{{.Tag}} {{.Digest}}' | grep localhost:5000 | cut -c1-60
localhost:5000/learn/app:1 sha256:6600646888e10c7d86a0a9cad0
localhost:5000/learn/app:1.0 sha256:a7b105ee8ae5a55ef222c1f1
localhost:5000/learn/app:latest sha256:a7b105ee8ae5a55ef222c
```

Locally: tag `1` has the new digest; `1.0` and `latest` still point to the v1 build. Tags move one at a time: pushing `:1` didn't touch `:latest`. If `latest` should follow, push it too.

```console runnable
$ docker pull localhost:5000/learn/app:1.0 && docker run --rm localhost:5000/learn/app:1.0
1.0: Pulling from learn/app
Digest: sha256:a7b105ee8ae5a55ef222c1f1fd729a43f6f3b183ebe1fa9edf2c10e2c86b21b4
Status: Image is up to date for localhost:5000/learn/app:1.0
localhost:5000/learn/app:1.0
v1
```

`1.0` is up to date and still prints `v1`.

```quiz
id: push-destination
question: "You run `docker push learn/app:1`, intending to push to the registry on `localhost:5000`. Where does it go?"
options:
  - "To `localhost:5000`, because a local registry is running"
  - text: "To Docker Hub, as `docker.io/learn/app:1`"
    correct: true
  - Nowhere, `docker push` needs `--registry`
  - To the registry you pushed to last
explain: "The registry is part of the name. Without a host in the first part, the name means Docker Hub. Tag it `localhost:5000/learn/app:1` first."
```

```quiz
id: mounted-from
question: "A push prints `16fc4f52163f: Mounted from learn/app`. What happened?"
options:
  - The layer was uploaded from the `learn/app` folder on your disk
  - text: The registry already had that blob in `learn/app`, and linked it into the new repository without an upload
    correct: true
  - The push failed and fell back to another repository
  - The registry mounted a volume
explain: A cross-repository mount. Blobs are stored once per registry, by digest, and repositories share them.
```

```quiz
id: moving-latest
question: "You push `localhost:5000/learn/app:1` with a new build. What does `localhost:5000/learn/app:latest` point to?"
options:
  - text: The old build, until you push `latest` too
    correct: true
  - The new build, because `latest` follows the newest push
  - Nothing, pushing `:1` deletes `latest`
  - Both builds
explain: Each tag is moved by pushing that tag. `latest` has no special meaning to the registry.
```

## Errors

```console runnable
$ docker pull localhost:5000/learn/nothere:1; docker pull localhost:5000/learn/app:9
Error response from daemon: failed to resolve reference "localhost:5000/learn/nothere:1": localhost:5000/learn/nothere:1: not found
Error response from daemon: failed to resolve reference "localhost:5000/learn/app:9": localhost:5000/learn/app:9: not found
```

A repository that doesn't exist and a tag that doesn't exist look the same: `not found`.

```console runnable
$ docker push localhost:5000/learn/none:1; echo "exit $?"
The push refers to repository [localhost:5000/learn/none]
tag does not exist: localhost:5000/learn/none:1
exit 1
```

Pushing a name that isn't on this machine: `tag does not exist`, exit 1. `docker push` sends a local image; it never builds or pulls one.

### Plain HTTP

`registry:3` speaks plain HTTP. Docker uses HTTPS for every registry, with two exceptions:

```console runnable
$ IP=$(hostname -i | cut -d' ' -f1); docker tag alpine:3.22 $IP:5000/learn/alpine:1 && docker push $IP:5000/learn/alpine:1 2>&1 | tail -1 | sed "s/$IP/<node-ip>/g"; docker rmi $IP:5000/learn/alpine:1 >/dev/null
failed to do request: Head "https://<node-ip>:5000/v2/learn/alpine/blobs/sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306": http: server gave HTTP response to HTTPS client
```

The node's own IP address instead of `localhost` (`sed` replaced it with `<node-ip>`): Docker tried `https://`, and the registry answered in HTTP: `http: server gave HTTP response to HTTPS client`. The same registry, the same port.

```console runnable
$ docker info -f '{{json .RegistryConfig.InsecureRegistryCIDRs}}{{println}}{{json .RegistryConfig.IndexConfigs}}' | sed 's/,"mirror:5000":{[^}]*}//'
["::1/128","127.0.0.0/8"]
{"docker.io":{"Name":"docker.io","Mirrors":["http://mirror:5000/"],"Secure":true,"Official":true}}
```

The exceptions, from the daemon:

- **`InsecureRegistryCIDRs`**: `::1/128` and `127.0.0.0/8`. Every registry on a loopback address may use plain HTTP. That's why `localhost:5000` works.
- **`IndexConfigs`**: `docker.io`, `Secure: true`, `Official: true`, with this lab's pull-through mirror as `Mirrors` (`sed` removed a second entry, for the mirror itself).

To allow plain HTTP for another address, add it to `insecure-registries` in the daemon's `daemon.json`, and accept that anyone on the network path can read or change the images. A registry with a TLS certificate needs nothing: *Running your own registry* in [[registries-and-distribution]].

## One platform only

`--platform` "push a platform-specific manifest as a single-platform image to the registry. Image index won't be pushed, meaning that other manifests, including attestations won't be preserved" (from the docs).

```console runnable
$ docker push --platform linux/amd64 localhost:5000/learn/app:1.0 2>&1 | tail -1
image with reference localhost:5000/learn/app:1.0 was found but does not provide the specified platform (linux/amd64)
```

`learn/app:1.0` has content for arm64 only: an amd64 push fails, `does not provide the specified platform`.

```console runnable
$ docker push --platform linux/arm64 localhost:5000/learn/one:1

 Info -> Using --platform pushes only the specified platform manifest of a multi-platform image index.
         Other components, like attestations, will not be included.
         To push the complete multi-platform image, remove the --platform flag.

The push refers to repository [localhost:5000/learn/one]
54f87802de95: Pushed
16fc4f52163f: Pushed
1: digest: sha256:17695462b80b38b53b1174f8165c860a76a3ee9531f8f73f83ae66ef8cdb04ed size: 668
```

`--platform linux/arm64` prints an `Info` box saying the same as the docs, then pushes **two** blobs: the two layers. No attestation. The digest, `sha256:17695462b80b…`, size 668, is the arm64 manifest, not an index.

```console runnable
$ curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/one/manifests/1 | tr -d '\r' | grep -E '^(Content-Type|Docker-Content-Digest)'; docker image inspect --platform linux/arm64 -f '{{.Descriptor.Digest}}' localhost:5000/learn/one:1
Content-Type: application/vnd.oci.image.manifest.v1+json
Docker-Content-Digest: sha256:17695462b80b38b53b1174f8165c860a76a3ee9531f8f73f83ae66ef8cdb04ed
sha256:17695462b80b38b53b1174f8165c860a76a3ee9531f8f73f83ae66ef8cdb04ed
```

The registry's tag now points to an image manifest (`Content-Type` `...manifest.v1+json`), and its digest is the local arm64 manifest's digest.

```console runnable
$ docker push -q localhost:5000/learn/one:1; curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/one/manifests/1 | tr -d '\r' | grep -E '^Content-Type'
localhost:5000/learn/one:1
Content-Type: application/vnd.oci.image.index.v1+json
```

A normal push of the same name replaces it with the index: `Content-Type` `...index.v1+json`.

Notice `17695462b80b` in every capture of this lesson: the arm64 manifest digest is the same in all three builds, because the layers and the config are byte-for-byte the same. The index digests differ, because each build's provenance records its own build time.

```command
id: push-all-tags
question: Push every local tag of the repository `localhost:5000/learn/app` in one command.
accept:
  - docker push --all-tags localhost:5000/learn/app
  - docker push -a localhost:5000/learn/app
  - docker image push --all-tags localhost:5000/learn/app
  - docker image push -a localhost:5000/learn/app
pattern: '^docker (image )?push (--all-tags|-a) localhost:5000/learn/app$'
```

```command
id: tags-list
question: With curl, list the tags of the repository `learn/app` in the registry at `localhost:5000`.
accept:
  - curl localhost:5000/v2/learn/app/tags/list
  - curl -s localhost:5000/v2/learn/app/tags/list
  - curl http://localhost:5000/v2/learn/app/tags/list
  - curl -s http://localhost:5000/v2/learn/app/tags/list
pattern: '^curl (-s )?(http://)?localhost:5000/v2/learn/app/tags/list$'
```

```mistakes
- **Pushing a name without a registry host.** It goes to Docker Hub. Tag with `localhost:5000/...` (or your registry) first.
- **Expecting `latest` to follow.** Push every tag you move.
- **Pushing to an IP or hostname over plain HTTP.** Only loopback addresses are insecure by default. Use TLS, or `insecure-registries` on a network you trust.
- **`--platform` on push when you need the whole image.** It pushes one manifest, without the index or the attestations.
- **Reading `Pushed` lines as the whole push.** The manifests, the index and the image config are sent too, without a line.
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

```task
id: same-digest
title: One digest, two repositories
goal: |
  With the registry from *Push to your registry* running, push `learn/snapshot:1.0` to the same registry as `localhost:5000/mirror/snapshot:1.0` too. Then save the `Docker-Content-Digest` header the registry returns for `mirror/snapshot:1.0` (just the `sha256:…` value) to `~/lab/m03/digest.txt`.
setup: |
  mkdir -p /home/learner/lab/m03; rm -f /home/learner/lab/m03/digest.txt
  docker image inspect learn/snapshot:1.0 >/dev/null 2>&1 || { docker rm -f snap-src >/dev/null 2>&1; docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt' && docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0 >/dev/null; }
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null; sleep 1
  docker tag learn/snapshot:1.0 localhost:5000/learn/snapshot:1.0 && docker push -q localhost:5000/learn/snapshot:1.0 >/dev/null
hints:
  - "The push prints `Mounted from learn/snapshot` for blobs the registry already has."
  - "`curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/mirror/snapshot/manifests/1.0`"
checks:
  - name: digest.txt holds the digest of mirror/snapshot:1.0
    run: |
      d=$(curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/mirror/snapshot/manifests/1.0 | tr -d '\r' | awk -F': ' 'tolower($1) == "docker-content-digest" {print $2}')
      [ -n "$d" ] && [ "$(cat /home/learner/lab/m03/digest.txt)" = "$d" ] && echo match
    expect: match
  - name: It's the same digest as learn/snapshot:1.0
    run: |
      d=$(curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/snapshot/manifests/1.0 | tr -d '\r' | awk -F': ' 'tolower($1) == "docker-content-digest" {print $2}')
      [ "$(cat /home/learner/lab/m03/digest.txt)" = "$d" ] && echo same
    expect: same
solution: |
  docker tag learn/snapshot:1.0 localhost:5000/mirror/snapshot:1.0
  docker push localhost:5000/mirror/snapshot:1.0
  curl -s -I -H 'Accept: application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/mirror/snapshot/manifests/1.0 | tr -d '\r' | awk -F': ' 'tolower($1) == "docker-content-digest" {print $2}' > /home/learner/lab/m03/digest.txt
```

```exercise
id: publish-script
title: A release script
prompt: |
  Write a script that publishes `learn/snapshot:1.0` to the registry at `localhost:5000` as version `$1` **and** as `latest`. For example, `sh publish.sh 2.0` must leave both `localhost:5000/learn/snapshot:2.0` and `localhost:5000/learn/snapshot:latest` in the registry, pointing to the same image.

  Stop at the first error, so a failed push is never reported as success.
file: /home/learner/lab/m03/publish.sh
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
  sh /home/learner/lab/m03/publish.sh 2.0 >/dev/null 2>&1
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
    run: docker stop registry >/dev/null; if sh /home/learner/lab/m03/publish.sh 9.9 >/dev/null 2>&1; then r=reported-success; else r=failed; fi; docker start registry >/dev/null; echo $r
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
