---
id: image-layers-and-history
title: Image layers and history
summary: "Open an image on a real engine: RootFS and Config in `inspect`, every column and option of `docker history`, which Dockerfile steps make layers and how the config's `empty_layer` records it, a saved image's index, manifest and blobs, the compressed and uncompressed digest of every layer, an empty layer and a whiteout byte by byte, what sharing layers saves and what the containerd store keeps twice, and the overlay mount that stacks a container's layers."
minutes: 35
objectives:
  - Read an image's RootFS, Config, size and creation time with `docker image inspect`
  - Read every column of `docker history`, including `<missing>` rows and exact sizes, and use its options
  - Predict which Dockerfile steps create layers, and find `empty_layer` in the image config
  - Follow a saved image from index.json to its manifest, config and layer blobs, and tell a layer's blob digest from its diff ID
  - Explain whiteouts and why a file deleted in a later step still costs space
  - Read shared and unique sizes, and the overlay mount a container runs on
sources:
  - title: Understanding the image layers
    url: https://docs.docker.com/get-started/docker-concepts/building-images/understanding-image-layers/
  - title: docker image history
    url: https://docs.docker.com/reference/cli/docker/image/history/
  - title: docker image inspect
    url: https://docs.docker.com/reference/cli/docker/image/inspect/
  - title: docker system df
    url: https://docs.docker.com/reference/cli/docker/system/df/
resources:
  - title: "OCI image spec: image configuration"
    url: https://github.com/opencontainers/image-spec/blob/main/config.md
    kind: spec
    note: "rootfs.diff_ids, history and empty_layer, field by field."
  - title: "OCI image spec: image manifest"
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md
    kind: spec
    note: "The config and layers descriptors a registry serves."
  - title: "OCI image spec: layers"
    url: https://github.com/opencontainers/image-spec/blob/main/layer.md
    kind: spec
    note: "Changesets, whiteouts and opaque whiteouts."
  - title: "OCI image spec: image layout"
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
    kind: spec
    note: "The blobs/, index.json and oci-layout files that docker save writes."
---

An image is a stack of read-only **layers** plus a JSON **config**, tied together by a **manifest**. This lesson opens each one on a real engine (Docker 29.8.1, containerd image store): what `docker image inspect` and `docker history` show and what they hide, which Dockerfile steps make layers, the bytes of a saved image on disk, the two digests every layer has, how images share layers, and how a running container stacks them with overlayfs.

"Each layer in an image contains a set of filesystem changes - additions, deletions, or modifications" and "each of these layers, once created, are immutable" (from the docs, *Understanding the image layers*).

## What `inspect` shows

```console runnable
$ docker image inspect -f '{{json .RootFS}}' alpine:3.22 | jq .
{
  "Type": "layers",
  "Layers": [
    "sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500"
  ]
}
```

`RootFS` is the list of layers, bottom first:

- **`Type: layers`**: the only type there is.
- **`Layers`**: one **diff ID** per layer: the SHA-256 of the layer's *uncompressed* tar. `alpine:3.22` has exactly one layer.

```console runnable
$ docker image inspect -f '{{json .Config}}' alpine:3.22 | jq .
{
  "Env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
  ],
  "Cmd": [
    "/bin/sh"
  ],
  "WorkingDir": "/"
}
```

`Config` is how a container starts: `Env` (just `PATH`), `Cmd` (`/bin/sh`) and `WorkingDir` (`/`). Fields that aren't set, like `Entrypoint`, `User` or `ExposedPorts`, aren't printed at all.

```console runnable
$ docker image inspect -f '{{.Architecture}} {{.Os}} {{.Size}} {{.Created}}' alpine:3.22
arm64 linux 13328448 2026-09-17T20:37:30.780047516Z
```

- **`Architecture`, `Os`**: `arm64` and `linux`. `alpine:3.22` is a multi-platform image; `inspect` shows the variant for this machine.
- **`Size`**: 13328448 bytes, about 13.3 MB. That's the unpacked size on disk, more than the 4.12 MB that's downloaded (`CONTENT SIZE` in *Names, tags, and digests*).
- **`Created`**: when the image was built, by the publisher, not when it was pulled.

## `docker history`

```console runnable
$ docker history alpine:3.22
IMAGE          CREATED       CREATED BY                                      SIZE      COMMENT
5291449c3df7   2 weeks ago   CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      2 weeks ago   ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …   9.2MB     buildkit.dockerfile.v0
```

One row per build step, newest first:

- **`IMAGE`**: an ID only on the top row. Lower rows show `<missing>`: they're steps recorded in the image config's `history`, not images stored on this machine.
- **`CREATED`**: when that step ran.
- **`CREATED BY`**: the Dockerfile instruction, cut at 45 characters with `…`.
- **`SIZE`**: what that step added. `CMD` changed only the config: `0B`.
- **`COMMENT`**: `buildkit.dockerfile.v0`, the builder that wrote the step.

The base image is two steps: the publisher's Dockerfile was `ADD alpine-minirootfs-3.22.6-aarch64.tar.gz /` and `CMD ["/bin/sh"]`.

```console runnable
$ docker history --no-trunc --format '{{.CreatedBy}}' alpine:3.22
CMD ["/bin/sh"]
ADD alpine-minirootfs-3.22.6-aarch64.tar.gz / # buildkit
```

`--no-trunc` shows the whole instruction. `# buildkit` at the end marks a step that BuildKit ran.

The options (from the docs, *docker image history*): `--format` (a template, or `json`), `-H`/`--human` ("Print sizes and dates in human readable format", default `true`), `--no-trunc`, `--platform` and `-q`/`--quiet`.

## Which steps make layers

A Dockerfile with every kind of step:

```console runnable
$ cd /home/learner/lab/ly && cat Dockerfile && docker build -q -t learn/layers:1 . >/dev/null && docker history learn/layers:1
FROM alpine:3.22
RUN apk add --no-cache curl
WORKDIR /app
COPY hello.txt .
ENV GREETING=hi
RUN dd if=/dev/zero of=/app/big bs=1M count=8 && rm /app/big
CMD ["cat", "/app/hello.txt"]
IMAGE          CREATED          CREATED BY                                      SIZE      COMMENT
7848f8668044   24 seconds ago   CMD ["cat" "/app/hello.txt"]                    0B        buildkit.dockerfile.v0
<missing>      24 seconds ago   RUN /bin/sh -c dd if=/dev/zero of=/app/big b…   4.1kB     buildkit.dockerfile.v0
<missing>      24 seconds ago   ENV GREETING=hi                                 0B        buildkit.dockerfile.v0
<missing>      24 seconds ago   COPY hello.txt . # buildkit                     12.3kB    buildkit.dockerfile.v0
<missing>      24 seconds ago   WORKDIR /app                                    8.19kB    buildkit.dockerfile.v0
<missing>      24 seconds ago   RUN /bin/sh -c apk add --no-cache curl # bui…   5.45MB    buildkit.dockerfile.v0
<missing>      2 weeks ago      CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      2 weeks ago      ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …   9.2MB     buildkit.dockerfile.v0
```

Eight rows: two from alpine, six from this Dockerfile.

- **`RUN apk add --no-cache curl`**: 5.45MB, the curl package and its libraries.
- **`WORKDIR /app`**: 8.19kB. It created the `/app` folder, so it's a layer.
- **`COPY hello.txt .`**: 12.3kB.
- **`ENV GREETING=hi`**: `0B`, config only.
- **`RUN dd ... && rm /app/big`**: wrote 8 MiB and deleted it **in the same step**. The layer records only the end result: 4.1kB, not 8 MiB.
- **`CMD`**: `0B`, config only.

```console runnable
$ docker image inspect -f '{{json .RootFS.Layers}}' learn/layers:1 | jq -r '.[]' | cut -c1-19
sha256:9fd9b3248f2f
sha256:784c885326a6
sha256:8828dd673e5f
sha256:49a0cbe4da2f
sha256:5f70bf18a086
```

But only **five** layers: alpine's, then `apk`, `WORKDIR`, `COPY` and `RUN dd`. `ENV` and both `CMD`s have history rows and no layer.

```console runnable
$ docker history --format '{{.ID}} {{.Size}} {{.CreatedBy}}' learn/layers:1 | cut -c1-70
7848f8668044 0B CMD ["cat" "/app/hello.txt"]
<missing> 4.1kB RUN /bin/sh -c dd if=/dev/zero of=/app/big b…
<missing> 0B ENV GREETING=hi
<missing> 12.3kB COPY hello.txt . # buildkit
<missing> 8.19kB WORKDIR /app
<missing> 5.45MB RUN /bin/sh -c apk add --no-cache curl # bui…
<missing> 0B CMD ["/bin/sh"]
<missing> 9.2MB ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …
```

The same, as a custom template: `{{.ID}}`, `{{.Size}}` and `{{.CreatedBy}}`.

### Exact sizes

```console runnable
$ docker history --human=false --format '{{.Size}}\t{{.CreatedBy}}' learn/layers:1 | cut -c1-60; stat -f -c 'block size %S' /var/lib/docker
0	CMD ["cat" "/app/hello.txt"]
4096	RUN /bin/sh -c dd if=/dev/zero of=/app/big b…
0	ENV GREETING=hi
12288	COPY hello.txt . # buildkit
8192	WORKDIR /app
5447680	RUN /bin/sh -c apk add --no-cache curl # bui…
0	CMD ["/bin/sh"]
9203712	ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …
block size 4096
```

`--human=false` prints bytes. `WORKDIR` 8192, `COPY` 12288 and `RUN dd` 4096 are exact multiples of 4096, this disk's block size (`stat -f` on `/var/lib/docker`): `SIZE` counts disk blocks used by the unpacked layer, not the bytes of its files. A layer that holds only a folder still takes a block.

```console runnable
$ docker history -q learn/layers:1; docker history --format json learn/layers:1 | head -1 | jq .
6012341367e6
<missing>
<missing>
<missing>
<missing>
<missing>
<missing>
<missing>
{
  "Comment": "buildkit.dockerfile.v0",
  "CreatedAt": "2026-10-05T02:26:40Z",
  "CreatedBy": "CMD [\"cat\" \"/app/hello.txt\"]",
  "CreatedSince": "Less than a second ago",
  "ID": "6012341367e6",
  "Size": "0B"
}
```

- **`-q`**: one ID line per row: the image's ID on top, `<missing>` below.
- **`--format json`**: one JSON object per row: `Comment`, `CreatedAt`, `CreatedBy`, `CreatedSince`, `ID` and `Size`.

```console runnable
$ docker history --platform linux/amd64 alpine:3.22; echo "exit $?"
Error response from daemon: image with reference alpine:3.22 was found but does not provide the specified platform (linux/amd64)
exit 1
```

`--platform` reads another platform's history, but only if its content is here: "An error is produced if the given platform is not present in the local image cache" (from the docs).

### `empty_layer` in the config

How does Docker know which rows have a layer? The image config's `history` says so. Saving the image and reading the config blob:

```console runnable
$ rm -rf /home/learner/lab/ly/out && mkdir /home/learner/lab/ly/out && cd /home/learner/lab/ly/out && docker save learn/layers:1 | tar -x && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2) && M=$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$I | cut -d: -f2) && C=$(jq -r '.config.digest' blobs/sha256/$M | cut -d: -f2) && jq -c '.history[] | {created_by: .created_by[0:40], empty_layer}' blobs/sha256/$C && jq -c '.rootfs.diff_ids | map(.[7:19])' blobs/sha256/$C
{"created_by":"ADD alpine-minirootfs-3.22.6-aarch64.tar","empty_layer":null}
{"created_by":"CMD [\"/bin/sh\"]","empty_layer":true}
{"created_by":"RUN /bin/sh -c apk add --no-cache curl #","empty_layer":null}
{"created_by":"WORKDIR /app","empty_layer":null}
{"created_by":"COPY hello.txt . # buildkit","empty_layer":null}
{"created_by":"ENV GREETING=hi","empty_layer":true}
{"created_by":"RUN /bin/sh -c dd if=/dev/zero of=/app/b","empty_layer":null}
{"created_by":"CMD [\"cat\" \"/app/hello.txt\"]","empty_layer":true}
["9fd9b3248f2f","784c885326a6","8828dd673e5f","994337bc261b","5f70bf18a086"]
```

Eight history entries, and `"empty_layer": true` on `CMD`, `ENV` and `CMD`: no layer for them. `null` means the field is absent, so the step has a layer. The OCI image spec (*config.md*) defines it: the history array "is ordered from first to last", and `empty_layer` "is set to true if this history item doesn't correspond to an actual layer in the rootfs section (for example, Dockerfile's ENV command results in no change to the filesystem)". Matching the five entries without `empty_layer`, in order, to `rootfs.diff_ids` gives each layer its step. This build used a different `hello.txt` from the one above, so the `COPY` layer has a different diff ID (`994337bc261b`, not `49a0cbe4da2f`). The other four are byte-for-byte the same.

## Inside a saved image

`docker save` writes an image as an OCI image layout tar, the same objects a registry stores:

```console runnable
$ cd /home/learner/lab/ly && rm -rf out && mkdir out && docker save learn/layers:1 -o out/img.tar && tar -xf out/img.tar -C out && ls out && cat out/index.json | jq -c '.manifests[] | {mediaType, digest: .digest[0:19], annotations}' && I=$(jq -r '.manifests[0].digest' out/index.json | cut -d: -f2) && jq -c '.manifests[] | {mediaType, digest: .digest[0:19], platform, type: .annotations["vnd.docker.reference.type"]}' out/blobs/sha256/$I
blobs
img.tar
index.json
manifest.json
oci-layout
{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"sha256:7848f8668044","annotations":{"io.containerd.image.name":"docker.io/learn/layers:1","org.opencontainers.image.ref.name":"1"}}
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:6d9e635c64a6","platform":{"architecture":"arm64","os":"linux"},"type":null}
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:cd42c44a1fd4","platform":{"architecture":"unknown","os":"unknown"},"type":"attestation-manifest"}
```

- **`blobs/`**: every object, named by its SHA-256.
- **`index.json`**: the entry point. One entry: an **image index** (`7848f8668044`, the image's ID), annotated with the name `docker.io/learn/layers:1` and the tag `1`.
- **`manifest.json`**: Docker's own older format, written next to the OCI files: the config's path, the tags and the layer paths (*Saving, loading, and removing images* reads it).
- **`oci-layout`**: the layout version.

Inside that index, two manifests: the `arm64` image, and an `attestation-manifest` for platform `unknown/unknown`, the provenance BuildKit attaches by default (*Image provenance and scanning basics* in [[security]]).

```console runnable
$ cd /home/learner/lab/ly/out && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2) && M=$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$I | cut -d: -f2) && jq '{mediaType, config: {mediaType: .config.mediaType, digest: .config.digest[0:19], size: .config.size}, layers: [.layers[] | {mediaType, digest: .digest[0:19], size}]}' blobs/sha256/$M
{
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:0017f0222246",
    "size": 1793
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:16fc4f52163f",
      "size": 4123084
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:c7058cd11d12",
      "size": 2412164
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:68c3c229f4f4",
      "size": 93
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:7b796bcb5045",
      "size": 143
    },
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:4f4fb700ef54",
      "size": 32
    }
  ]
}
```

The **image manifest**:

- **`config`**: a descriptor of the config JSON, 1793 bytes.
- **`layers`**: five descriptors, bottom first, each `tar+gzip`: a gzip-compressed tar. `16fc4f52163f` is 4,123,084 bytes, alpine's root filesystem; `c7058cd11d12` is curl, 2,412,164 bytes; then 93, 143 and 32 bytes.

### Two digests per layer

```console runnable
$ cd /home/learner/lab/ly/out && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2) && M=$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$I | cut -d: -f2) && L=$(jq -r '.layers[-1].digest' blobs/sha256/$M | cut -d: -f2) && echo "compressed:   sha256:$(sha256sum blobs/sha256/$L | cut -c1-12)" && echo "uncompressed: sha256:$(gunzip -c blobs/sha256/$L | sha256sum | cut -c1-12)" && gunzip -c blobs/sha256/$L | tar -tv
compressed:   sha256:4f4fb700ef54
uncompressed: sha256:5f70bf18a086
```

The manifest names a layer by the digest of its **compressed** blob (`4f4fb700ef54`); `RootFS.Layers` and the config's `diff_ids` name it by the digest of the **uncompressed** tar (`5f70bf18a086`). Same layer, two hashes: the blob is what's downloaded and checked, the diff ID is what's unpacked and checked.

And `tar -tv` printed nothing: the last layer, `RUN dd ... && rm`, is an empty tar.

```console runnable
$ cd /home/learner/lab/ly/out && L=$(tar -xOf /dev/null 2>/dev/null; jq -r '.[0].Layers[-1]' manifest.json); ls -l $L | awk '{print $5}'; gunzip -c $L | wc -c; gunzip -c $L | od -A d -t x1 | sort -u -k2 | head -3; gunzip -c $L | tar -tv | wc -l
32
1024
*
0000000 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
0
```

The blob is 32 bytes; unpacked it's 1024 bytes, all zeros (`od` collapsed the repeats into `*`): two 512-byte end-of-archive blocks, an empty tar with `0` entries. An empty tar is always these 1024 bytes, so its diff ID is always `5f70bf18a086`, whatever image it's in.

```console runnable
$ cd /home/learner/lab/ly/out && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2) && M=$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$I | cut -d: -f2) && for L in $(jq -r '.layers[].digest' blobs/sha256/$M | cut -d: -f2); do echo "== $(echo $L | cut -c1-12)"; gunzip -c blobs/sha256/$L | tar -t | head -4; done
== 16fc4f52163f
bin/
bin/arch
bin/ash
bin/base64
== c7058cd11d12
etc/
etc/apk/
etc/apk/world
lib/
== 68c3c229f4f4
app/
== 7b796bcb5045
app/
app/hello.txt
== 4f4fb700ef54
```

What each layer holds, from the first 4 entries of each tar:

- **`16fc4f52163f`**: alpine: `bin/`, `bin/arch`, `bin/ash`, ...
- **`c7058cd11d12`**: `apk add`: `etc/apk/world` (the list of installed packages, now with curl), `lib/`, ...
- **`68c3c229f4f4`**: `WORKDIR /app`: just `app/`.
- **`7b796bcb5045`**: `COPY`: `app/` and `app/hello.txt`. `app/` is in it again because adding a file changed the folder.
- **`4f4fb700ef54`**: `RUN dd ... && rm`: nothing.

### Deleting in a later step

"A whiteout file is an empty file with a special filename that signifies a path should be deleted. A whiteout filename consists of the prefix `.wh.` plus the basename of the path to be deleted" (from the OCI image spec, *layer.md*). The same 8 MiB file, created and deleted in two steps:

```console runnable
$ cd /home/learner/lab/wh && cat Dockerfile && docker build -q -t learn/wh:1 . >/dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' learn/wh:1 | head -2
FROM alpine:3.22
RUN dd if=/dev/zero of=/big bs=1M count=8
RUN rm /big /etc/motd
8.19kB	RUN /bin/sh -c rm /big /etc/motd # buildkit
8.39MB	RUN /bin/sh -c dd if=/dev/zero of=/big bs=1M…
```

The `dd` step's layer holds 8.39MB. The `rm` step's layer holds 8.19kB:

```console runnable
$ cd /home/learner/lab/wh && rm -rf out && mkdir out && cd out && docker save learn/wh:1 | tar -x && L=$(jq -r '.[0].Layers[-1]' manifest.json) && gunzip -c $L | tar -tv
---------- 0/0         0 1970-01-01 00:00:00 .wh.big
drwxr-xr-x 0/0         0 2026-10-05 02:28:56 etc/
---------- 0/0         0 1970-01-01 00:00:00 etc/.wh.motd
```

Nothing but whiteouts: `.wh.big` deletes `/big`, `etc/.wh.motd` deletes `/etc/motd`. Each is an empty file (`----------`, size 0). When the layers are stacked, a whiteout hides that path in every layer below it. The 8 MiB are still in the `dd` layer:

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}' | grep -E '^(alpine:3.22|learn/wh:1) '
learn/wh:1 21.7MB
alpine:3.22 13.6MB
```

`learn/wh:1` is 21.7MB, 8.1MB more than `alpine:3.22`, and `/big` doesn't exist in it. Every pull downloads that layer. That's why the `dd` and the `rm` in `learn/layers:1` are in one `RUN`.

## Layers are shared

```console runnable
$ cd /home/learner/lab/ly && sed -i 's/ENV GREETING=hi/ENV GREETING=hello/' Dockerfile && docker build -q -t learn/layers:2 . >/dev/null && for t in 1 2; do docker image inspect -f '{{json .RootFS.Layers}}' learn/layers:$t | jq -r '.[]' | cut -c8-19 | paste -sd' '; done
9fd9b3248f2f 784c885326a6 8828dd673e5f 49a0cbe4da2f 5f70bf18a086
9fd9b3248f2f 784c885326a6 8828dd673e5f 49a0cbe4da2f 5f70bf18a086
```

`learn/layers:2` changed only `ENV`. Both images have the same five layers, so they share every one of them.

```console runnable
$ docker system df -v | sed -n '/^REPOSITORY/,/^$/p' | grep -E 'REPOSITORY|learn/layers|^alpine +3.22 '
REPOSITORY     TAG       IMAGE ID       CREATED          SIZE      SHARED SIZE   UNIQUE SIZE   CONTAINERS
learn/layers   1         7848f8668044   24 seconds ago   21.2MB    21.21MB       4.951kB       0
learn/layers   2         e1d8c515afd3   24 seconds ago   21.2MB    21.21MB       4.961kB       0
alpine         3.22      5291449c3df7   2 weeks ago      13.4MB    13.33MB       88.23kB       0
```

- **`SIZE`**: 21.2MB for each tag.
- **`SHARED SIZE`**: 21.21MB, the part also used by another image.
- **`UNIQUE SIZE`**: about 5kB, the part only this image uses: its own config, manifests and attestation. Removing `learn/layers:2` frees about 5kB, not 21MB.
- **`alpine:3.22`**: 13.33MB shared, because its layer is the bottom layer of both.

What does `SIZE` count? Take the single image built in *Exact sizes*:

```console runnable
$ cd /home/learner/lab/ly/out && T=0; for f in blobs/sha256/*; do grep -q $(basename $f) manifest.json && jq -r '.[0].Layers[]' manifest.json | grep -q $(basename $f) && continue; T=$((T + $(stat -c %s $f))); done; echo "non-layer blobs: $T bytes"; docker system df -v | grep '^learn/layers'
non-layer blobs: 5813 bytes
learn/layers   1         6012341367e6   Less than a second ago   21.2MB    13.33MB       7.89MB        0
```

`learn/layers:1` alone: `SHARED SIZE` 13.33MB is alpine's layer. Unpacked it is 9,203,712 bytes (the `ADD` row in bytes), compressed 4,123,084: 9,203,712 + 4,123,084 = 13,326,796, 13.33MB. `UNIQUE SIZE` 7.89MB: the four new layers unpacked (5,447,680 + 8,192 + 12,288 + 4,096 = 5,472,256), plus compressed (2,412,164 + 93 + 143 + 32 = 2,412,432), plus the 5,813 bytes of other blobs = 7,890,501. **With the containerd image store, every layer is on disk twice**: the compressed blob in the content store and the unpacked snapshot.

```console runnable
$ docker image inspect -f '{{.Id}}' learn/layers:1 learn/layers:2 | cut -c1-19; docker rmi learn/layers:1 learn/layers:2 | grep -c Deleted
sha256:7848f8668044
sha256:e1d8c515afd3
2
```

The two images have different IDs, because their configs differ (`ENV GREETING`); `docker rmi` deleted both.

## Stacking layers in a container

"When you run a container from an image, a union filesystem is created where layers are stacked on top of each other, creating a new and unified view... in addition to the image layers, a directory is created specifically for the running container" (from the docs, *Understanding the image layers*).

```console runnable
$ docker run -d --name lyc learn/layers:1 sleep 1d >/dev/null; docker inspect -f '{{json .GraphDriver.Name}}' lyc; grep "$(docker inspect -f '{{.Id}}' lyc)" /proc/mounts | head -1 | cut -d' ' -f1-3; docker exec lyc sh -c 'grep " / " /proc/mounts' | cut -d' ' -f1-3

template parsing error: template: :1:19: executing "" at <.GraphDriver.Name>: map has no entry for key "GraphDriver"
overlay /var/lib/docker/rootfs/overlayfs/1b404cbf46020201a820643029464600348595f0ac28cf77ece1a889c98ab596 overlay
overlay / overlay
```

- **`GraphDriver`**: not in `docker inspect` with the containerd image store; that field belonged to the old graph drivers.
- **In the node's `/proc/mounts`**: an `overlay` filesystem mounted at `/var/lib/docker/rootfs/overlayfs/<container ID>`.
- **In the container**: that mount is `/`.

```console runnable
$ M=$(grep "$(docker inspect -f '{{.Id}}' lyc)" /proc/mounts | head -1 | tr ',' '\n'); echo "$M" | grep -o '^lowerdir=.*' | tr ':' '\n' | wc -l; echo "$M" | grep -c -E '^(upperdir|workdir)='
6
2
```

Six `lowerdir` entries, plus an `upperdir` and a `workdir`. Five image layers make five. To see the sixth, list each folder. They sit under `/var/lib/docker`, which only root can read, so `ls` runs with `sudo` (`/proc/mounts` is readable by anyone):

```console runnable
$ M=$(grep "$(docker inspect -f '{{.Id}}' lyc)" /proc/mounts | head -1 | tr ',' '\n'); for d in $(echo "$M" | grep -o '^lowerdir=.*' | cut -d= -f2 | tr ':' ' '); do echo "$(echo $d | sed 's#/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/#snapshots/#'): $(sudo ls -A $d | head -6 | tr '\n' ' ')"; done
snapshots/225/fs: .dockerenv dev etc
snapshots/224/fs:
snapshots/223/fs: app
snapshots/222/fs: app
snapshots/221/fs: etc lib usr
snapshots/63/fs: bin dev etc home lib media
```

Each `lowerdir` is a containerd snapshot, listed top first (the path is shortened to `snapshots/`):

- **`225`**: `.dockerenv`, `dev`, `etc`: not from the image. It's Docker's **init layer** for this container, with the entries Docker prepares before the container starts.
- **`224`**: empty, the `RUN dd` layer.
- **`223`**, **`222`**: `app`: `COPY` and `WORKDIR`.
- **`221`**: `etc`, `lib`, `usr`: curl.
- **`63`**: alpine. An older, lower number: it was unpacked once, when alpine was pulled, and every image built on it reuses it.

```console runnable
$ M=$(grep "$(docker inspect -f '{{.Id}}' lyc)" /proc/mounts | head -1 | tr ',' '\n'); U=$(echo "$M" | grep '^upperdir=' | cut -d= -f2); echo $U | sed 's#/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/#snapshots/#'; docker exec lyc sh -c 'echo new > /app/new.txt'; sudo ls -A $U $U/app
snapshots/226/fs
/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/226/fs:
app

/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/226/fs/app:
new.txt
```

The **`upperdir`** (`226`) is the container's writable layer. It started empty; the file the container wrote, `/app/new.txt`, landed there. The image's snapshots never change, which is how many containers run from one image. [[storage]] goes further into the writable layer and copy-on-write.

```quiz
id: history-0b
question: "Which Dockerfile step creates a new layer?"
options:
  - "`ENV PORT=8080`"
  - "`CMD [\"node\", \"app.js\"]`"
  - text: "`WORKDIR /app`, when `/app` doesn't exist yet"
    correct: true
  - "`LABEL version=1`"
explain: "`ENV`, `CMD` and `LABEL` change only the config: `empty_layer: true` in the config history and `0B` in `docker history`. `WORKDIR` creates the folder, so it's a layer (8192 bytes above)."
```

```quiz
id: same-run
question: A step runs `curl -o /tmp/big.tgz ... && tar -xzf /tmp/big.tgz && rm /tmp/big.tgz`. A teammate splits it into three `RUN` steps. What changes?
options:
  - Nothing, layers only record the result
  - text: The image grows by the size of big.tgz, because the download is kept in its own layer and the later rm only adds a whiteout
    correct: true
  - The build fails, because rm can't delete a file from an earlier layer
  - The image shrinks, because each layer is compressed separately
explain: A layer stores what its step changed. A file deleted in a later layer is hidden by a whiteout, but its bytes are still in the earlier layer and in every download.
```

```quiz
id: missing-rows
question: "Why do most rows of `docker history` show `<missing>` in the `IMAGE` column?"
options:
  - The layers are corrupted
  - The image was pulled without its layers
  - text: Those rows are steps from the image's build history, not images stored on this machine
    correct: true
  - The registry hides the IDs
explain: Only the top row is a local image. BuildKit doesn't keep each step as an image; the rows come from the `history` array in the config.
```

```quiz
id: two-digests
question: "The manifest lists a layer as `sha256:4f4fb700ef54…`, but `RootFS.Layers` lists `sha256:5f70bf18a086…`. Why?"
options:
  - One of them is out of date
  - text: The manifest has the digest of the compressed blob, `RootFS.Layers` the digest of the uncompressed tar
    correct: true
  - The first is the layer, the second is the container's writable layer
  - The two are for different platforms
explain: "The blob is downloaded and checked against the manifest digest; once unpacked, the tar is checked against the diff ID in the config."
```

```command
id: count-layers
question: Print the number of layers of `alpine:3.22` (just the number), with a Go template.
accept:
  - "docker image inspect -f '{{len .RootFS.Layers}}' alpine:3.22"
  - "docker image inspect --format '{{len .RootFS.Layers}}' alpine:3.22"
  - "docker inspect -f '{{len .RootFS.Layers}}' alpine:3.22"
  - "docker inspect --format '{{len .RootFS.Layers}}' alpine:3.22"
pattern: '^docker (image )?inspect (-f|--format)[ =](''\{\{ ?len \.RootFS\.Layers ?\}\}''|"\{\{ ?len \.RootFS\.Layers ?\}\}") alpine:3\.22$'
```

```command
id: history-bytes
question: Show the history of `learn/layers:1` with sizes in bytes instead of kB and MB.
accept:
  - docker history --human=false learn/layers:1
  - docker image history --human=false learn/layers:1
  - docker history -H=false learn/layers:1
  - docker image history -H=false learn/layers:1
pattern: '^docker (image )?history (--human|-H)=false learn/layers:1$'
```

```mistakes
- **Deleting files in a later step to "save space".** The bytes stay in the earlier layer. Clean up in the same `RUN` that made the mess.
- **Reading `<missing>` as an error.** It means "a step, not a local image".
- **Comparing a manifest digest with a diff ID.** One is the compressed blob, the other the uncompressed tar; they never match.
- **Adding up `SIZE` across images.** Shared layers are counted in each. `docker system df -v` shows what's unique.
- **Expecting `ENV` or `LABEL` to cost disk.** They're config only, `0B`. Their cost is cache: changing one re-runs every later step.
```

## Practice

```task
id: count-nginx-layers
title: Count the layers
goal: Pull `nginx:alpine` if you don't have it, and save the number of layers it has, just the number, to `~/lab/m03/layers.txt`.
hints:
  - "`mkdir -p ~/lab/m03` first."
  - "`len .RootFS.Layers` in a template counts them."
checks:
  - name: layers.txt holds the right number
    run: n=$(docker image inspect -f '{{len .RootFS.Layers}}' nginx:alpine) && [ -n "$n" ] && test "$(cat /home/learner/lab/m03/layers.txt)" = "$n" && echo match
    expect: match
solution: |
  docker pull -q nginx:alpine
  mkdir -p /home/learner/lab/m03
  docker image inspect -f '{{len .RootFS.Layers}}' nginx:alpine > /home/learner/lab/m03/layers.txt
```

```task
id: redis-cmd
title: Save an image's default command
goal: Pull `redis:alpine` if you don't have it, and save its default command, as JSON, to `~/lab/m03/redis-cmd.json`.
hints:
  - "`json .Config.Cmd` in a template prints it as JSON."
checks:
  - name: redis-cmd.json is valid JSON whose first element is redis-server
    run: jq -r '.[0]' /home/learner/lab/m03/redis-cmd.json
    expect: redis-server
  - name: It matches the image
    run: test "$(jq -c . /home/learner/lab/m03/redis-cmd.json)" = "$(docker image inspect -f '{{json .Config.Cmd}}' redis:alpine)" && echo match
    expect: match
solution: |
  docker pull -q redis:alpine
  mkdir -p /home/learner/lab/m03
  docker image inspect -f '{{json .Config.Cmd}}' redis:alpine > /home/learner/lab/m03/redis-cmd.json
```

```task
id: empty-steps
title: Count the steps without a layer
goal: "Build `~/lab/m03/steps/Dockerfile` as `learn/steps:1`, then write the number of its history entries that have no layer (`empty_layer: true` in the image config), just the number, to `~/lab/m03/empty.txt`."
setup: |
  mkdir -p /home/learner/lab/m03/steps && cd /home/learner/lab/m03/steps
  rm -f /home/learner/lab/m03/empty.txt
  printf 'FROM alpine:3.22\nENV A=1\nLABEL b=2\nRUN echo x > /x\nWORKDIR /w\nUSER nobody\nCMD ["cat", "/x"]\n' > Dockerfile
hints:
  - "`docker save learn/steps:1 | tar -x` in an empty folder, then follow `index.json` to the arm64 manifest and its config blob."
  - "`docker history --human=false --format '{{.Size}}'` shows `0` for the same steps, if you'd rather count those."
checks:
  - name: empty.txt holds the number of steps without a layer
    run: n=$(docker history --human=false --format '{{.Size}}' learn/steps:1 | grep -c '^0$') && [ "$(cat /home/learner/lab/m03/empty.txt)" = "$n" ] && echo match
    expect: match
solution: |
  cd /home/learner/lab/m03/steps && docker build -q -t learn/steps:1 .
  docker history --human=false --format '{{.Size}}' learn/steps:1 | grep -c '^0$' > /home/learner/lab/m03/empty.txt
```

```exercise
id: biggest-layer
title: Find the biggest layer
prompt: |
  Write a script that takes an image name and prints the **size in bytes** of its largest layer, a space, and the build step that created it, on one line. For example:

  `9203712 ADD alpine-minirootfs-3.22.6-aarch64.tar.gz / # buildkit`

  Use the full, untruncated command.
file: /home/learner/lab/m03/biggest-layer.sh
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
    run: test "$(sh /home/learner/lab/m03/biggest-layer.sh nginx:alpine | cut -d' ' -f1)" = "$(docker image history --human=false --format '{{.Size}}' nginx:alpine | sort -n | tail -1)" && echo match
    expect: match
  - name: The size is right for redis:alpine
    run: test "$(sh /home/learner/lab/m03/biggest-layer.sh redis:alpine | cut -d' ' -f1)" = "$(docker image history --human=false --format '{{.Size}}' redis:alpine | sort -n | tail -1)" && echo match
    expect: match
  - name: The line also names the build step, untruncated
    run: out=$(sh /home/learner/lab/m03/biggest-layer.sh nginx:alpine); rest=${out#* }; [ "$out" != "$rest" ] && [ -n "$rest" ] && ! echo "$rest" | grep -q '…' && echo named
    expect: named
solution: |
  #!/bin/sh
  # usage: biggest-layer.sh IMAGE
  image="$1"
  docker image history --no-trunc --human=false --format '{{.Size}} {{.CreatedBy}}' "$image" | sort -n | tail -1
```
