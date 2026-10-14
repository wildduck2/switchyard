---
id: offline-and-air-gapped
title: Offline and air-gapped transfers
summary: "Some networks never reach the internet, and images get there as files. Read skopeo's transports and inspect output, write OCI layouts and archives with skopeo and crane and read them file by file, and see which formats keep the digest (layouts) and which rebuild the manifest (docker-archive, docker-daemon, recompression). Load archives under names Docker can see (a short ref name is stored where Docker never looks), choose one platform or all, carry a bundle across the gap with a checksum, sync lists of images, and bring the referrers along with oras."
minutes: 43
objectives:
  - Copy images between registries, OCI layouts and archives with skopeo and crane, and read a layout file by file
  - Predict which transports and options keep the manifest digest, and copy every platform of an index when needed
  - Load archives into a daemon under full names, and find and remove images stored under names Docker can't see
  - Carry images and their referrers across an air gap into another registry, and verify them on arrival
sources:
  - title: "skopeo copy"
    url: https://github.com/podman-container-tools/skopeo/blob/main/docs/skopeo-copy.1.md
  - title: "containers-transports(5)"
    url: https://github.com/containers/image/blob/main/docs/containers-transports.5.md
  - title: OCI image layout specification
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
resources:
  - title: "skopeo sync"
    url: https://github.com/podman-container-tools/skopeo/blob/main/docs/skopeo-sync.1.md
    kind: reference
    note: "Copies whole repositories, or a list of images from a YAML file."
  - title: "skopeo inspect"
    url: https://github.com/podman-container-tools/skopeo/blob/main/docs/skopeo-inspect.1.md
    kind: reference
    note: "Where each field of the inspect output comes from."
  - title: crane
    url: https://github.com/google/go-containerregistry/blob/main/cmd/crane/doc/crane.md
    kind: tool
    note: "copy, pull --format=oci, push, digest, ls, export."
  - title: "oras copy"
    url: https://oras.land/docs/commands/oras_cp/
    kind: reference
    note: "Copies an image with its referrers, to and from OCI layouts."
---
## Images without a daemon

Some networks never reach the internet: factories, ships, laboratories, classified sites. Images get there as files. *Saving, loading, and removing images* in [[images-and-registries]] used `docker save` and `docker load`, which need a Docker Engine on both sides and go through its image store. Two tools copy images directly, from a registry or a file to a registry or a file:

- **skopeo** names each side with a **transport**, a prefix such as `docker://` for a registry or `oci:` for a directory.
- **crane**, from Google's go-containerregistry, has one command per job: `copy`, `pull`, `push`, `digest`, `ls`, `manifest`.

Neither needs a daemon, and neither unpacks layers: they copy blobs. Both are installed on the nodes. The lab registry runs on node1, port 5000, with `team/api:1` (`alpine:3.22` for arm64, pushed from node1) and `team/tools:2` (`busybox:1.36`):

```console runnable
$ skopeo --version; crane version; skopeo list-tags --tls-verify=false docker://localhost:5000/team/api; crane ls --insecure localhost:5000/team/api; crane digest --insecure localhost:5000/team/api:1
skopeo version 1.20.1
(devel)
{
    "Repository": "localhost:5000/team/api",
    "Tags": [
        "1"
    ]
}
1
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

- **`skopeo list-tags`** prints the repository and its tags as JSON. **`crane ls`** prints the tags one per line.
- **`--tls-verify=false`** and **`--insecure`** let them talk plain HTTP to the lab registry, like `--plain-http` for oras.
- **`crane digest`** prints the manifest's digest, `2e1a…`, the digest every copy in this lesson must keep.

`skopeo inspect` reads an image without pulling it:

```console runnable
$ skopeo inspect --tls-verify=false docker://localhost:5000/team/api:1
{
    "Name": "localhost:5000/team/api",
    "Digest": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
    "RepoTags": [
        "1"
    ],
    "Created": "2026-09-17T20:37:30.780047516Z",
    "DockerVersion": "",
    "Labels": null,
    "Architecture": "arm64",
    "Os": "linux",
    "Layers": [
        "sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306"
    ],
    "LayersData": [
        {
            "MIMEType": "application/vnd.oci.image.layer.v1.tar+gzip",
            "Digest": "sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306",
            "Size": 4123084,
            "Annotations": null
        }
    ],
    "Env": [
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ]
}
```

The docs describe where each value comes from: "user input (**Name**), the remote repository, if any (**RepoTags**), the top-level manifest (**Digest**), and a per-architecture/OS image matching the current run-time environment (most other values)" (from the docs, *skopeo-inspect(1)*).

- **`Name`**: the repository as given.
- **`Digest`**: the manifest's digest.
- **`RepoTags`**: every tag of the repository, not only the one asked for. `--no-tags` skips the listing.
- **`Created`**, **`Architecture`**, **`Os`**, **`Env`**: from the image config.
- **`DockerVersion`** is empty: the config records no Docker version.
- **`Layers`** and **`LayersData`**: the layer digests, with each layer's media type and its compressed size, 4123084 bytes.

`--config` prints the image config itself. Its `config` object holds the run settings:

```console runnable
$ skopeo inspect --tls-verify=false --config docker://localhost:5000/team/api:1 | jq -c '.config'
{"Env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],"Cmd":["/bin/sh"],"WorkingDir":"/"}
```

### Transports

skopeo reads from and writes to these, each documented in *containers-transports(5)* (from the docs):

- **`docker://`**`name`: a registry. "If _name_ does not contain a slash, it is treated as `docker.io/library/`_name_. Otherwise, the component before the first slash is checked if it is recognized as a _hostname_[`:`_port_] (i.e., it contains either a `.` or a `:`, or the component is exactly `localhost`). If the first component of name is not recognized as a _hostname_[`:`_port_], _name_ is treated as `docker.io/`_name_."
- **`oci:`**`path[:reference]`: "An image in a directory structure compliant with the 'Open Container Image Layout Specification' at _path_."
- **`oci-archive:`**`path[:reference]`: the same layout, in a tar file.
- **`docker-archive:`**`path[:docker-reference]`: "An image is stored in the docker-save(1) formatted file."
- **`dir:`**`path`: "storing the manifest, layer tarballs and signatures as individual files. This is a non-standardized format, primarily useful for debugging or noninvasive container inspection."
- **`docker-daemon:`**`docker-reference`: "An image stored in the docker daemon's internal storage."

## OCI layouts

An **OCI image layout** is a registry's content in a directory. The image specification requires three things (from the spec, *OCI Image Layout*):

- an **`oci-layout`** file, which "MUST contain an `imageLayoutVersion` field";
- an **`index.json`** file, which "MUST be an image index JSON object";
- a **`blobs`** directory, where "The content of `blobs/<alg>/<encoded>` MUST match the digest `<alg>:<encoded>`".

skopeo writes one:

```console runnable
$ skopeo copy --src-tls-verify=false docker://localhost:5000/team/api:1 oci:layout:team/api:1
Getting image source signatures
Copying blob sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
Copying config sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
Writing manifest to image destination
```

- **`Getting image source signatures`**: skopeo copies an image's "manifest, filesystem layers, signatures" (from the docs, *skopeo-copy(1)*). The registry has no signatures for it, so nothing else is said about them.
- **`Copying blob`** and **`Copying config`**: the layer, then the config, by digest.
- **`Writing manifest to image destination`**: the manifest goes last, as in a push.

The directory:

```console runnable
$ ls -l layout; cat layout/oci-layout; echo; jq . layout/index.json; find layout/blobs -type f | sort | xargs ls -l | awk '{print $5, $9}'
total 12
drwxr-xr-x    3 root     root          4096 Oct  5 04:55 blobs
-rw-r--r--    1 root     root           252 Oct  5 04:55 index.json
-rw-r--r--    1 root     root            30 Oct  5 04:55 oci-layout
{"imageLayoutVersion":"1.0.0"}
{
  "schemaVersion": 2,
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
      "size": 1025,
      "annotations": {
        "org.opencontainers.image.ref.name": "team/api:1"
      }
    }
  ]
}
4123084 layout/blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
1025 layout/blobs/sha256/2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
627 layout/blobs/sha256/e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
```

- **`oci-layout`** is 30 bytes: `{"imageLayoutVersion":"1.0.0"}`.
- **`index.json`** lists the image's manifest by digest, with the annotation **`org.opencontainers.image.ref.name`**: `team/api:1`, the part of the destination after the path.
- **`blobs/sha256/`** holds three files, each named by its digest: the 4123084-byte layer, the 1025-byte manifest and the 627-byte config.

The manifest's digest is the SHA-256 of the manifest file:

```console runnable
$ skopeo inspect oci:layout:team/api:1 | jq -r '.Digest'; sha256sum layout/blobs/sha256/2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f | cut -c1-64
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

`skopeo inspect oci:layout:team/api:1` finds the image by its ref name and gives the registry's digest. `sha256sum` of the blob gives the same hex. Nothing was converted, so the digest survives.

### Names inside a layout

The docs define how skopeo splits the destination: "The _path_ value terminates at the first `:` character; any further `:` characters are not separators, but a part of _reference_. The _reference_ is used to set, or match, the `org.opencontainers.image.ref.name` annotation in the top-level index" (from the docs, *containers-transports(5)*). One layout holds many images under different names. A second image, and the first under a second name:

```console runnable
$ skopeo copy --src-tls-verify=false docker://localhost:5000/team/tools:2 oci:layout:team/tools:2; skopeo copy oci:layout:team/api:1 oci:layout:api-latest; jq -c '.manifests[] | {digest: .digest[7:19], name: .annotations["org.opencontainers.image.ref.name"]}' layout/index.json; ls layout/blobs/sha256 | wc -l
Getting image source signatures
Copying blob sha256:821d9dafb26dc8e4afce2273366520f49e38f8f679a72fc512f2a83e62f442b7
Copying config sha256:b7c873bd97bdc9046fc894e0b216c8aef31e0db4c5b761fb53022e40577ab6c0
Writing manifest to image destination
Getting image source signatures
Copying blob sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
Copying config sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
Writing manifest to image destination
{"digest":"2e1a7aa4cbc4","name":"team/api:1"}
{"digest":"bd44eb136a95","name":"team/tools:2"}
{"digest":"2e1a7aa4cbc4","name":"api-latest"}
6
```

- **Three entries** in `index.json`: `team/api:1`, `team/tools:2`, and `api-latest`, which points to the same manifest as `team/api:1`.
- **Six blobs**, not nine: `api-latest` adds a name and no content. Blobs are shared by digest.

With more than one image, a reference is required, and it must exist:

```console runnable
$ skopeo inspect oci:layout 2>&1 | head -1; skopeo inspect oci:layout:team/nothing:1 2>&1 | head -1
time="2026-10-05T04:55:25Z" level=fatal msg="Error parsing image name \"oci:layout\": more than one image in oci, choose an image"
time="2026-10-05T04:55:25Z" level=fatal msg="Error parsing image name \"oci:layout:team/nothing:1\": no descriptor found for reference \"team/nothing:1\""
```

- **`more than one image in oci, choose an image`**: without a reference, the layout must hold exactly one image.
- **`no descriptor found for reference "team/nothing:1"`**: no entry has that ref name.

### crane

`crane pull --format=oci` writes a layout too:

```console runnable
$ crane pull --insecure --format=oci localhost:5000/team/api:1 cl; jq -c . cl/index.json
{"schemaVersion":2,"mediaType":"application/vnd.oci.image.index.v1+json","manifests":[{"mediaType":"application/vnd.oci.image.manifest.v1+json","size":1025,"digest":"sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f","annotations":{"com.docker.official-images.bashbrew.arch":"arm64v8","org.opencontainers.image.base.name":"scratch","org.opencontainers.image.created":"2026-09-17T20:37:26Z","org.opencontainers.image.revision":"32cb3f1f45f4fee15882936c06a264eb9e5130fe","org.opencontainers.image.source":"https://github.com/alpinelinux/docker-alpine.git#32cb3f1f45f4fee15882936c06a264eb9e5130fe:aarch64","org.opencontainers.image.url":"https://hub.docker.com/_/alpine","org.opencontainers.image.version":"3.22.6"},"artifactType":"application/vnd.oci.image.config.v1+json"}]}
```

- **No `org.opencontainers.image.ref.name`**: crane names nothing. The manifest is found by position or digest.
- **The manifest's annotations are copied into the descriptor**, from `com.docker.official-images.bashbrew.arch` to `org.opencontainers.image.version`.
- **`artifactType`** is set to the config's media type.

`crane push` sends a layout to a registry:

```console runnable
$ crane push --insecure cl localhost:5000/team/pushed:1
2026/10/05 04:55:25 pushed blob: sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
2026/10/05 04:55:25 pushed blob: sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
2026/10/05 04:55:25 localhost:5000/team/pushed:1: digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f size: 1025
localhost:5000/team/pushed@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

The two blobs, then the manifest, each line with a timestamp. The digest is unchanged: the manifest's bytes are. `crane copy` goes from registry to registry:

```console runnable
$ crane copy --insecure localhost:5000/team/api:1 localhost:5000/team/copied:1
2026/10/05 04:55:25 Copying from localhost:5000/team/api:1 to localhost:5000/team/copied:1
2026/10/05 04:55:25 mounted blob: sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
2026/10/05 04:55:25 mounted blob: sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
2026/10/05 04:55:25 localhost:5000/team/copied:1: digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f size: 1025
```

**`mounted blob`**: within one registry, crane mounts the blobs from `team/api` instead of uploading them, the cross-repository mount of *The registry HTTP API*.

```quiz
id: layout-manifest-blob
question: "An OCI layout for a one-layer image has three files under `blobs/sha256/`, sized 4123084, 1025 and 627. Which is the manifest, and how do you know?"
options:
  - text: "The 1025-byte one: `index.json` names it by digest, and `sha256sum` of that file reproduces the digest exactly"
    correct: true
  - text: "None of them. The manifest is `index.json`, which is why there are three blobs for a layer, a config and nothing else"
    why: "`index.json` is an image index that points at the manifest by digest. The manifest is itself a blob."
  - text: "The 627-byte one, since the manifest is the smallest document in an image"
    why: "627 bytes is the config here. Sizes are not a reliable way to tell them apart - the digest in index.json is."
  - text: "It cannot be told from the directory; you need `skopeo inspect` to fetch it"
    why: "`skopeo inspect` prints the digest, and that digest is the blob's file name."
explain: "A layout is content-addressed throughout: \"The content of `blobs/<alg>/<encoded>` MUST match the digest `<alg>:<encoded>`\" (from the spec). The other two required pieces are `oci-layout`, 30 bytes of `{\"imageLayoutVersion\":\"1.0.0\"}`, and `index.json`, which carries the tag in the `org.opencontainers.image.ref.name` annotation."
```

## Archives and other formats

**`oci-archive:`** is the layout as one tar file:

```console runnable
$ skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci-archive:api.tar:team/api:1; tar -tvf api.tar | awk '{print $3, $6}'
0 blobs/
0 blobs/sha256/
4123084 blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
1025 blobs/sha256/2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
627 blobs/sha256/e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
252 index.json
30 oci-layout
```

The same five entries: `blobs/`, `index.json` and `oci-layout`. The docs warn that "a write to an **oci-archive:** destination completely overwrites _path_, replacing it with the single provided image" (from the docs). An archive holds one image. A layout directory holds many.

**`docker-archive:`** is the older format of `docker save`:

```console runnable
$ skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 docker-archive:api-d.tar:team/api:1; tar -tf api-d.tar; tar -xOf api-d.tar manifest.json | jq .
9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500.tar
e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547.json
f97fe06a6ff2c9ca553a04b3967ae07c8e4c1c2298f6c1fd7444a96742614548/layer.tar
f97fe06a6ff2c9ca553a04b3967ae07c8e4c1c2298f6c1fd7444a96742614548/VERSION
f97fe06a6ff2c9ca553a04b3967ae07c8e4c1c2298f6c1fd7444a96742614548/json
manifest.json
repositories
[
  {
    "Config": "e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547.json",
    "RepoTags": [
      "docker.io/team/api:1"
    ],
    "Layers": [
      "9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500.tar"
    ]
  }
]
```

- **`9fd9b3….tar`**: the layer, **uncompressed**, named by its diff ID, the digest that the image config's `rootfs.diff_ids` lists, as *The registry HTTP API* showed for this image.
- **`e09dd31….json`**: the config, unchanged.
- **`manifest.json`**: one entry per image, with `Config`, `RepoTags` and `Layers`. **`docker.io/team/api:1`**: `team/api` has a slash but no host, so the name rule above made it `docker.io/team/api`.
- **`f97fe06…/`** with `layer.tar`, `VERSION` and `json`, and **`repositories`**: the format's older parts.

The manifest is not stored, so it is made anew when the archive is read:

```console runnable
$ skopeo inspect docker-archive:api-d.tar | jq -r '.Digest'; skopeo inspect --raw docker-archive:api-d.tar | jq -r '.mediaType, .config.mediaType, .layers[0].mediaType'
sha256:3746a69649c7cc0a3a4f43943d1769dc3f726d83b5e43f9e79cb18b6cdc0a8a8
application/vnd.docker.distribution.manifest.v2+json
application/vnd.docker.container.image.v1+json
application/vnd.docker.image.rootfs.diff.tar.gzip
```

- **A new digest**, `3746a6…`: the manifest is now a Docker schema 2 manifest, with Docker media types.
- The registry's `2e1a…` is gone. An image carried this way arrives under another digest, and anything pinned to `2e1a…` will not find it.

**`dir:`** stores each part as a file:

```console runnable
$ skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 dir:apidir; ls -l apidir | awk '{print $5, $9}'; cat apidir/version

4123084 16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
627 e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
1025 manifest.json
33 version
Directory Transport Version: 1.1
```

The first, blank line is `ls`'s `total` line, which has no fifth or ninth field. Then the layer and the config by digest, `manifest.json` with the manifest's exact bytes, and `version`, the format's version.

```quiz
id: oci-archive-overwrites
question: "You copy `team/api:1` into `oci-archive:bundle.tar:team/api:1`, then copy `team/web:3` into `oci-archive:bundle.tar:team/web:3` to carry both across. What is in the file?"
options:
  - text: "Only `team/web:3`: \"a write to an oci-archive: destination completely overwrites path, replacing it with the single provided image\""
    correct: true
  - text: "Both images, since a layout holds an index and an index can list many manifests"
    why: "A layout *directory* holds many. The archive form is overwritten whole by each write."
  - text: "Both, with the second image's blobs deduplicated against the first"
    why: "There is nothing to deduplicate against: the previous contents are gone."
  - text: "An error, because the destination already exists"
    why: "It does not refuse; it replaces. That is what makes the mistake quiet."
explain: "For several images, copy into an `oci:` layout directory and carry the directory, or tar it yourself afterwards. One archive, one image."
```

```quiz
id: docker-archive-shape
question: "The same image copied to `docker-archive:` has a layer entry of 9.6 MB where the `oci-archive:` layer blob was 4123084 bytes, and no manifest file at all. Why?"
options:
  - text: "`docker save`'s format stores the layer uncompressed, named by its diff ID, and does not store the manifest - it is rebuilt when the archive is read"
    correct: true
  - text: "The archive holds two copies of the layer, one per format, for compatibility"
    why: "There is one layer file. The size difference is compression, not duplication."
  - text: "The layer was recompressed with a weaker setting, and the manifest is inside manifest.json"
    why: "`manifest.json` is the format's own index of `Config`, `RepoTags` and `Layers`, not an OCI manifest."
  - text: "docker-archive stores the layer twice because older daemons need the f97fe06…/layer.tar path"
    why: "Those older entries are present but are part of the same single layer's representation."
explain: "The diff ID is the digest of the *uncompressed* layer, the one the image config lists in `rootfs.diff_ids`, which is why the file is named differently from the compressed blob in a layout. `manifest.json`'s `RepoTags` also shows the name rule at work: `team/api` has a slash but no host, so it is written `docker.io/team/api:1`."
```

## Loading into a daemon

`docker load` reads OCI archives as well as its own. It names the image from the `io.containerd.image.name` annotation, which `docker save` writes, or else from the ref name. A ref name that is a full image name, with a registry host:

```console runnable
$ skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci-archive:b.tar:registry.lab/tools/b:1; docker load -i b.tar
Loaded image: registry.lab/tools/b:1
```

**`Loaded image: registry.lab/tools/b:1`**, and the image is there. A layout with no ref name, from crane:

```console runnable
$ tar -C cl -cf cl.tar . && docker load -i cl.tar
Loaded image ID: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

**`Loaded image ID`**: there is no name to give it. The loader then creates "an additional image with dangling name for imported images … but only if they don't have a name or it's invalid" (from the source, `daemon/containerd/image_exporter.go` in Docker 29.8.1), and the ID is the manifest's digest.

### A short ref name

A ref name that is not a full name looks fine, and isn't. Three layouts, named `b1`, `team/api:1` and `docker.io/team/api:2`:

```console runnable
$ for n in b1 team/api:1 docker.io/team/api:2; do rm -rf l; skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci:l:$n && tar -C l -cf l.tar . && docker load -i l.tar; done
Loaded image: b1:latest
Loaded image: team/api:1
Loaded image: team/api:2
```

Three `Loaded image` lines. What the daemon has:

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -v -e '^alpine:' -e '^busybox:' -e '^registry:'; docker image inspect -f '{{.Id}}' b1:latest; docker image inspect -f '{{.Id}}' team/api:1
team/api:2 2e1a7aa4cbc4
team/api:1 2e1a7aa4cbc4
team/api:1 2e1a7aa4cbc4

Error response from daemon: No such image: b1:latest

Error response from daemon: No such image: team/api:1
```

- **`team/api:2`** is listed, from `docker.io/team/api:2`.
- **`team/api:1`** is listed twice, and **`b1`** not at all.
- **`docker image inspect`** finds neither `b1:latest` nor `team/api:1`.

The containerd image store underneath, in the `moby` namespace, through containerd's own client:

```console runnable
$ sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images ls -q
b1
docker.io/library/alpine:3.22
docker.io/library/busybox:latest
docker.io/library/registry:3
docker.io/team/api:2
team/api:1
```

The images are stored under the ref names exactly as the layouts gave them: **`b1`** and **`team/api:1`**. Docker looks images up by their full names, such as `docker.io/library/b1:latest` and `docker.io/team/api:1`, the form `docker.io/team/api:2` and the pulled images have, so it never finds these two. The message was computed from the name, normalized for display only (from the source, `daemon/containerd/image_exporter.go` in Docker 29.8.1):

```go
	for _, img := range imgs {
		name := img.Name
		loadedMsg := "Loaded image"

		if isDanglingImage(img) {
			name = img.Target.Digest.String()
			loadedMsg = "Loaded image ID"
		} else if named, err := reference.ParseNormalizedNamed(img.Name); err == nil {
			name = reference.FamiliarString(reference.TagNameOnly(named))
		}
```

`reference.TagNameOnly` adds `:latest` to `b1`, and `FamiliarString` shortens the name for display, so the message names an image that doesn't exist. Remove the stray names with containerd's client, and the real one with Docker:

```console runnable
$ sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images rm b1 team/api:1; docker rmi team/api:2
b1
team/api:1
Untagged: team/api:2
Deleted: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

`docker image prune -a` removes such names too, with every other unused image. Give a layout a full name, with a host, before loading it.

### What docker save adds

`docker save` of the loaded image, `index.json`:

```console runnable
$ docker save -o s.tar registry.lab/tools/b:1; tar -xOf s.tar index.json | jq .
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f",
      "size": 1025,
      "annotations": {
        "containerd.io/distribution.source.docker.io": "library/alpine",
        "containerd.io/distribution.source.localhost": "team/api",
        "io.containerd.image.name": "registry.lab/tools/b:1",
        "org.opencontainers.image.ref.name": "1"
      }
    },
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:5c31d531418888d654ec5f9fe128dc369ced192e8fb7bb86108ad6caad39aef7",
      "size": 838,
      "annotations": {
        "io.containerd.manifest.subject": "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"
      }
    }
  ]
}
```

- **`io.containerd.image.name`**: the full name, which `docker load` reads first.
- **`org.opencontainers.image.ref.name`**: just the tag, `1`.
- **`containerd.io/distribution.source.*`**: the repositories the content came from, `library/alpine` on Docker Hub and `team/api` on `localhost`.
- **A second manifest, `5c31d5…`**, with **`io.containerd.manifest.subject`** pointing to the image: an attestation. The image store held it from the earlier `docker pull alpine:3.22`, and the alpine index names it:

```console runnable
$ crane manifest --insecure mirror:5000/library/alpine:3.22 | jq -c '.manifests[] | select(.annotations["vnd.docker.reference.digest"] == "sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f") | {digest, size, type: .annotations["vnd.docker.reference.type"]}'
{"digest":"sha256:5c31d531418888d654ec5f9fe128dc369ced192e8fb7bb86108ad6caad39aef7","size":838,"type":"attestation-manifest"}
```

It is the attestation manifest for the arm64 image `2e1a…`. `docker save` exports it alongside: the exporter is given a referrers provider (`archive.WithReferrersProvider`, from the source, `daemon/containerd/image_exporter.go`).

**`docker-daemon:`** reads from the daemon:

```console runnable
$ skopeo copy docker-daemon:registry.lab/tools/b:1 oci:layout:from-daemon 2>&1 | tail -3; skopeo inspect oci:layout:from-daemon | jq -r '.Digest'
Copying blob sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
Copying config sha256:4e67abf3025838f3fcebdfb172981abcfb490ac46f281bc83e753e564ca62b10
Writing manifest to image destination
sha256:414e7c26a872e1b79991d38bf25dc8931878b1bdeb0a3aab87028d32d10e8a34
```

Another digest, `414e7c…`, and another config digest, `4e67ab…`. The layer is the uncompressed `9fd9b3…` again. Reading through the daemon loses the original manifest, as `docker-archive:` does.

```quiz
id: ref-name
question: "You copy an image into `oci:/data/layout:web` and load the tarred layout with docker load. It prints `Loaded image: web:latest`. What does `docker image inspect web:latest` say?"
options:
  - text: "No such image: containerd stores it under the bare name web, which Docker never looks up"
    correct: true
  - text: "It shows the image, under web:latest"
    why: "The message adds :latest for display only. The store holds the name as the layout gave it."
  - text: "It shows the image under the name it had in the source registry"
    why: "The layout knows only the ref name you gave it."
explain: "Give the layout a full image name with a host, such as registry.lab/web:1, to load it under that name."
```

## All platforms, or one

A tag such as `alpine:3.22` points to an index. skopeo's `--multi-arch` decides what is copied: "system: Copy only the image that matches the system architecture", "all: Copy the full multi-architecture image", "index-only: Copy only the index". The default is `system` (from the docs, *skopeo-copy(1)*). From the mirror of *Pull-through caches*:

```console runnable
$ crane digest --insecure mirror:5000/library/alpine:3.22; skopeo copy -q --src-tls-verify=false docker://mirror:5000/library/alpine:3.22 oci:one:alpine; jq -r '.manifests[0].mediaType, .manifests[0].digest' one/index.json; du -sh one
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
application/vnd.oci.image.manifest.v1+json
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
4.0M	one
```

- The tag's digest is the index, **`5291…`**.
- The copy holds a single **manifest**, **`2e1a…`**: arm64, node1's platform. 4.0 MB.

Every platform:

```console runnable
$ skopeo copy -q --multi-arch all --src-tls-verify=false docker://mirror:5000/library/alpine:3.22 oci:all:alpine; jq -r '.manifests[0].mediaType, .manifests[0].digest' all/index.json; du -sh all; skopeo inspect --raw oci:all:alpine | jq -r '.manifests[] | [.digest[7:19], .platform.architecture + (.platform.variant // ""), .annotations["vnd.docker.reference.type"] // "-"] | join(" ")'
application/vnd.oci.image.index.v1+json
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
28.5M	all
3e9b4b680bfc amd64 -
136a7e91b81e unknown attestation-manifest
450c744b1ef4 armv6 -
f46290174829 unknown attestation-manifest
947bab19f99a armv7 -
139bbf958aa5 unknown attestation-manifest
2e1a7aa4cbc4 arm64v8 -
5c31d5314188 unknown attestation-manifest
1136d3a02432 386 -
fac6ecbe38df unknown attestation-manifest
d3f9354d41e5 ppc64le -
e6529a469f2e unknown attestation-manifest
ddd567990d0f riscv64 -
d66f3df088e4 unknown attestation-manifest
5fd1c1a839a5 s390x -
8b078795f726 unknown attestation-manifest
```

- The layout's entry is the **index**, `5291…`, the tag's digest.
- **28.5 MB**, seven times as much: eight platforms (`amd64`, `armv6`, `armv7`, `arm64v8`, `386`, `ppc64le`, `riscv64`, `s390x`) and an attestation manifest for each, with platform `unknown`.

The index alone:

```console runnable
$ skopeo copy -q --multi-arch index-only --src-tls-verify=false docker://mirror:5000/library/alpine:3.22 oci:idx:alpine; echo "exit $?"; ls idx/blobs/sha256 | wc -l
exit 0
1
```

Exit 0, and one blob: the index, which names sixteen manifests the layout doesn't have. The docs expect this to fail: "The index-only option usually fails unless the referenced per-architecture images are already present in the destination, or the target registry supports sparse indexes" (from the docs). An OCI layout accepts it, and the copy is useless without the rest.

Another single platform, with the global `--override-arch`:

```console runnable
$ skopeo copy -q --override-arch amd64 --src-tls-verify=false docker://mirror:5000/library/alpine:3.22 oci:amd:alpine; jq -r '.manifests[0].digest' amd/index.json; skopeo inspect oci:amd:alpine | jq -r '.Architecture'
sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764
amd64
```

`3e9b4b…`, the amd64 manifest, as listed in the index above.

crane copies **every platform** by default, and one with `--platform`:

```console runnable
$ crane copy --insecure mirror:5000/library/alpine:3.22 localhost:5000/lib/alpine:3.22 2>&1 | grep -c 'blob:'; crane digest --insecure localhost:5000/lib/alpine:3.22; crane copy --insecure --platform linux/amd64 mirror:5000/library/alpine:3.22 localhost:5000/lib/alpine:amd64 2>&1 | tail -1
39
sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
2026/10/05 04:56:54 localhost:5000/lib/alpine:amd64: digest: sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764 size: 1022
```

- **39** blob lines: the layers, configs and attestation blobs of all sixteen manifests.
- The index digest `5291…` is kept.
- With `--platform linux/amd64`, the copy is the amd64 manifest, `3e9b4b…`, size 1022.

Copy every platform when the other side runs other architectures, or when something there refers to the image **by digest**: a Dockerfile pinned to `alpine:3.22@sha256:5291…` names the index, and a copy of one platform doesn't have it.

```quiz
id: multi-arch-digest
question: "The isolated site's Compose file uses `postgres:17@sha256:<the index digest>`. You carried postgres:17 with `skopeo copy` and no other option. What happens there?"
options:
  - text: "The pull fails: only one platform's manifest was copied, and the index with that digest is not there"
    correct: true
  - text: "It works: skopeo copies the whole index by default"
    why: "By default, --multi-arch is system: the host's platform only."
  - text: "It works, but pulls the other platforms from the internet"
    why: "The site has no internet. The digest must be in its registry."
explain: "Use --multi-arch all, or crane copy, when digests of indexes must survive."
```

## Keeping digests

A digest survives only when the bytes do. Recompressing a layer changes the layer's digest, so the manifest's:

```console runnable
$ skopeo copy -q --src-tls-verify=false --dest-compress-format zstd docker://localhost:5000/team/api:1 oci:z:api; skopeo inspect oci:z:api | jq -r '.Digest, .LayersData[0].MIMEType, .LayersData[0].Size'
sha256:74decf5f03287faaa9ad2500aa9ec15833911120d361af7844329a4605fbe09a
application/vnd.oci.image.layer.v1.tar+zstd
4181858
```

- **`application/vnd.oci.image.layer.v1.tar+zstd`**, 4181858 bytes instead of 4123084.
- **A new manifest digest**, `74decf…`.

`--preserve-digests`: "Preserve the digests during copying. Fail if the digest cannot be preserved" (from the docs). With the same compression request:

```console runnable
$ skopeo copy -q --src-tls-verify=false --preserve-digests --dest-compress-format zstd docker://localhost:5000/team/api:1 oci:z2:api; skopeo inspect oci:z2:api | jq -r '.Digest, .LayersData[0].MIMEType'
sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
application/vnd.oci.image.layer.v1.tar+gzip
```

The digest is `2e1a…` and the layer is still gzip: skopeo kept the digest by not recompressing, and said nothing about it. `--dest-compress` added:

```console runnable
$ skopeo copy -q --src-tls-verify=false --preserve-digests --dest-compress --dest-compress-format zstd docker://localhost:5000/team/api:1 oci:z3:api; echo "exit $?"
time="2026-10-05T04:59:19Z" level=warning msg="--dest-compress can only be used if the destination transport is 'dir'"
exit 0
```

A warning that `--dest-compress` applies to `dir:` only, and exit 0 again. A destination that can't hold the manifest as it is:

```console runnable
$ skopeo copy -q --src-tls-verify=false --preserve-digests docker://localhost:5000/team/api:1 docker-archive:d2.tar:team/api:1; echo "exit $?"
time="2026-10-05T04:56:54Z" level=fatal msg="writing manifest: Unsupported manifest type, need a Docker schema 2 manifest"
exit 1
```

**`Unsupported manifest type, need a Docker schema 2 manifest`**, exit 1: `docker-archive:` needs a Docker manifest, and converting it would change the digest. Without `--preserve-digests`, skopeo converted it silently, as above.

```quiz
id: preserve-digests-quiet
question: "`skopeo copy --preserve-digests --dest-compress-format zstd` finishes with exit 0, and the copy's layer is still `tar+gzip` with the original manifest digest. What happened to the compression request?"
options:
  - text: "It was dropped silently: recompressing would change the digest, and `--preserve-digests` is the stronger instruction, so skopeo kept the bytes and said nothing"
    correct: true
  - text: "zstd was applied, and the digest was preserved because it covers only the manifest's fields"
    why: "`skopeo inspect` reports the layer's MIME type as `tar+gzip` and the same `2e1a…` digest. Nothing was recompressed."
  - text: "The flags conflict, so skopeo ignored both and copied with the destination's default"
    why: "The result is the source's gzip and the source's digest, which is `--preserve-digests` winning rather than both being ignored."
  - text: "`--dest-compress-format` only affects `dir:` destinations"
    why: "That restriction belongs to `--dest-compress`, which warns about it. `--dest-compress-format` applies more widely."
explain: "The same combination is not always quiet: `--preserve-digests` to a `docker-archive:` destination fails with `Unsupported manifest type, need a Docker schema 2 manifest` and exit 1, because converting the manifest would change the digest. Without the flag, skopeo converts it without comment. Recompressing without the flag gave a new manifest digest, `74decf…`, and 4181858 bytes."
```

## Across the gap

The whole journey, with the digest checked at every step. node1 plays both sides: the registry on port 5000 is the connected side, and a second registry, `inside`, on port 5004, the isolated one. The image is `team/web:3`, built for two platforms and pushed with its attestations:

```diagram air-gap-transfer
From a registry to a layout to a single file, across the gap, and back into a registry on the other side.
```

```console runnable
$ crane manifest --insecure localhost:5000/team/web:3 | jq -r '.manifests[] | [.digest[7:19], .platform.architecture, .annotations["vnd.docker.reference.type"] // "-"] | join(" ")'; crane digest --insecure localhost:5000/team/web:3
e00b73e53cd9 arm64 -
c2617929a808 amd64 -
eb0ddae4b80f unknown attestation-manifest
7f0e3e9974c7 unknown attestation-manifest
sha256:91e88c99975027c3f52ad8a2db9adbec41411157496d3a42f3e5e9d65f8a90e2
```

Two platforms and two attestation manifests in an index, `91e88c…`. Into a layout. skopeo creates the layout's directory but not its parent, so `mkdir -p` comes first:

```console runnable
$ mkdir -p transfer && skopeo copy --multi-arch all --src-tls-verify=false docker://localhost:5000/team/web:3 oci:transfer/layout:team/web:3
Getting image list signatures
Copying 4 images generated from 4 images in list
Copying image sha256:e00b73e53cd96bb56601873cfa7cd3443ad08ea73b9e425d698a4d3892ccb96c (1/4)
Getting image source signatures
Copying blob sha256:f5929790e6346c794745622a4858c9e34b0c2b88484076927ce7f3e6940b8c75
Copying blob sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
Copying config sha256:8c0c22f02e5771a7d11210e2fff70e2c058d95b055dcf24792cbfb083a49c4f0
Writing manifest to image destination
Copying image sha256:c2617929a808ca9316cf6624be198b5632104211ceecee7bdb96f3e308d76d50 (2/4)
Getting image source signatures
Copying blob sha256:9384f77eeee841d10c355caeeb747f78f8c365223d6fda84fb9a3cb970a3e53b
Copying blob sha256:53f8f5e03afd86ade91b7aa57a749f5a3d1419c113be5d8c10e7ee61bb5ab887
Copying config sha256:4a86e6fcf3444b2139a75e8dd4135cb2a950ca624524fa584c71cdf59d621b78
Writing manifest to image destination
Copying image sha256:eb0ddae4b80f6972be0e71e622b246a3ffe3a31c025d46f3d590487ee2fd36b9 (3/4)
Getting image source signatures
Copying blob sha256:d9cccb97549980a3b6341e03ef4c3038a07d8505c0f4ff8822bf01306d984ec8
Copying config sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
Writing manifest to image destination
Copying image sha256:7f0e3e9974c7e353644064bc72ffe42707f65d858fde18e1b818c0af3c17f57b (4/4)
Getting image source signatures
Copying blob sha256:5bdd12571622a2e9a9d5fbb1ae8aaa23ded24eab0adecec04dd0e3754915ef5c
Copying config sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
Writing manifest to image destination
Writing manifest list to image destination
Storing list signatures
```

- **`Getting image list signatures`** and **`Copying 4 images generated from 4 images in list`**: the index and its four manifests.
- Per image, its blobs and config. The attestations' config is the empty descriptor `44136fa…`.
- **`Writing manifest list to image destination`** and **`Storing list signatures`**: the index goes last.

```console runnable
$ jq -c '.manifests[]' transfer/layout/index.json; ls transfer/layout/blobs/sha256 | wc -l; du -sh transfer/layout
{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"sha256:91e88c99975027c3f52ad8a2db9adbec41411157496d3a42f3e5e9d65f8a90e2","size":1607,"annotations":{"org.opencontainers.image.ref.name":"team/web:3"}}
14
7.6M	transfer/layout
```

One entry, the index `91e88c…` under `team/web:3`. Fourteen blobs, 7.6 MB. Into one file, with its checksum:

```console runnable
$ tar -C transfer/layout -cf transfer/bundle.tar . && cd transfer && sha256sum bundle.tar > bundle.tar.sha256 && cat bundle.tar.sha256 && ls -l | awk 'NR > 1 {print $5, $9}'
0b06ac01e3a812869b4523b4165360e58ecf6afa926e9493997f541610e7c193  bundle.tar
7940096 bundle.tar
77 bundle.tar.sha256
4096 layout
```

`bundle.tar`, 7940096 bytes, and `bundle.tar.sha256`. These two files cross the gap. On the other side, check, unpack and push:

```console runnable
$ mkdir -p isolated && cp transfer/bundle.tar transfer/bundle.tar.sha256 isolated/ && cd isolated && sha256sum -c bundle.tar.sha256 && mkdir layout && tar -C layout -xf bundle.tar && skopeo copy -q --multi-arch all --dest-tls-verify=false oci:layout:team/web:3 docker://localhost:5004/team/web:3 && crane digest --insecure localhost:5004/team/web:3
bundle.tar: OK
sha256:91e88c99975027c3f52ad8a2db9adbec41411157496d3a42f3e5e9d65f8a90e2
```

- **`bundle.tar: OK`**: the file arrived whole.
- `skopeo copy --multi-arch all` from the layout to the inside registry.
- **`91e88c…`**: the same digest on both sides.

A damaged file is caught before anything is pushed:

```console runnable
$ printf x >> isolated/bundle.tar; cd isolated && sha256sum -c bundle.tar.sha256; echo "exit $?"
bundle.tar: FAILED
sha256sum: WARNING: 1 of 1 computed checksums did NOT match
exit 1
```

**`FAILED`**, and exit 1, which stops a script chained with `&&`.

When the other side has a daemon and no registry, load an archive with a full name:

```console runnable
$ skopeo copy -q --multi-arch all oci:transfer/layout:team/web:3 oci-archive:web.tar:registry.isolated/team/web:3 && docker load -i web.tar && docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}' registry.isolated/team/web; docker image inspect -f '{{.Id}}' registry.isolated/team/web:3
Loaded image: registry.isolated/team/web:3
registry.isolated/team/web:3 91e88c999750
sha256:91e88c99975027c3f52ad8a2db9adbec41411157496d3a42f3e5e9d65f8a90e2
```

- **`Loaded image: registry.isolated/team/web:3`**, and the image is listed.
- The ID is the index digest, `91e88c…`: with the containerd image store, the digest survives a load.

```console runnable
$ docker run --rm registry.isolated/team/web:3 cat /multi; docker rmi registry.isolated/team/web:3 | tail -1
multi
Deleted: sha256:91e88c99975027c3f52ad8a2db9adbec41411157496d3a42f3e5e9d65f8a90e2
```

The arm64 image runs, and prints the file its build wrote.

### Many images with skopeo sync

`skopeo sync` copies whole repositories. "Differently from other skopeo commands, skopeo sync requires both source and destination transports to be specified separately from _source_ and _destination_" (from the docs, *skopeo-sync(1)*). A repository into directories:

```console runnable
$ skopeo sync --src docker --dest dir --src-tls-verify=false localhost:5000/team/api sync1; find sync1 | sort
time="2026-10-05T04:59:19Z" level=info msg="Tag presence check" imagename="localhost:5000/team/api" tagged=false
time="2026-10-05T04:59:19Z" level=info msg="Getting tags" image="localhost:5000/team/api"
time="2026-10-05T04:59:19Z" level=info msg="Copying image ref 1/2" from="docker://localhost:5000/team/api:1" to="dir:sync1/api:1"
Getting image source signatures
Copying blob sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
Copying config sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
Writing manifest to image destination
time="2026-10-05T04:59:19Z" level=info msg="Copying image ref 2/2" from="docker://localhost:5000/team/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f" to="dir:sync1/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"
Getting image source signatures
Copying blob sha256:1595053739d5caaccbe1e313c548dca760d2a8290db6e65ff4d43e5b38b8f1b5
Copying config sha256:44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
Writing manifest to image destination
time="2026-10-05T04:59:19Z" level=info msg="Synced 2 images from 1 sources"
sync1
sync1/api:1
sync1/api:1/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
sync1/api:1/e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547
sync1/api:1/manifest.json
sync1/api:1/version
sync1/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
sync1/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f/1595053739d5caaccbe1e313c548dca760d2a8290db6e65ff4d43e5b38b8f1b5
sync1/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f/44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a
sync1/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f/manifest.json
sync1/api:sha256-2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f/version
```

- **`Getting tags`**: every tag of `team/api` is copied.
- **`sync1/api:1/`**: "One directory per source 'image:tag' is created for each copied image" (from the docs), in the `dir:` format. Without `--scoped`, only the last part of the name is kept: `api`, not `team/api`.
- **`api:sha256-2e1a…`**: the fallback tag of *OCI artifacts and referrers*, copied as if it were an image. skopeo read the referrers index as a multi-platform image, and copied the one manifest in it, the SBOM, with its empty config `44136fa…`.

A list of images in a YAML file, into the inside registry, every platform with `-a`:

```console runnable
$ printf 'localhost:5000:\n  tls-verify: false\n  images:\n    team/api:\n      - "1"\n    team/web:\n      - "3"\n    team/tools: []\n' > images.yaml; cat images.yaml; skopeo sync -a --src yaml --dest docker --dest-tls-verify=false images.yaml localhost:5004/mirror 2>&1 | grep -v -e '^Copying' -e '^Getting' -e '^Writing'; crane catalog --insecure localhost:5004
localhost:5000:
  tls-verify: false
  images:
    team/api:
      - "1"
    team/web:
      - "3"
    team/tools: []
time="2026-10-05T04:59:19Z" level=info msg="Processing repo" registry="localhost:5000" repo=team/api
time="2026-10-05T04:59:19Z" level=info msg="Processing repo" registry="localhost:5000" repo=team/web
time="2026-10-05T04:59:19Z" level=info msg="Processing repo" registry="localhost:5000" repo=team/tools
time="2026-10-05T04:59:19Z" level=info msg="Querying registry for image tags" registry="localhost:5000" repo=team/tools
time="2026-10-05T04:59:19Z" level=info msg="Getting tags" image="localhost:5000/team/tools"
time="2026-10-05T04:59:19Z" level=info msg="Copying image ref 1/1" from="docker://localhost:5000/team/api:1" to="docker://localhost:5004/mirror/api:1"
time="2026-10-05T04:59:19Z" level=info msg="Copying image ref 1/1" from="docker://localhost:5000/team/web:3" to="docker://localhost:5004/mirror/web:3"
Storing list signatures
time="2026-10-05T04:59:19Z" level=info msg="Copying image ref 1/1" from="docker://localhost:5000/team/tools:2" to="docker://localhost:5004/mirror/tools:2"
time="2026-10-05T04:59:19Z" level=info msg="Synced 3 images from 3 sources"
mirror/api
mirror/tools
mirror/web
```

- Under the registry, **`images`** maps each repository to a list of tags. **`team/tools: []`** means every tag.
- **`tls-verify: false`** for the plain-HTTP lab registry.
- **`localhost:5004/mirror/api:1`**: again only the last part of the name, under the destination's prefix.
- **`Storing list signatures`** for `team/web:3`, an index.

```console runnable
$ for i in team/api:1 team/tools:2 team/web:3; do echo "$i $(crane digest --insecure localhost:5000/$i | cut -c8-19) $(crane digest --insecure localhost:5004/mirror/${i#team/} | cut -c8-19)"; done
team/api:1 2e1a7aa4cbc4 2e1a7aa4cbc4
team/tools:2 bd44eb136a95 bd44eb136a95
team/web:3 f19624cbc6d6 f19624cbc6d6
```

The same digests on both sides, for the single manifests and for the index.

### What refers to the image

skopeo and crane copy the image, not what refers to it:

```console runnable
$ skopeo copy -q --src-tls-verify=false --dest-tls-verify=false docker://localhost:5000/team/api:1 docker://localhost:5004/plain/api:1; oras discover --plain-http localhost:5004/plain/api:1
localhost:5004/plain/api@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
```

`plain/api:1` has no referrers, though `team/api:1` has an SBOM. `oras cp -r` copies both into a layout:

```console runnable
$ oras cp -r --from-plain-http localhost:5000/team/api:1 --to-oci-layout transfer/layout:api-1; oras discover --oci-layout transfer/layout:api-1
Copying 44136fa355b3 application/vnd.oci.empty.v1+json
Copying e09dd31eab4f application/vnd.oci.image.config.v1+json
Copying 1595053739d5 sbom.spdx.json
Copied  1595053739d5 sbom.spdx.json
Copying 16fc4f52163f application/vnd.oci.image.layer.v1.tar+gzip
Copied  44136fa355b3 application/vnd.oci.empty.v1+json
Copied  e09dd31eab4f application/vnd.oci.image.config.v1+json
Copied  16fc4f52163f application/vnd.oci.image.layer.v1.tar+gzip
Copying 2e1a7aa4cbc4 application/vnd.oci.image.manifest.v1+json
Copied  2e1a7aa4cbc4 application/vnd.oci.image.manifest.v1+json
Copying 0d22bb53ca38 application/vnd.oci.image.manifest.v1+json
Copied  0d22bb53ca38 application/vnd.oci.image.manifest.v1+json
Copied [registry] localhost:5000/team/api:1 => [oci-layout] transfer/layout:api-1
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
transfer/layout@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:0d22bb53ca38bec26eda7e0611f98059ab33ff4bd9dbb617840650b4d05a9cce
        └── [annotations]
            └── org.opencontainers.image.created: "2026-10-05T04:59:19Z"
```

- **`Copying`/`Copied`** for every blob and both manifests: the image's `2e1a…` and the SBOM's `0d22bb…`.
- **`[oci-layout] transfer/layout:api-1`**: the destination is a layout.
- `oras discover --oci-layout` finds the SBOM in it.

How the layout holds the referrer:

```console runnable
$ jq -c '.manifests[] | {digest: .digest[7:19], name: .annotations["org.opencontainers.image.ref.name"], artifactType}' transfer/layout/index.json
{"digest":"2e1a7aa4cbc4","name":"api-1","artifactType":null}
{"digest":"0d22bb53ca38","name":null,"artifactType":"application/spdx+json"}
```

The image has the ref name `api-1`. The SBOM has none, only its `artifactType`: an OCI layout has no referrers API and no fallback tag, and oras lists referrers in `index.json` itself.

oras splits a layout reference at its **last** colon, unlike skopeo, which splits at the first:

```console runnable
$ oras cp --from-plain-http localhost:5000/team/api:1 --to-oci-layout transfer/x:team/api:1 | tail -1; ls transfer
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
layout
x:team
```

`transfer/x:team/api:1` became the directory `transfer/x:team/api` and the tag `1`: `ls` shows `x:team`. The parser (from the source, `cmd/oras/internal/fileref/unix.go` in oras v1.3.0):

```go
func Parse(reference string, defaultMetadata string) (filePath, metadata string, err error) {
	i := strings.LastIndex(reference, ":")
	if i < 0 {
		filePath, metadata = reference, defaultMetadata
	} else {
		filePath, metadata = reference[:i], reference[i+1:]
	}
	if filePath == "" {
		return "", "", fmt.Errorf("found empty file path in %q", reference)
	}
	return filePath, metadata, nil
}
```

Name the image in an oras layout with a plain tag, such as `api-1`. On the other side:

```console runnable
$ oras cp -r --from-oci-layout transfer/layout:api-1 --to-plain-http localhost:5004/team/api:1 | tail -1; oras discover --plain-http localhost:5004/team/api:1 | grep -v -e annotations -e created
Digest: sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
localhost:5004/team/api@sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f
└── application/spdx+json
    └── sha256:0d22bb53ca38bec26eda7e0611f98059ab33ff4bd9dbb617840650b4d05a9cce
```

The image and its SBOM, with the same digests.

Record the digests you sent, and compare them on arrival: the transfer is correct when they match.

## Practice

```task
id: export-bundle
title: Pack an image for the air gap
goal: |
  The registry on port 5000 has **team/api:1**. Copy it into the OCI layout directory `~/lab/reg/offline/layout` under the name **team/api:1**, with the same digest, and pack the layout into `~/lab/reg/offline/bundle.tar`.
hints:
  - "`skopeo copy --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/home/learner/lab/reg/offline/layout:team/api:1`."
  - "`tar -C DIR -cf FILE .` packs the directory's contents, not the directory."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  rm -rf /home/learner/lab/reg/offline && mkdir -p /home/learner/lab/reg/offline
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  crane digest --insecure localhost:5000/team/api:1 >/dev/null 2>&1 || { docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null; }
checks:
  - name: The layout has team/api:1 with the registry's digest
    run: '[ "$(skopeo inspect oci:/home/learner/lab/reg/offline/layout:team/api:1 | jq -r .Digest)" = "$(crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
  - name: bundle.tar is the layout, at its top level
    run: tar -tf /home/learner/lab/reg/offline/bundle.tar | sed 's|^\./||' | grep -x -e oci-layout -e index.json | sort
    expect: |-
      index.json
      oci-layout
solution: |
  skopeo copy --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/home/learner/lab/reg/offline/layout:team/api:1
  tar -C /home/learner/lab/reg/offline/layout -cf /home/learner/lab/reg/offline/bundle.tar .
```

```task
id: import-bundle
title: Unpack it on the other side
node: 2
goal: |
  node2 plays the isolated site. Its registry, **inside**, runs on port 5000 of node2. Bring `~/lab/reg/offline/bundle.tar` over from node1, and put **team/api:1** into node2's registry with the same digest it has on node1's, without pulling from node1's registry.
hints:
  - "`scp node1:/home/learner/lab/reg/offline/bundle.tar …`, then unpack it into a directory."
  - "`skopeo copy --dest-tls-verify=false oci:DIR:team/api:1 docker://localhost:5000/team/api:1`."
setup: |
  ssh node1 sh -s <<'EOF'
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg/offline
  docker pull -q alpine:3.22 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  crane digest --insecure localhost:5000/team/api:1 >/dev/null 2>&1 || { docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null; }
  if [ ! -f /home/learner/lab/reg/offline/bundle.tar ]; then
    skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/api:1 oci:/home/learner/lab/reg/offline/layout:team/api:1
    tar -C /home/learner/lab/reg/offline/layout -cf /home/learner/lab/reg/offline/bundle.tar .
  fi
  EOF
  docker rm -f inside >/dev/null 2>&1
  docker run -d --name inside -p 5000:5000 registry:3 >/dev/null
  rm -rf /home/learner/lab/reg/offline && mkdir -p /home/learner/lab/reg/offline
checks:
  - name: inside has team/api:1 with node1's digest
    run: '[ "$(crane digest --insecure localhost:5000/team/api:1)" = "$(ssh node1 crane digest --insecure localhost:5000/team/api:1)" ] && echo same'
    expect: same
    within: 4
  - name: The bundle is on node2
    run: tar -tf /home/learner/lab/reg/offline/bundle.tar | sed 's|^\./||' | grep -cx oci-layout
    expect: "1"
solution: |
  scp node1:/home/learner/lab/reg/offline/bundle.tar /home/learner/lab/reg/offline/bundle.tar
  mkdir -p /home/learner/lab/reg/offline/layout
  tar -C /home/learner/lab/reg/offline/layout -xf /home/learner/lab/reg/offline/bundle.tar
  skopeo copy --dest-tls-verify=false oci:/home/learner/lab/reg/offline/layout:team/api:1 docker://localhost:5000/team/api:1
```

```exercise
id: sync-list
title: Copy a list of images
prompt: |
  Write `~/lab/reg/offline/sync.sh`, which reads image names from `~/lab/reg/offline/images.txt`, one per line, such as `team/api:1`, and copies each one from the registry at `localhost:5000` into the OCI layout `~/lab/reg/offline/many`, under the same name, with every platform. The checks run it and compare digests.
file: /home/learner/lab/reg/offline/sync.sh
lang: shell
starter: |
  #!/bin/sh
  # copies every image listed in images.txt into the layout "many"
  set -e
  cd /home/learner/lab/reg/offline
lint:
  - name: Reads images.txt
    match: '(<|cat)[^\n]*images\.txt'
  - name: Copies every platform
    match: (--multi-arch[ =]all|--all\b|-a\b)
before: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  docker pull -q alpine:3.22 >/dev/null
  docker pull -q busybox:1.36 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag alpine:3.22 localhost:5000/team/api:1 && docker push -q localhost:5000/team/api:1 >/dev/null
  docker tag busybox:1.36 localhost:5000/team/tools:2 && docker push -q localhost:5000/team/tools:2 >/dev/null
  mkdir -p /home/learner/lab/reg/offline/multi && printf 'FROM alpine:3.22\nRUN echo multi > /multi\n' > /home/learner/lab/reg/offline/multi/Dockerfile
  docker build -q -t localhost:5000/team/web:3 /home/learner/lab/reg/offline/multi >/dev/null && docker push -q localhost:5000/team/web:3 >/dev/null
  printf 'team/api:1\nteam/tools:2\nteam/web:3\n' > /home/learner/lab/reg/offline/images.txt
  rm -rf /home/learner/lab/reg/offline/many
checks:
  - name: sync.sh copies every listed image with its digest
    run: |-
      sh /home/learner/lab/reg/offline/sync.sh >/dev/null 2>&1
      for i in team/api:1 team/tools:2 team/web:3; do
        [ "$(skopeo inspect --raw oci:/home/learner/lab/reg/offline/many:$i | sha256sum | cut -d' ' -f1)" = "$(crane digest --insecure localhost:5000/$i | cut -d: -f2)" ] && echo "$i same"
      done
    expect: |-
      team/api:1 same
      team/tools:2 same
      team/web:3 same
setup: mkdir -p /home/learner/lab/reg/offline
solution: |
  #!/bin/sh
  # copies every image listed in images.txt into the layout "many"
  set -e
  cd /home/learner/lab/reg/offline
  while read -r image; do
    [ -n "$image" ] || continue
    skopeo copy --multi-arch all --src-tls-verify=false "docker://localhost:5000/$image" "oci:/home/learner/lab/reg/offline/many:$image"
  done < images.txt
```

```task
id: load-named
title: Load an archive under a name Docker can see
goal: |
  `~/lab/reg/offline/tools.tar` is an OCI archive of **team/tools:2** whose ref name is just `tools`. Load it into node1's Docker so that `docker image inspect registry.lab/team/tools:2` shows it with the archive's digest, and leave no image named plain `tools` in the containerd store.
hints:
  - "Loaded as it is, the image is stored under the bare name `tools`, which Docker never looks up."
  - "`skopeo copy oci-archive:IN oci-archive:OUT:registry.lab/team/tools:2` gives the archive a full name."
  - "`sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images ls -q` lists the stored names, and `images rm tools` removes a stray one: the socket is root's."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
  docker start registry >/dev/null
  mkdir -p /home/learner/lab/reg/offline && cd /home/learner/lab/reg/offline
  docker pull -q busybox:1.36 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5000/v2/ && break; sleep 1; done
  docker tag busybox:1.36 localhost:5000/team/tools:2 && docker push -q localhost:5000/team/tools:2 >/dev/null
  docker rmi localhost:5000/team/tools:2 >/dev/null
  sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images rm tools >/dev/null 2>&1
  docker rmi registry.lab/team/tools:2 >/dev/null 2>&1
  rm -f tools.tar tools-named.tar
  skopeo copy -q --src-tls-verify=false docker://localhost:5000/team/tools:2 oci-archive:tools.tar:tools
  skopeo inspect oci-archive:tools.tar | jq -r .Digest > .tools-digest
checks:
  - name: registry.lab/team/tools:2 has the archive's digest
    run: '[ "$(docker image inspect -f "{{.Id}}" registry.lab/team/tools:2 2>/dev/null)" = "$(cat /home/learner/lab/reg/offline/.tools-digest)" ] && echo same'
    expect: same
  - name: No image is stored under the bare name tools
    run: sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images ls -q | grep -cx tools
    expect: "0"
solution: |
  cd /home/learner/lab/reg/offline
  skopeo copy oci-archive:tools.tar oci-archive:tools-named.tar:registry.lab/team/tools:2
  docker load -i tools-named.tar
  sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images rm tools 2>/dev/null || true
```

```mistakes Common mistakes
- **Copying one platform of an image that is referenced by digest.** The index digest is not there on the other side. Use `--multi-arch all`, or crane copy.
- **A layout ref name without a registry host.** `docker load` says `Loaded image: b1:latest`, stores the bare name `b1`, and Docker can't find it.
- **Carrying images as docker-archive or through docker-daemon.** The manifest is rebuilt and the digest changes.
- **Recompressing on the way.** Converting layers, for example to zstd, changes their digests and the manifest's. With `--preserve-digests`, skopeo skips the recompression without a word.
- **Trusting `--multi-arch index-only` into a layout.** It succeeds, with an index whose manifests are missing.
- **Taring the directory instead of its contents.** The layout must be at the top of the archive.
- **Skipping the checksum.** A damaged bundle still unpacks. `sha256sum -c` catches it before anything is pushed.
- **Leaving the SBOM and signatures behind.** skopeo and crane copy the image only. `oras cp -r` brings its referrers, into a layout and out of it.
- **Naming an oras layout image `team/api:1`.** oras splits at the last colon and makes a directory `layout:team/api`.
```
