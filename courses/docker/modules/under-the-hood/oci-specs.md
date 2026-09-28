---
id: oci-specs
title: The OCI specs, by hand
summary: "An image is a handful of JSON files and tarballs, each named by its hash. A running container starts as one more JSON file. Unpack both and read them yourself."
minutes: 18
objectives:
  - Read an OCI image layout from index.json through the image index and manifest to the config and layers
  - Explain content addressing, and check a blob against its digest with sha256sum
  - Find a container's runtime bundle and read the limits and namespaces in its config.json
sources:
  - title: OCI Image Format Specification
    url: https://github.com/opencontainers/image-spec/blob/main/spec.md
  - title: OCI Image Layout
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
  - title: OCI Runtime Specification
    url: https://github.com/opencontainers/runtime-spec/blob/main/spec.md
  - title: docker image save
    url: https://docs.docker.com/reference/cli/docker/image/save/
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
---

## Two specifications

The Open Container Initiative (OCI) publishes the standards that let Docker, Podman, containerd, Kubernetes and every registry work with the same images:

- The **image spec** says how an image is stored and shipped: JSON documents and layer tarballs, all addressed by their hash.
- The **runtime spec** says how to run a container: a directory called a **bundle**, holding a `config.json` and a root filesystem. runc is its reference implementation.

Docker turns the first into the second. It unpacks an image into a root filesystem, writes a `config.json` from the image's config and your `docker run` flags, and hands the bundle to runc.

## An image on disk

`docker save` writes an image as an OCI image layout. Unpack one and look:

```sh
mkdir -p /root/lab/oci/nginx && cd /root/lab/oci
docker save -o nginx.tar nginx:alpine
tar -xf nginx.tar -C nginx && cd nginx
ls
cat oci-layout
```

```console
blobs  index.json  manifest.json  oci-layout
{"imageLayoutVersion":"1.0.0"}
```

`oci-layout` marks the folder as a layout. `index.json` is where reading starts. Everything else is in `blobs/sha256/`, one file per document or layer. (`manifest.json` is Docker's older format, kept so older tools can still load the archive.)

```diagram oci-layout
From index.json to the layers. Each step names the next by its digest.
```

### Content addressing

Every blob's file name is the SHA-256 hash of its bytes, and every reference between documents is a **digest**: the algorithm and that hash, as in `sha256:84dd96a0…`. Change one byte of a layer and its digest changes, so the manifest that lists it changes, and so does the index above that. A digest therefore pins exact content, which is what `image@sha256:…` references in [[images-and-registries]] rely on.

Check it on any blob:

```sh
f=$(ls blobs/sha256 | head -1); echo "$f"; sha256sum "blobs/sha256/$f"
```

The hash `sha256sum` prints is the file's own name.

### From the index down

```sh
jq . index.json
```

```console
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.index.v1+json",
      "digest": "sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2",
      "size": 10333,
      "annotations": {
        "io.containerd.image.name": "docker.io/library/nginx:alpine",
        "org.opencontainers.image.ref.name": "alpine"
      }
    }
  ]
}
```

It points to one more index: the image's own, the multi-platform list you saw on Docker Hub. Every descriptor carries a `mediaType`, a `digest` and a `size`, so a reader knows what it will get before opening it. List the platforms:

```sh
idx=$(jq -r '.manifests[0].digest' index.json | cut -d: -f2)
jq -r '.manifests[] | "\(.digest[7:19])  \(.platform.os)/\(.platform.architecture) \(.annotations["vnd.docker.reference.type"] // "")"' blobs/sha256/$idx
```

```console
0530961ff059  linux/amd64
0149e02ca5f4  unknown/unknown attestation-manifest
33615ec8219d  linux/arm
…
84dd96a0337a  linux/arm64
0e36d457adcd  unknown/unknown attestation-manifest
…
```

The `unknown/unknown` entries are attestations: provenance and SBOM data attached to each platform, covered in the supply chain modules. `docker save` keeps the whole list but only the blobs for the platform your node pulled. Which one that is:

```sh
docker version -f '{{.Server.Os}}/{{.Server.Arch}}'
```

Follow that platform's manifest (use the digest prefix from your own listing):

```sh
jq . blobs/sha256/84dd96a0337a*
```

```console
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:a2b80c421aaa02ba1ef4ef2d3c991112674e676f9db05fd42d456f2529b83a86",
    "size": 12336
  },
  "layers": [
    {
      "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
      "digest": "sha256:a9986cd6f37dbddae7862a6d4be71683472e7c2ea708e87db14f8a6393c00f00",
      "size": 4187659
    },
    …
```

The manifest is one platform's image: a **config** and the **layers**, bottom first. The layers are gzipped tarballs; `tar -tzf` lists what each one adds. The config holds what `docker image inspect` shows under `Config`, plus the history and the `diff_ids`, the hashes of the layers once uncompressed:

```sh
jq '{cmd: .config.Cmd, env: .config.Env, layers: (.rootfs.diff_ids | length)}' blobs/sha256/a2b80c421aaa*
```

Docker keeps the same structure. With the containerd image store, the ID `docker images` shows is the index's digest, and `docker image ls --tree` lists the manifests under it:

```sh
docker image inspect -f '{{.Id}}' nginx:alpine
docker image ls --tree nginx:alpine
```

```quiz
id: blob-names
question: "In an OCI image layout, how is each file in `blobs/sha256/` named?"
options:
  - text: By the image's name and tag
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

```task
id: platform-manifest
title: Find your platform's manifest
goal: "Save `nginx:alpine` with `docker save` and read the layout. Write the digest of the manifest for this node's platform, in the form `sha256:…`, to `/root/lab/oci/manifest-digest`."
hints:
  - "`docker version -f '{{.Server.Os}}/{{.Server.Arch}}'` names the platform."
  - "index.json points to the image index; its `manifests` list has a `platform` on each entry."
setup: |
  mkdir -p /root/lab/oci
  docker pull -q nginx:alpine >/dev/null
checks:
  - name: The file holds the manifest digest for this platform
    run: '[ "$(cat /root/lab/oci/manifest-digest)" = "$(docker image inspect --platform "$(docker version -f "{{.Server.Os}}/{{.Server.Arch}}")" -f "{{.Descriptor.Digest}}" nginx:alpine)" ] && echo match'
    expect: match
solution: |
  mkdir -p /root/lab/oci/nginx && cd /root/lab/oci
  docker save -o nginx.tar nginx:alpine && tar -xf nginx.tar -C nginx
  idx=$(jq -r '.manifests[0].digest' nginx/index.json | cut -d: -f2)
  arch=$(docker version -f '{{.Server.Arch}}')
  jq -r --arg a "$arch" '.manifests[] | select(.platform.os == "linux" and .platform.architecture == $a) | .digest' nginx/blobs/sha256/$idx > manifest-digest
  cd /root/lab
```

```task
id: config-blob
title: Copy the config, byte for byte
goal: "Copy this platform's image config blob for `nginx:alpine` to `/root/lab/oci/config.json`, unchanged. Its SHA-256 must be the digest the manifest gives it."
hints:
  - "The manifest's `.config.digest` names the config blob."
  - "`cp`, not `jq . > file`: reformatting changes the bytes, and so the hash."
setup: |
  mkdir -p /root/lab/oci
  docker pull -q nginx:alpine >/dev/null
checks:
  - name: config.json is the config blob, unchanged
    run: 'm=$(docker image inspect --platform "$(docker version -f "{{.Server.Os}}/{{.Server.Arch}}")" -f "{{.Descriptor.Digest}}" nginx:alpine); [ "sha256:$(sha256sum /root/lab/oci/config.json | cut -d" " -f1)" = "$(ctr -n moby content get "$m" | jq -r .config.digest)" ] && echo match'
    expect: match
  - name: It says the image runs nginx
    run: jq -r '.config.Cmd | join(" ")' /root/lab/oci/config.json
    expect: nginx -g daemon off;
solution: |
  cd /root/lab/oci
  [ -d nginx ] || { docker save -o nginx.tar nginx:alpine && mkdir -p nginx && tar -xf nginx.tar -C nginx; }
  m=$(docker image inspect --platform "$(docker version -f '{{.Server.Os}}/{{.Server.Arch}}')" -f '{{.Descriptor.Digest}}' nginx:alpine | cut -d: -f2)
  cp nginx/blobs/sha256/$(jq -r '.config.digest' nginx/blobs/sha256/$m | cut -d: -f2) config.json
  cd /root/lab
```

## From image to bundle

To run a container, Docker builds a **runtime bundle**: a directory with a root filesystem and a `config.json` in the runtime spec's format. containerd keeps one per running container:

```sh
docker run -d --name limited --memory 64m --pids-limit 100 --hostname oci-lab alpine sleep 3000
b=/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' limited)
ls $b
```

```console
bootstrap.json  config.json  init.pid  log  log.json  options.json  rootfs  runtime  shim-binary-path  work
```

`rootfs` is where the image's layers are mounted, `init.pid` holds the container's PID, and `config.json` is everything runc was told:

```sh
jq '{args: .process.args, env: .process.env, hostname, root, memory: .linux.resources.memory, pids: .linux.resources.pids, namespaces: [.linux.namespaces[].type], cgroup: .linux.cgroupsPath}' $b/config.json
```

```console
{
  "args": ["sleep", "3000"],
  "env": ["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin", "HOSTNAME=oci-lab"],
  "hostname": "oci-lab",
  "root": { "path": "/var/lib/docker/rootfs/overlayfs/4ebe927eef8a…" },
  "memory": { "limit": 67108864, "swap": 134217728 },
  "pids": { "limit": 100 },
  "namespaces": ["mount", "network", "time", "uts", "pid", "ipc", "cgroup"],
  "cgroup": "/docker/4ebe927eef8a…"
}
```

Each `docker run` flag has landed somewhere: `--memory 64m` is `memory.limit` in bytes, and `swap`, memory plus swap, is twice that unless you pass `--memory-swap`. `--hostname` became `hostname`, and the image's `Cmd` became `process.args`. The namespaces list is what isolates the container, and `cgroupsPath` is where its limits live; the next lessons open both by hand. Nothing here is Docker-specific: any OCI runtime, given this directory, would run the same container.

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
explain: The runtime spec needs only those two things. Turning an image into them is the job of Docker and containerd.
```

```task
id: runtime-config
title: Keep a copy of what runc was told
goal: "Run a container **limited** from `alpine` running `sleep 3000`, with a 64 MiB memory limit, a limit of 100 processes and the hostname `oci-lab`. Copy its bundle's `config.json` to `/root/lab/oci/runtime.json`."
hints:
  - "`--memory 64m --pids-limit 100 --hostname oci-lab`"
  - "The bundle is `/var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<full container id>`."
setup: |
  mkdir -p /root/lab/oci
  docker rm -f limited >/dev/null 2>&1
  docker pull -q alpine >/dev/null
checks:
  - name: limited runs with those limits and that hostname
    run: docker inspect -f '{{.State.Running}} {{.HostConfig.Memory}} {{.HostConfig.PidsLimit}} {{.Config.Hostname}}' limited
    expect: true 67108864 100 oci-lab
  - name: runtime.json is the config.json from limited's bundle
    run: cmp -s /root/lab/oci/runtime.json /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' limited)/config.json && echo same
    expect: same
solution: |
  docker run -d --name limited --memory 64m --pids-limit 100 --hostname oci-lab alpine sleep 3000
  cp /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' limited)/config.json /root/lab/oci/runtime.json
```

```mistakes Common mistakes
- **Pretty-printing a blob and expecting the same digest.** The digest covers the exact bytes. Copy blobs; do not rewrite them.
- **Expecting every platform's layers in a `docker save` archive.** The index lists them all, but only the platform that was pulled has its blobs.
- **Confusing layer digests with diff IDs.** The manifest names the compressed tarballs; the config's `diff_ids` name the uncompressed ones.
```
