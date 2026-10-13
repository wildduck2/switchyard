---
id: images-and-registries
title: Images, containers, and registries
summary: "Every container starts from an image, and images come from registries. Pull images and read every line, list and inspect them, find a layer two images share, run three containers from one image, remove an image in use, pull by digest, and ask a registry what it holds."
minutes: 30
objectives:
  - Explain the difference between an image and a container
  - Explain the difference between a registry and a repository
  - Read a full image reference and know what the defaults are
  - Pull, list and inspect images, and read each line of a pull and each column of image ls
  - Show that containers share an image's layers and never change it, and remove an image a container uses
  - Ask a registry for its repositories and a tag's digest over HTTP
sources:
  - title: What is an image?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-an-image/
  - title: What is a registry?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-a-registry/
  - title: docker image pull
    url: https://docs.docker.com/reference/cli/docker/image/pull/
  - title: docker image ls
    url: https://docs.docker.com/reference/cli/docker/image/ls/
  - title: docker image history
    url: https://docs.docker.com/reference/cli/docker/image/history/
  - title: docker image rm
    url: https://docs.docker.com/reference/cli/docker/image/rm/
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

"Seeing as a container is an isolated process, where does it get its files and configuration? ... That's where container images come in. A container image is a standardized package that includes all of the files, binaries, libraries, and configurations to run a container" (from the docs, *What is an image?*). A PostgreSQL image packages the database binaries and its config files; a Python app's image holds the Python runtime, the app's code and its dependencies.

"There are two important principles of images" (from the docs):

1. "Images are immutable. Once an image is created, it can't be modified. You can only make a new image or add changes on top of it."
2. "Container images are composed of layers. Each layer represents a set of file system changes that add, remove, or modify files."

"These two principles let you to extend or add to existing images. For example, if you are building a Python app, you can start from the Python image and add additional layers to install your app's dependencies and add your code" (from the docs). This lesson shows both principles on real images.

## Pulling an image

`docker pull` downloads an image from a registry into the daemon's local image store.

```console runnable
$ docker pull alpine:3.22
3.22: Pulling from library/alpine
16fc4f52163f: Pulling fs layer
16fc4f52163f: Download complete
237cf59f8e65: Download complete
37a98a5c0ed3: Download complete
16fc4f52163f: Pull complete
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Downloaded newer image for alpine:3.22
docker.io/library/alpine:3.22
```

Line by line:

- **`3.22: Pulling from library/alpine`**: the tag, then the repository on Docker Hub.
- **`16fc4f52163f: Pulling fs layer`**, **`Download complete`**, **`Pull complete`**: the one filesystem layer of `alpine:3.22`, named by the first 12 hex digits of its digest. *Download complete* means the compressed layer has arrived; *Pull complete* means it is unpacked and ready.
- **`37a98a5c0ed3`** and **`237cf59f8e65`**, `Download complete` only: not layers. They are two small files the image's **attestation manifest** points to, records of how the image was built and what it contains (*Provenance and scanning* in [[security]] reads them). They are never unpacked, so they never reach `Pull complete`.
- **`Digest: sha256:5291449c…`**: the digest of what was pulled, the exact image the tag pointed to at that moment.
- **`Status: Downloaded newer image for alpine:3.22`**: done.
- **`docker.io/library/alpine:3.22`**: the full name of what you now have, printed alone on the last line.

```console runnable
$ docker pull busybox
Using default tag: latest
latest: Pulling from library/busybox
55d2dadd4bbc: Pulling fs layer
55d2dadd4bbc: Download complete
622159812b01: Download complete
55d2dadd4bbc: Pull complete
Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
Status: Downloaded newer image for busybox:latest
docker.io/library/busybox:latest
```

No tag: `Using default tag: latest`. `busybox` became `busybox:latest`, and the last line shows it fully: `docker.io/library/busybox:latest`.

```console runnable
$ docker pull busybox
Using default tag: latest
latest: Pulling from library/busybox
Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
Status: Image is up to date for busybox:latest
docker.io/library/busybox:latest
```

Pull it again: no layer lines, the same digest, and `Status: Image is up to date for busybox:latest`. Docker asked the registry what the tag points to now, saw a digest it already has, and downloaded nothing.

```console runnable
$ docker pull docker.io/library/busybox:latest
latest: Pulling from library/busybox
Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
Status: Image is up to date for busybox:latest
docker.io/library/busybox:latest
```

The full name `docker.io/library/busybox:latest` is the same image: same digest, `Image is up to date`. The short name is only shorthand.

### When the image isn't there

```console runnable
$ docker pull alpine:no-such-tag; echo "exit $?"
Error response from daemon: failed to resolve reference "docker.io/library/alpine:no-such-tag": docker.io/library/alpine:no-such-tag: not found
exit 1
```

A tag that doesn't exist: `failed to resolve reference "docker.io/library/alpine:no-such-tag": ... not found`, exit code 1. The daemon couldn't **resolve** the name: ask the registry for that tag and get a digest back.

```console runnable
$ docker pull no-such-namespace-zq7/no-such-image; echo "exit $?"
Using default tag: latest
Error response from daemon: failed to resolve reference "docker.io/no-such-namespace-zq7/no-such-image:latest": docker.io/no-such-namespace-zq7/no-such-image:latest: not found
exit 1
```

A repository that doesn't exist gives the same `not found`. Check the spelling of both the name and the tag. Repositories on other registries can also need a `docker login` first ([[registries-and-distribution]]).

```quiz
id: pull-complete
question: In `docker pull` output, what does each `Pull complete` line stand for?
options:
  - A container
  - text: One layer of the image, downloaded and unpacked
    correct: true
  - A tag
  - A registry mirror
explain: Each layer shows `Pulling fs layer`, `Download complete`, then `Pull complete`. Lines that stop at `Download complete` are other content, such as attestations, which is never unpacked.
```

## Reading an image name

The name you pulled has parts, and every part except the repository has a default:

```diagram image-reference
```

- **Registry**: no host means `docker.io`, Docker Hub.
- **Namespace**: on Docker Hub, no namespace means `library`, where the Docker Official Images live.
- **Tag**: no tag means `latest`.

So `busybox` means `docker.io/library/busybox:latest`, exactly what the pull printed, and `docker/welcome-to-docker` means `docker.io/docker/welcome-to-docker:latest`. *Names, tags, and digests* in [[images-and-registries]] goes through the grammar in full.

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

## Listing images

```console runnable
$ docker image ls
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22      5291449c3df7       13.4MB         4.21MB
alpine:latest    294b683cb724       13.6MB         4.28MB
busybox:latest   fd7dc98638c8       6.22MB         1.92MB
```

`docker image ls` lists the images in the local store, one row per name:

- **`IMAGE`**: the name, repository and tag. `alpine:latest` was already here; the other two you just pulled.
- **`ID`**: the start of the image ID. On this engine's image store it is the same as the image's digest: `5291449c3df7` is the `Digest: sha256:5291449c…` from the pull.
- **`DISK USAGE`**: the space the image takes on disk, unpacked (13.4MB for `alpine:3.22`).
- **`CONTENT SIZE`**: the size of the image's content as it is stored and downloaded, compressed (4.21MB).
- **`EXTRA`**: a letter for each extra fact; empty here.

The CLI fills these columns like this (from the source, `cli/command/image/tree.go`):

```go
	for _, img := range images {
		if ctx.Err() != nil {
			return 0, ctx.Err()
		}
		topDetails := imageDetails{
			ID:        img.ID,
			DiskUsage: units.HumanSizeWithPrecision(float64(img.Size), 3),
			InUse:     img.Containers > 0,
		}

		var totalContent int64
		children := make([]subImage, 0, len(img.Manifests))
		for _, im := range img.Manifests {
			totalContent += im.Size.Content

			if im.Kind == imagetypes.ManifestKindAttestation {
				attested[im.AttestationData.For] = true
```

`DiskUsage` is the image's `Size`; `InUse` is true when containers use it; and the content size adds up `im.Size.Content` over every manifest of the image, attestations included:

```go
		topDetails.ContentSize = units.HumanSizeWithPrecision(float64(totalContent), 3)
```

```go
var chipInUse = imageChip{
	letter: "U",
	desc:   "In Use",
	fg:     0,
	bg:     14,
	check:  func(d *imageDetails) bool { return d.InUse },
}
```

`U`, "In Use", is the only letter so far. You'll see it below.

```console runnable
$ docker images --digests
REPOSITORY   TAG       DIGEST                                                                    IMAGE ID       CREATED        SIZE
alpine       3.22      sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8   5291449c3df7   2 weeks ago    13.4MB
alpine       latest    sha256:294b683cb724975bec92580e1e685676bd4b50bda910ddb8c51d4cabeaec77e6   294b683cb724   2 weeks ago    13.6MB
busybox      latest    sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e   fd7dc98638c8   4 months ago   6.22MB
```

`docker images` is the older name of the same command. `--digests` adds a column, and prints the classic table: **`REPOSITORY`** and **`TAG`** apart, **`DIGEST`**, **`IMAGE ID`**, **`CREATED`** (when the image was built: 2 weeks ago, 4 months ago, not when you pulled it), and **`SIZE`**, the same number as `DISK USAGE`.

```console runnable
$ docker image ls -q alpine:3.22; docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}'
5291449c3df7
alpine:3.22 5291449c3df7
alpine:latest 294b683cb724
busybox:latest fd7dc98638c8
```

Scripts don't read tables. `-q` prints only IDs (and a name as argument filters the list); `--format` prints exactly the fields you ask for.

## Inspecting an image

```console runnable
$ docker image inspect -f 'Id={{.Id}}
RepoTags={{.RepoTags}}
RepoDigests={{.RepoDigests}}
Platform={{.Os}}/{{.Architecture}}
Cmd={{.Config.Cmd}}
Env={{.Config.Env}}
Layers={{len .RootFS.Layers}}
Size={{.Size}}' alpine:3.22
Id=sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
RepoTags=[alpine:3.22]
RepoDigests=[alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8]
Platform=linux/arm64
Cmd=[/bin/sh]
Env=[PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin]
Layers=1
Size=13328448
```

`docker image inspect` prints what Docker knows about an image as JSON; `-f` picks fields:

- **`Id`**: the full ID, `sha256:5291449c…`.
- **`RepoTags`**: the names pointing at it, `[alpine:3.22]`.
- **`RepoDigests`**: the same image named by digest, `alpine@sha256:5291449c…`. That name can never point anywhere else.
- **`Os`/`Architecture`**: `linux/arm64`. The pull picked the variant for this machine out of the eight the tag offers (*Pull policies and platforms* in [[images-and-registries]]).
- **`Config.Cmd`**: `[/bin/sh]`, the default command of every container made from it.
- **`Config.Env`**: the environment variables a container starts with, here only `PATH`.
- **`RootFS.Layers`**: the layers; `len` counts them: 1.
- **`Size`**: 13328448 bytes, about 13.3 MB unpacked.

## Layers

A bigger image has more layers:

```console runnable
$ docker pull nginx:alpine
alpine: Pulling from library/nginx
1efec2485f45: Pulling fs layer
858f76146c12: Pulling fs layer
766d3311d5df: Pulling fs layer
ccea4a153c59: Pulling fs layer
943c389642fa: Pulling fs layer
bc862a9910f5: Pulling fs layer
d766d06974fa: Pulling fs layer
943c389642fa: Download complete
bc862a9910f5: Download complete
d766d06974fa: Download complete
1efec2485f45: Download complete
858f76146c12: Download complete
766d3311d5df: Download complete
ccea4a153c59: Download complete
dffc70821449: Download complete
6c2852a60c45: Download complete
943c389642fa: Pull complete
bc862a9910f5: Pull complete
d766d06974fa: Pull complete
858f76146c12: Pull complete
766d3311d5df: Pull complete
ccea4a153c59: Pull complete
1efec2485f45: Pull complete
Digest: sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2
Status: Downloaded newer image for nginx:alpine
docker.io/library/nginx:alpine
```

`nginx:alpine` has **seven** layer lines (`Pulling fs layer` through `Pull complete`) and two that stop at `Download complete` (its attestations). Remember the seven.

```console runnable
$ docker image history nginx:alpine
IMAGE          CREATED       CREATED BY                                      SIZE      COMMENT
df221db836e1   12 days ago   RUN /bin/sh -c set -x     && apkArch="$(cat …   51.4MB    buildkit.dockerfile.v0
<missing>      12 days ago   ENV ACME_VERSION=0.4.1                          0B        buildkit.dockerfile.v0
<missing>      12 days ago   ENV NJS_RELEASE=1                               0B        buildkit.dockerfile.v0
<missing>      12 days ago   ENV NJS_VERSION=1.0.1                           0B        buildkit.dockerfile.v0
<missing>      12 days ago   CMD ["nginx" "-g" "daemon off;"]                0B        buildkit.dockerfile.v0
<missing>      12 days ago   STOPSIGNAL SIGQUIT                              0B        buildkit.dockerfile.v0
<missing>      12 days ago   EXPOSE map[80/tcp:{}]                           0B        buildkit.dockerfile.v0
<missing>      12 days ago   ENTRYPOINT ["/docker-entrypoint.sh"]            0B        buildkit.dockerfile.v0
<missing>      12 days ago   COPY 30-tune-worker-processes.sh /docker-ent…   16.4kB    buildkit.dockerfile.v0
<missing>      12 days ago   COPY 20-envsubst-on-templates.sh /docker-ent…   12.3kB    buildkit.dockerfile.v0
<missing>      12 days ago   COPY 15-local-resolvers.envsh /docker-entryp…   12.3kB    buildkit.dockerfile.v0
<missing>      12 days ago   COPY 10-listen-on-ipv6-by-default.sh /docker…   12.3kB    buildkit.dockerfile.v0
<missing>      12 days ago   COPY docker-entrypoint.sh / # buildkit          8.19kB    buildkit.dockerfile.v0
<missing>      12 days ago   RUN /bin/sh -c set -x     && addgroup -g 101…   5.98MB    buildkit.dockerfile.v0
<missing>      12 days ago   ENV DYNPKG_RELEASE=1                            0B        buildkit.dockerfile.v0
<missing>      12 days ago   ENV PKG_RELEASE=1                               0B        buildkit.dockerfile.v0
<missing>      12 days ago   ENV NGINX_VERSION=1.31.6                        0B        buildkit.dockerfile.v0
<missing>      12 days ago   LABEL maintainer=NGINX Docker Maintainers <d…   0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   ADD alpine-minirootfs-3.24.2-aarch64.tar.gz …   9.31MB    buildkit.dockerfile.v0
```

`docker image history` lists the steps that built the image, newest first:

- **`IMAGE`**: the image ID on the top row, `<missing>` below: the steps under it have no image of their own in your store (*Image layers and history* in [[images-and-registries]] explains why).
- **`CREATED`**: when the step ran: nginx's own steps 12 days ago, the Alpine base under them 2 weeks ago.
- **`CREATED BY`**: the Dockerfile instruction, cut short with `…`. `--no-trunc` prints it all.
- **`SIZE`**: what the step added. `ENV`, `CMD`, `EXPOSE` and the other settings add `0B`: they change the configuration, not the files.
- **`COMMENT`**: `buildkit.dockerfile.v0`, the step was built by BuildKit from a Dockerfile.

Read it from the bottom: `ADD alpine-minirootfs-3.24.2-aarch64.tar.gz` (Alpine, 9.31MB) and `CMD ["/bin/sh"]` are the base image; everything above is nginx adding to it. That is principle 2 at work: "you can start from the Python image and add additional layers" (from the docs).

```console runnable
$ docker image inspect -f '{{len .RootFS.Layers}} layers' nginx:alpine; docker image history -q nginx:alpine | wc -l
8 layers
20
```

20 history rows, but 8 layers: only steps that change files make a layer. And the pull downloaded 7. The eighth:

```console runnable
$ docker image inspect -f '{{index .RootFS.Layers 0}}' alpine:latest nginx:alpine
sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b
sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b
```

`RootFS.Layers` lists layers by their **diff ID**, the digest of the unpacked layer. The first layer of `alpine:latest` and the first layer of `nginx:alpine` are the same: `sha256:1b349a33…`, the Alpine 3.24.2 base. It was already on disk for `alpine:latest`, so the pull skipped it. Layers are stored once, however many images use them ([[images-and-registries]] measures this).

```quiz
id: shared-layer
question: "`nginx:alpine` has 8 layers, but `docker pull nginx:alpine` downloads only 7. What is the most likely reason?"
options:
  - One layer failed and was skipped
  - text: One layer, the Alpine base, was already in the local store from another image
    correct: true
  - History rows with `0B` are not downloaded
  - The registry compresses two layers into one
explain: Layers are identified by digest, and a layer the store already has is never downloaded again. `RootFS.Layers` shows the same diff ID in both images.
```

## Containers

"A container is a runnable instance of an image" (from the docs, *Docker overview*). When Docker creates a container, it adds a thin writable layer on top of the image's read-only layers. Everything the container writes goes there.

```diagram image-layers
Many containers can run from one image. The image itself is never modified by them.
```

Three containers from one image, each writing a different `/mine`:

```console runnable
$ for i in 1 2 3; do docker run -d --name c$i alpine:3.22 sh -c "echo $i > /mine; sleep 600"; done
8c211422bd240f3ca96093121177e4d8434a4772cbe420a02e799685c8756aa5
f0a0c4d3abba6b3ceb60321ebc9f4ccca1cded8fcaba8f761b3ca48cfbcce6d8
0830c32b1c6988b03c44a9d17a0b74333a087c5708cf26dc8560f08e40918cec
```

Each `docker run -d` prints the new container's ID.

```console runnable
$ docker ps --filter ancestor=alpine:3.22 --format '{{.Names}} {{.Image}} {{.Status}}'
c3 alpine:3.22 Up Less than a second
c2 alpine:3.22 Up Less than a second
c1 alpine:3.22 Up Less than a second
```

`--filter ancestor=alpine:3.22` lists the containers created from that image: all three are `Up`.

```console runnable
$ for c in c1 c2 c3; do echo "$c: $(docker exec $c cat /mine)"; done; docker diff c1
c1: 1
c2: 2
c3: 3
A /mine
```

Each container has its own `/mine`, with its own number. `docker diff c1` shows the file as `A`, added, in `c1`'s writable layer.

```console runnable
$ docker run --rm alpine:3.22 ls /mine; docker image ls alpine:3.22
ls: /mine: No such file or directory
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   5291449c3df7       13.4MB         4.21MB   U
```

A fresh container from the same image has no `/mine` at all: the image is unchanged (principle 1). And `alpine:3.22` now shows `U` under `EXTRA`: **In Use**.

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

### Removing an image in use

`docker rmi` (or `docker image rm`) removes an image; `docker rm` removes a container.

```console runnable
$ docker rmi alpine:3.22; echo "exit $?"
Error response from daemon: conflict: unable to delete alpine:3.22 (must be forced) - container 8c211422bd24 is using its referenced image 5291449c3df7
exit 1
```

`conflict: unable to delete alpine:3.22 (must be forced) - container 8c211422bd24 is using its referenced image 5291449c3df7`, exit 1. Docker won't remove an image while a container uses it. (`-f` doesn't help a running container either; *Saving, loading, and removing images* in [[images-and-registries]] has every case.)

```console runnable
$ docker rm -f c1 c2 c3; docker rmi alpine:3.22
c1
c2
c3
Untagged: alpine:3.22
Deleted: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

Remove the containers first: `docker rm -f` prints each name. Then `docker rmi` works: **`Untagged: alpine:3.22`**, the name is gone, and **`Deleted: sha256:5291449c…`**, the image is gone with it, because no other name pointed to it.

## Pulling by digest

A tag is a label that can move: the publisher points `3.22` at a new build whenever Alpine ships a fix. A digest names one exact image, forever. This one is an older `alpine:3.22`:

```console runnable
$ docker pull alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
docker.io/library/alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1: Pulling from library/alpine
6e174226ea69: Pulling fs layer
c03aca438ba0: Download complete
4c1312ee48af: Download complete
6e174226ea69: Download complete
6e174226ea69: Pull complete
Digest: sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
Status: Downloaded newer image for alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
docker.io/library/alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1
```

`docker.io/library/alpine@sha256:4bcff639…: Pulling from library/alpine`: a different layer (`6e174226ea69`), and a status that names the digest, not a tag.

```console runnable
$ docker image ls alpine
IMAGE                                                                            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:latest                                                                    294b683cb724       13.6MB         4.28MB
alpine@sha256:4bcff63911fcb4448bd4fdacec207030997caf25e9bea4045fa6c8c44de311d1   4bcff63911fc       13.4MB         4.22MB
```

It has no tag, so `docker image ls` shows it by its digest: `alpine@sha256:4bcff639…`, with ID `4bcff63911fc`.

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

## Registries and repositories

"An image registry is a centralized location for storing and sharing your container images. It can be either public or private. Docker Hub is a public registry that anyone can use and is the default registry" (from the docs, *What is a registry?*). Amazon ECR, Azure Container Registry and Google Artifact Registry are others, "You can even run your private registry".

"A _registry_ is a centralized location that stores and manages container images, whereas a _repository_ is a collection of related container images within a registry. Think of it as a folder where you organize your images based on projects" (from the docs).

This lab has a registry of its own: `mirror:5000`, a cache in front of Docker Hub that every pull above went through (the `Registry Mirrors` line of `docker info`). A registry is an HTTP server, so `curl` can ask it what it holds:

```console runnable
$ curl -s http://mirror:5000/v2/_catalog | jq -c .
{"repositories":["docker/buildkit-syft-scanner","docker/dockerfile","library/alpine","library/busybox","library/debian","library/docker","library/hello-world","library/nginx","library/postgres","library/python","library/registry","library/ubuntu"]}
```

`/v2/_catalog` lists its **repositories**: `library/alpine`, `library/busybox`, `library/nginx` and the others the course has pulled, plus `docker/dockerfile` and `docker/buildkit-syft-scanner` from the `docker` namespace. Registry, then repositories, then (inside each) tags.

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' -D /tmp/h.txt http://mirror:5000/v2/library/busybox/manifests/latest | sha256sum; grep -i -E '^(content-type|docker-content-digest)' /tmp/h.txt; docker image inspect -f '{{index .RepoDigests 0}}' busybox
fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e  -
Content-Type: application/vnd.oci.image.index.v1+json
Docker-Content-Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
busybox@sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
```

`/v2/library/busybox/manifests/latest` asks the registry what the tag `latest` points to. The answer is a small JSON document, an **image index**: `Content-Type: application/vnd.oci.image.index.v1+json`. Its `sha256sum` is `fd7dc986…`, which is the `Docker-Content-Digest` header, and the digest in `RepoDigests`. That is all a digest is: the SHA-256 of a document. Change one byte and it is another digest. *Tagging and pushing to a registry* in [[images-and-registries]] walks the whole API.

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

```tip Pick images you can trust
Docker Hub marks trusted content (from the docs): **Docker Official Images**, "a curated set of Docker repositories" and the usual starting point; **Docker Hardened Images**, "minimal, secure, production-ready images with near-zero CVEs"; **Docker Verified Publishers**, "high-quality images from commercial publishers verified by Docker"; and **Docker-Sponsored Open Source**, images "maintained by open-source projects sponsored by Docker".
```

```mistakes
- **Believing a running container changes its image.** Writes go to the container's writable layer. The image stays exactly as it was.
- **Assuming `latest` means newest.** It is only the default tag name. The publisher decides what it points to.
- **Mixing up `docker rm` and `docker rmi`.** `rm` removes containers; `rmi` (or `docker image rm`) removes images, and refuses while a container uses one.
- **Skipping the spelling check on `not found`.** A wrong tag and a wrong repository name give the same error.
- **Reading `CREATED` as when you pulled the image.** It is when the image was built.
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
  Pull `nginx:alpine`, then save the build steps behind its layers, one per line and not truncated, to `~/lab/m01/nginx-history.txt`.
hints:
  - "`docker image history` has `--no-trunc` and `--format '{{.CreatedBy}}'`."
  - "Create the folder with `mkdir -p ~/lab/m01` if it does not exist yet."
checks:
  - name: The file lists nginx's build steps, including its default command
    run: grep -c 'CMD \["nginx"' /home/learner/lab/m01/nginx-history.txt
    match: '[1-9]\d*'
solution: |
  mkdir -p /home/learner/lab/m01
  docker pull nginx:alpine
  docker image history --no-trunc --format '{{.CreatedBy}}' nginx:alpine > /home/learner/lab/m01/nginx-history.txt
```

```task
id: pin-digest
title: Write down the exact image
goal: |
  Save the digest name of your local `busybox:latest`, in the form `busybox@sha256:…`, to `~/lab/m01/busybox.digest`. That name will mean this exact image even after the tag moves.
hints:
  - "`docker image inspect` has the field `RepoDigests`, a list."
  - "`{{index .RepoDigests 0}}` picks its first entry."
setup: docker pull -q busybox:latest >/dev/null 2>&1
checks:
  - name: The file holds busybox's digest name
    run: |
      d=$(cat /home/learner/lab/m01/busybox.digest 2>/dev/null)
      # a missing file and a missing image both read as "", and comparing them would pass
      # before the learner had written anything, so insist on the shape before comparing
      case "$d" in
        busybox@sha256:?*) ;;
        *) echo "not a digest name: '$d'"; exit 0 ;;
      esac
      [ "$d" = "$(docker image inspect -f '{{index .RepoDigests 0}}' busybox:latest)" ] && echo match
    expect: match
solution: |
  mkdir -p /home/learner/lab/m01
  docker image inspect -f '{{index .RepoDigests 0}}' busybox:latest > /home/learner/lab/m01/busybox.digest
```

```task
id: remove-in-use
title: Remove an image someone is using
goal: |
  The button below pulls `alpine:3.21` and creates a container named `user1` from it. Remove the image `alpine:3.21`, without leaving the container behind.
setup: docker rm -f user1 >/dev/null 2>&1; docker pull -q alpine:3.21 >/dev/null; docker create --name user1 alpine:3.21 true >/dev/null
hints:
  - "`docker rmi alpine:3.21` says which container is using it."
  - "Remove the container with `docker rm`, then the image."
checks:
  - name: The container user1 is gone
    run: docker ps -aq --filter name=^user1$ | wc -l
    expect: "0"
  - name: alpine:3.21 is gone
    run: docker image ls -q alpine:3.21 | wc -l
    expect: "0"
solution: |
  docker rm user1
  docker rmi alpine:3.21
```
