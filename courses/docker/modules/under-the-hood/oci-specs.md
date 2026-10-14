---
id: oci-specs
title: The OCI specs, by hand
summary: "Read the two OCI specs against what Docker 29.8.1 and runc 1.5.1 really do. Check content addressing and diff IDs in an image layout, follow the image spec's conversion rules into a runtime config (and find the ones Docker skips), read every field of the config.json Docker writes and the flag that sets it, then drive runc through create, start, kill and delete with a hook at every step, including a poststart hook that runs before start."
minutes: 50
objectives:
  - "Read an OCI image layout from index.json through the image index and manifest to the config and layers, and explain why blobs may be missing"
  - "Check content addressing with sha256sum, and compute a layer's digest and its diff ID"
  - "Apply the image spec's conversion rules to predict process.args, env, cwd and user, and name what Docker leaves out"
  - "Find a container's bundle and read every section of its config.json: process, root, mounts, namespaces, resources, sysctl, masked paths and seccomp"
  - "Predict where a docker run flag lands in config.json, including joined namespaces and --privileged"
  - "Drive the runtime lifecycle with runc create, start, kill and delete, and say which operations the spec forbids in each state"
  - "Explain when each hook runs and in which namespace, and how dockerd uses the created state to wire the network"
sources:
  - title: OCI Image Format Specification
    url: https://github.com/opencontainers/image-spec/blob/main/spec.md
  - title: OCI Image Layout
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
  - title: OCI Runtime Specification
    url: https://github.com/opencontainers/runtime-spec/blob/main/spec.md
  - title: docker image save
    url: https://docs.docker.com/reference/cli/docker/image/save/
  - title: "OCI Image Format: conversion to OCI runtime configuration"
    url: https://github.com/opencontainers/image-spec/blob/main/conversion.md
  - title: "OCI Runtime Specification: runtime and lifecycle"
    url: https://github.com/opencontainers/runtime-spec/blob/main/runtime.md
resources:
  - title: "OCI Image Index"
    url: https://github.com/opencontainers/image-spec/blob/main/image-index.md
    kind: spec
    note: "The multi-platform list: one manifest per OS and architecture, picked at pull time."
  - title: "OCI Image Manifest"
    url: https://github.com/opencontainers/image-spec/blob/main/manifest.md
    kind: spec
    note: "One platform's image: a config and an ordered list of layers, each by digest."
  - title: "OCI Image Configuration"
    url: https://github.com/opencontainers/image-spec/blob/main/config.md
    kind: spec
    note: "Where Cmd, Env, WorkingDir and the layer history live, and how diff IDs differ from layer digests."
  - title: "OCI runtime config.json"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config.md
    kind: spec
    note: "Every field a runtime like runc reads: process, root, mounts, namespaces, resources."
  - title: "OCI runtime bundle"
    url: https://github.com/opencontainers/runtime-spec/blob/main/bundle.md
    kind: spec
    note: "A bundle is just a directory: config.json plus the root filesystem."
  - title: "OCI image descriptor"
    url: https://github.com/opencontainers/image-spec/blob/main/descriptor.md
    kind: spec
    note: "mediaType, digest and size, and the digest grammar."
  - title: "OCI runtime config-linux.md"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config-linux.md
    kind: spec
    note: "Namespaces and their paths, devices, cgroups, sysctl, seccomp, masked and read-only paths."
  - title: "Moby: daemon/oci_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/oci_linux.go
    kind: reference
    note: "How dockerd builds config.json: namespaces, devices, AppArmor, default sysctls."
  - title: "Moby: daemon/start_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/start_linux.go
    kind: reference
    note: "The network wired into a created task, between runc create and runc start."
  - title: "runc: libcontainer/container_linux.go"
    url: https://github.com/opencontainers/runc/blob/v1.5.1/libcontainer/container_linux.go
    kind: reference
    note: "Where runc runs poststart hooks, at the end of create."
  - title: "Docker's default seccomp profile"
    url: https://github.com/moby/profiles/blob/main/seccomp/default.json
    kind: reference
    note: "The rules config.json carries, and the architecture map."
---

## Two specifications

The Open Container Initiative (OCI) publishes the standards that let Docker, Podman, containerd, Kubernetes and every registry work with the same images and runtimes:

- The **image spec** says how an image is stored and shipped: JSON documents and layer tarballs, each named by its hash.
- The **runtime spec** says how to run a container: a directory called a **bundle**, holding a `config.json` and a root filesystem, and five operations on it: `state`, `create`, `start`, `kill` and `delete`. runc is its reference implementation.

Docker turns the first into the second. It unpacks an image into a root filesystem, writes a `config.json` from the image's config and your `docker run` flags, and hands the bundle to runc through containerd and the shim (*The Engine's moving parts*). This lesson reads both specs against what Docker 29.8.1 and runc 1.5.1 actually do, rule by rule.

## The image spec on disk

`docker save` writes an image as an OCI **image layout**. `alpine:3.22` saved and unpacked in `~/lab/oci/alpine`:

```console runnable
$ cd /home/learner/lab/oci/alpine && ls && cat oci-layout; echo; jq . index.json
blobs
index.json
manifest.json
oci-layout
{"imageLayoutVersion":"1.0.0"}
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.index.v1+json",
      "digest": "sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8",
      "size": 9218,
      "annotations": {
        "containerd.io/distribution.source.docker.io": "library/alpine",
        "io.containerd.image.name": "docker.io/library/alpine:3.22",
        "org.opencontainers.image.ref.name": "3.22"
      }
    }
  ]
}
```

- **`oci-layout`**: `{"imageLayoutVersion":"1.0.0"}`, the file that marks a folder as a layout.
- **`index.json`**: where reading starts. The spec requires it to be an image index: "It MUST be an image index JSON object" (from the spec).
- **`manifest.json`**: not part of the spec. Docker adds it so older tools that read the `docker save` format of before can still load the archive.
- **`blobs`**: every other document and every layer, one file each.

`index.json` holds one **descriptor**, the spec's pointer to content:

- **`mediaType`**: what the content is, here another image index.
- **`digest`**: the algorithm and the hash of the content's bytes. "Implementations MUST implement SHA-256 digest verification for use in descriptors" (from the spec), and the hex is lowercase: "`[A-F]` MUST NOT be used here".
- **`size`**: the length in bytes, so a reader knows how much to fetch before it fetches.
- **`annotations`**: `org.opencontainers.image.ref.name` is the spec's key for the tag, `3.22`. `io.containerd.image.name` is the full name containerd uses, and `containerd.io/distribution.source.docker.io` records which repository the blobs came from.

The digest it points to is alpine's own image index, the multi-platform list a registry serves:

```console runnable
$ cd /home/learner/lab/oci/alpine && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2); jq -r '.mediaType, (.manifests[] | "\(.digest[7:19])  \(.size)  \(.platform.os)/\(.platform.architecture)\(if .platform.variant then "/" + .platform.variant else "" end)  \(.annotations["vnd.docker.reference.type"] // "")")' blobs/sha256/$I
application/vnd.oci.image.index.v1+json
3e9b4b680bfc  1022  linux/amd64
136a7e91b81e  838  unknown/unknown  attestation-manifest
450c744b1ef4  1023  linux/arm/v6
f46290174829  566  unknown/unknown  attestation-manifest
947bab19f99a  1023  linux/arm/v7
139bbf958aa5  838  unknown/unknown  attestation-manifest
2e1a7aa4cbc4  1025  linux/arm64/v8
5c31d5314188  838  unknown/unknown  attestation-manifest
1136d3a02432  1018  linux/386
fac6ecbe38df  838  unknown/unknown  attestation-manifest
d3f9354d41e5  1025  linux/ppc64le
e6529a469f2e  838  unknown/unknown  attestation-manifest
ddd567990d0f  1025  linux/riscv64
d66f3df088e4  838  unknown/unknown  attestation-manifest
5fd1c1a839a5  1021  linux/s390x
8b078795f726  838  unknown/unknown  attestation-manifest
```

One manifest per platform, each followed by an `unknown/unknown` **attestation manifest**: the build provenance and SBOM for that platform ([[supply-chain-security]]). The `size` of each manifest is about 1 KB.

### Content addressing

Every file in `blobs/sha256` must be named by the SHA-256 of its own bytes. Each file, its size, and whether the hash matches the name:

```console runnable
$ cd /home/learner/lab/oci/alpine/blobs/sha256 && for f in *; do h=$(sha256sum $f | cut -c1-64); echo "$(echo $f | cut -c1-12)  $(stat -c %s $f)  $( [ $h = $f ] && echo name=hash || echo DIFFERENT)"; done
16fc4f52163f  4123084  name=hash
237cf59f8e65  80407  name=hash
2e1a7aa4cbc4  1025  name=hash
37a98a5c0ed3  5096  name=hash
3e9b4b680bfc  1022  name=hash
5291449c3df7  9218  name=hash
5c31d5314188  838  name=hash
979cef6b79af  241  name=hash
e09dd31eab4f  627  name=hash
```

Every name is its hash. Change a byte and the hash no longer matches the name, or the digest a parent document gives it: the content cannot be changed without every reader noticing. This is why an image ID is stable across registries, and why reformatting a JSON blob (`jq .` writes it again with new spacing) changes its digest.

Nine blobs, for an index that names sixteen manifests. Which of them are here:

```console runnable
$ cd /home/learner/lab/oci/alpine && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2); jq -r '.manifests[].digest' blobs/sha256/$I | while read d; do f=blobs/sha256/${d#sha256:}; echo "$(echo ${d#sha256:} | cut -c1-12)  $( [ -f $f ] && echo present || echo missing)"; done
3e9b4b680bfc  present
136a7e91b81e  missing
450c744b1ef4  missing
f46290174829  missing
947bab19f99a  missing
139bbf958aa5  missing
2e1a7aa4cbc4  present
5c31d5314188  present
1136d3a02432  missing
fac6ecbe38df  missing
d3f9354d41e5  missing
e6529a469f2e  missing
ddd567990d0f  missing
d66f3df088e4  missing
5fd1c1a839a5  missing
8b078795f726  missing
```

The node is `linux/arm64`, so **`2e1a7aa4cbc4`** (arm64) and **`5c31d5314188`** (its attestation) are present. **`3e9b4b680bfc`**, amd64's manifest, is present too, but none of the blobs it names: this node's store had fetched that one document earlier, and `docker save` copies what the store has. The other thirteen are **missing**. The spec allows it: "The blobs directory MAY be missing referenced blobs, in which case the missing blobs SHOULD be fulfilled by an external blob store" (from the spec), that is, by a registry. `docker save` writes only what the store has. *Save, load and remove* in [[images-and-registries]] and *Offline and air-gapped* in [[registries-and-distribution]] save other platforms and whole indexes.

### Manifest, config, layer

The arm64 manifest:

```console runnable
$ cd /home/learner/lab/oci/alpine && I=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2); M=$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$I | cut -d: -f2); ls blobs/sha256/$M && jq . blobs/sha256/$M
blobs/sha256/2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547",
    "size": 627
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
      "size": 4123084
    }
  ],
  "annotations": {
    "com.docker.official-images.bashbrew.arch": "arm64v8",
    "org.opencontainers.image.base.name": "scratch",
    "org.opencontainers.image.created": "2026-09-17T20:37:26Z",
    "org.opencontainers.image.revision": "32cb3f1f45f4fee15882936c06a264eb9e5130fe",
    "org.opencontainers.image.source": "https://github.com/alpinelinux/docker-alpine.git#32cb3f1f45f4fee15882936c06a264eb9e5130fe:aarch64",
    "org.opencontainers.image.url": "https://hub.docker.com/_/alpine",
    "org.opencontainers.image.version": "3.22.6"
  }
}
```

- **`config`**: a descriptor of the image config, `application/vnd.oci.image.config.v1+json`, 627 bytes.
- **`layers`**: descriptors of the layers, bottom first. alpine has one: `application/vnd.oci.image.layer.v1.tar+gzip`, a gzipped tar of 4123084 bytes.
- **`annotations`**: where and when it was built. `org.opencontainers.image.base.name` is `scratch`: alpine starts from nothing. `org.opencontainers.image.version` is `3.22.6`, the release the `3.22` tag points to today.

The config:

```console runnable
$ cd /home/learner/lab/oci/alpine && C=$(jq -r '.config.digest' blobs/sha256/$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$(jq -r '.manifests[0].digest' index.json | cut -d: -f2) | cut -d: -f2) | cut -d: -f2); jq -c 'keys' blobs/sha256/$C; jq -c '{architecture, os, variant, created, rootfs}' blobs/sha256/$C; jq -c '.config' blobs/sha256/$C; jq -c '.history[]' blobs/sha256/$C
["architecture","config","created","history","os","rootfs","variant"]
{"architecture":"arm64","os":"linux","variant":"v8","created":"2026-09-17T20:37:30.780047516Z","rootfs":{"type":"layers","diff_ids":["sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500"]}}
{"Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],"Cmd":["/bin/sh"],"WorkingDir":"/"}
{"created":"2026-09-17T20:37:30.780047516Z","created_by":"ADD alpine-minirootfs-3.22.6-aarch64.tar.gz / # buildkit","comment":"buildkit.dockerfile.v0"}
{"created":"2026-09-17T20:37:30.780047516Z","created_by":"CMD [\"/bin/sh\"]","comment":"buildkit.dockerfile.v0","empty_layer":true}
```

- **`architecture`**, **`os`**, **`variant`**: the platform, `linux/arm64/v8`.
- **`created`**: when the image was built.
- **`rootfs`**: `type` `layers` and the **`diff_ids`**, one per layer.
- **`config`**: what a container runs by default: `Env`, `Cmd` and `WorkingDir`. This is what `docker image inspect` calls `Config`.
- **`history`**: one entry per build step. `ADD alpine-minirootfs-3.22.6-aarch64.tar.gz /` made the layer; `CMD ["/bin/sh"]` has **`empty_layer: true`**, a step that changed only the config.

A layer has two hashes. The manifest's digest covers the compressed bytes; the config's diff ID covers the uncompressed tar: "A layer DiffID is the digest over the layer's uncompressed tar archive" (from the spec). Both, computed:

```console runnable
$ cd /home/learner/lab/oci/alpine && M=$(jq -r '.manifests[] | select(.platform.architecture == "arm64") | .digest' blobs/sha256/$(jq -r '.manifests[0].digest' index.json | cut -d: -f2) | cut -d: -f2); L=$(jq -r '.layers[0].digest' blobs/sha256/$M | cut -d: -f2); C=$(jq -r '.config.digest' blobs/sha256/$M | cut -d: -f2); echo "layer digest  sha256:$(sha256sum blobs/sha256/$L | cut -c1-64)"; echo "diff ID       sha256:$(zcat blobs/sha256/$L | sha256sum | cut -c1-64)"; echo "config says   $(jq -r '.rootfs.diff_ids[0]' blobs/sha256/$C)"; head -c 2 blobs/sha256/$L | od -An -tx1; zcat blobs/sha256/$L | tar -t | head -5
layer digest  sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
diff ID       sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
config says   sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
 1f 8b
bin/
bin/arch
bin/ash
bin/base64
bin/bbconfig
```

- **`layer digest`**: `sha256sum` of the blob, the same as its file name and the manifest's `digest`.
- **`diff ID`**: `zcat` first, then `sha256sum`. It equals what the config says.
- **`1f 8b`**: the first two bytes of the blob, the gzip signature.
- **`bin/`**, **`bin/arch`**...: the tar's entries, the files the layer adds.

A registry can recompress a layer, with another compression level or with zstd, and the digest changes. The diff ID does not, and a store uses it to recognize a layer it already has. *Storage drivers and snapshotters* in [[storage]] builds chain IDs from diff IDs.

The same objects, from Docker:

```console runnable
$ docker image inspect -f '{{.Id}} {{json .Descriptor}}' alpine:3.22; docker image inspect --platform linux/arm64 -f '{{.Descriptor.Digest}} {{.Descriptor.Size}}' alpine:3.22
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 {"digest":"sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8","mediaType":"application/vnd.oci.image.index.v1+json","size":9218}
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f 1025
```

The image ID is the digest of the index (`5291449c...`), with its media type and size: `docker image inspect` gives the image's own descriptor. With `--platform linux/arm64` it gives the arm64 manifest's, **`2e1a7aa4...`** of **1025** bytes, the line in the listing above.

```diagram oci-layout
From index.json to the layers. Each step names the next by its digest.
```

```quiz
id: blob-names
question: "In an OCI image layout, how is each file in `blobs/sha256/` named?"
options:
  - text: By the image's name and tag
    why: Names and tags are annotations in index.json.
  - text: By the SHA-256 hash of the file's own contents
    correct: true
  - text: By the order the layer was built in
  - text: By a random ID assigned at pull time
explain: Content addressing. The name is the digest, so any change to the bytes shows up as a different name.
```

```quiz
id: manifest-holds
question: What does an image manifest point to? Choose all that apply.
options:
  - text: One config
    correct: true
  - text: The layers, in order
    correct: true
  - text: The manifests of other platforms
    why: That is the image index, one level up.
  - text: The container's writable layer
    why: A writable layer belongs to a container, never to an image.
explain: A manifest is one platform's image. The image index above it lists one manifest per platform.
```

```quiz
id: diff-id
question: A registry recompresses a layer with a different gzip level. Which hash changes?
options:
  - text: The layer digest in the manifest
    correct: true
  - text: The diff ID in the config
    why: The diff ID is computed over the uncompressed tar, which is the same.
  - text: Both
  - text: Neither
explain: The digest covers the compressed bytes. The diff ID covers what is inside, so it survives recompression.
```

```task
id: platform-manifest
title: Find your platform's manifest
goal: "Save `nginx:alpine` with `docker save` and read the layout. Write the digest of the manifest for this node's platform, in the form `sha256:…`, to `~/lab/oci/manifest-digest`."
hints:
  - "`docker version -f '{{.Server.Os}}/{{.Server.Arch}}'` names the platform."
  - "index.json points to the image index; its `manifests` list has a `platform` on each entry."
setup: |
  mkdir -p /home/learner/lab/oci
  docker pull -q nginx:alpine >/dev/null
checks:
  - name: The file holds the manifest digest for this platform
    run: '[ "$(cat /home/learner/lab/oci/manifest-digest)" = "$(docker image inspect --platform "$(docker version -f "{{.Server.Os}}/{{.Server.Arch}}")" -f "{{.Descriptor.Digest}}" nginx:alpine)" ] && echo match'
    expect: match
solution: |
  mkdir -p /home/learner/lab/oci/nginx && cd /home/learner/lab/oci
  docker save -o nginx.tar nginx:alpine && tar -xf nginx.tar -C nginx
  idx=$(jq -r '.manifests[0].digest' nginx/index.json | cut -d: -f2)
  arch=$(docker version -f '{{.Server.Arch}}')
  jq -r --arg a "$arch" '.manifests[] | select(.platform.os == "linux" and .platform.architecture == $a) | .digest' nginx/blobs/sha256/$idx > manifest-digest
  cd /home/learner/lab
```

```task
id: config-blob
title: Copy the config, byte for byte
goal: "Copy this platform's image config blob for `nginx:alpine` to `~/lab/oci/config.json`, unchanged. Its SHA-256 must be the digest the manifest gives it."
hints:
  - "The manifest's `.config.digest` names the config blob."
  - "`cp`, not `jq . > file`: reformatting changes the bytes, and so the hash."
setup: |
  mkdir -p /home/learner/lab/oci
  docker pull -q nginx:alpine >/dev/null
checks:
  - name: config.json is the config blob, unchanged
    run: 'm=$(docker image inspect --platform "$(docker version -f "{{.Server.Os}}/{{.Server.Arch}}")" -f "{{.Descriptor.Digest}}" nginx:alpine); [ "sha256:$(sha256sum /home/learner/lab/oci/config.json | cut -d" " -f1)" = "$(sudo ctr -n moby content get "$m" | jq -r .config.digest)" ] && echo match'
    expect: match
  - name: It says the image runs nginx
    run: jq -r '.config.Cmd | join(" ")' /home/learner/lab/oci/config.json
    expect: nginx -g daemon off;
solution: |
  cd /home/learner/lab/oci
  [ -d nginx ] || { docker save -o nginx.tar nginx:alpine && mkdir -p nginx && tar -xf nginx.tar -C nginx; }
  m=$(docker image inspect --platform "$(docker version -f '{{.Server.Os}}/{{.Server.Arch}}')" -f '{{.Descriptor.Digest}}' nginx:alpine | cut -d: -f2)
  cp nginx/blobs/sha256/$(jq -r '.config.digest' nginx/blobs/sha256/$m | cut -d: -f2) config.json
  cd /home/learner/lab
```

## From image config to runtime config

The image spec has a page on turning an image config into a runtime `config.json`, *Conversion to OCI Runtime Configuration*. Its rules, in three groups:

| Image field | Runtime field | Rule |
| --- | --- | --- |
| `Config.WorkingDir` | `process.cwd` | copied verbatim (MUST) |
| `Config.Env` | `process.env` | copied verbatim (MUST); a converter MAY add variables |
| `Config.Entrypoint`, `Config.Cmd` | `process.args` | Entrypoint, then Cmd appended (MUST) |
| `Config.User` | `process.user` | numeric values copied; names looked up in `/etc/passwd` and `/etc/group` (SHOULD) |
| `os`, `architecture`, `created`, `Config.Labels`, `Config.StopSignal`... | `annotations` | each set as an `org.opencontainers.image.*` annotation (MUST) |
| `Config.ExposedPorts` | `annotations` | `org.opencontainers.image.exposedPorts` (optional) |
| `Config.Volumes` | `mounts` | a mount at each path (optional) |

An image that uses each of these fields:

```console runnable
$ cat /home/learner/lab/oci/conv/Dockerfile
FROM alpine:3.22
ENV GREETING=hello
WORKDIR /srv
USER guest
ENTRYPOINT ["sleep"]
CMD ["3000"]
STOPSIGNAL SIGINT
LABEL team=lab
EXPOSE 8080
VOLUME /data
```

Its config, as `docker image inspect` reads it:

```console runnable
$ docker image inspect conv | jq -c '.[0] | {Os, Architecture, Variant, Created: (.Created != null)}, (.Config | {User, Env, WorkingDir, Entrypoint, Cmd, StopSignal, Labels, ExposedPorts, Volumes})'
{"Os":"linux","Architecture":"arm64","Variant":null,"Created":true}
{"User":"guest","Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","GREETING=hello"],"WorkingDir":"/srv","Entrypoint":["sleep"],"Cmd":["3000"],"StopSignal":"SIGINT","Labels":{"team":"lab"},"ExposedPorts":{"8080/tcp":{}},"Volumes":{"/data":{}}}
```

A container from it, and the `process` section of its `config.json`. A helper, `cfg`, prints the path of a container's `config.json`. The file is root's (`/run/docker` is mode 0700), so `jq` reads it under `sudo`:

```bash
#!/bin/sh
echo /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' "$1")/config.json
```

```console runnable
$ docker run -d --name conv conv | cut -c1-12; sudo jq -c '.process | {user, args, cwd, env}' $(cfg conv)
c8d13d3530f9
{"user":{"uid":405,"gid":100,"additionalGids":[100]},"args":["sleep","3000"],"cwd":"/srv","env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","HOSTNAME=c8d13d3530f9","GREETING=hello"]}
```

- **`"args":["sleep","3000"]`**: `Entrypoint` `["sleep"]` with `Cmd` `["3000"]` appended, as the spec requires.
- **`"cwd":"/srv"`**: `WorkingDir`, verbatim.
- **`"env"`**: the image's `PATH` and `GREETING=hello`, verbatim, plus **`HOSTNAME=c8d13d3530f9`**, which Docker adds. The spec allows it: "The converter MAY add additional entries to `process.env` but it SHOULD NOT add entries that have variable names present in `Config.Env`" (from the spec).
- **`"user":{"uid":405,"gid":100,"additionalGids":[100]}`**: `guest` resolved through the container's own files:

```console runnable
$ docker exec conv grep -E '^guest:|:100:' /etc/passwd /etc/group; docker exec conv id
/etc/passwd:guest:x:405:100:guest:/dev/null:/sbin/nologin
/etc/group:users:x:100:games
uid=405(guest) gid=100(users) groups=100(users)
```

`guest` is UID 405 with primary group 100, `users`. Docker read these from the image's `/etc/passwd` and `/etc/group`, not the node's. A name that is not there:

```console runnable
$ docker run --rm -u nobody2 conv; echo "exit $?"
docker: Error response from daemon: unable to find user nobody2: no matching entries in passwd file

Run 'docker run --help' for more information
exit 125
```

**`unable to find user nobody2: no matching entries in passwd file`**, exit code 125. The spec requires the failure: "If `Config.User` does not correspond to a user in the container's context, the converter MUST return an error" (from the spec).

The annotations, and the mount for `VOLUME /data`:

```console runnable
$ sudo jq -c '.annotations' $(cfg conv); sudo jq -r '.mounts[] | select(.destination == "/data") | "\(.destination)  \(.type)  \(.source)  \(.options | join(","))"' $(cfg conv) | sed -E 's/[0-9a-f]{64}/<volume>/g'
null
/data  bind  /var/lib/docker/volumes/<volume>/_data  rbind
```

- **`null`**: no annotations. Docker does not set `org.opencontainers.image.os`, `.architecture`, `.created`, the labels or the stop signal, though the conversion page says each "MUST be set".
- **`/data bind /var/lib/docker/volumes/<volume>/_data rbind`**: `VOLUME` became an anonymous volume, bind-mounted at `/data`. The spec's optional rule: "Implementations SHOULD provide mounts for these locations such that application data is not written to the container's root filesystem" (from the spec).

Docker keeps the stop signal, the labels and the exposed ports in its own container record instead:

```console runnable
$ docker inspect -f '{{.Config.StopSignal}} {{json .Config.Labels}} {{json .Config.ExposedPorts}}' conv
SIGINT {"team":"lab"} {"8080/tcp":{}}
```

`SIGINT`, the label and the port live in `docker inspect`. dockerd itself sends the stop signal on `docker stop`; runc never needs it.

What you pass to `docker run` counts as an input the converter may apply: "Externally provided inputs are considered to be a modification of the `application/vnd.oci.image.config.v1+json` used as a source" (from the spec). `-u`, `-e` and `--entrypoint`:

```console runnable
$ docker run -d --name conv2 -u 1000 -e GREETING=bye --entrypoint sh conv -c 'sleep 3000' | cut -c1-12; sudo jq -c '.process | {user, args, cwd, env}' $(cfg conv2)
15d8878f4f1d
{"user":{"uid":1000,"gid":0,"additionalGids":[0]},"args":["sh","-c","sleep 3000"],"cwd":"/srv","env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","HOSTNAME=15d8878f4f1d","GREETING=bye"]}
```

- **`"uid":1000,"gid":0`**: a UID with no name in the image's `/etc/passwd` is used as is, and the group defaults to 0.
- **`"args":["sh","-c","sleep 3000"]`**: `--entrypoint sh` replaced the entrypoint and dropped the image's `Cmd`; the arguments after the image name became the new `Cmd`.
- **`GREETING=bye`**: `-e` replaced the image's value, in its place in the list.
- **`"cwd":"/srv"`**: still the image's.

A user with an explicit group:

```console runnable
$ docker run -d --name conv3 -u guest:wheel conv | cut -c1-12; sudo jq -c '.process.user' $(cfg conv3); docker exec conv3 id
e12925cb7dc7
{"uid":405,"gid":10,"additionalGids":[10]}
uid=405(guest) gid=10(wheel) groups=10(wheel)
```

**`"gid":10`**, `wheel`, and `additionalGids` holds only that group: `guest` is not a member of any other.

## The bundle Docker writes

containerd's shim keeps one bundle per running container. For a container `plain` running `alpine:3.22 sleep 3000`, the bundle path was saved in `~/lab/oci/b`:

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo ls -l $B | sed -E 's/[0-9a-f]{64}/<id>/g'
total 40
-rw-r--r-- 1 root root  134 Oct  5 16:48 bootstrap.json
-rw-rw-rw- 1 root root 9939 Oct  5 16:48 config.json
-rw-rw-rw- 1 root root    5 Oct  5 16:48 init.pid
prwx------ 1 root root    0 Oct  5 16:48 log
-rw-r--r-- 1 root root    0 Oct  5 16:48 log.json
-rw------- 1 root root   60 Oct  5 16:48 options.json
drwx--x--x 2 root root 4096 Oct  5 16:48 rootfs
-rw------- 1 root root    4 Oct  5 16:48 runtime
lrwxrwxrwx 1 root root   17 Oct  5 16:48 s -> /run/containerd/s
-rw------- 1 root root   32 Oct  5 16:48 shim-binary-path
lrwxrwxrwx 1 root root  133 Oct  5 16:48 work -> /var/lib/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>
```

The runtime spec needs only `config.json` and a root filesystem. The rest belongs to containerd and its shim:

```console runnable
$ B=$(cat /home/learner/lab/oci/b); for f in init.pid options.json runtime shim-binary-path; do echo "$f: $(sudo cat $B/$f)"; done; echo "log.json: $(sudo cat $B/log.json | wc -c) bytes"; sudo ls -A $B/rootfs | wc -l
init.pid: 12096
options.json: {"binary_name":"runc","root":"/var/run/docker/runtime-runc"}
runtime: runc
shim-binary-path: /usr/bin/containerd-shim-runc-v2
log.json: 0 bytes
0
```

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo readlink $B/work | sed -E 's/[0-9a-f]{64}/<id>/g'; sudo ls -l $B/log | cut -c1-10
/var/lib/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>
prwx------
```

- **`config.json`**: what runc was told, 9939 bytes, read below.
- **`rootfs`**: an empty folder, **0** entries. Docker mounted the real root filesystem elsewhere and gives that path in `config.json`'s `root.path`; the spec allows a `root.path` anywhere.
- **`init.pid`**: **12096**, the container's first process as the node sees it.
- **`options.json`**: **`"binary_name":"runc"`** and **`"root":"/var/run/docker/runtime-runc"`**: which runtime binary the shim runs, and the state folder it passes as `--root`. The shim adds the namespace, `moby`, which gives `/run/docker/runtime-runc/moby`.
- **`runtime`**: **`runc`**. **`shim-binary-path`**: **`/usr/bin/containerd-shim-runc-v2`**, the binary containerd started for this bundle.
- **`bootstrap.json`**: the shim's socket address, read in *The Engine's moving parts*. **`s`** links to `/run/containerd/s`, the folder of shim sockets.
- **`log`**: **`prwx------`**, a named pipe for the shim's own log. **`log.json`**: **0 bytes**, the log runc writes as JSON, empty while nothing went wrong.
- **`work`**: a link to the task's folder under containerd's `root`, `/var/lib/docker/containerd/daemon`, on disk rather than in `/run`.

## config.json, field by field

The runtime spec defines every field of `config.json` (*Configuration* and *Linux Container Configuration*). Docker's, for `plain`:

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c 'keys' $B/config.json; sudo jq -r .ociVersion $B/config.json; sudo cat $B/config.json | wc -c
["hostname","linux","mounts","ociVersion","process","root"]
1.3.0
9939
```

Six top-level fields: `ociVersion`, `process`, `root`, `hostname`, `mounts` and `linux`. **`1.3.0`** is the version of the runtime spec Docker wrote it for, the same that `runc state` reports.

### process

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq '.process | del(.capabilities)' $B/config.json
{
  "user": {
    "uid": 0,
    "gid": 0,
    "additionalGids": [
      0,
      0,
      1,
      2,
      3,
      4,
      6,
      10,
      11,
      20,
      26,
      27
    ]
  },
  "args": [
    "sleep",
    "3000"
  ],
  "env": [
    "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
    "HOSTNAME=1c5be3d0478f"
  ],
  "cwd": "/",
  "oomScoreAdj": 0
}
```

- **`user`**: **`uid` 0**, **`gid` 0**: the image sets no `USER`, so Docker uses root. **`additionalGids`** are root's groups in the image's `/etc/group`, the primary group 0 first.
- **`args`**: `sleep 3000`. The image's `Cmd` was `["/bin/sh"]`; the arguments after the image name replaced it.
- **`env`**: the image's `PATH`, plus `HOSTNAME`, the container's short ID.
- **`cwd`**: `/`, the image's `WorkingDir`.
- **`oomScoreAdj`**: 0, how likely the kernel is to kill this process first when memory runs out. `--oom-score-adj` sets it.

The image's own config, and `id` in the same image:

```console runnable
$ docker image inspect -f '{{json .Config.Cmd}} {{json .Config.Env}} {{json .Config.WorkingDir}} {{json .Config.User}}' alpine:3.22
["/bin/sh"] ["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"] "/" ""
```

```console runnable
$ docker run --rm alpine:3.22 id; docker info --format '{{json .SecurityOptions}}'; ls /sys/kernel/security/ 2>&1 | head -3; cat /sys/module/apparmor/parameters/enabled 2>&1
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
["name=seccomp,profile=builtin","name=cgroupns"]
integrity
lsm
cat: /sys/module/apparmor/parameters/enabled: No such file or directory
```

**`["/bin/sh"]`**, the `PATH` and **`"/"`** are the image's `Cmd`, `Env` and `WorkingDir`; its `User` is **`""`**, none. `id` names the groups: **`0(root)`** twice, then `bin`, `daemon`, `sys`, `adm`, `disk`, `wheel`, `floppy`, `dialout`, `tape` and `video`, the GIDs in `additionalGids`. The rest of that output is read under *From flags to fields*.

Capabilities, as counts and then the list:

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '.process.capabilities | map_values(length)' $B/config.json; sudo jq -r '.process.capabilities.bounding | join(" ")' $B/config.json
{"bounding":14,"effective":14,"permitted":14}
CAP_CHOWN CAP_DAC_OVERRIDE CAP_FSETID CAP_FOWNER CAP_MKNOD CAP_NET_RAW CAP_SETGID CAP_SETUID CAP_SETFCAP CAP_SETPCAP CAP_NET_BIND_SERVICE CAP_SYS_CHROOT CAP_KILL CAP_AUDIT_WRITE
```

- **`bounding`**, **`effective`**, **`permitted`**: 14 each. The bounding set is the most the process can ever get; effective is what the kernel checks; permitted is what it may turn on. **`inheritable`** and **`ambient`** are absent: Docker leaves those two sets empty. [[security]] goes through *Capabilities and privileges*.
- **`CAP_CHOWN`** ... **`CAP_AUDIT_WRITE`**: Docker's default list. `CAP_NET_BIND_SERVICE` is there, `CAP_SYS_ADMIN` and `CAP_NET_ADMIN` are not.

### root, hostname, annotations

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '{root, hostname, domainname, annotations}' $B/config.json | sed -E 's/[0-9a-f]{64}/<id>/g'
{"root":{"path":"/var/lib/docker/rootfs/overlayfs/<id>"},"hostname":"1c5be3d0478f","domainname":null,"annotations":null}
```

- **`root.path`**: `/var/lib/docker/rootfs/overlayfs/<id>`, the mounted image layers plus the writable layer ([[storage]]). No **`readonly`**: the root filesystem is writable.
- **`hostname`**: the short container ID, set in the new UTS namespace.
- **`domainname`**, **`annotations`**: not set.

### mounts

One line per mount: destination, type, source, options.

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -r '.mounts[] | "\(.destination)  \(.type)  \(.source)  \(.options | join(","))"' $B/config.json | sed -E 's/[0-9a-f]{64}/<id>/g'
/proc  proc  proc  nosuid,noexec,nodev
/dev  tmpfs  tmpfs  nosuid,strictatime,mode=755,size=65536k
/dev/pts  devpts  devpts  nosuid,noexec,newinstance,ptmxmode=0666,mode=0620,gid=5
/sys  sysfs  sysfs  nosuid,noexec,nodev,ro
/sys/fs/cgroup  cgroup  cgroup  ro,nosuid,noexec,nodev
/dev/mqueue  mqueue  mqueue  nosuid,noexec,nodev
/dev/shm  tmpfs  shm  nosuid,noexec,nodev,mode=1777,size=67108864
/etc/hostname  bind  /var/lib/docker/containers/<id>/hostname  rbind,rprivate
/etc/hosts  bind  /var/lib/docker/containers/<id>/hosts  rbind,rprivate
/etc/resolv.conf  bind  /var/lib/docker/containers/<id>/resolv.conf  rbind,rprivate
```

- **`/proc`**: a fresh `proc` for the new PID namespace, `nosuid,noexec,nodev`.
- **`/dev`**: a `tmpfs` of 64 MiB (`size=65536k`), `mode=755`. runc fills it with the device nodes the container may use.
- **`/dev/pts`**: a new `devpts` instance (`newinstance`), so the container's terminals are its own.
- **`/sys`**: `sysfs`, **`ro`**. **`/sys/fs/cgroup`**: the container's cgroup, also **`ro`**.
- **`/dev/mqueue`**: POSIX message queues, for the IPC namespace.
- **`/dev/shm`**: shared memory, `mode=1777`, **`size=67108864`**: 64 MiB, the default for `--shm-size`.
- **`/etc/hostname`**, **`/etc/hosts`**, **`/etc/resolv.conf`**: **`bind`** mounts of files Docker writes in `/var/lib/docker/containers/<id>/`. This is how Docker's DNS settings reach the container ([[networking]]).

### hooks and linux

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '.hooks' $B/config.json; sudo jq -c '.linux | keys' $B/config.json
null
["cgroupsPath","maskedPaths","namespaces","readonlyPaths","resources","seccomp","sysctl"]
```

**`null`**: Docker uses no hooks. The `linux` section has seven fields.

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '.linux | {cgroupsPath, namespaces}' $B/config.json | sed -E 's/[0-9a-f]{64}/<id>/g'
{"cgroupsPath":"/docker/<id>","namespaces":[{"type":"mount"},{"type":"network"},{"type":"time"},{"type":"uts"},{"type":"pid"},{"type":"ipc"},{"type":"cgroup"}]}
```

- **`cgroupsPath`**: `/docker/<id>`, the container's cgroup under `/sys/fs/cgroup` (*Cgroups by hand*).
- **`namespaces`**: seven types, none with a `path`: runc creates each one new. `mount`, `network`, `time`, `uts`, `pid` and `ipc` are Docker's defaults; `cgroup` is added when the container's cgroup namespace mode is `private`, the default on cgroup v2: `if c.HostConfig.CgroupnsMode.IsPrivate() { setNamespace(s, specs.LinuxNamespace{Type: specs.CgroupNamespace}) }` (from the source, `daemon/oci_linux.go`). There is no `user` namespace unless the daemon remaps users ([[engine-hardening]]).

How does the container get its network, with a new empty network namespace and no hook? dockerd uses the spec's split between `create` and `start`. After containerd's task is created, and before it starts, dockerd connects the network to the waiting process (from the source, `daemon/start_linux.go`):

```go
	if ctr.Config.NetworkDisabled {
		return nil
	}
	nspath, ok := oci.NamespacePath(spec, specs.NetworkNamespace)
	if ok && nspath == "" { // the runtime has been instructed to create a new network namespace for tsk.
		sb, err := daemon.netController.GetSandbox(ctr.ID)
		if err != nil {
			return errdefs.System(err)
		}
		if err := sb.SetKey(ctx, fmt.Sprintf("/proc/%d/ns/net", tsk.Pid())); err != nil {
			return errdefs.System(err)
		}
	}
	if err := daemon.runInNetNS(func() error {
		return daemon.allocateNetwork(ctx, cfg, ctr)
	}); err != nil {
		return fmt.Errorf("%s: %w", errSetupNetworking, err)
	}
	return nil
```

- **`nspath == ""`**: the spec gave no path, so runc made a new network namespace.
- **`sb.SetKey(ctx, fmt.Sprintf("/proc/%d/ns/net", tsk.Pid()))`**: the network sandbox takes that namespace, through the created process's PID.
- **`daemon.allocateNetwork`**: the interfaces, addresses and routes go in. Only then does `containerStart` call `tsk.Start`.

### resources

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '.linux.resources | keys' $B/config.json; sudo jq -c '.linux.resources.devices[]' $B/config.json
["blockIO","devices"]
{"allow":false,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":5,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":3,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":9,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":8,"access":"rwm"}
{"allow":true,"type":"c","major":5,"minor":0,"access":"rwm"}
{"allow":true,"type":"c","major":5,"minor":1,"access":"rwm"}
{"allow":false,"type":"c","major":10,"minor":229,"access":"rwm"}
{"allow":false,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":5,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":3,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":9,"access":"rwm"}
{"allow":true,"type":"c","major":1,"minor":8,"access":"rwm"}
{"allow":true,"type":"c","major":5,"minor":0,"access":"rwm"}
{"allow":true,"type":"c","major":5,"minor":1,"access":"rwm"}
{"allow":false,"type":"c","major":10,"minor":229,"access":"rwm"}
```

`resources` has only **`blockIO`** (empty) and **`devices`**: the container has no limits. The device list is the cgroup's device filter, read in order:

- **`{"allow":false,"access":"rwm"}`**: deny every device, for read, write and `mknod`.
- **`"major":1,"minor":5`**, **`1:3`**, **`1:9`**, **`1:8`**: allow `/dev/zero`, `/dev/null`, `/dev/urandom` and `/dev/random`.
- **`5:0`**, **`5:1`**: `/dev/tty` and `/dev/console`.
- **`{"allow":false,..."major":10,"minor":229}`**: `/dev/fuse`, denied again.

The list appears **twice**, the same eight rules. The source shows why (from the source, `daemon/oci_linux.go`):

```go
		// Build lists of devices allowed and created within the container.
		var devs []specs.LinuxDevice
		devPermissions := s.Linux.Resources.Devices
```

```go
		s.Linux.Devices = append(s.Linux.Devices, devs...)
		s.Linux.Resources.Devices = append(s.Linux.Resources.Devices, devPermissions...)
```

`devPermissions` starts as the default rules already in the spec, gets the rules for `--device` added, and is then appended to the same list. The filter's result is the same; only the file is longer. The runtime adds the devices every container gets on its own: "In addition to any devices configured with this setting, the runtime MUST also supply" `/dev/null`, `/dev/zero`, `/dev/full`, `/dev/random`, `/dev/urandom`, `/dev/tty`, `/dev/console` and `/dev/ptmx` (from the spec).

### sysctl, masked and read-only paths

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '.linux | {sysctl, maskedPaths, readonlyPaths}' $B/config.json
{"sysctl":{"net.ipv4.ip_unprivileged_port_start":"0","net.ipv4.ping_group_range":"0 2147483647"},"maskedPaths":["/proc/acpi","/proc/asound","/proc/interrupts","/proc/kcore","/proc/keys","/proc/latency_stats","/proc/sched_debug","/proc/scsi","/proc/timer_list","/proc/timer_stats","/sys/devices/virtual/powercap","/sys/firmware"],"readonlyPaths":["/proc/bus","/proc/fs","/proc/irq","/proc/sys","/proc/sysrq-trigger"]}
```

- **`sysctl`**: two settings for the container's own network namespace. `net.ipv4.ip_unprivileged_port_start` `0` lets any user bind ports below 1024; `net.ipv4.ping_group_range` lets any group send ping without `CAP_NET_RAW`. Docker sets them only when it creates a network namespace (from the source, `daemon/oci_linux.go`):

```go
		// you want to restore the original behaviour.
		// We do not set network sysctls if network namespace is host, or if we are
		// joining an existing namespace, only if we create a new net namespace.
		if c.HostConfig.NetworkMode.IsPrivate() {
			// We cannot set up ping socket support in a user namespace
			userNS := daemonCfg.RemappedRoot != "" && c.HostConfig.UsernsMode.IsPrivate()
			if !userNS && !userns.RunningInUserNS() && sysctlExists("net.ipv4.ping_group_range") {
				// allow unprivileged ICMP echo sockets without CAP_NET_RAW
				s.Linux.Sysctl["net.ipv4.ping_group_range"] = "0 2147483647"
			}
			// allow opening any port less than 1024 without CAP_NET_BIND_SERVICE
			if sysctlExists("net.ipv4.ip_unprivileged_port_start") {
				s.Linux.Sysctl["net.ipv4.ip_unprivileged_port_start"] = "0"
```

- **`maskedPaths`**: twelve paths made unreadable. runc mounts an empty file or folder over each, so `/proc/kcore` (the kernel's memory) or `/proc/keys` show nothing.
- **`readonlyPaths`**: five paths bind-mounted read-only, such as `/proc/sys` and `/proc/sysrq-trigger`.

### seccomp

```console runnable
$ B=$(cat /home/learner/lab/oci/b); sudo jq -c '.linux.seccomp | {defaultAction, defaultErrnoRet, architectures, rules: (.syscalls | length)}' $B/config.json; sudo jq -c '.linux.seccomp.syscalls[0] | {names: (.names | length), action}' $B/config.json; sudo jq -c '.linux.seccomp.syscalls[] | select(.names | index("clone")) | {names, action, args}' $B/config.json
{"defaultAction":"SCMP_ACT_ERRNO","defaultErrnoRet":1,"architectures":["SCMP_ARCH_AARCH64","SCMP_ARCH_ARM"],"rules":14}
{"names":361,"action":"SCMP_ACT_ALLOW"}
{"names":["clone"],"action":"SCMP_ACT_ALLOW","args":[{"index":0,"value":2114060288,"op":"SCMP_CMP_MASKED_EQ"}]}
```

- **`defaultAction`** **`SCMP_ACT_ERRNO`** with **`defaultErrnoRet` 1**: a system call that no rule allows fails with error 1, `EPERM`.
- **`architectures`**: **`SCMP_ARCH_AARCH64`** and **`SCMP_ARCH_ARM`**: the node's architecture and the 32-bit one it can also run. Docker's profile maps each architecture to its sub-architectures: on an amd64 host the list is `SCMP_ARCH_X86_64`, `SCMP_ARCH_X86` and `SCMP_ARCH_X32` (from the profile, `moby/profiles` `seccomp/default.json`).
- **`rules` 14**: the first allows **361** system calls by name.
- **`clone`** with **`SCMP_CMP_MASKED_EQ`** and **`2114060288`**: `clone` is allowed only when its flags, masked with `0x7E020000`, are 0. That mask is every `CLONE_NEW*` flag, so the container can start threads and processes but not new namespaces. [[security]] reads the profile in *Seccomp and security profiles*.

## From flags to fields

Every `docker run` flag ends up in one of these fields. Process flags first:

```console runnable
$ docker run -d --name flags --read-only -u 1000:1000 -w /tmp -e GREETING=hi --cap-drop ALL --cap-add NET_BIND_SERVICE --security-opt no-new-privileges --ulimit nofile=512:1024 --oom-score-adj 100 --init --annotation org.example.team=lab alpine:3.22 sleep 3000 | cut -c1-12
a49e3f384ac8
```

```console runnable
$ sudo jq '.process | del(.env)' $(cfg flags)
{
  "user": {
    "uid": 1000,
    "gid": 1000,
    "additionalGids": [
      1000
    ]
  },
  "args": [
    "/sbin/docker-init",
    "--",
    "sleep",
    "3000"
  ],
  "cwd": "/tmp",
  "capabilities": {
    "bounding": [
      "CAP_NET_BIND_SERVICE"
    ],
    "effective": [
      "CAP_NET_BIND_SERVICE"
    ],
    "permitted": [
      "CAP_NET_BIND_SERVICE"
    ]
  },
  "rlimits": [
    {
      "type": "RLIMIT_NOFILE",
      "hard": 1024,
      "soft": 512
    }
  ],
  "noNewPrivileges": true,
  "oomScoreAdj": 100
}
```

- **`-u 1000:1000`** is **`"uid":1000,"gid":1000`** with **`additionalGids` `[1000]`**.
- **`--init`** put **`/sbin/docker-init`** **`--`** in front of the arguments.
- **`-w /tmp`** is **`cwd`**.
- **`--cap-drop ALL --cap-add NET_BIND_SERVICE`** left one capability in each set.
- **`--ulimit nofile=512:1024`** is an `rlimits` entry, **`soft` 512** and **`hard` 1024**.
- **`--security-opt no-new-privileges`** is **`noNewPrivileges: true`**: a setuid program cannot gain privileges.
- **`--oom-score-adj 100`** is **`oomScoreAdj`**.

```console runnable
$ sudo jq -c '{root, annotations}' $(cfg flags) | sed -E 's/[0-9a-f]{64}/<id>/g'; sudo jq -c '.process.env' $(cfg flags)
{"root":{"path":"/var/lib/docker/rootfs/overlayfs/<id>","readonly":true},"annotations":{"org.example.team":"lab"}}
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","HOSTNAME=a49e3f384ac8","GREETING=hi"]
```

**`--read-only`** is **`"readonly":true`** on `root`. **`--annotation org.example.team=lab`** is the one way to put something in `annotations`. **`-e GREETING=hi`** comes after `HOSTNAME`.

```console runnable
$ sudo jq -r '.mounts[] | select(.destination | test("init|shm")) | "\(.destination)  \(.type)  \(.source)  \(.options | join(","))"' $(cfg flags)
/dev/shm  tmpfs  shm  nosuid,noexec,nodev,mode=1777,size=67108864
/sbin/docker-init  bind  /usr/libexec/docker/docker-init  bind,ro
```

`--init` also added a mount: **`/usr/libexec/docker/docker-init`** from the node, bound read-only at **`/sbin/docker-init`**, so it works in any image.

Resource flags:

```console runnable
$ docker run -d --name limits --memory 64m --memory-reservation 32m --cpus 0.5 --cpu-shares 512 --pids-limit 50 --shm-size 16m --tmpfs /run:size=8m --sysctl net.ipv4.tcp_syncookies=0 alpine:3.22 sleep 3000 | cut -c1-12
cec5268eba03
```

```console runnable
$ sudo jq -c '.linux.resources | del(.devices)' $(cfg limits); sudo jq -c '.linux.sysctl' $(cfg limits)
{"memory":{"limit":67108864,"reservation":33554432,"swap":134217728},"cpu":{"shares":512,"quota":50000,"period":100000},"pids":{"limit":50},"blockIO":{}}
{"net.ipv4.ip_unprivileged_port_start":"0","net.ipv4.ping_group_range":"0 2147483647","net.ipv4.tcp_syncookies":"0"}
```

- **`--memory 64m`**: **`limit` 67108864**. **`swap` 134217728**: memory plus swap, twice the limit when `--memory-swap` is not given.
- **`--memory-reservation 32m`**: **`reservation` 33554432**, a soft limit.
- **`--cpus 0.5`**: **`quota` 50000** of **`period` 100000** microseconds. **`--cpu-shares 512`**: **`shares`**.
- **`--pids-limit 50`**: **`pids.limit`**.
- **`--sysctl net.ipv4.tcp_syncookies=0`**: added to the two defaults.

```console runnable
$ sudo jq -r '.mounts[] | select(.destination == "/run" or .destination == "/dev/shm") | "\(.destination)  \(.type)  \(.options | join(","))"' $(cfg limits)
/dev/shm  tmpfs  nosuid,noexec,nodev,mode=1777,size=16777216
/run  tmpfs  noexec,nosuid,nodev,rprivate,size=8m
```

**`--shm-size 16m`** changed `/dev/shm` to `size=16777216`. **`--tmpfs /run:size=8m`** is a new `tmpfs` mount, with `noexec,nosuid,nodev` added by default.

Namespace flags change the `namespaces` list:

```console runnable
$ docker run -d --name hostnet --network host --pid host --ipc host --uts host alpine:3.22 sleep 3000 >/dev/null; docker run -d --name nonet --network none alpine:3.22 sleep 3000 >/dev/null; docker run -d --name joined --network container:nonet --pid container:nonet alpine:3.22 sleep 3000 >/dev/null; for c in hostnet nonet joined; do echo "$c: $(sudo jq -c '[.linux.namespaces[] | if .path then "\(.type)=\(.path)" else .type end]' $(cfg $c))"; done
hostnet: ["mount","time","cgroup"]
nonet: ["mount","network","time","uts","pid","ipc","cgroup"]
joined: ["mount","network=/proc/13563/ns/net","time","uts","pid=/proc/13563/ns/pid","ipc","cgroup"]
```

```console runnable
$ docker inspect -f '{{.State.Pid}}' nonet
13563
```

- **`hostnet`**: `--network host`, `--pid host`, `--ipc host` and `--uts host` removed those four types. A type that is missing means "stay in the runtime's namespace". **`time`**, **`mount`** and **`cgroup`** are still new.
- **`nonet`**: `--network none` still has a **`network`** namespace, new and empty but for `lo`.
- **`joined`**: `--network container:nonet` and `--pid container:nonet` are entries with a **`path`**: **`/proc/13563/ns/net`** and **`/proc/13563/ns/pid`**, where **13563** is `nonet`'s main process. runc joins the namespace at that path instead of making one. The spec: "The runtime MUST place the container process in the namespace associated with that `path`", and only "If `path` is not specified, the runtime MUST create a new container namespace of type `type`" (from the spec).

`--privileged`, against the container with flags:

```console runnable
$ docker run -d --name priv --privileged alpine:3.22 sleep 3000 >/dev/null; for c in flags priv; do echo "$c: $(sudo jq -c '{caps: (.process.capabilities.bounding | length), devices: (.linux.devices // [] | length), rules: (.linux.resources.devices | length), last: .linux.resources.devices[-1], masked: (.linux.maskedPaths // [] | length), readonly: (.linux.readonlyPaths // [] | length), seccomp: (.linux.seccomp != null), apparmor: .process.apparmorProfile}' $(cfg $c))"; done
flags: {"caps":1,"devices":0,"rules":16,"last":{"allow":false,"type":"c","major":10,"minor":229,"access":"rwm"},"masked":12,"readonly":5,"seccomp":true,"apparmor":null}
priv: {"caps":41,"devices":159,"rules":9,"last":{"allow":true,"access":"rwm"},"masked":0,"readonly":0,"seccomp":false,"apparmor":null}
```

| Field | `flags` | `priv` |
| --- | --- | --- |
| capabilities in the bounding set | 1 | **41**, all of them |
| `linux.devices`, device nodes created | 0 | **159**, every device on the node |
| device rules | 16, ending in a deny | **9**, ending in **`{"allow":true,"access":"rwm"}`** |
| `maskedPaths`, `readonlyPaths` | 12, 5 | **0**, **0** |
| `seccomp` | yes | **none** |

`apparmor` is `null` for both. The node's kernel has no AppArmor, and `docker info` lists only seccomp and cgroupns among its security options (the second line of the `id` capture above):

  - **`["name=seccomp,profile=builtin","name=cgroupns"]`**: no `name=apparmor`.
  - **`/sys/kernel/security/`** has `integrity` and `lsm` but no `apparmor`, and **`/sys/module/apparmor`** does not exist.

Where AppArmor is supported, Docker sets the profile `docker-default`, and `unconfined` for a privileged container (from the source, `daemon/oci_linux.go`):

```go
		if appArmorSupported() {
			var appArmorProfile string
			if c.AppArmorProfile != "" {
				appArmorProfile = c.AppArmorProfile
			} else if c.HostConfig.Privileged {
				appArmorProfile = unconfinedAppArmorProfile
			} else {
				appArmorProfile = defaultAppArmorProfile
			}
```

A privileged container keeps its namespaces, and nothing else separates it from the node ([[security]]).

`-it`:

```console runnable
$ docker run -d --name tty -it alpine:3.22 >/dev/null; sudo jq -c '.process | {terminal, consoleSize, args}' $(cfg tty)
{"terminal":true,"consoleSize":null,"args":["/bin/sh"]}
```

**`"terminal":true`**: runc creates a pseudo-terminal. **`consoleSize`** is `null`: the CLI sends the size afterwards, as a resize.

```quiz
id: bundle-parts
question: What does an OCI runtime bundle contain?
options:
  - text: A config.json and a root filesystem
    correct: true
  - text: An image index and its manifests
    why: Those belong to the image spec. The runtime never sees them.
  - text: A Dockerfile and a build context
  - text: A compressed layer per image layer
    why: The layers are unpacked and mounted as one root filesystem first.
explain: The runtime spec needs only those two things. Docker's bundle folder has more files, but those belong to containerd's shim, and its root filesystem is mounted elsewhere and named in root.path.
```

```quiz
id: joined-namespace
question: "`docker run --network container:web ...` — what does the new container's config.json say about the network namespace?"
options:
  - text: "A network entry with a path, /proc/<web's PID>/ns/net"
    correct: true
  - text: No network entry at all
    why: That is --network host. A missing type means staying in the runtime's namespace.
  - text: A network entry with no path
    why: That makes a new namespace, as for the default bridge or --network none.
explain: A path tells runc to join that namespace instead of creating one.
```

```task
id: runtime-config
title: Keep a copy of what runc was told
goal: "Run a container **limited** from `alpine:3.22` running `sleep 3000`, with a 64 MiB memory limit, a limit of 100 processes and the hostname `oci-lab`. Copy its bundle's `config.json` to `~/lab/oci/runtime.json`."
hints:
  - "`--memory 64m --pids-limit 100 --hostname oci-lab`"
  - "The bundle is `/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<full container id>`. It is root's: read it with `sudo`."
setup: |
  mkdir -p /home/learner/lab/oci
  docker rm -f limited >/dev/null 2>&1
checks:
  - name: limited runs with those limits and that hostname
    run: docker inspect -f '{{.State.Running}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{.Config.Hostname}}' limited
    expect: true 67108864 100 oci-lab
  - name: runtime.json is the config.json from limited's bundle
    run: sudo cmp -s /home/learner/lab/oci/runtime.json /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' limited)/config.json && echo same
    expect: same
  - name: It holds the limits
    run: jq -c '[.linux.resources.memory.limit, .linux.resources.pids.limit, .hostname]' /home/learner/lab/oci/runtime.json
    expect: '[67108864,100,"oci-lab"]'
solution: |
  docker run -d --name limited --memory 64m --pids-limit 100 --hostname oci-lab alpine:3.22 sleep 3000
  sudo cat /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' limited)/config.json > /home/learner/lab/oci/runtime.json
```

```task
id: join-namespace
title: Share a network namespace
goal: "Container **base** is running. Start a container **side** from `alpine:3.22`, running `sleep 3000`, that joins base's network namespace. Its `config.json` must name base's namespace by path."
hints:
  - "`--network container:base`"
  - "The path is `/proc/<base's PID>/ns/net`."
setup: |
  docker rm -f side base >/dev/null 2>&1
  docker run -d --name base alpine:3.22 sleep 3000 >/dev/null
checks:
  - name: side's config.json joins base's network namespace
    run: 'sudo jq -r ''.linux.namespaces[] | select(.type == "network") | .path'' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f "{{.Id}}" side)/config.json | sed "s|/proc/$(docker inspect -f "{{.State.Pid}}" base)/|/proc/BASE/|"'
    expect: /proc/BASE/ns/net
  - name: Both see the same namespace
    run: '[ "$(sudo readlink /proc/$(docker inspect -f "{{.State.Pid}}" side)/ns/net)" = "$(sudo readlink /proc/$(docker inspect -f "{{.State.Pid}}" base)/ns/net)" ] && echo same'
    expect: same
solution: |
  docker run -d --name side --network container:base alpine:3.22 sleep 3000
```

## The runtime lifecycle, by hand

The runtime spec's operations, with runc and a bundle of your own. `~/lab/oci/demo/rootfs` holds an exported `alpine:3.22` filesystem, and `runc spec` writes a default `config.json` next to it. runc itself needs root, so `create`, `start`, `kill` and the rest run under `sudo`; `runc spec` only writes a file and runs as you:

```console runnable
$ cd /home/learner/lab/oci/demo && runc spec && ls && jq -c '{ociVersion, terminal: .process.terminal, args: .process.args, user: .process.user, cwd: .process.cwd, root, hostname, cgroupsPath: .linux.cgroupsPath, namespaces: [.linux.namespaces[].type]}' config.json
config.json
rootfs
{"ociVersion":"1.3.0","terminal":true,"args":["sh"],"user":{"uid":0,"gid":0},"cwd":"/","root":{"path":"rootfs","readonly":true},"hostname":"runc","cgroupsPath":null,"namespaces":["pid","network","ipc","uts","mount","cgroup"]}
```

- **`"terminal":true`**, **`"args":["sh"]`**: an interactive shell, the default.
- **`"root":{"path":"rootfs","readonly":true}`**: a path relative to the bundle, read-only.
- **`"hostname":"runc"`**, **`"cgroupsPath":null`**: runc picks the cgroup itself.
- **`namespaces`**: `pid`, `network`, `ipc`, `uts`, `mount` and `cgroup`, all new.

*A container from scratch* builds and runs such a bundle. Here the point is the lifecycle, so the config gets one hook of each kind. Each hook is `/bin/sh` appending its name and its standard input to a log; the spec says "The state of the container MUST be passed to hooks over stdin" (from the spec). The `jq` program that edits the config:

```console runnable
$ cat /home/learner/lab/oci/hooks.jq
def hook(name; file): {path: "/bin/sh", args: ["sh", "-c", "echo \"" + name + " $(cat)\" >> " + file]};
.process.terminal = false
| .process.args = ["sleep", "300"]
| .root.readonly = false
| .hostname = "demo"
| .hooks = {
    prestart: [hook("prestart"; "/home/learner/lab/oci/hooks.log")],
    createRuntime: [hook("createRuntime"; "/home/learner/lab/oci/hooks.log")],
    createContainer: [hook("createContainer"; "/home/learner/lab/oci/hooks.log")],
    startContainer: [hook("startContainer"; "/hooks.log")],
    poststart: [hook("poststart"; "/home/learner/lab/oci/hooks.log")],
    poststop: [hook("poststop"; "/home/learner/lab/oci/hooks.log")]
  }
```

The `startContainer` hook writes to `/hooks.log`, not to `~/lab/...`, because its path is resolved inside the container: "The value of `path` MUST resolve in the container namespace" (from the spec). The others resolve on the node.

```console runnable
$ cd /home/learner/lab/oci/demo && jq -f ../hooks.jq config.json > c.json && mv c.json config.json && jq -c '.hooks.createRuntime[0], .hooks.startContainer[0]' config.json
{"path":"/bin/sh","args":["sh","-c","echo \"createRuntime $(cat)\" >> /home/learner/lab/oci/hooks.log"]}
{"path":"/bin/sh","args":["sh","-c","echo \"startContainer $(cat)\" >> /hooks.log"]}
```

### create

```console runnable
$ sudo runc create -b /home/learner/lab/oci/demo demo < /dev/null > /home/learner/lab/oci/demo.out 2>&1; echo "create: $?"; sudo runc state demo; echo
create: 0
{
  "ociVersion": "1.3.0",
  "id": "demo",
  "pid": 16614,
  "status": "created",
  "bundle": "/home/learner/lab/oci/demo",
  "rootfs": "/home/learner/lab/oci/demo/rootfs",
  "created": "2026-10-05T16:55:23.080618458Z",
  "owner": ""
}
```

- **`create: 0`**: the container exists.
- **`"status": "created"`**: the spec's state between create and start: the environment exists, but "the user-specified program ... MUST NOT be run at this time" (from the spec).
- **`"pid": 16614`**: a process already exists. `ociVersion`, `id`, `status`, `pid` and `bundle` are the spec's fields; `rootfs`, `created` and `owner` are runc's additions, which the spec allows.

```console runnable
$ P=$(sudo runc state demo | jq .pid); ps -e -o pid,ppid,stat,args | grep -E "^ *$P "; sudo ls -l /run/runc/demo/; cat /proc/$P/cgroup
  16614       1 Ssl  runc init
total 8
prw--w--w- 1 root root    0 Oct  5 16:55 exec.fifo
-rw------- 1 root root 4374 Oct  5 16:55 state.json
0::/demo
```

- **`16614 1 Ssl runc init`**: the process is runc's own init, waiting. It has done everything in `config.json` except running the program.
- **`exec.fifo`**: a named pipe. `runc init` blocks writing to it until `runc start` opens the other end.
- **`state.json`**: runc's record of the container, in `/run/runc/demo`, runc's default root.
- **`0::/demo`**: the cgroup, named after the container because `cgroupsPath` was not set.

The hooks that ran:

```console runnable
$ cut -c1-230 /home/learner/lab/oci/hooks.log
prestart {"ociVersion":"1.3.0","id":"demo","status":"creating","pid":16614,"bundle":"/home/learner/lab/oci/demo"}
createRuntime {"ociVersion":"1.3.0","id":"demo","status":"creating","pid":16614,"bundle":"/home/learner/lab/oci/demo"}
createContainer {"ociVersion":"1.3.0","id":"demo","status":"creating","pid":1,"bundle":"/home/learner/lab/oci/demo"}
poststart {"ociVersion":"1.3.0","id":"demo","status":"created","pid":16614,"bundle":"/home/learner/lab/oci/demo"}
```

- **`prestart`** and **`createRuntime`**, status **`creating`**, pid **16614**: run on the node, in order, during create.
- **`createContainer`**, pid **`1`**: run inside the container's namespaces, where the process is PID 1. "For hooks executed in the container namespace, it is the pid as seen by the container" (from the spec).
- **`poststart`**, status **`created`**: already here, though nothing has started. The spec says "The `poststart` hooks MUST be called after the user-specified process is executed but before the `start` operation returns" (from the spec). runc runs them at the end of `create` (from the source, runc's `libcontainer/container_linux.go`):

```go
	if process.Init {
		c.fifo.Close()
		if c.config.HasHook(configs.Poststart) {
			s, err := c.currentOCIState()
			if err != nil {
				return err
			}

			if err := c.config.Hooks.Run(configs.Poststart, s); err != nil {
				if err := ignoreTerminateErrors(parent.terminate()); err != nil {
					logrus.Warn(fmt.Errorf("error running poststart hook: %w", err))
				}
				return err
			}
		}
```

`runc create` calls this `start` function: it starts `runc init`, then runs the poststart hooks right away. The program starts only when `runc start` opens the FIFO. A poststart hook in runc cannot rely on the program running yet.

### start

```console runnable
$ sudo runc start demo; echo "start: $?"; sudo runc state demo | jq -c '{status, pid}'; ps -e -o pid,ppid,stat,args | grep -E '[s]leep 300$'; sudo ls /run/runc/demo/
start: 0
{"status":"running","pid":16614}
  16614       1 Ss   sleep 300
state.json
```

**`start: 0`**, **`"status":"running"`**, and the same PID **16614** is now **`sleep 300`**: `runc init` replaced itself with the program, so the PID does not change. `exec.fifo` is gone.

```console runnable
$ tail -n 1 /home/learner/lab/oci/hooks.log | cut -c1-230; cut -c1-230 /home/learner/lab/oci/demo/rootfs/hooks.log
poststart {"ociVersion":"1.3.0","id":"demo","status":"created","pid":16614,"bundle":"/home/learner/lab/oci/demo"}
startContainer {"ociVersion":"1.3.0","id":"demo","status":"created","pid":1,"bundle":"/home/learner/lab/oci/demo"}
```

**`startContainer`**, from `rootfs/hooks.log`: it ran inside the container, as PID 1, just before `sleep` started. No new line in the node's log: `poststart` ran already.

### What the spec forbids

```console runnable
$ sudo runc start demo; echo "start again: $?"; sudo runc delete demo; echo "delete: $?"
time="2026-10-05T16:55:23Z" level=error msg="cannot start an already running container"
start again: 1
time="2026-10-05T16:55:23Z" level=error msg="cannot delete container demo that is not stopped: running"
delete: 1
```

- **`cannot start an already running container`**, exit 1: "Attempting to `start` a container that is not `created` MUST have no effect on the container and MUST generate an error" (from the spec).
- **`cannot delete container demo that is not stopped: running`**, exit 1: "Attempting to `delete` a container that is not `stopped` MUST have no effect on the container and MUST generate an error" (from the spec).

### kill and delete

```console runnable
$ sudo runc kill demo KILL; sleep 1; sudo runc state demo | jq -c '{status, pid}'; sudo runc list
{"status":"stopped","pid":0}
ID          PID         STATUS      BUNDLE                       CREATED                          OWNER
demo        0           stopped     /home/learner/lab/oci/demo   2026-10-05T16:55:23.080618458Z   root
```

**`"status":"stopped","pid":0`**: `kill` sent `SIGKILL`, the program ended, and the container stays in the list as **`stopped`** until it is deleted.

```console runnable
$ sudo runc kill demo TERM; echo "kill: $?"; sudo runc start demo; echo "start: $?"
time="2026-10-05T16:55:24Z" level=error msg="container not running"
kill: 1
time="2026-10-05T16:55:24Z" level=error msg="cannot start a container that has stopped"
start: 1
```

**`container not running`** for `kill`, **`cannot start a container that has stopped`** for `start`: both MUST errors.

```console runnable
$ sudo runc delete demo; echo "delete: $?"; tail -n 1 /home/learner/lab/oci/hooks.log | cut -c1-230; sudo runc state demo; echo "state: $?"; ls /sys/fs/cgroup/demo 2>&1 | head -1
delete: 0
poststop {"ociVersion":"1.3.0","id":"demo","status":"stopped","bundle":"/home/learner/lab/oci/demo"}
time="2026-10-05T16:55:24Z" level=error msg="container does not exist"
state: 1
ls: cannot access '/sys/fs/cgroup/demo': No such file or directory
```

- **`delete: 0`**: the container is gone.
- **`poststop`**, status **`stopped`** and no `pid`: run after the delete, on the node.
- **`container does not exist`**: `state` of an unknown ID is an error, as the spec requires.
- **`/sys/fs/cgroup/demo: No such file or directory`**: delete removed what create made: "Deleting a container MUST delete the resources that were created during the `create` step" (from the spec).

Docker's path through the same lifecycle: containerd's `/tasks/create` is `runc create`, dockerd wires the network into the created process, and `/tasks/start` is `runc start`. `docker kill` is `runc kill`, and `/tasks/delete` after the exit is `runc delete`.

```quiz
id: created-state
question: "After `runc create`, which process does `runc state` report?"
options:
  - text: runc init, waiting for runc start
    correct: true
  - text: The program from process.args, paused
    why: The program has not been run. runc init replaces itself with it at start.
  - text: None; created containers have no process
    why: The spec requires a pid in the created state on Linux, and namespaces need a process to exist.
  - text: The shim
    why: The shim is containerd's. runc alone has no shim.
explain: The created state has every namespace, mount and cgroup in place around runc init, which waits on exec.fifo until runc start.
```

```task
id: created-not-started
title: Create without starting
goal: "A bundle is ready in `~/lab/oci/demo`: an Alpine root filesystem and a `config.json` that runs `sleep 3000`. With runc and its default root, create a container **lab** from it without starting it. Then write the PID of its waiting process to `~/lab/oci/lab.pid`."
hints:
  - "`sudo runc create -b <bundle> <id>`. Redirect its input and output, `< /dev/null > ~/lab/oci/lab.out 2>&1`: the container keeps them open."
  - "`sudo runc state lab` prints the status and the PID."
setup: |
  sudo runc delete -f lab >/dev/null 2>&1
  sudo rm -rf /home/learner/lab/oci/demo
  mkdir -p /home/learner/lab/oci/demo/rootfs
  C=$(docker create alpine:3.22)
  docker export $C | sudo tar -x -C /home/learner/lab/oci/demo/rootfs
  docker rm -v $C >/dev/null
  cd /home/learner/lab/oci/demo && runc spec
  jq '.process.terminal = false | .process.args = ["sleep", "3000"]' config.json > c.json && mv c.json config.json
checks:
  - name: lab exists and is created, not running
    run: sudo runc state lab | jq -r .status
    expect: created
  - name: lab.pid holds its waiting runc init
    run: '[ "$(cat /home/learner/lab/oci/lab.pid)" = "$(sudo runc state lab | jq .pid)" ] && tr "\0" " " < /proc/$(cat /home/learner/lab/oci/lab.pid)/cmdline'
    match: 'runc init ?'
solution: |
  sudo runc create -b /home/learner/lab/oci/demo lab < /dev/null > /home/learner/lab/oci/lab.out 2>&1
  sudo runc state lab | jq .pid > /home/learner/lab/oci/lab.pid
```
```mistakes Common mistakes
- **Pretty-printing a blob and expecting the same digest.** The digest covers the exact bytes. Copy blobs; do not rewrite them.
- **Expecting every platform's blobs in a `docker save` archive.** The index lists them all, but the spec lets a layout miss blobs, and Docker saves only what its store has.
- **Confusing layer digests with diff IDs.** The manifest names the compressed tarballs; the config's `diff_ids` name the uncompressed ones.
- **Looking for labels or the stop signal in `config.json`.** Docker keeps them in its own container record; its `config.json` has annotations only from `--annotation`.
- **Reading a missing namespace type as "isolated".** A type that is absent from `namespaces` means the container shares the node's namespace, as with `--network host`.
- **Relying on a runc poststart hook to see the program running.** runc runs poststart at the end of `create`, before `start`.
- **Editing `config.json` of a running container.** The spec says changes after `create` have no effect. Use `docker update` for the limits it can change.
```
