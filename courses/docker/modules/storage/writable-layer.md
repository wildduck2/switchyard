---
id: writable-layer
title: The container writable layer
summary: Every file a container creates, changes or deletes lands in a thin writable layer that belongs to that one container and dies with it. Find that layer on disk, read `docker diff` and `docker ps -s` the way the daemon computes them, see what copy-up, whiteouts and the init layer do, and learn why data that matters belongs somewhere else.
minutes: 45
objectives:
  - Find a container's writable layer on disk and explain every entry in it, including whiteouts, opaque folders and the init layer beneath it
  - Read `docker diff` the way the daemon computes it, including what it leaves out and how a change can hide from it
  - Predict when copy-up happens and what it costs, and explain why deleting a file that came with the image never frees space
  - Read the SIZE and virtual columns of `docker ps -s` and the byte counts behind them, and name the disk use they leave out
  - Get files out of a container before `docker rm` deletes its layer, and keep data that matters in volumes
sources:
  - title: Storage
    url: https://docs.docker.com/engine/storage/
  - title: Storage drivers
    url: https://docs.docker.com/engine/storage/drivers/
  - title: OverlayFS storage driver
    url: https://docs.docker.com/engine/storage/drivers/overlayfs-driver/
  - title: docker container diff
    url: https://docs.docker.com/reference/cli/docker/container/diff/
  - title: "docker container ls: --size"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#size
  - title: "docker container run: --storage-opt"
    url: https://docs.docker.com/reference/cli/docker/container/run/#storage-opt
resources:
  - title: "containerd image store"
    url: https://docs.docker.com/engine/storage/containerd/
    kind: docs
    note: "The storage backend Docker Engine 29 uses by default, and what changed from the classic drivers."
  - title: "Overlay Filesystem (kernel documentation)"
    url: https://docs.kernel.org/filesystems/overlayfs.html
    kind: spec
    note: "Whiteouts, opaque folders, copy-up, renames and the redirect_dir, index and metacopy features, from the kernel's side."
  - title: "OCI image layer specification"
    url: https://github.com/opencontainers/image-spec/blob/main/layer.md
    kind: spec
    note: "How a layer tar records deleted files with .wh. entries, including the opaque whiteout."
  - title: "docker container cp"
    url: https://docs.docker.com/reference/cli/docker/container/cp/
    kind: reference
    note: "Copy files in and out of containers, running or stopped, including tar streams."
  - title: "Container filesystem from scratch (iximiuz)"
    url: https://labs.iximiuz.com/tutorials/container-filesystem-from-scratch
    kind: lab
    note: "Build a container's root filesystem and overlay mounts by hand to see what Docker does for you."
---

## Where writes go

An image is read-only. Yet containers write files all the time: logs, caches, uploaded files, a database. Docker makes that work by giving every container its own **writable layer** on top of the image's layers.

```diagram writable-layer
```

- Reads look through the layers from the top down and use the first copy of each file they find.
- Writes land in the writable layer. Changing a file that came with the image first copies the whole file up into the writable layer, and the change is made to the copy. This is **copy-on-write**.
- Deleting a file that came with the image deletes nothing from the image. The writable layer gets a marker, a **whiteout**, that hides it.

Two containers from the same image share every image layer and differ only in their writable layers. This lesson opens that layer up: what `docker diff` and `docker ps -s` say about it, where it is on disk, what copy-up costs, and how long the layer lives. All the output comes from a node running Docker Engine 29.8.1 with the **containerd image store**, the default for new installations, on Linux kernel 6.12. The commands that look at `/proc/mounts` or `/var/lib/docker` run on the node, the machine where `dockerd` runs; on Docker Desktop, that machine is a virtual machine you can't reach this way.

## A first look

Start a container that writes one file and deletes one:

```console runnable
$ docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d' | cut -c1-12
ed804a3b4890
```

`docker diff`, also spelled `docker container diff`, lists what changed compared with the image:

```console runnable
$ docker diff scratchpad
C /etc
D /etc/motd
C /root
A /root/note.txt
```

Every line is a letter and a path inside the container. The reference's table (from the reference):

| Symbol | Description |
| --- | --- |
| `A` | A file or directory was added |
| `D` | A file or directory was deleted |
| `C` | A file or directory was changed |

- `C /etc`: nothing about `/etc` itself changed. It is listed because something inside it did.
- `D /etc/motd`: the container can't see the file any more. The image still has it.
- `C /root`: the same as `/etc`, for the file added below it.
- `A /root/note.txt`: a new file.

The command takes exactly one container and has no options. Zero or two names fail the same way, in the client, with exit status 1; a name the daemon doesn't know fails in the daemon:

```console runnable
$ docker diff --help
Usage:  docker diff CONTAINER

Inspect changes to files or directories on a container's filesystem

Aliases:
  docker container diff, docker diff
$ docker diff; echo "exit $?"
docker: 'docker diff' requires 1 argument

Usage:  docker diff CONTAINER

Run 'docker diff --help' for more information
exit 1
$ docker diff a b; echo "exit $?"
docker: 'docker diff' requires 1 argument

Usage:  docker diff CONTAINER

Run 'docker diff --help' for more information
exit 1
$ docker diff nosuch; echo "exit $?"
Error response from daemon: No such container: nosuch
exit 1
```

Behind it is one API call, `GET /containers/{id}/changes`, which answers with a JSON list:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock http://localhost/containers/scratchpad/changes | jq -c '.[]'
{"Path":"/etc","Kind":0}
{"Path":"/etc/motd","Kind":2}
{"Path":"/root","Kind":0}
{"Path":"/root/note.txt","Kind":1}
```

`Kind` is a number, and the client turns it into the letter (from the source, `api/types/container`):

```go
const (
	// ChangeModify represents the modify operation.
	ChangeModify ChangeType = 0
	// ChangeAdd represents the add operation.
	ChangeAdd ChangeType = 1
	// ChangeDelete represents the delete operation.
	ChangeDelete ChangeType = 2
)

func (ct ChangeType) String() string {
	switch ct {
	case ChangeModify:
		return "C"
	case ChangeAdd:
		return "A"
	case ChangeDelete:
		return "D"
	default:
		return ""
	}
}
```

So `0` is `C`, `1` is `A` and `2` is `D`. A script that reads the API directly gets numbers, not letters.

### How big it is

`docker ps -s` (long form `--size`) adds a SIZE column. The `--format` here keeps just the name and the size:

```console runnable
$ docker ps -s --format 'table {{.Names}}\t{{.Size}}'
NAMES        SIZE
scratchpad   16.4kB (virtual 9.24MB)
```

The first number is the writable layer. The second, `virtual`, is the writable layer plus every read-only layer beneath it. `docker inspect -s` gives both as bytes, in `SizeRw` and `SizeRootFs`; without `-s`, the two fields are empty:

```console runnable
$ docker inspect -s -f '{{.SizeRw}} {{.SizeRootFs}}' scratchpad
16384 9240576
$ docker inspect -f '{{.SizeRw}} {{.SizeRootFs}}' scratchpad
<nil> <nil>
```

The daemon works the sizes out only when a client asks for them (from the source, `daemon/inspect.go`):

```go
	// Don’t hold container lock for size calculation (see https://github.com/moby/moby/issues/31158)
	if options.Size {
		sizeRw, sizeRootFs, err := daemon.imageService.GetContainerLayerSize(ctx, base.ID)
		if err != nil {
			return nil, nil, err
		}
		base.SizeRw = &sizeRw
		base.SizeRootFs = &sizeRootFs
	}
```

`docker ps` has the same switch, with a warning in a comment (from the source, `daemon/list.go`):

```go
				// get the image size (calculation is slow)
				if filter.Size {
					var err error
					newC.SizeRw, newC.SizeRootFs, err = daemon.imageService.GetContainerLayerSize(ctx, newC.ID)
					if err != nil {
						return err
					}
```

It is slow because, as the next section shows, the daemon walks the layer's files to count them. `docker ps -s` on a host with many large containers takes a while for that reason.

The client prints the two numbers with three significant digits in decimal units, and adds `(virtual …)` only when the second one isn't zero (from the source, `cli/command/formatter/container.go`):

```go
func (c *ContainerContext) Size() string {
	if c.FieldsUsed == nil {
		c.FieldsUsed = map[string]any{}
	}
	c.FieldsUsed["Size"] = struct{}{}
	srw := units.HumanSizeWithPrecision(float64(c.c.SizeRw), 3)
	sv := units.HumanSizeWithPrecision(float64(c.c.SizeRootFs), 3)

	sf := srw
	if c.c.SizeRootFs > 0 {
		sf = fmt.Sprintf("%s (virtual %s)", srw, sv)
	}
	return sf
}
```

So 16384 bytes prints as `16.4kB` and 9240576 as `9.24MB`, with a k of 1000, not 1024.

## The layer on disk

The container's root filesystem is an **overlay** mount: the kernel's overlay filesystem, which shows several folders stacked as one. Find it in the node's mount table by the container's full ID:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); grep $id /proc/mounts | cut -d' ' -f1-3
overlay /var/lib/docker/rootfs/overlayfs/ed804a3b48904c6d63a982a20028ac18a5b3c76e3df9c9b96a1b756bc2d31f8d overlay
```

The three fields are the source (`overlay`, a placeholder for this filesystem type), the mount point, under `/var/lib/docker/rootfs/overlayfs/` and named after the container's ID, and the type. The fourth field holds the options, one per line here:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); grep $id /proc/mounts | cut -d' ' -f4 | tr ',' '\n'
rw
relatime
lowerdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/13/fs:/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/1/fs
upperdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/14/fs
workdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/14/work
```

- **`rw`** means the mount is writable, and **`relatime`** is the usual rule for updating access times.
- **`lowerdir`** is the read-only layers, separated by `:`. The leftmost is on top. There are two: `13/fs` and `1/fs`.
- **`upperdir`** is `14/fs`. This is the writable layer: every write goes into this folder.
- **`workdir`** is `14/work`, a scratch folder the kernel needs for its own bookkeeping. The kernel's overlayfs documentation (from the docs): "The "workdir" needs to be an empty directory on the same filesystem as upperdir."

The numbers are folder names that containerd's `overlayfs` snapshotter chose. containerd calls each layer a **snapshot**, and its `ctr` tool lists them, in the `moby` namespace that Docker uses (`ctr` talks to containerd's root-only socket, so it runs with `sudo`). The `cut` keeps the first 40 characters of each line and everything after the 64th, so the long IDs fit:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); sudo ctr -n moby snapshots ls | grep -E "^KEY|$id" | cut -c1-40,65-
KEY                                             PARENT                                                                  KIND
ed804a3b48904c6d63a982a20028ac18a5b3c76e        ed804a3b48904c6d63a982a20028ac18a5b3c76e3df9c9b96a1b756bc2d31f8d-init   Active
ed804a3b48904c6d63a982a20028ac18a5b3c76e-init   sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500 Committed
```

- **`<id>`**, kind **Active**: the writable layer, `14`. Active means writable, still being changed.
- **`<id>-init`**, kind **Committed**, the parent of the writable layer: the **init layer**, `13`. Docker made this read-only layer for this one container; it has a section of its own below.
- **`sha256:9fd9b3…`**, the parent of the init layer: the image's layer, `1`. Alpine has a single layer, and every `alpine:3.22` container on this node uses the same `1/fs`.

### What the writable layer holds

List the upper folder:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); upper=$(grep $id /proc/mounts | grep -o 'upperdir=[^,]*' | cut -d= -f2); sudo sh -c "cd $upper && find . | sort"
.
./etc
./etc/motd
./root
./root/note.txt
$ id=$(docker inspect -f '{{.Id}}' scratchpad); upper=$(grep $id /proc/mounts | grep -o 'upperdir=[^,]*' | cut -d= -f2); sudo sh -c "cd $upper && stat -c '%n: %F, device %t,%T, %s bytes, %b blocks' . etc root etc/motd root/note.txt"
.: directory, device 0,0, 4096 bytes, 8 blocks
etc: directory, device 0,0, 4096 bytes, 8 blocks
root: directory, device 0,0, 4096 bytes, 8 blocks
etc/motd: character special file, device 0,0, 0 bytes, 0 blocks
root/note.txt: regular file, device 0,0, 5 bytes, 8 blocks
```

- **`.`** is the layer's top folder.
- **`etc`** and **`root`** are folders the kernel made so that the changes below them have somewhere to go. The kernel's documentation (from the docs): "The copy_up process first makes sure that the containing directory exists in the upper filesystem - creating it and any parents as necessary."
- **`etc/motd`** is a *character special file* with device number `0,0`, zero bytes and zero blocks. That is a **whiteout**, the marker for a deleted file (from the docs, the kernel's): "A whiteout is created as a character device with 0/0 device number or as a zero-size regular file with the xattr "trusted.overlay.whiteout". When a whiteout is found in the upper level of a merged directory, any matching name in the lower level is ignored, and the whiteout itself is also hidden."
- **`root/note.txt`** is the new file: 5 bytes, `note` and a newline.

`%b` counts **blocks** of 512 bytes, the space actually allocated on disk. The folders and the file each take 8 blocks, one 4096-byte block of the node's ext4 filesystem, and the whiteout takes none: 8 + 8 + 8 + 0 + 8 = 32 blocks, 32 × 512 = 16384 bytes. That is exactly `SizeRw`.

That is how the number is made. For an Active snapshot, the overlayfs snapshotter measures the upper folder (from the source, containerd v2.3.5, `plugins/snapshots/overlay/overlay.go`):

```go
func (o *snapshotter) Usage(ctx context.Context, key string) (_ snapshots.Usage, err error) {
	var (
		usage snapshots.Usage
		info  snapshots.Info
		id    string
	)
	if err := o.ms.WithTransaction(ctx, false, func(ctx context.Context) error {
		id, info, usage, err = storage.GetInfo(ctx, key)
		return err
	}); err != nil {
		return usage, err
	}

	if info.Kind == snapshots.KindActive {
		upperPath := o.upperPath(id)
		du, err := fs.DiskUsage(ctx, upperPath)
		if err != nil {
			// TODO(stevvooe): Consider not reporting an error in this case.
			return snapshots.Usage{}, err
		}
		usage = snapshots.Usage(du)
	}
	return usage, nil
}
```

and `fs.DiskUsage` walks every entry and adds up allocated blocks, counting a hard-linked file once (from the source, `containerd/continuity`, `fs/du_unix.go`):

```go
func diskUsage(ctx context.Context, roots ...string) (Usage, error) {
	var (
		size   int64
		inodes = map[inode]struct{}{} // expensive!
	)

	for _, root := range roots {
		if err := filepath.Walk(root, func(path string, fi os.FileInfo, err error) error {
			if err != nil {
				return err
			}

			select {
			case <-ctx.Done():
				return ctx.Err()
			default:
			}

			stat := fi.Sys().(*syscall.Stat_t)
			inoKey := newInode(stat)
			if _, ok := inodes[inoKey]; !ok {
				inodes[inoKey] = struct{}{}
				size += stat.Blocks * blocksUnitSize
			}

			return nil
		}); err != nil {
			return Usage{}, err
		}
	}

	return Usage{
		Inodes: int64(len(inodes)),
		Size:   size,
	}, nil
}
```

`ctr` shows the same number, in binary units, with the count of entries:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); sudo ctr -n moby snapshots usage $id; sudo ctr -n moby snapshots usage $id-init
KEY                                                              SIZE     INODES
ed804a3b48904c6d63a982a20028ac18a5b3c76e3df9c9b96a1b756bc2d31f8d 16.0 KiB 5
KEY                                                                   SIZE     INODES
ed804a3b48904c6d63a982a20028ac18a5b3c76e3df9c9b96a1b756bc2d31f8d-init 20.0 KiB 11
```

16.0 KiB is 16384 bytes, the `16.4kB` of `docker ps -s`, and the 5 inodes are the five entries `find` listed. The init layer takes 20.0 KiB in 11 entries.

`docker inspect` has no paths for these folders in this store. `GraphDriver` is `null`, and `Driver` names the snapshotter:

```console runnable
$ docker inspect -f '{{json .GraphDriver}} {{.Driver}}' scratchpad
null overlayfs
```

The classic store, which this lesson compares with further down, fills in `GraphDriver`. The mount table is the way in here, and [[under-the-hood]] builds an overlay mount by hand.

## The init layer

Between the image and the writable layer sits `<id>-init`. It is the first folder in `lowerdir`:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); init=$(grep $id /proc/mounts | grep -o 'lowerdir=[^:]*' | cut -d= -f2); sudo sh -c "cd $init && find . | sort"
.
./.dockerenv
./dev
./dev/console
./dev/pts
./dev/shm
./etc
./etc/hostname
./etc/hosts
./etc/mtab
./etc/resolv.conf
$ id=$(docker inspect -f '{{.Id}}' scratchpad); init=$(grep $id /proc/mounts | grep -o 'lowerdir=[^:]*' | cut -d= -f2); sudo sh -c "cd $init && stat -c '%n: %F, %a, %s bytes' .dockerenv etc/hosts etc/hostname etc/resolv.conf dev/console dev/pts dev/shm proc sys && ls -l etc/mtab | cut -d' ' -f9-"
.dockerenv: regular empty file, 755, 0 bytes
etc/hosts: regular empty file, 755, 0 bytes
etc/hostname: regular empty file, 755, 0 bytes
etc/resolv.conf: regular empty file, 755, 0 bytes
dev/console: regular empty file, 755, 0 bytes
dev/pts: directory, 755, 4096 bytes
dev/shm: directory, 755, 4096 bytes
stat: cannot statx 'proc': No such file or directory
stat: cannot statx 'sys': No such file or directory
```

Docker fills it when it creates the container, with this list (from the source, `daemon/initlayer/setup_unix.go`):

```go
// Setup populates a directory with mountpoints suitable
// for bind-mounting things into the container.
//
// This extra layer is used by all containers as the top-most ro layer. It protects
// the container from unwanted side-effects on the rw layer.
func Setup(initLayerFs string, uid int, gid int) error {
	// Since all paths are local to the container, we can just extract initLayerFs.Path()
	initLayer := initLayerFs

	for pth, typ := range map[string]string{
		"/dev/pts":         "dir",
		"/dev/shm":         "dir",
		"/proc":            "dir",
		"/sys":             "dir",
		"/.dockerenv":      "file",
		"/etc/resolv.conf": "file",
		"/etc/hosts":       "file",
		"/etc/hostname":    "file",
		"/dev/console":     "file",
		"/etc/mtab":        "/proc/mounts",
	} {
		parts := strings.Split(pth, "/")
		prev := "/"
		for _, p := range parts[1:] {
			prev = filepath.Join(prev, p)
			unix.Unlink(filepath.Join(initLayer, prev))
		}

		if _, err := os.Stat(filepath.Join(initLayer, pth)); err != nil {
			if os.IsNotExist(err) {
				if err := user.MkdirAllAndChown(filepath.Join(initLayer, filepath.Dir(pth)), 0o755, uid, gid, user.WithOnlyNew); err != nil {
					return err
				}
				switch typ {
				case "dir":
```

For each path, the loop first unlinks every part of it, which removes a file the image had there and does nothing to a folder. Then it creates whatever is missing: a folder with mode 755, an empty file with mode 755, or for `/etc/mtab` a symbolic link to `/proc/mounts`. So:

- **`.dockerenv`**, **`etc/hosts`**, **`etc/hostname`**, **`etc/resolv.conf`** and **`dev/console`** are empty files with mode 755.
- **`dev/pts`** and **`dev/shm`** are folders.
- **`proc`** and **`sys`** are missing, so `stat` failed and the `ls` after `&&` never ran. Alpine's image already has both folders, and the loop only creates what is missing.
- The 11 entries `ctr` counted are `.`, `.dockerenv`, `dev`, its three entries, `etc` and its four.

These files are **mount points**. The comment above the function says the layer holds "mountpoints suitable for bind-mounting things into the container". Inside the container, each is covered by something else:

```console runnable
$ docker exec scratchpad sh -c 'ls -l /.dockerenv; grep -E " /etc/(hosts|hostname|resolv.conf) " /proc/mounts | cut -d" " -f2-3'
-rwxr-xr-x    1 root     root             0 Sep 30 19:48 /.dockerenv
/etc/hostname ext4
/etc/hosts ext4
/etc/resolv.conf ext4
$ docker run --rm alpine:3.22 sh -c 'grep -E " /(dev|dev/shm|dev/pts|proc|sys) " /proc/mounts | cut -d" " -f1-3'
proc /proc proc
tmpfs /dev tmpfs
devpts /dev/pts devpts
sysfs /sys sysfs
shm /dev/shm tmpfs
```

- `/.dockerenv` stays an empty file. Programs check for it to find out that they run in a Docker container.
- `/etc/hosts`, `/etc/hostname` and `/etc/resolv.conf` are files on the node's ext4 disk, bind-mounted from the container's own folder, `/var/lib/docker/containers/<id>`, which appears later in this lesson.
- `/dev` is a tmpfs, `/dev/pts` a devpts, `/dev/shm` another tmpfs named `shm`, `/proc` a proc and `/sys` a sysfs filesystem. None of what happens in them reaches the writable layer.

### Why `docker diff` never shows them

`docker diff` doesn't compare the container with the image. It compares it with the writable layer's **parent**, the init layer (from the source, `daemon/containerd/image_changes.go`):

```go
func (i *ImageService) Changes(ctx context.Context, ctr *container.Container) ([]archive.Change, error) {
	rwl := ctr.RWLayer
	if rwl == nil {
		return nil, fmt.Errorf("RWLayer is unexpectedly nil for container %s", ctr.ID)
	}
	snapshotter := i.client.SnapshotService(ctr.Driver)
	info, err := snapshotter.Stat(ctx, ctr.ID)
	if err != nil {
		return nil, err
	}

	id := stringid.GenerateRandomID()
	parentViewKey := ctr.ID + "-parent-view-" + id
	imageMounts, _ := snapshotter.View(ctx, parentViewKey, info.Parent)

	defer func() {
		if err := snapshotter.Remove(ctx, parentViewKey); err != nil {
			log.G(ctx).WithError(err).Warn("error removing the parent view snapshot")
		}
	}()

	containerRoot, err := rwl.Mount(ctr.GetMountLabel())
	if err != nil {
		return nil, err
	}
	defer func() {
		if err := rwl.Unmount(); err != nil {
			log.G(ctx).WithFields(log.Fields{"error": err, "container": ctr.ID}).Warn("Failed to unmount container RWLayer after export")
		}
	}()
	var changes []archive.Change
	err = mount.WithReadonlyTempMount(ctx, imageMounts, func(imageRoot string) error {
		changes, err = archive.ChangesDirs(containerRoot, imageRoot)
		return err
	})
	return changes, err
}
```

- `snapshotter.Stat` finds the writable layer's parent, `info.Parent`, which is `<id>-init`.
- `snapshotter.View` makes a temporary read-only view of it, and `WithReadonlyTempMount` mounts it.
- `rwl.Mount` mounts the container's own root filesystem, with the writable layer on top.
- `archive.ChangesDirs(containerRoot, imageRoot)` compares the two whole trees.

So the placeholders are in both trees and never show up, and writes to `/etc/hosts` go to the bind-mounted file, outside both. The comparison also walks every file of both trees, so `docker diff` takes as long as the image is big, not as long as the list of changes is.

## How `docker diff` decides

`ChangesDirs` builds a tree for each side and then compares them, entry by entry (from the source, `github.com/moby/go-archive` v0.3.3, `changes.go`):

```go
	for name, newChild := range info.children {
		oldChild := oldChildren[name]
		if oldChild != nil {
			// change?
			oldStat := oldChild.stat
			newStat := newChild.stat
			// Note: We can't compare inode or ctime or blocksize here, because these change
			// when copying a file into a container. However, that is not generally a problem
			// because any content change will change mtime, and any status change should
			// be visible when actually comparing the stat fields. The only time this
			// breaks down is if some code intentionally hides a change by setting
			// back mtime
			if statDifferent(oldStat, newStat) ||
				!bytes.Equal(oldChild.capability, newChild.capability) {
				change := Change{
					Path: newChild.path(),
					Kind: ChangeModify,
				}
				*changes = append(*changes, change)
				newChild.added = true
			}

			// Remove from copy so we can detect deletions
			delete(oldChildren, name)
		}

		newChild.addChanges(oldChild, changes)
	}
	for _, oldChild := range oldChildren {
		// delete
		change := Change{
			Path: oldChild.path(),
			Kind: ChangeDelete,
		}
		*changes = append(*changes, change)
	}

	// If there were changes inside this directory, we need to add it, even if the directory
	// itself wasn't changed. This is needed to properly save and restore filesystem permissions.
	// As this runs on the daemon side, file paths are OS specific.
	if len(*changes) > sizeAtEntry && info.isDir() && !info.added && info.path() != string(os.PathSeparator) {
		change := Change{
			Path: info.path(),
			Kind: ChangeModify,
		}
		// Let's insert the directory entry before the recently added entries located inside this dir
		*changes = append(*changes, change) // just to resize the slice, will be overwritten
		copy((*changes)[sizeAtEntry+1:], (*changes)[sizeAtEntry:])
		(*changes)[sizeAtEntry] = change
	}
```

and `statDifferent` decides whether an entry that exists on both sides changed (from the source, `changes_unix.go`):

```go
func statDifferent(oldStat fs.FileInfo, newStat fs.FileInfo) bool {
	oldSys := oldStat.Sys().(*syscall.Stat_t)
	newSys := newStat.Sys().(*syscall.Stat_t)
	// Don't look at size for dirs, its not a good measure of change
	if oldStat.Mode() != newStat.Mode() ||
		oldSys.Uid != newSys.Uid ||
		oldSys.Gid != newSys.Gid ||
		oldSys.Rdev != newSys.Rdev ||
		// Don't look at size or modification time for dirs, its not a good
		// measure of change. See https://github.com/moby/moby/issues/9874
		// for a description of the issue with modification time, and
		// https://github.com/moby/moby/pull/11422 for the change.
		// (Note that in the Windows implementation of this function,
		// modification time IS taken as a change). See
		// https://github.com/moby/moby/pull/37982 for more information.
		(!oldStat.Mode().IsDir() &&
			(!sameFsTime(oldStat.ModTime(), newStat.ModTime()) || (oldStat.Size() != newStat.Size()))) {
		return true
	}
	return false
}
```

Five rules follow from these two functions:

1. **An entry is `C` when its metadata differs:** file type and permission bits, owner, group, or device number; for anything but a folder, also the modification time or the size; or its `security.capability` attribute, the file capabilities. The contents are never read.
2. **A folder's own time stamp never counts.** A folder gets a `C` line only when something inside it changed. That is the last block of `addChanges`, which also puts the folder's line before the lines for its contents.
3. **An entry that is only in the container is `A`**, and so is everything below it: `addChanges` recurses into it.
4. **An entry that is only in the image is `D`**, once. Nothing below a deleted folder is listed.
5. **The order is random.** `for name, newChild := range info.children` walks a Go map, and Go randomizes the order of map iteration.

The last one is easy to see. Six runs of the same command, one line per run:

```console runnable
$ for i in 1 2 3 4 5 6; do docker diff scratchpad | tr '\n' ' '; echo; done
C /root A /root/note.txt C /etc D /etc/motd
C /root A /root/note.txt C /etc D /etc/motd
C /root A /root/note.txt C /etc D /etc/motd
C /etc D /etc/motd C /root A /root/note.txt
C /root A /root/note.txt C /etc D /etc/motd
C /etc D /etc/motd C /root A /root/note.txt
```

The `/etc` pair and the `/root` pair swap places from run to run, while each folder stays in front of its own entries. The reference's example is sorted by path, but the output isn't. When you compare two diffs, or grep one in a script, sort by the second field:

```bash runnable
docker diff scratchpad | sort -k2
```

### A container that does more

This container has a volume on `/data` and a tmpfs on `/scratch`, two folders Alpine doesn't have:

```bash runnable
docker run -d --name edits -v edits-data:/data --tmpfs /scratch alpine:3.22 sleep 1d
```

Six commands run in it, then the sorted diff:

```console runnable
$ docker exec edits sh -c 'mkdir -p /srv/a/b && echo x > /srv/a/b/f'
$ docker exec edits mv /etc/issue /etc/issue.old
$ docker exec edits rm -r /etc/apk
$ docker exec edits sh -c 'echo tmp > /tmp/x && rm /tmp/x'
$ docker exec edits ln -s /etc/os-release /root/os
$ docker exec edits sh -c 'echo v > /data/v; echo t > /scratch/t; echo "10.0.0.9 extra" >> /etc/hosts'
$ docker diff edits | sort -k2
A /data
C /etc
D /etc/apk
D /etc/issue
A /etc/issue.old
C /root
A /root/os
A /scratch
C /srv
A /srv/a
A /srv/a/b
A /srv/a/b/f
```

Line by line:

- **`A /data`** and **`A /scratch`**: the runtime created the two mount points in the writable layer, because the image has no such folders. The files written into the volume and the tmpfs, `/data/v` and `/scratch/t`, aren't listed: they are in other filesystems.
- **`C /etc`**: its contents changed.
- **`D /etc/apk`**: one line for the whole folder. Its five entries are gone too, and none of them is listed (rule 4).
- **`D /etc/issue`** and **`A /etc/issue.old`**: a rename is a deletion and an addition.
- **`C /root`** and **`A /root/os`**: a new symbolic link.
- **`C /srv`**, **`A /srv/a`**, **`A /srv/a/b`** and **`A /srv/a/b/f`**: a new tree lists every entry (rule 3).
- Nothing for **`/tmp`**: the file came and went, and the folder's time stamp doesn't count (rule 2).
- Nothing for **`/etc/hosts`**, though a line was appended to it: the file is a bind mount, outside the layer.

### A change `docker diff` misses

Rule 1 has a gap: the contents are never compared. Change a file without changing its size, then put its modification time back:

```console runnable
$ docker exec edits sh -c 't=$(stat -c %Y /etc/alpine-release); echo 9.99.9 > /etc/alpine-release; touch -d @$t /etc/alpine-release; cat /etc/alpine-release'
9.99.9
$ docker diff edits | grep -c alpine-release; docker ps -s --format '{{.Names}} {{.Size}}' -f name=edits
0
edits 53.2kB (virtual 9.28MB)
```

The file said `3.22.6` and now says `9.99.9`, both 7 bytes with the newline. With the same size and the same time, `statDifferent` sees no change, and `docker diff` has no line for it, though the layer, at 53.2 kB, holds the new copy. The comment in `addChanges` admits it: "The only time this breaks down is if some code intentionally hides a change by setting back mtime". `docker diff` is a quick look for honest programs, not a way to prove that nothing was tampered with.

### A real service

nginx changes a few files when it starts:

```console runnable
$ docker run -d --name web nginx:alpine | cut -c1-12; sleep 2; docker diff web | sort -k2
a24b6ecdfaa5
C /etc
C /etc/nginx
C /etc/nginx/conf.d
C /etc/nginx/conf.d/default.conf
C /run
A /run/nginx.pid
C /var
C /var/cache
C /var/cache/nginx
A /var/cache/nginx/client_temp
A /var/cache/nginx/fastcgi_temp
A /var/cache/nginx/proxy_temp
A /var/cache/nginx/scgi_temp
A /var/cache/nginx/uwsgi_temp
$ docker ps -s --format '{{.Names}} {{.Size}}' -f name=web
web 81.9kB (virtual 66.8MB)
```

- **`C /etc/nginx/conf.d/default.conf`**: a script in the image's entrypoint edited it. A second `web`, started the same way, logged it, and its file has an IPv6 `listen` line on line 3 that the image's copy lacks; the `--rm` container ran `grep` instead of nginx:

```console runnable
$ docker run -d --name web nginx:alpine | cut -c1-12; sleep 2; docker logs web 2>&1 | grep default.conf
a67a0a2086de
10-listen-on-ipv6-by-default.sh: info: Getting the checksum of /etc/nginx/conf.d/default.conf
10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
$ docker exec web grep -n listen /etc/nginx/conf.d/default.conf; docker run --rm nginx:alpine grep -n listen /etc/nginx/conf.d/default.conf
2:    listen       80;
3:    listen  [::]:80;
22:    # proxy the PHP scripts to Apache listening on 127.0.0.1:80
28:    # pass the PHP scripts to FastCGI server listening on 127.0.0.1:9000
2:    listen       80;
21:    # proxy the PHP scripts to Apache listening on 127.0.0.1:80
27:    # pass the PHP scripts to FastCGI server listening on 127.0.0.1:9000
```

- **`A /run/nginx.pid`**: nginx writes its process ID there.
- **`A /var/cache/nginx/*_temp`**: five folders nginx creates for temporary files.
- The folder lines above them (`C /etc`, `C /run`, `C /var`, and so on) are rule 2.

The whole writable layer is 81.9 kB. The reference's example for `docker diff` is from another nginx build and an older engine: it shows `/var/lib/nginx/tmp` folders and `C /dev`, `C /dev/console` and other `/dev` lines. None of the containers here list anything under `/dev`, since `/dev` is a tmpfs, as shown above.

```quiz
id: diff-letters
question: "`docker diff web` prints `D /usr/share/nginx/html/index.html`. What happened?"
options:
  - The file was deleted from the nginx image
  - text: The container deleted it; the image still has it, hidden by a whiteout in the writable layer
    correct: true
  - The file was downloaded
  - The file is a directory
explain: Image layers never change. A new container from the same image has the file again.
```

```quiz
id: diff-order
question: "A script saves `docker diff app` twice, a minute apart, and the two files differ, though nothing ran in between. Why?"
options:
  - text: "The daemon builds the list by walking Go maps, so the order changes from call to call; sort by path before comparing"
    correct: true
  - The second call also counts the first call's files
  - "`docker diff` lists the newest changes first"
  - The container's clock moved, and time stamps count
explain: "`docker diff app | sort -k2` gives the same text every time for the same changes."
```

```quiz
id: diff-hosts
question: "You append a line to `/etc/hosts` inside a container. Why doesn't `docker diff` list `/etc/hosts`?"
options:
  - text: "The file is bind-mounted from the container's folder on the host, outside the writable layer, and diff compares against the init layer, which has a placeholder there"
    correct: true
  - "`docker diff` skips everything under `/etc`"
  - The change is listed only after the container stops
  - "`/etc/hosts` is in the image, and image files are never listed"
explain: "The same goes for `/etc/hostname` and `/etc/resolv.conf`, and for anything inside a volume, a bind mount or a tmpfs."
```

## Copy-up: when it happens and what it costs

Six containers from `alpine:3.22`, each started with `docker run -d --name <name> alpine:3.22 sleep 1d`, each do one thing to the 4.6 MB `/usr/lib/libcrypto.so.3` that came with the image:

```console runnable
$ docker exec c-read sh -c 'cat /usr/lib/libcrypto.so.3 > /dev/null'
$ docker exec c-open sh -c ': >> /usr/lib/libcrypto.so.3'
$ docker exec c-chmod chmod 700 /usr/lib/libcrypto.so.3
$ docker exec c-touch touch /usr/lib/libcrypto.so.3
$ docker exec c-byte sh -c 'printf X | dd of=/usr/lib/libcrypto.so.3 bs=1 seek=100 conv=notrunc 2>/dev/null'
$ docker exec c-delete rm /usr/lib/libcrypto.so.3
$ docker ps -s --format 'table {{.Names}}\t{{.Size}}' -f name=c-
NAMES      SIZE
c-delete   16.4kB (virtual 9.24MB)
c-byte     4.62MB (virtual 13.8MB)
c-touch    4.62MB (virtual 13.8MB)
c-chmod    4.62MB (virtual 13.8MB)
c-open     4.62MB (virtual 13.8MB)
c-read     4.1kB (virtual 9.23MB)
$ for c in c-read c-open c-chmod c-touch c-byte c-delete; do echo "$c: $(docker diff $c | tr '\n' ' ')"; done
c-read:
c-open:
c-chmod: C /usr C /usr/lib C /usr/lib/libcrypto.so.3
c-touch: C /usr C /usr/lib C /usr/lib/libcrypto.so.3
c-byte: C /usr C /usr/lib C /usr/lib/libcrypto.so.3
c-delete: C /usr C /usr/lib D /usr/lib/libcrypto.so.3
```

- **`c-read`** read the whole file and wrote nothing: 4.1 kB, the empty layer, and no diff. Reading never copies.
- **`c-open`** ran `: >>`, which opens the file for appending and writes nothing. The layer grew by the whole file, 4.62 MB, and `docker diff` has **nothing** to say, because the copy has the same size, time and mode as the original.
- **`c-chmod`** changed only the permission bits, and the whole file was still copied.
- **`c-touch`** changed only the time stamp: the whole file again.
- **`c-byte`** overwrote a single byte in place, so the size didn't change; the time stamp did. 4.62 MB for one byte.
- **`c-delete`** removed the file. Its layer is 16.4 kB: a whiteout and two folders, `usr` and `usr/lib`. Its `virtual` size, 9.24 MB, is the same as `c-read`'s, give or take those folders, because the 4.6 MB are still in the image's layer. Deleting a file that came with the image frees nothing.
- The four copies raised `virtual` to 13.8 MB: 9.23 MB of image and init layer, plus 4.6 MB of copy.

The kernel's documentation describes exactly this (from the docs): "When a file in the lower filesystem is accessed in a way the requires write-access, such as opening for write access, changing some metadata etc., the file is first copied from the lower filesystem to the upper filesystem (copy_up)." It also says: "The copy_up may turn out to be unnecessary, for example if the file is opened for read-write but the data is not modified." That is `c-open`.

The copy keeps the original's metadata, which is why `c-open` has no diff line. The file in the container and the copy in the upper folder both still say `Aug 25 21:01`:

```console runnable
$ docker exec c-read ls -l /usr/lib/libcrypto.so.3; docker exec c-open ls -l /usr/lib/libcrypto.so.3
-rwxr-xr-x    1 root     root       4598680 Aug 25 21:01 /usr/lib/libcrypto.so.3
-rwxr-xr-x    1 root     root       4598680 Aug 25 21:01 /usr/lib/libcrypto.so.3
$ id=$(docker inspect -f '{{.Id}}' c-open); upper=$(grep $id /proc/mounts | grep -o 'upperdir=[^,]*' | cut -d= -f2); sudo sh -c "cd $upper && find . -type f -exec ls -l {} \;"
-rwxr-xr-x 1 root root 4598680 Aug 25 21:01 ./usr/lib/libcrypto.so.3
```

The kernel (from the docs): "It then creates the object with the same metadata (owner, mode, mtime, symlink-target etc.) and then if the object is a file, the data is copied from the lower to the upper filesystem."

The cost is paid once per file: after the copy, the file is in the upper folder, and later writes go straight to it. The Docker docs' advice follows (from the docs): "Use volumes for write-heavy applications." A database that rewrites a large file from its image copies the whole file on its first write, then keeps writing through the overlay. This module's lesson on storage drivers and snapshotters measures a 50 MB copy.

### Three kernel features that are off

The overlay module has switches that change these rules. On this node, all three are off:

```console runnable
$ cat /sys/module/overlay/parameters/redirect_dir /sys/module/overlay/parameters/metacopy /sys/module/overlay/parameters/index
N
N
N
```

- **`redirect_dir`** would let folders from the image be renamed; it is the next topic.
- **`metacopy`** would make `chmod` and `touch` cheap (from the docs, the kernel's): "When the "metacopy" feature is enabled, overlayfs will only copy up metadata (as opposed to whole file), when a metadata specific operation like chown/chmod is performed." With it off, `c-chmod` and `c-touch` paid for the data.
- **`index`** keeps hard links together (from the docs): "If this feature is disabled and a file with multiple hard links is copied up, then this will "break" the link. Changes will not be propagated to other names referring to the same inode."

The mount options in `/proc/mounts` named none of them, so the module's defaults, these `N`s, apply. They are the host kernel's settings: Docker doesn't choose them, and a container can't change them.

### Two opens of one file, and renames

The OverlayFS driver page warns about this case (from the docs):

> Suppose that your application calls `fd1=open("foo", O_RDONLY)` and then `fd2=open("foo", O_RDWR)`. In this case, your application expects `fd1` and `fd2` to refer to the same file. However, due to a copy-up operation that occurs after the second calling to `open(2)`, the descriptors refer to different files. The `fd1` continues to reference the file in the image (`lowerdir`) and the `fd2` references the file in the container (`upperdir`). A workaround for this is to `touch` the files which causes the copy-up operation to happen.

A small Python script tries it, and also three renames. It runs in `python:3.13-alpine`, whose `/etc/alpine-release` says `3.24.2`:

```console runnable
$ cat /home/learner/lab/ow.py
# ow.py: two opens of one image file, then renames
import os
f1 = open("/etc/alpine-release")         # read-only: no copy-up yet
f2 = open("/etc/alpine-release", "r+")   # read-write: copy-up now
f2.write("X")
f2.flush()
print("read through the first open:", repr(f1.read()))
for src, dst in [("/etc/apk", "/etc/apk2"), ("/etc/issue", "/etc/issue2")]:
    try:
        os.rename(src, dst)
        print("rename", src, "ok")
    except OSError as e:
        print("rename", src, "failed:", e)
os.mkdir("/made-here")
os.rename("/made-here", "/moved-here")
print("rename /made-here ok")
$ docker run --rm -v /home/learner/lab/ow.py:/ow.py:ro python:3.13-alpine python3 /ow.py
read through the first open: 'X.24.2\n'
rename /etc/apk failed: [Errno 18] Cross-device link: '/etc/apk' -> '/etc/apk2'
rename /etc/issue ok
rename /made-here ok
```

- **The first open sees the write.** `f1` was opened read-only before the copy-up, yet it reads `X.24.2`, the `X` that `f2` wrote into the copy. On kernel 6.12, the two descriptors don't split. The kernel's own list of "cases that overlayfs doesn't currently handle" (from the docs) names three: access times on lower files, shared memory maps of lower files opened read-only, and writing to a lower file that is being executed. This one isn't among them. The workaround the Docker docs describe, and their note about `yum`, are for older kernels.
- **Renaming `/etc/apk` fails** with error 18, `EXDEV`, "Cross-device link". The kernel (from the docs): "When renaming a directory that is on the lower layer or merged (i.e. the directory was not created on the upper layer to start with) overlayfs can handle it in two different ways: 1. return EXDEV error: this error is returned by rename(2) when trying to move a file or directory across filesystem boundaries. Hence applications are usually prepared to handle this error (mv(1) for example recursively copies the directory tree). This is the default behavior." The other way is `redirect_dir`, which is `N` here.
- **Renaming the file `/etc/issue` works:** the kernel copies the file up, then renames the copy.
- **Renaming `/made-here` works:** the folder was created in the container, so it is only in the upper folder.

The Docker docs give the same advice (from the docs): "Your application needs to be designed to handle `EXDEV` and fall back to a "copy and unlink" strategy." `mv` already does. It moved `/etc/ssl` by copying it, file by file, into the writable layer:

```console runnable
$ docker exec mover du -sh /etc/ssl; docker exec mover mv /etc/ssl /etc/ssl2; docker diff mover | sort -k2
232.0K	/etc/ssl
C /etc
D /etc/ssl
A /etc/ssl2
A /etc/ssl2/cert.pem
A /etc/ssl2/certs
A /etc/ssl2/certs/ca-certificates.crt
A /etc/ssl2/ct_log_list.cnf
A /etc/ssl2/ct_log_list.cnf.dist
A /etc/ssl2/openssl.cnf
A /etc/ssl2/openssl.cnf.dist
A /etc/ssl2/private
$ docker ps -s --format '{{.Names}} {{.Size}}' -f name=mover
mover 250kB (virtual 9.47MB)
```

232 kB of files became a 250 kB layer, and the diff lists every copied entry: one `D` for the old folder and an `A` for each new entry. Renaming a large folder that came with the image copies all of it.

```quiz
id: open-copy-up
question: "A container ran `: >> /usr/lib/libcrypto.so.3`, which opens the 4.6 MB file for appending and writes nothing. `docker ps -s` now shows 4.62MB, and `docker diff` shows nothing. Why?"
options:
  - text: "Opening for write copied the whole file up; the copy has the same size, time and mode, and diff compares only metadata"
    correct: true
  - "`docker ps -s` counts files that are open"
  - "The write went to the image layer, which diff doesn't show"
  - "`docker diff` hides files under `/usr/lib`"
explain: "The kernel copies at the first access that needs write access, even when nothing is written."
```

```quiz
id: delete-no-save
question: "A container deletes a 4.6 MB library that came with its image. What happens to disk use?"
options:
  - text: "Nothing is freed: the image's layer still holds the file, and the writable layer gains a whiteout and a few folders"
    correct: true
  - "The image shrinks by 4.6 MB"
  - "The writable layer shrinks by 4.6 MB"
  - "The file moves into the writable layer"
explain: "Only files the container itself added are freed when it deletes them, as the find-growth task below shows."
```

```quiz
id: rename-exdev
question: "A program calls `rename(\"/opt/app\", \"/opt/app.old\")` on a folder that came with the image, and gets `EXDEV`. What is going on?"
options:
  - text: "Overlay can't rename a folder from a lower layer unless redirect_dir is on, so it returns EXDEV, and the program has to copy and delete instead"
    correct: true
  - "/opt is a mount point"
  - "The container is read-only"
  - "Folders can never be renamed in a container"
explain: "A folder the container created itself renames fine, and so does a single file, which is copied up first."
```

## Whiteouts and opaque folders

A deleted file becomes a whiteout. A folder that is deleted and made again gets a different marker. This container removes `/etc/motd`, removes `/etc/apk` with its contents, then creates `/etc/apk` again with one file:

```console runnable
$ docker exec opaque sh -c 'rm /etc/motd; rm -r /etc/apk; mkdir /etc/apk; echo mine > /etc/apk/world'
$ docker diff opaque | sort -k2
C /etc
C /etc/apk
D /etc/apk/arch
D /etc/apk/keys
D /etc/apk/protected_paths.d
D /etc/apk/repositories
C /etc/apk/world
D /etc/motd
```

`/etc/apk` exists on both sides again, with the same mode and owner, so it gets `C` only for its contents (rule 2). The image's `arch`, `keys`, `protected_paths.d` and `repositories` are `D`, and `world`, which the image also has, is `C`: 74 bytes then, 5 now. On disk:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' opaque); upper=$(grep $id /proc/mounts | grep -o 'upperdir=[^,]*' | cut -d= -f2); sudo sh -c "cd $upper && find . | sort && stat -c '%n: %F, device %t,%T' etc/motd && getfattr -d -m - etc etc/apk"
.
./etc
./etc/apk
./etc/apk/world
./etc/motd
etc/motd: character special file, device 0,0
# file: etc
trusted.overlay.impure="y"
trusted.overlay.origin=0sAPsdAAGZ5r68AqJNAblYo23B598mfUcAAJ7P9i4=

# file: etc/apk
trusted.overlay.opaque="y"
$ docker exec opaque ls -A /etc/apk
world
```

- **`etc/motd`** is a whiteout, a character device `0,0`, as before.
- **`etc/apk`** is a real folder with the extended attribute `trusted.overlay.opaque="y"`, and there are no whiteouts inside it. The kernel (from the docs): "A directory is made opaque by setting the xattr "trusted.overlay.opaque" to "y". Where the upper filesystem contains an opaque directory, any directory in the lower filesystem with the same name is ignored." That one attribute hides all four old entries, and `ls -A` sees only `world`.
- **`etc`** carries two attributes the kernel sets for its own use. `trusted.overlay.origin` records which lower folder it was copied up from (from the docs): "On every copy_up, an NFS file handle of the lower inode, along with the UUID of the lower filesystem, are encoded and stored in an extended attribute "trusted.overlay.origin" on the upper inode." `trusted.overlay.impure` is another marker of that kind. Neither is for you to edit.

### When the layer leaves the machine

Character devices and `trusted.*` attributes don't travel. The two commands that take a container's files away turn them into something else. `docker export` writes the **merged** view as one tar, so deleted files are simply absent:

```console runnable
$ docker export opaque | tar -t | grep -E '^etc/(motd|apk)'
etc/apk/
etc/apk/world
```

`docker commit` turns the writable layer into a new image layer, 16.4 kB here, and `docker save` writes that layer out in the OCI format:

```console runnable
$ docker commit opaque opaque-img >/dev/null; docker image history opaque-img --format '{{.Size}} {{.CreatedBy}}' | head -n 2
16.4kB sleep 1d
0B CMD ["/bin/sh"]
$ docker save opaque-img -o /tmp/oi.tar && mkdir -p /tmp/oi && tar -xf /tmp/oi.tar -C /tmp/oi && top=$(jq -r '.[0].Layers[-1]' /tmp/oi/manifest.json) && tar -tzf /tmp/oi/$top 2>/dev/null || tar -tf /tmp/oi/$top
etc/
etc/apk/
etc/apk/.wh.arch
etc/apk/.wh.keys
etc/apk/.wh.protected_paths.d
etc/apk/.wh.repositories
etc/apk/world
etc/.wh.motd
```

In a layer tar, a deletion is an empty file named `.wh.` plus the name. The OCI image specification (from the docs): "A whiteout file is an empty file with a special filename that signifies a path should be deleted. A whiteout filename consists of the prefix `.wh.` plus the basename of the path to be deleted." So `etc/.wh.motd` deletes `etc/motd`, and the recreated `/etc/apk` became one `.wh.` entry for each of the four old entries, next to the new `world`.

The specification also allows a single entry for the whole folder (from the docs): "An opaque whiteout entry is a file with the name `.wh..wh..opq` indicating that all siblings are hidden in the lower layer." The commit here didn't use it. Both forms mean the same thing to whatever unpacks the layer. `docker cp`, `docker export` and `docker commit` each get their own lesson: `cp` in [[debugging]], `export` and `commit` in [[images-and-registries]].

```quiz
id: whiteout-disk
question: "In a container's upper folder, `stat` says `etc/motd` is a character special file with device 0,0. What is it?"
options:
  - text: "A whiteout: it hides `/etc/motd` from the image"
    correct: true
  - A device node the container created
  - A file that is still being written
  - "An empty `/etc/motd`"
explain: "In a layer tar, the same deletion becomes an empty file named `etc/.wh.motd`."
```

## SIZE, virtual, and what they leave out

The storage drivers page has an experiment: five containers from one image, then a five-byte file in three of them. Here it is on this node, with `alpine:3.22` in place of the docs' own image:

```console runnable
$ for i in 1 2 3 4 5; do docker run -dit --name my_container_$i alpine:3.22 sh; done | cut -c1-12
4a8273ea7ba0
0c67620f6752
11bb9f7ed36b
05d400b1ce44
5184016d9d25
$ docker ps --size --format 'table {{.ID}}\t{{.Image}}\t{{.Names}}\t{{.Size}}'
CONTAINER ID   IMAGE         NAMES            SIZE
5184016d9d25   alpine:3.22   my_container_5   4.1kB (virtual 9.23MB)
05d400b1ce44   alpine:3.22   my_container_4   4.1kB (virtual 9.23MB)
11bb9f7ed36b   alpine:3.22   my_container_3   4.1kB (virtual 9.23MB)
0c67620f6752   alpine:3.22   my_container_2   4.1kB (virtual 9.23MB)
4a8273ea7ba0   alpine:3.22   my_container_1   4.1kB (virtual 9.23MB)
$ for i in 1 2 3; do docker exec my_container_$i sh -c 'printf hello > /out.txt'; done
$ docker ps --size --format 'table {{.ID}}\t{{.Image}}\t{{.Names}}\t{{.Size}}'
CONTAINER ID   IMAGE         NAMES            SIZE
5184016d9d25   alpine:3.22   my_container_5   4.1kB (virtual 9.23MB)
05d400b1ce44   alpine:3.22   my_container_4   4.1kB (virtual 9.23MB)
11bb9f7ed36b   alpine:3.22   my_container_3   8.19kB (virtual 9.23MB)
0c67620f6752   alpine:3.22   my_container_2   8.19kB (virtual 9.23MB)
4a8273ea7ba0   alpine:3.22   my_container_1   8.19kB (virtual 9.23MB)
```

The docs show `0B` before and `5B` after. Here, every empty layer is `4.1kB`, the upper folder's own 4096-byte block, and `hello` added one more block: 8.19 kB. The containerd store counts allocated blocks, as shown above. The docs' page describes the classic `overlay2` driver; its note says so (from the docs): "This page describes the classic storage drivers, such as `overlay2`."

The same experiment on the classic store shows the docs' numbers. The node's `daemon.json` got one more key, followed by a daemon restart:

```json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"],
  "features": { "containerd-snapshotter": false }
}
```

```console runnable
$ docker info -f '{{.Driver}}'; docker pull -q alpine:3.22
overlay2
docker.io/library/alpine:3.22
$ for i in 1 2 3; do docker run -dit --name my_container_$i alpine:3.22 sh; done | cut -c1-12; docker exec my_container_1 sh -c 'printf hello > /out.txt'
f1c0ce16f34f
ed4b72ecf2bb
7de52450649e
$ docker ps --size --format 'table {{.Names}}\t{{.Size}}'
NAMES            SIZE
my_container_3   0B (virtual 8.54MB)
my_container_2   0B (virtual 8.54MB)
my_container_1   5B (virtual 8.54MB)
$ docker inspect -s -f '{{.SizeRw}} {{.SizeRootFs}}' my_container_1
5 8539885
$ docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d' | cut -c1-12; sleep 1; docker diff scratchpad; docker ps -s --format '{{.Names}} {{.Size}}' -f name=scratchpad
ef0b32c3ac70
C /root
A /root/note.txt
C /etc
D /etc/motd
scratchpad 5B (virtual 8.54MB)
$ docker inspect -f '{{json .GraphDriver.Data}}' scratchpad | jq -r 'to_entries[] | .key' | tr '\n' ' '; echo
ID LowerDir MergedDir UpperDir WorkDir
```

- `overlay2` counts the bytes in files: `0B` for an empty layer, `5B` for `hello`, and `5B` for `scratchpad`, whose `note` and newline are its only file bytes. Folders and whiteouts count nothing.
- The `virtual` size is 8.54 MB against 9.23 MB, because the two stores unpack and measure the image differently.
- `docker diff` gives the same four lines, in yet another order.
- `GraphDriver.Data` holds `LowerDir`, `MergedDir`, `UpperDir` and `WorkDir`, the paths that are `null` in the containerd store.

The node went back to the containerd store afterwards. That took more than removing the key; this module's lesson on storage drivers and snapshotters explains why.

### Where virtual comes from

Back on the containerd store. For `c-read`, the container that only read a file, `ctr` measured the three layers:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' c-read); p=$(sudo ctr -n moby snapshots info $id-init | jq -r .Parent); sudo ctr -n moby snapshots usage $id; sudo ctr -n moby snapshots usage $id-init; sudo ctr -n moby snapshots usage $p
KEY                                                              SIZE    INODES
ac431a499c57ab3337f48485e7e7d8b2ed71a69390e10df1676d32742903376e 4.0 KiB 1
KEY                                                                   SIZE     INODES
ac431a499c57ab3337f48485e7e7d8b2ed71a69390e10df1676d32742903376e-init 20.0 KiB 11
KEY                                                                     SIZE    INODES
sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500 8.8 MiB 520
$ docker inspect -s -f '{{.SizeRw}} {{.SizeRootFs}}' c-read
4096 9228288
```

4096 + 20480 + 9203712 (the 8.8 MiB of the image's layer) = 9228288, which is `SizeRootFs` to the byte. The daemon adds the writable layer to every parent, all the way down (from the source, `daemon/containerd/service.go`):

```go
func (i *ImageService) GetContainerLayerSize(ctx context.Context, containerID string) (int64, int64, error) {
	ctr := i.containers.Get(containerID)
	if ctr == nil {
		return 0, 0, nil
	}

	snapshotter := i.client.SnapshotService(ctr.Driver)
	rwLayerUsage, err := snapshotter.Usage(ctx, containerID)
	if err != nil {
		if cerrdefs.IsNotFound(err) {
			return 0, 0, errdefs.NotFound(fmt.Errorf("rw layer snapshot not found for container %s", containerID))
		}
		return 0, 0, errdefs.System(errors.Wrapf(err, "snapshotter.Usage failed for %s", containerID))
	}

	unpackedUsage, err := calculateSnapshotParentUsage(ctx, snapshotter, containerID)
	if err != nil {
		if cerrdefs.IsNotFound(err) {
			log.G(ctx).WithField("ctr", containerID).Warn("parent of container snapshot no longer present")
		} else {
			log.G(ctx).WithError(err).WithField("ctr", containerID).Warn("unexpected error when calculating usage of the parent snapshots")
		}
	}
	log.G(ctx).WithFields(log.Fields{
		"rwLayerUsage": rwLayerUsage.Size,
		"unpacked":     unpackedUsage.Size,
	}).Debug("GetContainerLayerSize")

	// TODO(thaJeztah): include content-store size for the image (similar to "GET /images/json")
	return rwLayerUsage.Size, rwLayerUsage.Size + unpackedUsage.Size, nil
}
```

The `TODO` says what's missing: the compressed copy of the image in containerd's content store. That is why `docker image ls` shows `alpine:3.22` bigger than any container's virtual size:

```console runnable
$ docker image ls alpine:3.22
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   5291449c3df7       13.4MB         4.21MB   U
```

13.4 MB of DISK USAGE is the 4.21 MB of compressed CONTENT SIZE plus about 9.2 MB unpacked. The `U` under EXTRA means "In Use" by a container.

Two containers from the same image share that 9.2 MB. Their `lowerdir` lines differ only in the init layer (the long folder prefix is cut here):

```console runnable
$ for i in 1 2; do id=$(docker inspect -f '{{.Id}}' my_container_$i); grep $id /proc/mounts | grep -o 'lowerdir=[^,]*' | sed 's|/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/||g'; done
lowerdir=69/fs:1/fs
lowerdir=71/fs:1/fs
```

Adding up the virtual sizes of five containers counts `1/fs` five times. The docs put it this way (from the docs): "Therefore, you can't just total the virtual sizes."

### What SIZE doesn't count

The docs list more places a container uses disk (from the docs): "Disk space used for log files stored by the logging-driver", "Volumes and bind mounts used by the container", "Disk space used for the container's configuration files, which are typically small", "Memory written to disk (if swapping is enabled)" and "Checkpoints". The configuration files are in the container's own folder:

```console runnable
$ sudo sh -c 'du -sh /var/lib/docker/containers/*'
36K	/var/lib/docker/containers/05d400b1ce44b5311bc46509036487c1d1d637fb5fe3cf9db4c2fa57b08722af
36K	/var/lib/docker/containers/0c67620f675286cb65f7d258232063123d24d6885650fcf4c7595cb611e89758
36K	/var/lib/docker/containers/11bb9f7ed36bebc8fe7e345228d3667c35074bb17e9fac5018c5eff93853283f
36K	/var/lib/docker/containers/4a8273ea7ba048cbfb77f50aae224c674fea0de041d04d1d247827e4b8f7237b
36K	/var/lib/docker/containers/5184016d9d25d803b0c82d97389ee988d88a955f31b49630affcb666a24ff845
$ id=$(docker inspect -f '{{.Id}}' my_container_1); sudo ls -go /var/lib/docker/containers/$id
total 32
-rw-r----- 1    0 Sep 30 19:50 4a8273ea7ba048cbfb77f50aae224c674fea0de041d04d1d247827e4b8f7237b-json.log
drwx------ 2 4096 Sep 30 19:50 checkpoints
-rw------- 1 3219 Sep 30 19:50 config.v2.json
-rw------- 1 1481 Sep 30 19:50 hostconfig.json
-rw-r--r-- 1   13 Sep 30 19:50 hostname
-rw-r--r-- 1  172 Sep 30 19:50 hosts
drwx--x--- 2 4096 Sep 30 19:50 mounts
-rw-r--r-- 1  306 Sep 30 19:50 resolv.conf
-rw-r--r-- 1   71 Sep 30 19:50 resolv.conf.hash
```

36 kB per container, the same as the docs' `36K`:

- **`<id>-json.log`**: the container's output, kept by the `json-file` log driver. Empty here: `sh` has printed nothing.
- **`checkpoints`**: for the experimental checkpoint feature.
- **`config.v2.json`** and **`hostconfig.json`**: the container's configuration, as `docker inspect` shows it.
- **`hostname`**, **`hosts`**, **`resolv.conf`** and **`resolv.conf.hash`**: the files bind-mounted onto the init layer's placeholders, and a hash of `resolv.conf` so that Docker can tell whether it was edited.
- **`mounts`**: mounts Docker makes itself: `mounts/shm` for the container's `/dev/shm`, the `shm` tmpfs seen earlier, and `mounts/secrets` for secrets (from the source, `daemon/container/container.go`):

```go
func (container *Container) MountsResourcePath(mount string) (string, error) {
	return container.GetRootResourcePath(filepath.Join("mounts", mount))
}

// SecretMountPath returns the path of the secret mount for the container
func (container *Container) SecretMountPath() (string, error) {
	return container.MountsResourcePath("secrets")
}
```

A container that prints a lot grows its log, not its layer:

```console runnable
$ docker run -d --name chatty alpine:3.22 sh -c 'seq 1 200000; sleep 1d' | cut -c1-12
19cc6a3410e3
$ docker ps -s --format '{{.Names}} {{.Size}}' -f name=chatty; id=$(docker inspect -f '{{.Id}}' chatty); sudo du -h /var/lib/docker/containers/$id/$id-json.log
chatty 4.1kB (virtual 9.23MB)
15M	/var/lib/docker/containers/19cc6a3410e3650a525fb3e36d8bf79e04f45fc1cd057320c53b9728eed7e0de/19cc6a3410e3650a525fb3e36d8bf79e04f45fc1cd057320c53b9728eed7e0de-json.log
```

200,000 short lines made a 15 MB log, and SIZE stayed at 4.1 kB. A container that writes to a volume grows the volume:

```console runnable
$ docker run -d --name keeper -v keeper-data:/data alpine:3.22 sh -c 'head -c 10000000 /dev/urandom > /data/blob; sleep 1d' | cut -c1-12
cb4ac2142317
$ docker ps -s --format '{{.Names}} {{.Size}}' -f name=keeper; docker diff keeper
keeper 8.19kB (virtual 9.23MB)
A /data
```

`keeper` wrote 10 MB, and its layer is 8.19 kB: the empty layer plus the `/data` mount point that the runtime made, which is also its only diff line. `docker system df` counts the three kinds apart:

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          3         1         168.2MB   141.2MB (83%)
Containers      2         2         12.29kB   0B (0%)
Local Volumes   1         1         10MB      0B (0%)
Build Cache     0         0         0B        0B
$ docker system df -v | sed -n '/^Containers space usage/,/^Build cache/p' | grep -v '^$'
Containers space usage:
CONTAINER ID   IMAGE         COMMAND                  LOCAL VOLUMES   SIZE      CREATED         STATUS         NAMES
cb4ac2142317   alpine:3.22   "sh -c 'head -c 1000…"   1               8.19kB    4 seconds ago   Up 3 seconds   keeper
19cc6a3410e3   alpine:3.22   "sh -c 'seq 1 200000…"   0               4.1kB     7 seconds ago   Up 6 seconds   chatty
Local Volumes space usage:
VOLUME NAME   LINKS     SIZE
keeper-data   1         10MB
Build cache usage: 0B
```

- **Containers**, 12.29 kB, is the sum of the two writable layers, 8.19 kB + 4.1 kB. The 15 MB log appears nowhere.
- **Local Volumes**, 10 MB, is `keeper-data`. The per-container table shows the volume only as a count in LOCAL VOLUMES.
- **Images**, 168.2 MB, is the three images on the node.

To see a log's size, look at the file, or cap it with the log driver's `max-size` option, which [[debugging]] covers.

```quiz
id: empty-size
question: "On the containerd image store, a container that has written nothing shows `4.1kB` in `docker ps -s`. Where do those bytes come from?"
options:
  - text: "The writable layer's own top folder, one 4096-byte block; this store counts allocated blocks"
    correct: true
  - The container's log file
  - "The init layer's placeholders"
  - "`/etc/hosts`, `/etc/hostname` and `/etc/resolv.conf`"
explain: "The classic overlay2 store counts file bytes and shows `0B` for the same container."
```

```quiz
id: virtual-sum
question: "Five containers from the same image each show `4.1kB (virtual 9.23MB)`. Roughly how much disk do their layers and the unpacked image use together?"
options:
  - text: "About 9.2 MB for the shared image layer, plus 4.1 kB and a small init layer per container"
    correct: true
  - "About 46 MB, five times the virtual size"
  - "About 20 kB, five times the SIZE"
  - "Nothing until the containers write"
explain: "Every container's lowerdir ends in the same image snapshot. Only the init and writable layers are per container."
```

## How long the layer lives

Stopping a container keeps its writable layer. The mount goes away, but the snapshot stays, and `docker diff` and `docker ps -s` still work:

```console runnable
$ docker stop scratchpad >/dev/null; docker diff scratchpad; docker ps -a -s --format 'table {{.Names}}\t{{.Status}}\t{{.Size}}' -f name=scratchpad
C /etc
D /etc/motd
C /root
A /root/note.txt
NAMES        STATUS                                SIZE
scratchpad   Exited (137) Less than a second ago   16.4kB (virtual 9.24MB)
$ id=$(docker inspect -f '{{.Id}}' scratchpad); grep -c $id /proc/mounts; sudo ctr -n moby snapshots usage $id
0
KEY                                                              SIZE     INODES
ed804a3b48904c6d63a982a20028ac18a5b3c76e3df9c9b96a1b756bc2d31f8d 16.0 KiB 5
```

`Exited (137)` is 128 + 9, SIGKILL: the shell running as PID 1 ignored the stop signal, so Docker killed it after the grace period, as [[production]] explains. `grep -c` counts 0 mounts, and the snapshot still has its 16 KiB. Starting and restarting mount the same layer again:

```console runnable
$ docker start scratchpad >/dev/null; docker exec scratchpad cat /root/note.txt; docker exec scratchpad ls /etc/motd
note
ls: /etc/motd: No such file or directory
$ docker restart scratchpad >/dev/null; docker exec scratchpad cat /root/note.txt
note
```

Removing the container deletes its layers and its folder for good:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' scratchpad); docker rm -f scratchpad >/dev/null; docker diff scratchpad; sudo ctr -n moby snapshots ls | grep -c $id; sudo ls /var/lib/docker/containers | grep -c $id
Error response from daemon: No such container: scratchpad
0
0
$ docker run --rm alpine:3.22 cat /etc/motd | head -n 2
Welcome to Alpine!
```

No snapshot and no folder carry the ID any more, and a new container from the image has `/etc/motd` again. There is no undo, and no other container can reach a removed layer.

A container that is only **created** already has both snapshots, but nothing is mounted until it starts:

```console runnable
$ docker create --name made alpine:3.22 | cut -c1-12; docker diff made | wc -l; docker ps -a -s --format 'table {{.Names}}\t{{.Status}}\t{{.Size}}' -f name=made
6937d1eae424
0
NAMES     STATUS    SIZE
made      Created   4.1kB (virtual 9.23MB)
$ id=$(docker inspect -f '{{.Id}}' made); sudo ctr -n moby snapshots ls | grep -c $id; grep -c $id /proc/mounts
2
0
```

The two snapshots are `<id>` and `<id>-init`. `docker diff` mounts the layer by itself when it needs to, so it works on a created container too, and prints nothing.

```quiz
id: layer-lifetime
question: Which command destroys the files a container wrote to its own filesystem?
options:
  - "`docker stop`"
  - "`docker restart`"
  - text: "`docker rm`"
    correct: true
  - "`docker kill`"
explain: Stopped and killed containers keep their writable layer until they are removed.
```

## No size limit by default

The writable layer is a folder on the node's disk, and the container sees that whole disk:

```console runnable
$ docker run --rm alpine:3.22 df -h / | cut -c1-60
Filesystem                Size      Used Available Use% Moun
overlay                 223.6G     14.2G    198.0G   7% /
```

The 223.6G `overlay` is the node's disk, shared with every container, image and volume. A container that fills its layer fills the node.

`docker run --storage-opt size=` is the per-container limit, with conditions (from the reference): "This option is only available for the `btrfs`, `overlay2`, `windowsfilter`, and `zfs` storage drivers. For the `overlay2` storage driver, the size option is only available if the backing filesystem is `xfs` and mounted with the `pquota` mount option." On the containerd store's `overlayfs` snapshotter, it isn't on that list, and it is ignored without a word: a 10 MB limit, a 20 MB file, exit status 0:

```console runnable
$ docker run --rm --storage-opt size=10M alpine:3.22 sh -c 'head -c 20000000 /dev/zero > /big && ls -l /big'; echo "exit $?"
-rw-r--r--    1 root     root      20000000 Sep 30 19:50 /big
exit 0
```

The containerd store hands the option to its layer code (from the source, `daemon/containerd/image_snapshot.go`):

```go
func (i *ImageService) CreateLayer(ctr *container.Container, initFunc layer.MountInit) (container.RWLayer, error) {
	var descriptor *ocispec.Descriptor
	if ctr.ImageManifest != nil {
		descriptor = ctr.ImageManifest
	}

	rwLayerOpts := &layer.CreateRWLayerOpts{
		StorageOpt: ctr.HostConfig.StorageOpt,
	}

	return i.createLayer(descriptor, ctr.ID, rwLayerOpts, initFunc)
}
```

and the function that makes the layers takes `rwLayerOpts` and never reads it. It prepares the init layer, then the writable layer on top of it:

```go
func (i *ImageService) createLayer(descriptor *ocispec.Descriptor, layerName string, rwLayerOpts *layer.CreateRWLayerOpts, initFunc layer.MountInit) (container.RWLayer, error) {
	ctx := context.TODO()
	var parentSnapshot string
	if descriptor != nil {
		snapshot, err := i.getImageSnapshot(ctx, descriptor)
		if err != nil {
			return nil, err
		}
		parentSnapshot = snapshot
	}

	// TODO: Consider a better way to do this. It is better to have a container directly
	// reference a snapshot, however, that is not done today because a container may
	// removed and recreated with nothing holding the snapshot in between. Consider
	// removing this lease and only temporarily holding a lease on re-create, using
	// non-expiring leases introduces the possibility of leaking resources.
	ls := i.client.LeasesService()
	lease, err := ls.Create(ctx, leases.WithID(layerName))
	if err != nil {
		return nil, err
	}
	ctx = leases.WithLease(ctx, lease.ID)

	if initFunc != nil {
		if err := i.prepareInitLayer(ctx, layerName, parentSnapshot, initFunc); err != nil {
			return nil, err
		}
		parentSnapshot = layerName + "-init"
	}

	sn := i.client.SnapshotService(i.StorageDriver())
	if !i.idMapping.Empty() {
		err = i.remapSnapshot(ctx, sn, layerName, parentSnapshot)
	} else {
		_, err = sn.Prepare(ctx, layerName, parentSnapshot)
	}

	if err != nil {
		return nil, err
	}

	return &rwLayer{
		id:              layerName,
		snapshotterName: i.StorageDriver(),
		snapshotter:     sn,
		refCountMounter: i.refCountMounter,
		lease:           lease,
	}, nil
}
```

The classic `overlay2` driver, on this node's ext4, refuses it, with exit status 125:

```console runnable
$ docker run --rm --storage-opt size=10M alpine:3.22 true; echo "exit $?"
docker: Error response from daemon: --storage-opt is supported only for overlay over xfs with 'pquota' mount option

Run 'docker run --help' for more information
exit 125
```

What does work everywhere is making the layer read-only. `--read-only` mounts the whole root filesystem read-only, so writes fail, and the runtime's mounts, such as `/dev/shm`, still take writes:

```console runnable
$ docker run --rm --read-only alpine:3.22 touch /x; echo "exit $?"
touch: /x: Read-only file system
exit 1
$ docker run --rm --read-only alpine:3.22 sh -c 'echo ok > /dev/shm/x && cat /dev/shm/x'
ok
```

A read-only root with a tmpfs where the program needs to write is the usual pattern, and this module's tmpfs lesson builds it.

## Getting data out before it's gone

To keep a file, copy it out before `docker rm`:

```bash runnable
docker cp scratchpad:/root/note.txt ./note.txt
```

`docker cp` works on running and stopped containers, in both directions, and `-` streams a tar archive instead of writing a file. `docker export` writes the whole merged filesystem as a tar, and `docker commit` saves the writable layer as a new image layer, as the whiteout section showed.

## Where data should go instead

The writable layer is per container, dies with it, pays for copy-up, and has no size limit. That makes it the wrong place for anything you care about and for anything that writes a lot. Docker offers mounts that live **outside** it:

```diagram mount-types
```

| Mount | Data lives | Survives `docker rm` | Typical use |
| --- | --- | --- | --- |
| **volume** | in storage managed by Docker | yes | databases, uploads, anything the app owns |
| **bind mount** | at a path you choose on the host | yes | source code in development, config files |
| **tmpfs** | in memory | no, not even a restart | secrets, scratch files, caches |

The rest of this module takes each one in turn. Whichever you pick, the application inside sees an ordinary folder, and nothing it writes there appears in `docker diff` or in SIZE, as `keeper` showed.

```command
id: diff-cmd
question: Show which files the container `web` has added, changed or deleted compared to its image.
accept:
  - docker diff web
  - docker container diff web
pattern: '^docker (container )?diff web$'
```

```command
id: diff-sorted
question: List the changes in the container `web`, sorted by path so that two runs print the same text.
accept:
  - docker diff web | sort -k2
  - docker container diff web | sort -k2
pattern: '^docker (container )?diff web \| sort -k ?2$'
placeholder: docker diff web | …
```

```command
id: size-bytes
question: Print the size of the writable layer of the container `web`, in bytes.
accept:
  - "docker inspect -s -f '{{.SizeRw}}' web"
  - "docker container inspect --size --format '{{.SizeRw}}' web"
pattern: '^docker (container )?inspect (-s|--size) (-f|--format)[ =]([''"])\{\{ ?\.SizeRw ?\}\}\4 web$'
placeholder: docker inspect …
```

```mistakes
- **Keeping data in the writable layer** and losing it on the next `docker rm` or redeploy.
- **Expecting a change in one container to appear in another** from the same image. Each has its own writable layer.
- **Deleting image files to save space.** The image's layer keeps them; the container only gains whiteouts. Delete in the Dockerfile step that created them instead.
- **Trusting `docker diff` as an audit.** It compares metadata, not contents, and a program can put a time stamp back.
- **Comparing two `docker diff` outputs unsorted.** The order is random; use `sort -k2`.
- **Adding up virtual sizes.** Containers from one image share its layers; add the SIZE values and the image once.
- **Looking for a log's size in `docker ps -s`.** Logs live in the container's folder, outside the layer. Check the file, or `docker system df -v` for layers and volumes.
- **Counting on `--storage-opt size=`.** The containerd store ignores it; only some classic drivers apply it.
- **Renaming folders from the image in hot paths.** Overlay returns `EXDEV`, and `mv` copies the whole tree into the layer.
```

## Practice

```task
id: scratchpad
title: Watch the writable layer
goal: |
  Start a container named `scratchpad` from `alpine:3.22` in the background. Its command writes `note` into `/root/note.txt`, deletes `/etc/motd`, and then sleeps for a day. Look at its changes with `docker diff`.
hints:
  - "`docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d'`"
checks:
  - name: The writable layer added note.txt and deleted motd
    run: docker diff scratchpad | grep -xE 'A /root/note\.txt|D /etc/motd' | sort | tr '\n' ' '
    expect: A /root/note.txt D /etc/motd
  - name: The image itself still has /etc/motd
    run: docker run --rm alpine:3.22 sh -c 'test -f /etc/motd && echo intact'
    expect: intact
solution: |
  docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d'
  sleep 1
  docker diff scratchpad | sort -k2
```

```task
id: rescue-note
title: Rescue a file before removing the container
goal: |
  Copy `/root/note.txt` out of `scratchpad` into `~/lab/m06/note.txt`, then remove the container. The button below recreates `scratchpad` if it is gone.
hints:
  - "`docker cp scratchpad:/root/note.txt ~/lab/m06/note.txt`"
setup: |
  mkdir -p /home/learner/lab/m06
  docker inspect scratchpad >/dev/null 2>&1 || docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d' >/dev/null
  sleep 1
checks:
  - name: The note was copied to the host
    run: cat /home/learner/lab/m06/note.txt
    expect: note
  - name: scratchpad is removed
    run: docker ps -aq --filter name='^scratchpad$' | wc -l
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/m06
  docker cp scratchpad:/root/note.txt /home/learner/lab/m06/note.txt
  docker rm -f scratchpad
```

```task
id: find-growth
title: Find what grew the layer
goal: |
  The button below starts `grower`, whose writable layer is about 30 MB. Find the file responsible and write its full path, and nothing else, into `~/lab/m06/culprit.txt`. Then delete that file inside the running container so that its writable layer drops below 100 kB. Keep `grower` running.
hints:
  - "`docker ps -s -f name=grower` shows the size, and `docker diff grower | sort -k2` lists what the container added."
  - "The `A` lines are candidates. `docker exec grower ls -l <folder>` shows their sizes."
  - "A file the container added lives only in its writable layer, so deleting it frees the space. That is not true of files that came with the image."
setup: |
  mkdir -p /home/learner/lab/m06
  rm -f /home/learner/lab/m06/culprit.txt
  docker rm -f -v grower >/dev/null 2>&1
  docker run -d --name grower alpine:3.22 sh -c 'mkdir -p /var/cache/app /srv/in; head -c 30000000 /dev/zero > /var/cache/app/blob.bin; echo ok > /srv/in/done; sleep 1d' >/dev/null
  sleep 2
checks:
  - name: culprit.txt names the big file
    run: cat /home/learner/lab/m06/culprit.txt
    expect: /var/cache/app/blob.bin
  - name: grower's writable layer is below 100 kB
    run: s=$(docker inspect -s -f '{{.SizeRw}}' grower); [ "$s" -lt 100000 ] && echo small || echo "$s"
    expect: small
  - name: grower is still running
    run: docker inspect -f '{{.State.Running}}' grower
    expect: "true"
solution: |
  docker ps -s -f name=grower
  docker diff grower | sort -k2
  docker exec grower ls -l /var/cache/app /srv/in
  echo /var/cache/app/blob.bin > /home/learner/lab/m06/culprit.txt
  docker exec grower rm /var/cache/app/blob.bin
```

```task
id: clean-job
title: A job that leaves its layer empty
goal: |
  Run a container named `job` from `alpine:3.22` in the background. It writes `done` into `result.txt` on a volume named `results`, then sleeps for a day. Its writable layer must stay empty: `docker diff job` prints nothing at all.
hints:
  - "Mount the volume on a folder the image already has, such as `/mnt`. On a new path, the runtime creates the mount point in the writable layer, and `docker diff` lists it as `A`."
  - "`docker run -d --name job -v results:/mnt alpine:3.22 sh -c 'echo done > /mnt/result.txt; sleep 1d'`"
checks:
  - name: job is running
    run: docker inspect -f '{{.State.Running}}' job
    expect: "true"
  - name: docker diff job prints nothing
    run: docker diff job 2>&1 | wc -l
    expect: "0"
  - name: The volume holds the result
    run: docker run --rm -v results:/r alpine:3.22 cat /r/result.txt
    expect: done
solution: |
  docker run -d --name job -v results:/mnt alpine:3.22 sh -c 'echo done > /mnt/result.txt; sleep 1d'
  sleep 1
  docker diff job
```

