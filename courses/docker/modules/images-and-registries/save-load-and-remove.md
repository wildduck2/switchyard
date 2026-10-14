---
id: save-load-and-remove
title: Saving, loading, and removing images
summary: "Pack images into files and unpack them on a real engine, blob by blob: what docker save writes (the OCI layout, index.json, manifest.json, attestations), compression, saving by ID, by repository and by platform, and why export is not save. Then remove images with every conflict a container causes (untag against delete, -f, dangling placeholders, hard and soft conflicts), and prune dangling and unused images with every filter, including where Docker 29 differs from the docs."
minutes: 35
objectives:
  - Save one or more images to a tar file, compressed or not, and load them back
  - Read a saved archive blob by blob, and predict which platforms and names it carries
  - Explain the difference between untagging and deleting an image
  - Handle the conflict when a container still uses an image, and know what -f really does
  - Say where dangling images come from on the containerd store, and prune them
  - Prune unused images with label and until filters, and check disk use with docker system df
sources:
  - title: docker image save
    url: https://docs.docker.com/reference/cli/docker/image/save/
  - title: docker image load
    url: https://docs.docker.com/reference/cli/docker/image/load/
  - title: docker image rm
    url: https://docs.docker.com/reference/cli/docker/image/rm/
  - title: docker image prune
    url: https://docs.docker.com/reference/cli/docker/image/prune/
  - title: docker image ls
    url: https://docs.docker.com/reference/cli/docker/image/ls/
  - title: docker system df
    url: https://docs.docker.com/reference/cli/docker/system/df/
resources:
  - title: "Prune unused Docker objects"
    url: https://docs.docker.com/engine/manage-resources/pruning/
    kind: docs
    note: "Images, containers, volumes, networks and build cache: what each prune command removes and how to filter it."
  - title: "OCI image layout"
    url: https://github.com/opencontainers/image-spec/blob/main/image-layout.md
    kind: spec
    note: "The folder structure inside a docker save tar file: oci-layout, index.json and blobs."
  - title: "moby: daemon/containerd/image_delete.go"
    url: https://github.com/moby/moby/blob/master/daemon/containerd/image_delete.go
    kind: reference
    note: "The conflict rules for docker image rm on the containerd store, quoted in this lesson."
---

Sometimes there is no registry in reach: an offline machine, a customer's network, a bug report with the exact image attached. And sooner or later the disk fills up with images nobody uses. This lesson, on Docker 29.8.1 with the containerd image store, packs images into files and unpacks them, blob by blob; removes images, with every conflict a container can cause; and clears dangling and unused images, with every filter `prune` has. In several places Docker's behavior doesn't match the docs, and the lesson says where.

## Images as files

`docker save` "produces a tarred repository to the standard output stream. Contains all parent layers, and all tags + versions, or specified `repo:tag`, for each argument provided" (from the docs). With `-o` (`--output`) it writes to a file instead.

```console runnable
$ cd /home/learner/lab/sv && docker save alpine:3.22 -o alpine.tar && tar -tf alpine.tar | grep -v '^blobs/sha256/.'; tar -tf alpine.tar | grep -c '^blobs/sha256/.'
blobs/
blobs/sha256/
index.json
manifest.json
oci-layout
8
```

The archive is an **OCI image layout**: three files and a `blobs/sha256/` folder that holds 8 blobs, each named by its digest. Here is each blob, with its size and the `mediaType` field when the blob is JSON that has one:

```console runnable
$ cd /home/learner/lab/sv && docker save alpine:3.22 -o alpine.tar && mkdir x && tar -xf alpine.tar -C x && for f in x/blobs/sha256/*; do t=$(jq -r '.mediaType // "(no mediaType)"' $f 2>/dev/null) || t='(not JSON)'; echo "$(basename $f | cut -c1-12) $(stat -c %s $f) $t"; done
16fc4f52163f 4123084 (not JSON)
237cf59f8e65 80407 (no mediaType)
2e1a7aa4cbc4 1025 application/vnd.oci.image.manifest.v1+json
37a98a5c0ed3 5096 (no mediaType)
5291449c3df7 9218 application/vnd.oci.image.index.v1+json
5c31d5314188 838 application/vnd.oci.image.manifest.v1+json
979cef6b79af 241 (no mediaType)
e09dd31eab4f 627 (no mediaType)
```

```console runnable
$ cd /home/learner/lab/sv && jq -c '.manifests[] | {digest: .digest[7:19], platform: "\(.platform.os)/\(.platform.architecture)", type: .annotations["vnd.docker.reference.type"]}' x/blobs/sha256/5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
{"digest":"3e9b4b680bfc","platform":"linux/amd64","type":null}
{"digest":"136a7e91b81e","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"450c744b1ef4","platform":"linux/arm","type":null}
{"digest":"f46290174829","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"947bab19f99a","platform":"linux/arm","type":null}
{"digest":"139bbf958aa5","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"2e1a7aa4cbc4","platform":"linux/arm64","type":null}
{"digest":"5c31d5314188","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"1136d3a02432","platform":"linux/386","type":null}
{"digest":"fac6ecbe38df","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"d3f9354d41e5","platform":"linux/ppc64le","type":null}
{"digest":"e6529a469f2e","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"ddd567990d0f","platform":"linux/riscv64","type":null}
{"digest":"d66f3df088e4","platform":"unknown/unknown","type":"attestation-manifest"}
{"digest":"5fd1c1a839a5","platform":"linux/s390x","type":null}
{"digest":"8b078795f726","platform":"unknown/unknown","type":"attestation-manifest"}
```

The `9218`-byte blob, `5291449c3df7`, is the image index: the image ID. It lists 16 manifests: 8 platforms, each followed by its attestation manifest (`unknown/unknown`, type `attestation-manifest`). Only 3 of those 16 are in the archive. `docker save` writes what the store **has**, and this store has one platform:

```console runnable
$ cd /home/learner/lab/sv && docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       13.4MB         4.21MB
├─ linux/amd64          3e9b4b680bfc           0B             0B
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

`linux/arm64/v8` is the only platform with content. The others are listed in the index, at `0B`. So the 8 blobs are:

| Blob | Size | What it is |
|---|---|---|
| `5291449c3df7` | 9,218 | the image index (the image ID) |
| `2e1a7aa4cbc4` | 1,025 | the `linux/arm64` image manifest |
| `e09dd31eab4f` | 627 | its image config (`architecture`, `Env`, `Cmd`, history) |
| `16fc4f52163f` | 4,123,084 | its one layer, compressed (so not JSON) |
| `5c31d5314188` | 838 | the arm64 attestation manifest |
| `979cef6b79af` | 241 | the attestation manifest's config |
| `237cf59f8e65` | 80,407 | an attestation layer |
| `37a98a5c0ed3` | 5,096 | an attestation layer |

What the two attestation layers are:

```console runnable
$ cd /home/learner/lab/sv && jq -c '{config: .config.digest[7:19], configType: .config.mediaType}, (.layers[] | {digest: .digest[7:19], size, mediaType, predicate: .annotations["in-toto.io/predicate-type"]})' x/blobs/sha256/5c31d531*
{"config":"979cef6b79af","configType":"application/vnd.oci.image.config.v1+json"}
{"digest":"237cf59f8e65","size":80407,"mediaType":"application/vnd.in-toto+json","predicate":"https://spdx.dev/Document"}
{"digest":"37a98a5c0ed3","size":5096,"mediaType":"application/vnd.in-toto+json","predicate":"https://slsa.dev/provenance/v0.2"}
```

- **`237cf59f8e65`**: an `in-toto+json` statement with predicate `https://spdx.dev/Document`: an **SBOM**, the list of packages in the image.
- **`37a98a5c0ed3`**: predicate `https://slsa.dev/provenance/v0.2`: **provenance**, how the image was built.

Both came with the pull, and both stay with the image in the file (*Image provenance and scanning basics* in [[security]] reads them field by field).

### index.json, manifest.json, oci-layout

```console runnable
$ cd /home/learner/lab/sv && tar -xOf alpine.tar index.json | jq -c '.manifests[] | {mediaType, digest: .digest[0:19], size, annotations}'
{"mediaType":"application/vnd.oci.image.index.v1+json","digest":"sha256:5291449c3df7","size":9218,"annotations":{"containerd.io/distribution.source.docker.io":"library/alpine","io.containerd.image.name":"docker.io/library/alpine:3.22","org.opencontainers.image.ref.name":"3.22"}}
```

`index.json` is the entry point: one descriptor, the image index `5291449c3df7`, with three annotations:

- **`io.containerd.image.name`**: `docker.io/library/alpine:3.22`, the full name. `docker load` gives the image this name.
- **`org.opencontainers.image.ref.name`**: `3.22`, the tag, the annotation the OCI image layout uses for names.
- **`containerd.io/distribution.source.docker.io`**: `library/alpine`, the repository the content came from.

```console runnable
$ cd /home/learner/lab/sv && tar -xOf alpine.tar manifest.json | jq -c '.[] | {Config: .Config[0:25], RepoTags, Layers: [.Layers[] | .[0:25]]}'; tar -xOf alpine.tar oci-layout; echo
{"Config":"blobs/sha256/e09dd31eab4f","RepoTags":["alpine:3.22"],"Layers":["blobs/sha256/16fc4f52163f"]}
{"imageLayoutVersion":"1.0.0"}
```

- **`manifest.json`**: Docker's own list of the images in the archive, one entry per image: the config, the tags (`RepoTags`) and the layers, each as a path inside the tar. Only the arm64 image is listed, the one platform with content.
- **`oci-layout`**: `{"imageLayoutVersion":"1.0.0"}`, which marks the folder as an OCI image layout, version 1.0.0.

### Compressed

```console runnable
$ cd /home/learner/lab/sv && docker save alpine:3.22 | gzip > alpine.tar.gz && ls -l alpine.tar alpine.tar.gz | awk '{print $5, $NF}'
4232192 alpine.tar
4129951 alpine.tar.gz
```

`docker save` writes plain tar. Piped through `gzip`, the file goes from 4,232,192 to 4,129,951 bytes, only 2% smaller: almost all of it is the layer, which is already compressed (the tree above shows a `CONTENT SIZE` of 4.12MB, against 13.3MB of `DISK USAGE` once unpacked).

### Load it back

`docker load` will "load an image or repository from a tar archive (even if compressed with gzip, bzip2, xz or zstd) from a file or STDIN. It restores both images and tags" (from the docs).

```console runnable
$ cd /home/learner/lab/sv && docker rmi alpine:3.22 && docker load -i alpine.tar.gz && docker image ls alpine:3.22
Untagged: alpine:3.22
Deleted: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Loaded image: alpine:3.22
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   5291449c3df7       13.4MB         4.21MB
```

`docker rmi` deletes `alpine:3.22` from the store. `docker load -i` (`--input`) reads the gzip file without being told it is compressed, and prints `Loaded image: alpine:3.22`. The ID is `5291449c3df7` again: same content, same digest.

```console runnable
$ cd /home/learner/lab/sv && docker load < alpine.tar
Loaded image: alpine:3.22
```

Without `-i`, `docker load` reads the archive from standard input.

### By ID, by repository, several at once

```console runnable
$ cd /home/learner/lab/sv && docker save $(docker image inspect -f '{{.Id}}' alpine:3.22) -o byid.tar && tar -xOf byid.tar manifest.json | jq -c '.[].RepoTags'
null
```

Saved **by ID**, the archive has no names: `RepoTags` is `null`.

```console runnable
$ cd /home/learner/lab/sv && docker save $(docker image inspect -f '{{.Id}}' alpine:3.22) -o byid.tar && docker load -i byid.tar
Loaded image ID: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
```

And `docker load` says `Loaded image ID:`, not `Loaded image:`. Load an archive saved by ID somewhere else, and the image arrives with no name: tag it yourself.

```console runnable
$ cd /home/learner/lab/sv && docker tag alpine:3.22 learn/a:1 && docker tag alpine:3.22 learn/a:2 && docker save learn/a -o repo.tar && tar -xOf repo.tar manifest.json | jq -c '.[].RepoTags'; tar -xOf repo.tar index.json | jq -r '.manifests[].annotations["io.containerd.image.name"]'
["learn/a:1","learn/a:2"]
docker.io/learn/a:1
docker.io/learn/a:2
```

Saved by **repository** (`learn/a`, no tag), the archive holds every tag of it: `learn/a:1` and `learn/a:2`, both in `manifest.json` and as two entries in `index.json`.

```console runnable
$ cd /home/learner/lab/sv && docker rmi learn/a:1 learn/a:2 >/dev/null && docker load -q -i repo.tar
Loaded image: learn/a:1
Loaded image: learn/a:2
```

`-q` (`--quiet`) "suppress the load output" (from the docs): the progress output. The `Loaded image` lines are still printed, one per tag.

```console runnable
$ cd /home/learner/lab/sv && docker tag alpine:3.22 learn/a:1 && docker tag busybox learn/b:1 && docker save learn/a:1 learn/b:1 -o two.tar && docker rmi learn/a:1 learn/b:1 && docker load -i two.tar
Untagged: learn/a:1
Untagged: learn/b:1
Loaded image: learn/a:1
Loaded image: learn/b:1
```

Several images in one archive: list them all after `docker save`. `docker load` restores each.

### One platform

"By default, `docker save` saves all platform variants that are present in the daemon's image store. Use the `--platform` option to specify which platform variant of the image to save. An error is produced if the given platform is not present in the local image store" (from the docs).

```console runnable
$ cd /home/learner/lab/sv && docker save --platform linux/amd64 alpine:3.22 -o amd.tar; echo "exit $?"
Error response from daemon: no suitable export target found: image with reference alpine:3.22 was found but does not provide the specified platform (linux/amd64)
exit 1
```

`linux/amd64` is in alpine's index, but not in this store: `does not provide the specified platform`, exit 1.

```console runnable
$ cd /home/learner/lab/sv && docker save --platform linux/arm64 alpine:3.22 -o arm.tar && tar -tf arm.tar | grep '^blobs/sha256/.' | cut -c1-25; tar -xOf arm.tar index.json | jq -c '.manifests[] | {mediaType, digest: .digest[0:19], size}'
blobs/sha256/16fc4f52163f
blobs/sha256/237cf59f8e65
blobs/sha256/2e1a7aa4cbc4
blobs/sha256/37a98a5c0ed3
blobs/sha256/5c31d5314188
blobs/sha256/979cef6b79af
blobs/sha256/e09dd31eab4f
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:2e1a7aa4cbc4","size":1025}
{"mediaType":"application/vnd.oci.image.manifest.v1+json","digest":"sha256:5c31d5314188","size":838}
```

With `--platform linux/arm64`: 7 blobs, not 8. The index `5291449c3df7` is gone, and `index.json` lists the arm64 image manifest and its attestation manifest directly. Unlike `docker push --platform` (*Tagging and pushing to a registry*), the attestation is kept.

```console runnable
$ cd /home/learner/lab/sv && docker load --platform linux/amd64 -i alpine.tar; echo "exit $?"
requested platform(s) ([linux/amd64]) found, but some content is missing: NotFound: content digest sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764: not found
exit 1
```

`docker load --platform` reads one platform out of an archive, and it has to be there: alpine's index lists `linux/amd64`, so the platform is `found`, but its manifest `3e9b4b680bfc` isn't in the file: `some content is missing`.

### export is not save

```console runnable
$ cd /home/learner/lab/sv && docker run --rm alpine:3.22 true && docker export $(docker create alpine:3.22) -o rootfs.tar && ls -l rootfs.tar | awk '{print $5, $NF}' && tar -tf rootfs.tar | head -5 && docker load -i rootfs.tar; docker container prune -f >/dev/null
8825856 rootfs.tar
.dockerenv
bin/
bin/arch
bin/ash
bin/base64
unrecognized image format
```

`docker export` writes a **container's filesystem**: a flat tar of files (`.dockerenv`, `bin/`, ...), no manifest, no config, no history. `docker load` refuses it: `unrecognized image format`. A filesystem tar becomes an image with `docker import`: one layer, and none of the image configuration (no `Env`, no `Cmd`) except what `-c` sets (*Creating an image from a container*).

```quiz
id: save-what
question: You run `docker save alpine:3.22 -o a.tar` on an arm64 machine that pulled alpine normally. What is in `a.tar`?
options:
  - Every platform alpine publishes, so the file works on any machine
  - text: The image index, plus the arm64 image and its attestations, the only content in the store
    correct: true
  - Only the arm64 layer, as a flat filesystem
  - Only the image config
explain: "`docker save` writes the content the store holds. The index still lists every platform, but only the arm64 manifest, config and layer, and its attestation, are in the file."
```

```quiz
id: load-by-id
question: "`docker load` prints `Loaded image ID: sha256:5291...` instead of `Loaded image: alpine:3.22`. Why?"
options:
  - The archive is corrupt
  - text: The archive was saved by image ID, so it carries no name
    correct: true
  - The image already existed
  - The archive was compressed
explain: Saved by ID, `RepoTags` is null and `index.json` has no name annotation. Tag the image after loading it.
```

```quiz
id: export-load
question: "`docker load -i rootfs.tar` fails with `unrecognized image format`. The file came from `docker export`. What do you use instead?"
options:
  - "`docker load --platform`"
  - text: "`docker import`, which turns a filesystem tar into an image"
    correct: true
  - "`docker save`"
  - "`docker cp`"
explain: "`docker export` writes a container's files, not an image. `docker import` makes a one-layer image of them, with no configuration."
```

```command
id: save-gzip
question: Save `alpine:3.22` into a gzip-compressed file named `alpine.tar.gz`, in one line.
accept:
  - docker save alpine:3.22 | gzip > alpine.tar.gz
  - docker image save alpine:3.22 | gzip > alpine.tar.gz
pattern: '^docker (image )?save alpine:3\.22 \| gzip( -[0-9])? > alpine\.tar\.gz$'
```

## Removing images

"If an image has multiple tags, using this command with the tag as a parameter only removes the tag. If the tag is the only one for the image, both the image and the tag are removed. This does not remove images from a registry. You cannot remove an image of a running container unless you use the `-f` option" (from the docs, *docker image rm*).

```console runnable
$ docker tag alpine:3.22 learn/base:1 && docker rmi learn/base:1
Untagged: learn/base:1
```

`learn/base:1` is a second name for alpine's image. Removing it prints only `Untagged`: the image still has `alpine:3.22`.

```console runnable
$ docker tag alpine:3.22 learn/base:1 && docker rmi $(docker image inspect -f '{{.Id}}' alpine:3.22 | cut -c8-19)
Error response from daemon: conflict: unable to delete 5291449c3df7 (must be forced) - image is referenced in multiple repositories
```

The same image **by ID**: an ID means every name, and with two names the daemon refuses: `image is referenced in multiple repositories`, `must be forced`.

### An image a container uses

The daemon sorts conflicts into hard and soft ones (from the source, `daemon/containerd/image_delete.go`):

```go
type conflictType int

const (
	conflictRunningContainer conflictType = 1 << iota
	conflictActiveReference
	conflictStoppedContainer
	conflictHard = conflictRunningContainer
	conflictSoft = conflictActiveReference | conflictStoppedContainer
)
```

A running container is a **hard** conflict. A second name and a stopped container are **soft** ones: `-f` (`--force`) overrides those.

```console runnable
$ ID=$(docker image inspect -f '{{.Id}}' learn/holdme:1); echo $ID | cut -c1-19; docker rmi learn/holdme:1; echo "exit $?"; docker image inspect -f '{{.Id}} {{json .RepoTags}}' $ID | cut -c1-19,72-; docker image ls -a --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -v -E '^(alpine|busybox|registry):'; docker ps --format '{{.Names}} {{.Image}}'
sha256:e427d03c013c
Error response from daemon: conflict: unable to delete learn/holdme:1 (must be forced) - container 94d92dfd6747 is using its referenced image e427d03c013c
exit 1
sha256:e427d03c013c ["learn/holdme:1"]
learn/holdme:1 e427d03c013c
holder learn/holdme:1
```

`learn/holdme:1` is the only name of the image `holder` runs. `docker rmi` refuses, exit 1: `container 94d92dfd6747 is using its referenced image e427d03c013c`. The name and the image are untouched.

```console runnable
$ docker rmi learn/held:1; echo "exit $?"; docker ps -a --format '{{.Names}} {{.Image}}'
Error response from daemon: conflict: unable to delete learn/held:1 (must be forced) - container fffdc6c72f51 is using its referenced image daf31a7023bc
exit 1
stopped learn/held:1
```

A **stopped** container, `stopped`, gives the same conflict.

```console runnable
$ docker rmi -f learn/held:1; echo "exit $?"; docker ps -a --format '{{.Names}} {{.Image}}'; docker start -a stopped; echo "exit $?"
Untagged: learn/held:1
exit 0
stopped daf31a7023bc
exit 0
```

With `-f`, the name goes (`Untagged`), and that's all: no `Deleted`. `docker ps -a` now shows the container's image as an ID, `daf31a7023bc`, and the container still starts. The code behind it (from the source, `image_delete.go`):

```go
		if ctr := i.containers.First(using); ctr != nil {
			if !force {
				// If we removed the repository reference then
				// this image would remain "dangling" and since
				// we really want to avoid that the client must
				// explicitly force its removal.
				return nil, &imageDeleteConflict{
					reference: reference.FamiliarString(parsedRef),
					used:      true,
					message:   fmt.Sprintf("container %s is using its referenced image %s", stringid.TruncateID(ctr.ID), stringid.TruncateID(imgID.String())),
				}
			}

			if len(options.Platforms) > 0 {
				return i.deleteImagePlatforms(ctx, img, imgID, options.Platforms)
			}

			// Delete all images
			if err := i.softImageDelete(ctx, *img, all); err != nil {
				return nil, err
			}

			familiarRef := reference.FamiliarString(parsedRef)
			i.logImageEvent(*img, familiarRef, events.ActionUnTag)
			return []imagetypes.DeleteResponse{{Untagged: familiarRef}}, nil
```

Without `force`: the conflict. With it: `softImageDelete` and an `Untagged` response, never a `Deleted` one. The name goes, the image stays. What happens to it:

```console runnable
$ docker rmi -f learn/holdme:1; echo "exit $?"; docker ps --format '{{.Names}} {{.Image}} {{.Status}}' | sed 's/Up .*/Up/'
Untagged: learn/holdme:1
exit 0
holder 0f124aad87b5 Up
```

The same with a **running** container: `Untagged`, exit 0, and `holder` keeps running from `0f124aad87b5`.

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}'; echo --; docker image ls -a --format '{{.Repository}}:{{.Tag}} {{.ID}}'
registry:3 ddf754342cfc
alpine:3.22 5291449c3df7
busybox:latest fd7dc98638c8
--
<none>:<none> 0f124aad87b5
registry:3 ddf754342cfc
alpine:3.22 5291449c3df7
busybox:latest fd7dc98638c8
```

Plain `docker image ls` doesn't show the image any more. `-a` (`--all`) does: `<none>:<none>`, a **dangling** image, an image with no name.

```console runnable
$ sudo ctr -a /var/run/docker/containerd/containerd.sock -n moby images ls -q
docker.io/library/alpine:3.22
docker.io/library/busybox:latest
docker.io/library/registry:3
moby-dangling@sha256:0f124aad87b5a73152bab950b286ee951d8c2ec3ad370c36d9f57ddfd861b389
```

In containerd's own list (`ctr`, containerd's client, on the daemon's socket, namespace `moby`; `sudo`, because only root can open that socket), the image has a name after all: `moby-dangling@sha256:0f124aad...`. An image in the containerd store is a name pointing to an index or manifest, so Docker keeps a nameless image under a placeholder name.

```console runnable
$ ID=$(docker ps --format '{{.Image}}' --filter name=^holder$); docker rmi $ID; docker rmi -f $ID; echo "exit $?"
Error response from daemon: conflict: unable to delete 0f124aad87b5 (cannot be forced) - image is being used by running container a5c8676b2183
Error response from daemon: conflict: unable to delete 0f124aad87b5 (cannot be forced) - image is being used by running container a5c8676b2183
exit 1
```

By ID, while `holder` runs: `cannot be forced`, the **hard** conflict. `-f` changes nothing.

```console runnable
$ docker image prune -f; docker stop -t 0 holder >/dev/null; docker image prune -f
Total reclaimed space: 0B
Total reclaimed space: 0B
```

`docker image prune` (next section) skips an image a container uses, running or stopped.

```console runnable
$ docker rm holder >/dev/null; docker image prune -f
Deleted Images:
untagged: sha256:0f124aad87b5a73152bab950b286ee951d8c2ec3ad370c36d9f57ddfd861b389
deleted: sha256:0f124aad87b5a73152bab950b286ee951d8c2ec3ad370c36d9f57ddfd861b389

Total reclaimed space: 9.851kB
```

Once the container is gone, `prune` deletes the image.

### The right order

```console runnable
$ docker ps -a --filter ancestor=learn/holdme:1 --format '{{.Names}}'; docker rm -f holder >/dev/null; docker rmi learn/holdme:1
holder
Untagged: learn/holdme:1
Deleted: sha256:4b04093d0461977717bfe558e5e5b23c0f5669c76854f67a0789998fa8987aea
```

`--filter ancestor=` finds every container created from an image. Remove them first, then the image: `Untagged`, then `Deleted`, no `-f`.

```console runnable
$ docker events --since 1791167832 --until $(($(date +%s) + 1)) --filter type=image --format '{{.Action}} {{printf "%.19s" .Actor.ID}} {{.Actor.Attributes.name}}'
create sha256:4b04093d0461 sha256:4b04093d0461977717bfe558e5e5b23c0f5669c76854f67a0789998fa8987aea
tag sha256:4b04093d0461 learn/holdme:1
untag sha256:4b04093d0461 learn/holdme:1
delete sha256:4b04093d0461 sha256:4b04093d0461977717bfe558e5e5b23c0f5669c76854f67a0789998fa8987aea
```

The image events of the whole life: `create` (the commit), `tag`, `untag`, `delete`.

```quiz
id: rmi-one-tag
question: "An image has the names `learn/app:1` and `learn/app:latest`. What does `docker rmi learn/app:1` do?"
options:
  - Deletes the image and both names
  - text: Removes the name `learn/app:1`; the image stays, as `learn/app:latest`
    correct: true
  - Fails, because the image has two names
  - Removes the image from the registry too
explain: A name is removed alone while another name points to the image. Removing the image by ID would fail with `image is referenced in multiple repositories`.
```

```quiz
id: rmi-force-running
question: "A running container uses `learn/x:1`, the image's only name. What does `docker rmi -f learn/x:1` do?"
options:
  - Stops the container and deletes the image
  - Fails with `cannot be forced`
  - text: Removes the name; the image stays, dangling, and the container keeps running
    correct: true
  - Deletes the image; the container crashes
explain: "With `-f`, a name is removed even while a container uses it. The image stays as `<none>:<none>` until the container is removed and the image pruned. Only removing it by ID while a container runs gives `cannot be forced`."
```

## Dangling and unused images

A **dangling** image has no name: `<none>:<none>` in `docker image ls -a`, and listed by `--filter dangling=true`. "These images occur when a new build of an image takes the `repo:tag` away from the image ID, leaving it as `<none>:<none>` or untagged" (from the docs, *docker image ls*). On the containerd store, that isn't what a build does:

```console runnable
$ cd /home/learner/lab/sv && docker build -q -t learn/p:1 . | cut -c1-19; sed -i 's/one/two/' Dockerfile && docker build -q -t learn/p:1 . | cut -c1-19; docker image ls -a --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -v -E '^(busybox|alpine):'
sha256:4ba05e882b00
sha256:68b367407ca6
learn/p:1 68b367407ca6
registry:3 ddf754342cfc
```

Two builds, both tagged `learn/p:1`: `4ba05e882b00`, then `68b367407ca6`. `docker image ls -a` has the second only. The first isn't dangling: it's **gone**.

```console runnable
$ docker image ls --filter dangling=true; docker image ls --filter dangling=true -q | wc -l
IMAGE   ID             DISK USAGE   CONTENT SIZE   EXTRA
0
```

No dangling images at all.

```console runnable
$ docker run --name holder learn/p:1 true; sed -i 's/three/four/' /home/learner/lab/sv/Dockerfile; cd /home/learner/lab/sv && docker build -q -t learn/p:1 . >/dev/null; docker image ls -a --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -v -E '^(busybox|alpine):'; docker ps -a --format '{{.Names}} {{.Image}}'
learn/p:1 eb6c823c616a
learn/p:keep beb73e4a518f
registry:3 ddf754342cfc
holder 68b367407ca6
```

Not even while a container uses the old build: `holder` runs `learn/p:1`, the next build takes the name, and `holder`'s image is `68b367407ca6`, an ID that `docker image ls -a` doesn't list.

`docker tag` does make dangling images, when it moves a name. Its code says so (from the source, `daemon/containerd/image_tag.go`):

```go
// createOrReplaceImage creates a new image with the given name and target descriptor.
// If an image with the same name already exists, it will be replaced.
// Overwritten image will be persisted as a dangling image if it's a last
// reference to that image.
func (i *ImageService) createOrReplaceImage(ctx context.Context, newImg c8dimages.Image) error {
```

```console runnable
$ cd /home/learner/lab/sv && docker build -q -t learn/x:1 . | cut -c1-19; docker image ls --filter dangling=true --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep -c ''
sha256:c61505dce7d9
0
```

A build of `learn/x:1`: `c61505dce7d9`. No dangling images.

```console runnable
$ cd /home/learner/lab/sv && docker tag alpine:3.22 learn/x:1; docker image ls --filter dangling=true --format '{{.Repository}}:{{.Tag}} {{.ID}}'
<none>:<none> c61505dce7d9
```

`docker tag alpine:3.22 learn/x:1` moves the name to alpine's image. `c61505dce7d9` loses its only name, and Docker keeps it: `<none>:<none>`.

### docker image prune

"Remove all dangling images. If `-a` is specified, also remove all images not referenced by any container" (from the docs).

```console runnable
$ cd /home/learner/lab/sv && docker build -q -t learn/z:1 . | cut -c1-19 && docker save learn/z:1 -o z.tar && tar -xOf z.tar blobs/sha256/$(docker image inspect -f '{{.Id}}' learn/z:1 | cut -c8-) | jq -c '.manifests[] | {digest: .digest[7:19], mediaType, type: .annotations["vnd.docker.reference.type"]}'
sha256:44c409a502e0
{"digest":"91500b65b959","mediaType":"application/vnd.oci.image.manifest.v1+json","type":null}
{"digest":"5e8cb1bd2b21","mediaType":"application/vnd.oci.image.manifest.v1+json","type":"attestation-manifest"}
```

A build, `learn/z:1`, and what its index holds: the image manifest `91500b65b959` and the attestation manifest `5e8cb1bd2b21`.

```console runnable
$ docker tag alpine:3.22 learn/z:1 && docker image prune -f
Deleted Images:
untagged: sha256:44c409a502e0b6b471321d5f67130da3c48ae3317146506e85fcd0a1b676537b
deleted: sha256:44c409a502e0b6b471321d5f67130da3c48ae3317146506e85fcd0a1b676537b
deleted: sha256:91500b65b9597fdd9e4cdfab57b33ec2de652177cd5ebb3bccf2e64bd2e7105e
deleted: sha256:5e8cb1bd2b2163b5ff347aa771fc2c89973d0e7224248eea5dc5d2a9f2392917

Total reclaimed space: 12.46kB
```

`docker tag` makes the build dangling, and `docker image prune -f` (`-f` skips the `[y/N]` prompt) removes it:

- **`untagged: sha256:44c409...`**: the placeholder name.
- **`deleted:`** three times: the index (the image ID), then the two manifests it lists.
- **`Total reclaimed space: 12.46kB`**: the content that only this image used. The base layer stays: `alpine:3.22` uses it.

### -a and filters

```console runnable
$ cd /home/learner/lab/sv && docker build -q -t learn/p:1 . >/dev/null && sed -i 's/one/two/' Dockerfile && docker build -q -t learn/p:1 . >/dev/null && docker image ls -a --filter dangling=true --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}'
```

`learn/p:1`, built twice from a `Dockerfile` with `LABEL lab=prune`. No dangling images, as above.

```console runnable
$ docker image prune -f --filter label=lab=prune
Total reclaimed space: 0B
```

`--filter label=lab=prune` limits the prune to images with that label. Without `-a`, only dangling images are candidates: none.

```console runnable
$ docker tag learn/p:1 learn/p:old && docker rmi learn/p:1 >/dev/null && docker image prune -f --filter label=lab=prune; docker image prune -a -f --filter label=lab=prune
Total reclaimed space: 0B
Deleted Images:
untagged: learn/p:old
deleted: sha256:aef05770b069fec6128e97b25ebdbc72bce5d3af6aa679407701e199a4bc6336
deleted: sha256:fc2b1335e3644568e00c3bbefae779ccd4b00672b6e8800b73cdaddd6c4896ec
deleted: sha256:2210b4f16ad507ef7e5482c2d1db94bb45028d0bebf3493319b642345e3af5a8

Total reclaimed space: 12.61kB
```

`learn/p:old` is a second name for the build, and `docker rmi learn/p:1` leaves it the only one. The dangling-only prune removes nothing: the image has a name. With `-a`, every image no container uses is a candidate, and the label filter picks the one with `lab=prune`: `learn/p:old` is untagged and its three objects deleted.

```console runnable
$ docker image prune -a -f --filter label=lab=prune | grep -c -E '^(untagged|deleted)'; docker image ls --format '{{.Repository}}:{{.Tag}}'
8
registry:3
alpine:3.22
busybox:latest
```

Another round: `-a` with `--filter label=lab=prune` removes 8 objects (two images) and leaves every image without the label.

"The `until` filter can be Unix timestamps, date formatted timestamps, or Go duration strings ... computed relative to the daemon machine's time" and it will "only remove images created before given timestamp" (from the docs). **Created** when?

```console runnable
$ docker pull -q busybox:1.36 >/dev/null; docker image ls --format '{{.Repository}}:{{.Tag}} {{.CreatedSince}}' busybox:1.36; docker image prune -a -f --filter until=1m --filter label!=lab=prune | grep -E '^(untagged|Total)'; docker image ls -q busybox:1.36 | wc -l
busybox:1.36 3 years ago
untagged: busybox:latest
Total reclaimed space: 6.234MB
1
```

`busybox:1.36` was built 3 years ago (`CreatedSince`), and pulled a second ago. `--filter until=1m` doesn't remove it. It does remove `busybox:latest`, which has been in the store for longer than a minute. (`--filter label!=lab=prune` keeps the prune to images **without** that label.)

```console runnable
$ sleep 65; docker image prune -a -f --filter until=1m --filter label!=lab=prune | grep -E '^(untagged|Total)'
untagged: alpine:3.22
untagged: busybox:1.36
Total reclaimed space: 6.149MB
```

65 seconds later, `busybox:1.36` goes too, with `alpine:3.22`. The reason, in the filter's code (from the source, `daemon/containerd/image_list.go`):

```go
	now := time.Now()
	err = imageFilters.WalkValues("until", func(value string) error {
		until, err := timestamp.Parse(value, now)
		if err != nil {
			return errdefs.InvalidParameter(fmt.Errorf("invalid value for 'until' filter: %w", err))
		}

		fltrs = append(fltrs, func(image c8dimages.Image) bool {
			return image.CreatedAt.Before(until)
		})
		return nil
	})
	if err != nil {
		return nil, err
```

`image.CreatedAt` is the time the **name was created in the store**, not the `Created` date in the image config. On the containerd store, `until` means "in this store for longer than".

The docs warn about negative filters: "`docker image ls` doesn't support negative filtering, so it difficult to predict what images will actually be removed" (from the docs). Before a `prune -a` with `label!=`, list the images and their labels yourself.

## How much space

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          3         0         102.2MB   102.2MB (99%)
Containers      0         0         0B        0B
Local Volumes   0         0         0B        0B
Build Cache     17        0         12.15MB   8.024MB
```

`docker system df` sums up what Docker stores:

- **`TYPE`**: images, containers, local volumes, and the build cache.
- **`TOTAL`**: how many there are. **`ACTIVE`**: how many are in use (images used by a container, volumes mounted by one).
- **`SIZE`**: the space they take: `102.2MB` for three images.
- **`RECLAIMABLE`**: what removing the unused ones would free: `102.2MB (99%)`, since no container uses any image.
- **`Build Cache`**: 17 cache records, 12.15MB, 8.024MB reclaimable. `docker image prune` never touches it; `docker builder prune` does (*Build cache garbage collection* in [[multi-platform-and-cache]]).

```quiz
id: rebuild-dangling
question: On Docker 29 with the containerd store, you build `app:1`, change the Dockerfile, and build `app:1` again. What happens to the first build?
options:
  - It becomes `<none>:<none>`, as the docs describe
  - text: It is gone; `docker image ls -a` doesn't list it and no dangling image is left
    correct: true
  - It keeps the name `app:1` and the new build is `<none>`
  - Both builds share the name
explain: "On the containerd store, a build that takes a name doesn't keep the old image. `docker tag` does: moving a name with it leaves a dangling image."
```

```quiz
id: until-time
question: "`busybox:1.36` was built 3 years ago and pulled 10 seconds ago. Does `docker image prune -a -f --filter until=1m` remove it?"
options:
  - Yes, it was created 3 years ago
  - text: No, it has been in the store for only 10 seconds
    correct: true
  - Only if a container uses it
  - "Only with `--filter dangling=true`"
explain: "On the containerd store, `until` compares the time the image was added to the store, not the build date in its config."
```

```command
id: prune-label
question: Remove every image no container uses that has the label `lab=prune`, without a prompt.
accept:
  - docker image prune -a -f --filter label=lab=prune
  - docker image prune -af --filter label=lab=prune
  - docker image prune --all --force --filter label=lab=prune
  - docker image prune -a -f --filter "label=lab=prune"
pattern: '^docker image prune (-a -f|-f -a|-af|-fa|--all --force|--force --all) --filter "?label=lab=prune"?$'
```

```mistakes
- **Thinking `docker rmi -f` deletes an image a container uses.** It removes the name only; the image stays as `<none>:<none>` until the container is gone and you prune.
- **Using `docker export` to move an image.** It writes a container's files, without the config or the history. Use `docker save`.
- **Saving by ID and expecting a name after loading.** An archive saved by ID has no names. Save by name, or tag after loading.
- **Expecting a saved file to run on every platform.** It holds the platforms the store has, usually just your own.
- **Running `docker image prune -a` on a shared machine.** It removes every image no container uses, including base images others need. Filter it, or remove images by name.
- **Reading `until` as the build date.** On the containerd store it is the time the image arrived in the store.
```

## Practice

```task
id: save-load
title: Move an image through a file
goal: Save `learn/snapshot:1.0` to `~/lab/m03/snapshot.tar`, remove the image from your store, then load it back from the file and run it.
hints:
  - "`docker rmi learn/snapshot:1.0` may complain that a container uses it. Remove `snap-src` first."
setup: |
  docker image inspect learn/snapshot:1.0 >/dev/null 2>&1 || { docker rm -f snap-src >/dev/null 2>&1; docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt' && docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0 >/dev/null; }
  mkdir -p /home/learner/lab/m03
checks:
  - name: snapshot.tar is an image archive
    run: tar -tf /home/learner/lab/m03/snapshot.tar | grep -c -E '^(index|manifest)\.json$'
    match: '[12]'
  - name: The image was loaded back and runs
    run: docker run --rm learn/snapshot:1.0
    expect: committed layer
  - name: It was removed and loaded in between
    run: docker events --since 60m --until "$(( $(date +%s) + 1 ))" --filter type=image --filter event=load --format '{{.Action}}' | head -1
    expect: load
solution: |
  mkdir -p /home/learner/lab/m03
  docker save -o /home/learner/lab/m03/snapshot.tar learn/snapshot:1.0
  docker rm -f snap-src
  docker rmi learn/snapshot:1.0
  docker load -i /home/learner/lab/m03/snapshot.tar
  docker run --rm learn/snapshot:1.0
```

```task
id: rmi-conflict
title: Remove an image that is in use
goal: |
  The button below creates `learn/holdme:1`, an image with no other name, and a container named `holder` that runs it. Try `docker rmi learn/holdme:1` and read the error. Then remove the image properly, so that it is really **deleted**, not just untagged.
hints:
  - Find every container created from it with `docker ps -a --filter ancestor=learn/holdme:1`.
  - "`docker rmi -f` would only untag it while `holder` exists."
setup: |
  docker rm -f holder >/dev/null 2>&1; docker rmi learn/holdme:1 >/dev/null 2>&1; docker image prune -f >/dev/null
  docker run --name holdme-src alpine:3.22 sh -c 'echo held > /held.txt' >/dev/null && docker commit holdme-src learn/holdme:1 >/dev/null && docker rm holdme-src >/dev/null
  docker run -d --name holder learn/holdme:1 sleep 1d >/dev/null
checks:
  - name: learn/holdme:1 and holder are gone
    run: echo "$(docker image ls -q learn/holdme:1 | wc -l) $(docker ps -aq --filter name=^holder$ | wc -l)"
    expect: 0 0
  - name: The image was deleted, not only untagged
    run: |
      since=$(( $(date +%s) - 3600 )); until=$(( $(date +%s) + 1 ))
      id=$(docker events --since $since --until $until --filter type=image --filter event=untag --format '{{.Actor.ID}} {{.Actor.Attributes.name}}' | grep ' learn/holdme:1$' | tail -1 | cut -d' ' -f1)
      [ -n "$id" ] && docker events --since $since --until $until --filter type=image --filter event=delete --format '{{.Actor.ID}}' | grep -qx "$id" && echo deleted
    expect: deleted
solution: |
  docker rmi learn/holdme:1
  docker rm -f $(docker ps -aq --filter ancestor=learn/holdme:1)
  docker rmi learn/holdme:1
```

```task
id: prune-dangling
title: Clear the dangling images, keep the rest
goal: |
  The button below builds `learn/dang:1` and moves that name to alpine's image with `docker tag`, which leaves the build dangling. It also builds `learn/keep:1`, an image no container uses. Remove every dangling image, and nothing else: `learn/keep:1` and `alpine:3.22` must stay.
hints:
  - "`docker image ls -a --filter dangling=true` lists what has to go."
  - "Without `-a`, `docker image prune` removes dangling images only."
setup: |
  docker rmi -f learn/dang:1 learn/keep:1 >/dev/null 2>&1
  mkdir -p /home/learner/lab/m03/dang && cd /home/learner/lab/m03/dang
  printf 'FROM alpine:3.22\nRUN echo dang > /v\n' > Dockerfile && docker build -q -t learn/dang:1 . >/dev/null
  docker tag alpine:3.22 learn/dang:1
  printf 'FROM alpine:3.22\nRUN echo keep > /v\n' > Dockerfile && docker build -q -t learn/keep:1 . >/dev/null
checks:
  - name: No dangling images are left
    run: docker image ls -a --filter dangling=true -q | wc -l
    expect: "0"
  - name: learn/keep:1 and alpine:3.22 are still there
    run: echo "$(docker image ls -q learn/keep:1 | wc -l) $(docker image ls -q alpine:3.22 | wc -l)"
    expect: 1 1
solution: |
  docker image ls -a --filter dangling=true
  docker image prune -f
```

```exercise
id: bundle-script
title: Bundle images for an offline machine
prompt: |
  Write a script that saves `alpine:3.22` and `busybox:latest` into **one gzip-compressed** archive at `~/lab/m03/bundle.tar.gz`, pulling them first if they are missing. The checker then loads the archive to prove it works.
file: /home/learner/lab/m03/bundle.sh
lang: shell
starter: |
  #!/bin/sh
  set -e
  mkdir -p /home/learner/lab/m03
lint:
  - name: Uses docker save
    match: 'docker (image )?save'
  - name: Compresses with gzip
    match: 'gzip'
before: rm -f /home/learner/lab/m03/bundle.tar.gz; sh /home/learner/lab/m03/bundle.sh >/dev/null 2>&1
checks:
  - name: bundle.tar.gz is valid gzip
    run: gzip -t /home/learner/lab/m03/bundle.tar.gz && echo gzip-ok
    expect: gzip-ok
  - name: It holds both images
    run: gzip -dc /home/learner/lab/m03/bundle.tar.gz | tar -xOf - manifest.json | jq -r '.[].RepoTags[]' | sort | tr '\n' ' '
    expect: alpine:3.22 busybox:latest
  - name: docker load accepts it
    run: docker load -i /home/learner/lab/m03/bundle.tar.gz | grep -c '^Loaded image'
    expect: "2"
solution: |
  #!/bin/sh
  set -e
  mkdir -p /home/learner/lab/m03
  docker pull -q alpine:3.22 >/dev/null
  docker pull -q busybox:latest >/dev/null
  docker save alpine:3.22 busybox:latest | gzip > /home/learner/lab/m03/bundle.tar.gz
```
