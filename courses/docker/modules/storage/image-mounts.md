---
id: image-mounts
title: Image mounts
summary: "A volume starts empty and a bind mount needs files on the host; an image mount takes its files from another image, read-only. Mount one, find its snapshot on the host, mount one folder or one file of it, ship a website as an image of its own, see why a restart serves the old version and why prune removes it anyway, borrow a shell for an image that has none, and write it all in Compose."
minutes: 25
objectives:
  - Mount an image, one folder or one file of it, into a container with `--mount type=image`, and read the mount in `docker inspect` and on the host
  - Explain the errors of a missing image, a `-v` mount, an absolute or missing subpath, and a mount over a needed folder
  - Build a data image from scratch, serve it from a stock nginx, and ship a new version by recreating the container
  - Know that `image rm` protects a mounted image and `image prune -a` does not
  - Borrow tools from another image, knowing why static binaries work and dynamic ones need their loader, and write image mounts in Compose
sources:
  - title: Image mounts
    url: https://docs.docker.com/engine/storage/image-mounts/
  - title: "docker container run: --mount"
    url: https://docs.docker.com/reference/cli/docker/container/run/#mount
  - title: "Compose file reference: volumes, long syntax"
    url: https://docs.docker.com/reference/compose-file/services/#volumes
resources:
  - title: "Image volume source (Kubernetes)"
    url: https://kubernetes.io/docs/concepts/storage/volumes/#image
    kind: reference
    note: "The same idea in Kubernetes: an OCI image mounted into a pod, read-only."
  - title: "busybox on Docker Hub"
    url: https://hub.docker.com/_/busybox
    kind: reference
    note: "Its variants: glibc, uclibc and musl, and which of them are static."
---
## An image, mounted

Volumes, bind mounts and tmpfs mounts give a container a place to read and write. An image mount is different: "it mounts the contents of another image into the container" (from the docs), at a path you choose, read-only. The container's own image stays as it is, and the files come from a second image that you pull, tag and ship like any other.

What the docs list it for:

- "Debugging a minimal or hardened image that doesn't include a shell or common utilities", by mounting a tool-rich image such as `busybox`.
- "Sharing read-only assets, such as datasets, models, or static content, that are distributed as an image".
- "Keeping application images small by packaging optional tooling in a separate image and mounting it only when needed".

All output here is from Docker Engine 29.8.1 on the containerd image store:

```console runnable
$ docker info -f '{{.Driver}} {{json .DriverStatus}}'
overlayfs [["driver-type","io.containerd.snapshotter.v1"]]
```

### The image must be there

The docs' first example, before `busybox:musl` is pulled:

```console runnable
$ docker run --mount type=image,source=busybox:musl,destination=/dbg alpine:3.22; echo "exit $?"
Unable to find image 'alpine:3.22' locally
3.22: Pulling from library/alpine
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine:3.22
docker: Error response from daemon: No such image: busybox:musl

Run 'docker run --help' for more information
exit 125
```

- **`Unable to find image 'alpine:3.22' locally`**: wrong, and `alpine:3.22` is there. The daemon answered the create with "not found", about `busybox:musl`, and the CLI took it to mean the container's own image.
- **`Status: Image is up to date for alpine:3.22`**: so it pulled `alpine:3.22`, found it unchanged, and tried again.
- **`No such image: busybox:musl`**: the second answer, the real one. **`exit 125`**: the daemon refused.

The CLI's retry (from the source, `cli/command/container/create.go` in the Docker CLI 29.8.1):

```go
	if err != nil {
		// Pull image if it does not exist locally and we have the PullImageMissing option. Default behavior.
		if errdefs.IsNotFound(err) && namedRef != nil && options.pull == PullImageMissing {
			if !options.quiet {
				// we don't want to write to stdout anything apart from container.ID
				_, _ = fmt.Fprintf(dockerCLI.Err(), "Unable to find image '%s' locally\n", reference.FamiliarString(namedRef))
			}

			if err := pullImage(ctx, dockerCLI, config.Image, options); err != nil {
				return "", err
			}

			var retryErr error
			response, retryErr = dockerCLI.Client().ContainerCreate(ctx, client.ContainerCreateOptions{
				Name: options.name,
				// Image:            config.Image, // TODO(thaJeztah): pass image-ref separate
				Platform:         platform,
				Config:           config,
				HostConfig:       hostConfig,
				NetworkingConfig: networkingConfig,
			})
			if retryErr != nil {
				return "", retryErr
			}
		} else {
			return "", err
		}
	}
```

`errdefs.IsNotFound(err)` is true for any image the daemon can't find, the mount's included, and the pull is always of `config.Image`. "Docker doesn't pull the source image automatically when you create the mount" (from the docs). Pull it first:

```console runnable
$ docker pull -q busybox:musl; docker run -d -it --name imgtest --mount type=image,source=busybox:musl,destination=/dbg alpine:3.22 >/dev/null; docker exec imgtest /dbg/bin/echo "hello from busybox"
docker.io/library/busybox:musl
hello from busybox
```

- **`docker.io/library/busybox:musl`**: `pull -q` prints only the name.
- **`hello from busybox`**: `alpine` ran `/dbg/bin/echo`, BusyBox's `echo`, from the mounted image.

### What the daemon records

```console runnable
$ docker inspect imgtest --format '{{ json .Mounts }}' | jq; docker inspect imgtest --format '{{ json .HostConfig.Mounts }}'
[
  {
    "Type": "image",
    "Name": "busybox:musl",
    "Source": "/var/lib/docker/rootfs/overlayfs/6327508f47dffd84025c88dfc01d40eff28e9551cce012f63be93ded5b276133",
    "Destination": "/dbg",
    "Mode": "",
    "RW": false,
    "Propagation": "rprivate"
  }
]
[{"Type":"image","Source":"busybox:musl","Target":"/dbg"}]
```

In `.Mounts`, what the container got:

- **`Type: image`**.
- **`Name: busybox:musl`**: the reference you gave.
- **`Source`**: a directory under `/var/lib/docker/rootfs/overlayfs`, where the image is mounted on the host. The docs show `...` here.
- **`Destination: /dbg`**.
- **`Mode: ""`**: no mode string.
- **`RW: false`**: read-only.
- **`Propagation: rprivate`**: the default. "Propagation is currently not configurable for image mounts" (from the source, `daemon/volume/mounts/linux_parser.go`).

In `.HostConfig.Mounts`, what you asked for: `Type`, `Source: busybox:musl` and `Target: /dbg`.

Inside the container:

```console runnable
$ docker exec imgtest sh -c 'grep " /dbg " /proc/self/mountinfo | cut -d" " -f5,6,9; ls /dbg; touch /dbg/x'
/dbg ro,relatime overlay
bin
dev
etc
home
root
tmp
usr
var
touch: /dbg/x: Read-only file system
```

- **`/dbg ro,relatime overlay`**: the mount point, its options and its filesystem type, fields 5, 6 and 9 of `mountinfo`: an overlay, mounted read-only.
- **`bin dev etc home root tmp usr var`**: the root of `busybox:musl`.
- **`Read-only file system`**: `touch` fails. "Image mounts are read-only. The mounted image is never modified, and the container can't write to the mount" (from the docs).

Where `Source` comes from (from the source, `daemon/volumes.go`):

```go
		case mounttypes.TypeImage:
			img, err := daemon.imageService.GetImage(ctx, mp.Source, imagebackend.GetImageOpts{})
			if err != nil {
				return err
			}

			// Hash the source and destination to create a safe, unique identifier for each mount point and container.
			// This makes sure that the same image can be mounted multiple times with different destinations.
			// We hash it so that the snapshot name is friendly to the underlying filesystem and doesn't exceed path length limits.
			destHash := sha256.Sum256([]byte(ctr.ID + "-src=" + mp.Source + "-dst=" + mp.Destination))
			layerName := hex.EncodeToString(destHash[:])
			imgLayer, err := daemon.imageService.CreateLayerFromImage(img, layerName, &layer.CreateRWLayerOpts{
				StorageOpt: ctr.HostConfig.StorageOpt,
			})
			if err != nil {
				return err
			}
			metadata, err := imgLayer.Metadata()
			if err != nil {
				return err
			}

			srcPath, err := imgLayer.Mount("")
			if err != nil {
				return err
			}

			if metadata["ID"] != "" {
				mp.ID = metadata["ID"]
			}

			mp.Name = mp.Spec.Source
			mp.Spec.Source = img.ID().String()
			mp.Source = srcPath
			mp.Layer = imgLayer
			mp.RW = false
```

- **`destHash`**: the SHA-256 of the container's ID, `-src=`, the reference and `-dst=` and the destination: one name per container and mount point.
- **`CreateLayerFromImage`**: a new layer on top of the image, as for a container. In the containerd store, that is a snapshot.
- **`mp.Spec.Source = img.ID()`**: the image is recorded by ID from here on.
- **`mp.RW = false`**: always.

The name, worked out by hand and looked up with `sudo ctr`:

```console runnable
$ ID=$(docker inspect -f '{{.Id}}' imgtest); K=$(printf '%s' "$ID-src=busybox:musl-dst=/dbg" | sha256sum | cut -d' ' -f1); echo $K; sudo ctr -n moby snapshots ls | grep -E "^$K" | tr -s ' '; sudo ctr -n moby snapshots ls | grep -E "^$ID" | tr -s ' ' | cut -c1-90
6327508f47dffd84025c88dfc01d40eff28e9551cce012f63be93ded5b276133
6327508f47dffd84025c88dfc01d40eff28e9551cce012f63be93ded5b276133 sha256:5ca1bf3d6c800f3d34354908da0bb2d3c3b4d2bfeaa73cd7dcb3d453e7bafc41 Active
ff48766bce5ad1bd9a75f97b7312298af8254dc096a562847429a202fef23daf ff48766bce5ad1bd9a75f97b7
ff48766bce5ad1bd9a75f97b7312298af8254dc096a562847429a202fef23daf-init sha256:9fd9b3248f2fb
```

- **`6327508f…`**: the hash, and the same name as the directory in `Source` above.
- **Its snapshot**: `Active`, with `sha256:5ca1bf3d…` as its parent.
- **The container's own**: `ff48766b…` and `ff48766b…-init`, whose parent `sha256:9fd9b324…` is `alpine:3.22`'s layer.

```console runnable
$ docker image inspect -f '{{.RootFS.Layers}}' busybox:musl
[sha256:5ca1bf3d6c800f3d34354908da0bb2d3c3b4d2bfeaa73cd7dcb3d453e7bafc41]
```

`5ca1bf3d…` is `busybox:musl`'s one layer. The mount sits on the image's snapshot like a container's writable layer does, so nothing is copied, and two containers mounting the same image share its layers.

### Read-only, and only with `--mount`

```console runnable
$ docker run --rm --mount type=image,source=busybox:musl,target=/dbg,readonly=false alpine:3.22 touch /dbg/x; docker run --rm -v busybox:musl:/dbg alpine:3.22 true
touch: /dbg/x: Read-only file system
docker: Error response from daemon: invalid mode: /dbg

Run 'docker run --help' for more information
```

- **`readonly=false`**: accepted, and ignored: `touch` still fails, because of `mp.RW = false`.
- **`-v busybox:musl:/dbg`**: `-v` splits at colons, so this is the volume `busybox`, at `musl`, with the mode `/dbg`, and the daemon answers **`invalid mode: /dbg`**. "You can only create an image mount with the `--mount` flag. There is no `--volume` (`-v`) equivalent" (from the docs).

### One folder of an image

`image-subpath` mounts a path inside the image instead of its root:

```console runnable
$ docker run --rm --mount type=image,source=busybox:musl,destination=/tools,image-subpath=bin alpine:3.22 sh -c 'ls /tools | head -3; ls /tools | wc -l'
[
[[
acpid
406
```

- **`[`**, **`[[`**, **`acpid`**: the first names in BusyBox's `bin`, now at `/tools`.
- **`406`** entries.

```console runnable
$ docker run --rm --mount type=image,source=busybox:musl,destination=/tools,image-subpath=/bin alpine:3.22 true; docker run --rm --mount type=image,source=busybox:musl,destination=/tools,image-subpath=nope alpine:3.22 true
docker: Error response from daemon: invalid mount config for type "image": subpath must be a relative path within the volume

Run 'docker run --help' for more information
docker: Error response from daemon: cannot access path /var/lib/docker/rootfs/overlayfs/10977e427d03868f2fdab7c35f983595009439bc662809c7901850ecb8d00630/nope: lstat /var/lib/docker/rootfs/overlayfs/10977e427d03868f2fdab7c35f983595009439bc662809c7901850ecb8d00630/nope: no such file or directory

Run 'docker run --help' for more information
```

- **`image-subpath=/bin`**: refused: **`subpath must be a relative path within the volume`**. The check is Go's `filepath.IsLocal`, which also refuses `..`, and the message is the one volume subpaths get.
- **`image-subpath=nope`**: refused when the container is created: **`cannot access path …/nope: lstat …: no such file or directory`**, with the host path of the mount in the message.

A subpath can name a file:

```console runnable
$ docker run --rm --mount type=image,source=busybox:musl,destination=/tools,image-subpath=bin/ls alpine:3.22 sh -c 'ls -l /tools; /tools --help 2>&1 | head -1'
-rwxr-xr-x  405 root     root       1378528 May 13 02:21 /tools
tools: applet not found
```

- **`-rwxr-xr-x 405 … 1378528 … /tools`**: the BusyBox binary itself, mounted as the file `/tools`; 405 is its number of hard links in the image, one per command.
- **`tools: applet not found`**: BusyBox chooses its command by the name it is run as, and there is no `tools` command.

### Mounting over existing data

> If you mount an image into a directory in the container in which files or directories exist, the pre-existing files are obscured by the mount.

(from the docs). Over `/bin`, then a safer path:

```console runnable
$ docker run --rm --mount type=image,source=busybox:musl,destination=/bin alpine:3.22 sh -c 'ls /bin | head -2'; docker run --rm --mount type=image,source=nginx:alpine,target=/nginx alpine:3.22 ls /nginx/usr/share/nginx/html
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sh": executable file not found in $PATH

Run 'docker run --help' for more information
50x.html
index.html
```

- **`exec: "sh": executable file not found in $PATH`**: Alpine's `/bin`, with its `sh`, is hidden, and in its place is the root of `busybox:musl`, whose shell is at `/bin/bin/sh`. The container can't start its command.
- **`50x.html`**, **`index.html`**: `nginx:alpine`'s web root, read from a mount at `/nginx`, where nothing was hidden.

"With containers, there's no straightforward way of removing a mount to reveal the obscured files again. Your best option is to recreate the container without the mount" (from the docs).

## Data images

An image can hold data and nothing else. A website, as an image of its own:

```console runnable
$ cat Dockerfile; docker build -q -t site:1 . | cut -c1-19; docker image ls site; docker image inspect -f '{{json .Config.Cmd}} {{.Os}}/{{.Architecture}} {{len .RootFS.Layers}}' site:1
FROM scratch
COPY site/ /
sha256:9292b51c1d9c
IMAGE    ID             DISK USAGE   CONTENT SIZE   EXTRA
site:1   9292b51c1d9c         11kB         2.77kB
null linux/arm64 1
```

- **`FROM scratch`**: an empty base, so the image holds the site and nothing else.
- **`COPY site/ /`**: the contents of `site`, `index.html`, at the image's root.
- **`11kB`** on disk, **`2.77kB`** of blobs.
- **`null linux/arm64 1`**: no command, the build's platform, one layer.

```console runnable
$ docker run --rm site:1
docker: Error response from daemon: no command specified

Run 'docker run --help' for more information
```

**`no command specified`**: it can't run. It doesn't have to:

```console runnable
$ docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine >/dev/null; sleep 1; wget -qO- localhost:8080
<h1>v1</h1>
```

A stock `nginx:alpine`, with `site:1` mounted over its web root, serves **`<h1>v1</h1>`**.

```diagram image-mount
```

The site and the server change separately: a new page is a new `site` image, with its own digest, through any registry, cache or signature check, and nginx stays the stock image.

```console runnable
$ docker image rm site:1; docker image prune -af | tail -1; docker image ls site -q
Error response from daemon: conflict: unable to delete site:1 (must be forced) - container 5c7a8cca9ebb is using its referenced image 9292b51c1d9c
Total reclaimed space: 8.967MB
```

- **`conflict: unable to delete site:1 (must be forced) - container 5c7a8cca9ebb is using its referenced image 9292b51c1d9c`**: `image rm` counts image mounts as use.
- **`Total reclaimed space: 8.967MB`**, and then nothing from `docker image ls site -q`: `image prune -af` removed `site:1` all the same. The next section takes that apart.

### Shipping v2

`site/index.html` now says `v2`. Build it as `site:1` again, and restart `web`:

```console runnable
$ docker build -q -t site:1 . | cut -c1-19; docker restart -t 0 web >/dev/null; sleep 1; wget -qO- localhost:8080; docker inspect web -f '{{range .Mounts}}{{.Name}}{{end}}'; docker image ls site
sha256:1048f6d52f80
<h1>v1</h1>
site:1
IMAGE    ID             DISK USAGE   CONTENT SIZE   EXTRA
site:1   1048f6d52f80         11kB         2.77kB
```

- **`sha256:1048f6d52f80`**: the new image.
- **`<h1>v1</h1>`**: the restart mounted the same snapshot as before. The mount was resolved once, when `web` was created.
- **`site:1`**: the name in `.Mounts` hasn't changed, though it names another image now.

```console runnable
$ docker rm -f web >/dev/null; docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine >/dev/null; sleep 1; wget -qO- localhost:8080; docker image ls site
<h1>v2</h1>
IMAGE    ID             DISK USAGE   CONTENT SIZE   EXTRA
site:1   1048f6d52f80         11kB         2.77kB
```

Removed and run again, `web` resolves `site:1` anew and serves **`<h1>v2</h1>`**. Give each version its own tag, `site:2`, and recreate the container with it, and the version in use is the one you can read in `docker inspect`.

A volume filled by the copy rule, as in *Named volumes*, is the other way to get an image's files into a container. It is writable, it copies the files once, and it keeps them when the image changes. An image mount copies nothing, can't be written, and is exactly the image it was created from.

```quiz
id: mount-resolved
question: "`web` mounts `site:1`. You rebuild `site:1` with a new page and run `docker restart web`. What does web serve?"
options:
  - text: "The old page: the mount was resolved when web was created"
    correct: true
  - text: "The new page: a restart mounts the image again"
    why: "A restart keeps the container as it was created, image mounts included."
  - text: "Nothing: the old image was deleted by the rebuild"
    why: "The container's mount keeps its own snapshot on top of the old image's layers."
  - text: "An error, because the tag moved"
    why: "The container refers to the image it resolved, by ID, not to the tag."
explain: "Remove web and run it again, or better, tag the new build site:2 and recreate web with it."
```

## Prune doesn't see image mounts

The same site, from the start, and the two ways to remove an image:

```console runnable
$ docker image ls site; docker ps --format '{{.Names}} {{.Image}}'; docker image rm site:1
IMAGE    ID             DISK USAGE   CONTENT SIZE   EXTRA
site:1   b7da3713d2ff         11kB         2.77kB
web nginx:alpine
Error response from daemon: conflict: unable to delete site:1 (must be forced) - container b1567c5bf023 is using its referenced image b7da3713d2ff
```

- **`web nginx:alpine`**: the container's own image is `nginx:alpine`; `site:1` is only mounted.
- **`conflict: … container b1567c5bf023 is using its referenced image b7da3713d2ff`**: `image rm` refuses.

```console runnable
$ docker image prune -af | grep -vE 'alpine|busybox' | cut -c1-90; docker image ls site -q | wc -l
Deleted Images:
deleted: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
deleted: sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83
deleted: sha256:72610e75d51208e78594a821e5d7a54cbe5bbd40afd6ba94e7df266dfb0971a1
untagged: site:1
deleted: sha256:b7da3713d2ffdc7db0c6be5f50283d50ca0786a027acf64e280572bfefce14da
deleted: sha256:04429811f9ea0cf4046d04b2eec01fc4c68da68405dff80cc472d85f13daa37b
deleted: sha256:4e0932341d9626358e3b641d6c589d8e268818d09c096af5841ea41ed9a56573

Total reclaimed space: 6.237MB
0
```

- **`untagged: site:1`** and **`deleted: sha256:b7da3713…`**, its ID: `image prune -af` removed it. Lines naming `alpine` and `busybox` are filtered out; `fd7dc986…` is `busybox:latest`'s ID.
- **`0`**: no `site` image left.

Why the two disagree. `image rm` checks every container's mounts (from the source, `daemon/containerd/image_delete.go`):

```go
		using := func(c *container.Container) bool {
			if c.ImageID == imgID {
				if len(options.Platforms) == 0 {
					return true
				}
				for _, p := range options.Platforms {
					pm := platforms.OnlyStrict(p)
					if pm.Match(c.ImagePlatform) {
						return true
					}
				}

				// No match for the image reference, but continue to check if used as mounted image
			}

			for _, mp := range c.MountPoints {
				if mp.Type == "image" {
					if mp.Spec.Source == string(imgID) {
						return true
					}
				}
			}

			return false
		}
```

`prune` checks only each container's own image, `ImageID` and `Config.Image` (from the source, `daemon/containerd/image_prune.go`):

```go
	// Exclude images used by existing containers
	for _, ctr := range allContainers {
		// If the original image was force deleted, make sure we don't delete the dangling image
		delete(imagesToPrune, danglingImageName(ctr.ImageID.Digest()))

		// Config.Image is the image reference passed by user.
		// Config.ImageID is the resolved content digest based on the user's Config.Image.
		// For example: container created by:
		//           `docker run alpine` will have Config.Image="alpine"
		//           `docker run 82d1e9d` will have Config.Image="82d1e9d"
		// but both will have ImageID="sha256:82d1e9d7ed48a7523bdebc18cf6290bdb97b82302a8a9c27d4fe885949ea94d1"
		imageDgst := ctr.ImageID.Digest()

		// If user used an full or truncated ID instead of an explicit image name, mark the digest as used.
		normalizedImageID := "sha256:" + strings.TrimPrefix(ctr.Config.Image, "sha256:")
		fullOrTruncatedID := strings.HasPrefix(imageDgst.String(), normalizedImageID)
		digestedRef := strings.HasSuffix(ctr.Config.Image, "@"+imageDgst.String())
		if fullOrTruncatedID || digestedRef {
			usedDigests[imageDgst] = struct{}{}
		}
```

What the running container makes of it:

```console runnable
$ docker restart -t 0 web >/dev/null; for i in 1 2 3 4; do wget -qO- localhost:8080 2>/dev/null && break; sleep 0.5; done; docker inspect web -f '{{range .Mounts}}{{.Name}}{{end}}'
<h1>v1</h1>
site:1
```

- **`<h1>v1</h1>`** after a restart: the mount's snapshot and the layers under it are still there.
- **`site:1`**: `.Mounts` still names it.

```console runnable
$ docker rm -f web >/dev/null; docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine; echo "exit $?"
Unable to find image 'nginx:alpine' locally
alpine: Pulling from library/nginx
Digest: sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2
Status: Image is up to date for nginx:alpine
docker: Error response from daemon: No such image: site:1

Run 'docker run --help' for more information
exit 125
```

- **`Unable to find image 'nginx:alpine' locally`** and a pull of `nginx:alpine`: the CLI's retry again, for the wrong image.
- **`No such image: site:1`**, **`exit 125`**: the container can't be recreated. A prune with `-a` on a host that relies on data images breaks the next deploy; keep the images by running `docker image prune` without `-a`, which removes only dangling images, or with `--filter label!=…` on a label your data images carry, and push them to a registry you can pull from.

### The classic store

"Image mounts require the containerd image store. They aren't available when the daemon uses the classic storage drivers" (from the docs). On Docker 29.8.1 they work on the classic store too: `CreateLayerFromImage`, above, is part of the image service that both stores implement, and *Storage drivers and snapshotters*, next in this module, mounts `alpine:3.22` read-only on `overlay2`.

## Tools from another image

`traefik/whoami` is a single Go program on an empty base, with no shell. An image mount brings one in:

```console runnable
$ docker run -d --name who --mount type=image,source=busybox:1.37-musl,target=/tools traefik/whoami:v1.11 >/dev/null; docker exec who sh
OCI runtime exec failed: exec failed: unable to start container process: exec: "sh": executable file not found in $PATH
```

- **`exec: "sh": executable file not found in $PATH`**: there is no `sh` in `whoami`'s image.

```console runnable
$ docker exec -e PATH=/tools/bin who sh -c 'ls /; ps -o pid,comm | head -3'
dev
etc
proc
sys
tools
usr
whoami
PID   COMMAND
    1 whoami
   17 sh
```

- **`PATH=/tools/bin`**: the mounted BusyBox's commands, found by name.
- **`dev etc proc sys tools usr whoami`**: `whoami`'s root, with `/tools` added.
- **`1 whoami`**, **`17 sh`**: the server is still PID 1; the shell runs beside it, in the same namespaces.

`busybox:1.37-musl` works because its BusyBox is linked statically: it needs nothing from the container. The `glibc` variant:

```console runnable
$ docker run -d --name who2 --mount type=image,source=busybox:1.37-glibc,target=/tools traefik/whoami:v1.11 >/dev/null; docker exec who2 /tools/bin/sh; echo "exit $?"
exec /tools/bin/sh: no such file or directory
exit 255
```

- **`exec /tools/bin/sh: no such file or directory`**, **`exit 255`**: the file is there, as the next command shows; what is missing is something it needs.

```console runnable
$ S=$(docker inspect -f '{{range .Mounts}}{{.Source}}{{end}}' who2); sudo ls -l $S/bin/sh | sed "s|$S|<mount>|"; sudo ls $S/lib | head -3; docker run --rm --mount type=image,source=busybox:1.37-glibc,target=/g busybox:latest sh -c 'strings /g/bin/sh | grep -m1 ld-'; docker exec -e PATH=/tools/bin who ls /lib
-rwxr-xr-x 406 root root 1119808 Sep 26  2024 <mount>/bin/sh
ld-linux-aarch64.so.1
libc.so.6
libm.so.6
/lib/ld-linux-aarch64.so.1
ls: /lib: No such file or directory
```

- **`<mount>/bin/sh`**: 1,119,808 bytes, in the mounted image.
- **`ld-linux-aarch64.so.1`**, **`libc.so.6`**, **`libm.so.6`**: the image's own `/lib`, at `/tools/lib` in the container.
- **`/lib/ld-linux-aarch64.so.1`**: the dynamic loader the binary asks for, by absolute path, read with `strings` from a container where BusyBox can run.
- **`ls: /lib: No such file or directory`**: `whoami` has no `/lib`, so the kernel can't find the loader, and reports the missing file as `ENOENT` against the program it was asked to run.

"A dynamically linked binary only runs if the container provides a matching dynamic linker and shared libraries. For example, a glibc-based binary fails in a musl-based image such as Alpine. Statically linked binaries, or mounting only data from an image, avoid this constraint" (from the docs).

## In Compose

The long syntax of `volumes:`, with `type: image`, and `image.subpath` for a folder:

```console runnable
$ docker compose version; cat compose.yaml; docker image ls busybox:1.37-musl -q | wc -l; docker compose --progress quiet up -d; echo "exit $?"; docker image ls busybox:1.37-musl -q | wc -l; docker exec app-app-1 /tools/echo from the image
Docker Compose version v5.5.1
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    volumes:
      - type: image
        source: busybox:1.37-musl
        target: /tools
        image:
          subpath: bin
0
exit 0
1
from the image
```

- **`v5.5.1`**: the Compose that ran this. "The `image.subpath` option is available in Docker Compose version 2.35.0 and later" (from the docs).
- **`0`**, then **`1`**: `busybox:1.37-musl` was not on the node; `docker compose up` pulled it, as it pulls the services' images. `docker run` doesn't.
- **`exit 0`**, and **`from the image`**: `/tools/echo` is BusyBox's `bin/echo`.

```console runnable
$ docker compose config | sed -n '/volumes:/,/networks:/p'
    volumes:
      - type: image
        source: busybox:1.37-musl
        target: /tools
        image:
          subpath: bin
networks:
```

`docker compose config` keeps the mount as written, `image:` and `subpath:` included.

```command
id: mount-subpath
question: "Run alpine:3.22 with nginx:alpine's /etc/nginx mounted at /conf, and list /conf."
accept:
  - docker run --rm --mount type=image,source=nginx:alpine,target=/conf,image-subpath=etc/nginx alpine:3.22 ls /conf
  - docker run --mount type=image,source=nginx:alpine,target=/conf,image-subpath=etc/nginx alpine:3.22 ls /conf
pattern: '^docker (container )?run( --rm)? --mount (?=\S*type=image)(?=\S*(source|src)=nginx:alpine)(?=\S*(target|dst|destination)=/conf)(?=\S*image-subpath=etc/nginx)\S+( --rm)? alpine:3\.22 ls /conf$'
placeholder: docker run …
```

```quiz
id: prune-mounted
question: "`web` runs `nginx:alpine` with `site:1` mounted as its web root. Which command removes `site:1`?"
options:
  - text: "`docker image prune -af`"
    correct: true
  - text: "`docker image rm site:1`"
    why: "It refuses: container web is using its referenced image."
  - text: "`docker image prune`, without -a"
    why: "Without -a, prune removes only dangling images, and site:1 has a tag."
  - text: "None of them, while web exists"
    why: "Prune checks only each container's own image, not its image mounts."
explain: "web keeps running and survives restarts, but can't be recreated until site:1 is pulled or built again."
```

## Practice

```task
id: site-image
title: A website as an image
goal: |
  `~/lab/m06/images/site` holds a website. Build it into the image **site:1**, from `scratch`, with the site's files at the image's root. Then run **web** from `nginx:alpine`, detached, published on port 8080, serving `site:1` through an image mount at `/usr/share/nginx/html`.
hints:
  - "`FROM scratch` and `COPY site/ /` in `~/lab/m06/images/Dockerfile`."
  - "`--mount type=image,source=site:1,target=/usr/share/nginx/html`"
setup: |
  docker rm -f web >/dev/null 2>&1; docker image rm site:1 >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/images/site && cd /home/learner/lab/m06/images && rm -f Dockerfile
  printf '<h1>Harbor Lights</h1>\n<p>Open every evening.</p>\n' > site/index.html
checks:
  - name: site:1 is one layer from scratch, with index.html at its root
    run: docker image inspect site:1 -f '{{len .RootFS.Layers}}' && docker run --rm --mount type=image,source=site:1,target=/s alpine:3.22 ls /s
    expect: |-
      1
      index.html
  - name: web mounts site:1 at nginx's document root
    run: docker inspect web -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}'
    expect: true nginx:alpine image site:1 /usr/share/nginx/html
  - name: Port 8080 serves the site
    run: curl -s localhost:8080 | head -1
    expect: <h1>Harbor Lights</h1>
    wait: 5
solution: |
  cd /home/learner/lab/m06/images
  printf 'FROM scratch\nCOPY site/ /\n' > Dockerfile
  docker build -t site:1 .
  docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine
```

```task
id: ship-v2
title: Ship the next version
goal: |
  **web** serves **site:1** through an image mount, and the page in `~/lab/m06/images/site` has changed since. Ship it as **site:2**, and have web, still `nginx:alpine` on port 8080, serve site:2. site:1 must keep the old page.
hints:
  - "A restart keeps the image the container mounted when it was created."
setup: |
  docker rm -f web >/dev/null 2>&1; docker image rm site:1 site:2 >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/images/site && cd /home/learner/lab/m06/images
  printf 'FROM scratch\nCOPY site/ /\n' > Dockerfile
  printf '<h1>Harbor Lights</h1>\n' > site/index.html
  docker build -q -t site:1 . >/dev/null
  docker run -d --name web -p 8080:80 --mount type=image,source=site:1,target=/usr/share/nginx/html nginx:alpine >/dev/null
  printf '<h1>Harbor Lights, now with lunch</h1>\n' > site/index.html
checks:
  - name: site:2 holds the new page, site:1 the old one
    run: for t in 1 2; do docker run --rm --mount type=image,source=site:$t,target=/s alpine:3.22 cat /s/index.html; done
    expect: |-
      <h1>Harbor Lights</h1>
      <h1>Harbor Lights, now with lunch</h1>
  - name: web mounts site:2
    run: docker inspect web -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}'
    expect: true nginx:alpine image site:2 /usr/share/nginx/html
  - name: Port 8080 serves the new page
    run: curl -s localhost:8080
    expect: <h1>Harbor Lights, now with lunch</h1>
    wait: 5
solution: |
  cd /home/learner/lab/m06/images
  docker build -t site:2 .
  docker rm -f web
  docker run -d --name web -p 8080:80 --mount type=image,source=site:2,target=/usr/share/nginx/html nginx:alpine
```

```task
id: borrowed-shell
title: A shell on loan
goal: |
  **who** runs `traefik/whoami:v1.11`, published on port 8081, and its image has no shell. Run it again, with the same image and port, with the files of `busybox:1.37-musl` mounted at `/tools`, so that `docker exec -e PATH=/tools/bin who sh` gives you a shell in it.
hints:
  - "`busybox:1.37` would not do: it needs glibc, which the whoami image lacks."
  - "The image must be on the host before `docker run` can mount it: `docker pull busybox:1.37-musl`."
setup: |
  docker rm -f who >/dev/null 2>&1; docker image rm busybox:1.37-musl >/dev/null 2>&1
  docker run -d --name who -p 8081:80 traefik/whoami:v1.11 >/dev/null
checks:
  - name: who still runs whoami on 8081
    run: docker inspect who -f '{{.State.Running}} {{.Config.Image}}' && curl -s localhost:8081 | grep -c '^Hostname:'
    expect: |-
      true traefik/whoami:v1.11
      1
    wait: 5
  - name: busybox:1.37-musl is mounted at /tools, read-only
    run: docker inspect who -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}} {{.RW}}{{end}}'
    expect: image busybox:1.37-musl /tools false
  - name: A shell runs in who
    run: docker exec -e PATH=/tools/bin who sh -c 'ls /whoami && echo shell'
    expect: |-
      /whoami
      shell
solution: |
  docker pull busybox:1.37-musl
  docker rm -f who
  docker run -d --name who -p 8081:80 --mount type=image,source=busybox:1.37-musl,target=/tools traefik/whoami:v1.11
```

```exercise
id: docs-compose
title: Only the public folder
prompt: |
  The image `docs:1` holds a website in `/public` and unfinished pages in `/drafts`. Write a Compose file for the project `docs` with one service, `web`, from `nginx:alpine`, published on port **8082**, that serves `docs:1`'s `/public` folder, and only that, through an image mount at `/usr/share/nginx/html`.

  The checker starts the project.
file: /home/learner/lab/m06/images/docs/compose.yaml
lang: yaml
starter: |
  name: docs
  services:
    web:
      image: nginx:alpine
lint:
  - name: Uses an image mount
    match: 'type: *image'
  - name: Mounts a subpath of the image
    match: 'subpath:'
setup: |
  mkdir -p /home/learner/lab/m06/images/docs/src/public /home/learner/lab/m06/images/docs/src/drafts && cd /home/learner/lab/m06/images/docs
  docker compose down >/dev/null 2>&1; docker image rm docs:1 >/dev/null 2>&1
  printf '<h1>Tide tables</h1>\n' > src/public/index.html
  printf '<h1>Unfinished</h1>\n' > src/drafts/index.html
  printf 'FROM scratch\nCOPY src/ /\n' > Dockerfile
  docker build -q -t docs:1 . >/dev/null
checks:
  - name: The project starts
    run: cd /home/learner/lab/m06/images/docs && docker compose up -d >/dev/null 2>&1; docker compose ps --format '{{.Service}} {{.State}}'
    expect: web running
  - name: Port 8082 serves the public page
    run: sleep 1; curl -s localhost:8082
    expect: <h1>Tide tables</h1>
  - name: web sees public's files and nothing else
    run: docker exec docs-web-1 ls /usr/share/nginx/html
    expect: index.html
  - name: The mount is docs:1, read-only
    run: docker inspect docs-web-1 -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.RW}}{{end}}'
    expect: image docs:1 false
solution: |
  name: docs
  services:
    web:
      image: nginx:alpine
      ports:
        - "8082:80"
      volumes:
        - type: image
          source: docs:1
          target: /usr/share/nginx/html
          image:
            subpath: public
```

```mistakes Common mistakes
- **`-v image:/path`.** Only `--mount type=image` mounts an image; `-v` reads the name as a volume and fails with `invalid mode`.
- **Expecting `docker run` to pull the mounted image.** It doesn't, and the error first sends the CLI to pull the container's own image; pull the mount's image first. Compose pulls it.
- **Expecting to write to an image mount.** It is read-only, whatever `readonly=` says.
- **A leading slash in `image-subpath`.** It is relative to the image's root.
- **Mounting over a folder the container needs.** The image's files hide it; a mount at `/bin` leaves the container without a shell.
- **Restarting to pick up a rebuilt image.** The mount was resolved at creation; recreate the container, ideally with a new tag.
- **`docker image prune -a` on a host that serves data images.** It removes images that are only mounted, and the container can't be recreated.
- **Mounting tools built for another libc.** A dynamically linked program fails with `no such file or directory` where its loader is missing.
- **Trusting the docs on the classic store.** On Docker 29.8.1, image mounts work with `overlay2` too.
```
