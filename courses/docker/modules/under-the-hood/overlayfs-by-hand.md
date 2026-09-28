---
id: overlayfs-by-hand
title: Overlay filesystems by hand
summary: "A container's filesystem is read-only image layers with one writable directory on top, joined by overlayfs. Mount one yourself, watch copy-up and whiteouts happen, then find a real container's layers and write into it from the node."
minutes: 15
objectives:
  - Mount an overlay filesystem from lower, upper and work directories
  - Explain copy-up, whiteouts and opaque directories, and find each one in the upper directory
  - Find a container's lower and upper directories from /proc/mounts
sources:
  - title: Overlay filesystem (kernel documentation)
    url: https://docs.kernel.org/filesystems/overlayfs.html
  - title: OverlayFS storage driver
    url: https://docs.docker.com/engine/storage/drivers/overlayfs-driver/
  - title: containerd image store
    url: https://docs.docker.com/engine/storage/containerd/
resources:
  - title: "Storage drivers"
    url: https://docs.docker.com/engine/storage/drivers/
    kind: docs
    note: "How Docker stacks layers, copy-on-write, and how the drivers compare."
---

## Layers, joined

[[images-and-registries]] showed that a container writes into a thin layer of its own, above the image's read-only layers. The kernel feature that joins them is **overlayfs**. A mount takes four directories:

| Option | Role |
| --- | --- |
| `lowerdir=a:b:c` | Read-only layers. The leftmost is on top. |
| `upperdir=` | The writable layer. Every change lands here. |
| `workdir=` | Scratch space overlayfs needs, empty, on the same filesystem as `upperdir`. |
| mount point | The **merged** view the process sees. |

```diagram overlay-mount
Each file comes from the highest layer that has it. The lower layers never change.
```

## Mount one

One catch first. `upperdir` cannot itself be on overlayfs, and your sandbox node is a container whose own root filesystem is an overlay. A `tmpfs` mounted first gives the layers a filesystem that works:

```sh
mkdir -p /root/lab/overlay && mount -t tmpfs tmpfs /root/lab/overlay
cd /root/lab/overlay
mkdir lower1 lower2 upper work merged
echo "from lower1" > lower1/a.txt; echo "lower1 b" > lower1/b.txt
echo "from lower2" > lower2/a.txt; echo "lower2 c" > lower2/c.txt
mkdir lower1/etc && echo x > lower1/etc/old.conf
mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged
ls merged; cat merged/a.txt
```

```console
a.txt  b.txt  c.txt  etc
from lower2
```

Both lower layers have `a.txt`, and `lower2` is listed first, so its copy wins.

```warning Change into a directory after mounting on it
The `cd` comes after the tmpfs mount on purpose. A shell that was already inside `/root/lab/overlay` keeps pointing at the directory underneath the new mount, and `mkdir` there puts the layers back on the node's overlay. The mount then fails with `Invalid argument`, and `dmesg` says `overlay: filesystem on upper not supported as upperdir`.
```

### Writes go up

Create, change and delete through `merged`, then look at `upper`:

```sh
echo new > merged/new.txt
echo "changed" >> merged/b.txt
rm merged/c.txt
ls -l upper
cat lower1/b.txt
```

```console
-rw-r--r--    1 root     root            17 b.txt
c---------    2 root     root        0,   0 c.txt
-rw-r--r--    1 root     root             4 new.txt
lower1 b
```

- **A new file** is simply created in `upper`.
- **A changed file** was first **copied up**: overlayfs copied the whole of `b.txt` into `upper`, then appended to the copy. `lower1/b.txt` is untouched. Copy-up is why writing one byte of a large file in a container can be slow the first time.
- **A deleted file** cannot be removed from a read-only layer, so overlayfs puts a **whiteout** in `upper`: a character device numbered 0, 0 that hides every lower `c.txt`.

A removed directory that is created again becomes **opaque**: an extended attribute tells overlayfs not to look below it, so the old contents stay hidden.

```sh
rm -r merged/etc; mkdir merged/etc; echo y > merged/etc/new.conf
ls merged/etc
getfattr -d -m - upper/etc
```

```console
new.conf
# file: upper/etc
trusted.overlay.opaque="y"
```

```sh
cd /root/lab
umount /root/lab/overlay/merged
```

```quiz
id: whiteout
question: A container deletes a file that came from its image. What happens on disk?
options:
  - text: The file is removed from the image layer
    why: Image layers are read-only and shared with other containers.
  - text: A whiteout, a 0,0 character device with the same name, is created in the container's upper directory
    correct: true
  - text: The file is moved into the upper directory
  - text: Nothing until the container is committed
explain: The whiteout hides every lower copy of that name. `docker diff` reports it as a D.
```

```quiz
id: copy-up
question: A container appends one line to a 2 GB log file that came from its image. What does overlayfs do first?
options:
  - text: Copies the whole file into the upper directory, then appends
    correct: true
  - text: Appends to the file in the image layer
  - text: Stores only the new line in the upper directory
    why: overlayfs works on whole files, not blocks.
explain: Copy-up works on whole files, which is why data that changes belongs in a volume.
```

```task
id: overlay-mount
title: Mount the layers
goal: "`/root/lab/overlay` holds `lower1`, `lower2`, `upper`, `work` and `merged` on a tmpfs. Mount an overlay on `merged` with **lower2 above lower1**. Then, through `merged` only, delete `c.txt` and append a line to `b.txt`."
hints:
  - "`mount -t overlay overlay -o lowerdir=…,upperdir=…,workdir=… merged`"
  - "The lowerdir listed first is on top."
setup: |
  umount /root/lab/overlay/merged 2>/dev/null
  umount /root/lab/overlay 2>/dev/null
  rm -rf /root/lab/overlay
  mkdir -p /root/lab/overlay && mount -t tmpfs tmpfs /root/lab/overlay
  cd /root/lab/overlay && mkdir lower1 lower2 upper work merged
  echo "from lower1" > lower1/a.txt; echo "lower1 b" > lower1/b.txt
  echo "from lower2" > lower2/a.txt; echo "lower2 c" > lower2/c.txt
checks:
  - name: merged is an overlay with lower2 above lower1
    run: awk '$2 == "/root/lab/overlay/merged" {print $3; print $4}' /proc/mounts | tr ',' '\n' | grep -E '^(overlay|lowerdir=.*)$'
    match: 'overlay\nlowerdir=(/root/lab/overlay/)?lower2:(/root/lab/overlay/)?lower1'
  - name: c.txt is whited out in upper, and still in lower2
    run: echo "$(stat -c %F /root/lab/overlay/upper/c.txt) $(cat /root/lab/overlay/lower2/c.txt)"
    expect: character special file lower2 c
  - name: b.txt was copied up and changed, and lower1 keeps the original
    run: echo "$(wc -l < /root/lab/overlay/upper/b.txt) $(cat /root/lab/overlay/lower1/b.txt)"
    expect: 2 lower1 b
solution: |
  cd /root/lab/overlay
  mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged
  rm merged/c.txt
  echo "one more line" >> merged/b.txt
  cd /root/lab
```

## A container's layers

Docker's containerd image store keeps each image layer as a **snapshot**, one directory per layer, and mounts a container's root filesystem the same way you just did. `/proc/mounts` shows it:

```sh
docker run -d --name box alpine sleep 3000
grep "$(docker inspect -f '{{.Id}}' box)" /proc/mounts | tr ',' '\n' | grep -E 'dir='
```

```console
lowerdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/9/fs:/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/1/fs
upperdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/10/fs
workdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/10/work
```

The lower directories are the image's layers, plus a small `-init` layer Docker adds for files like `/etc/hosts`. The upper directory is the container's writable layer, the one `docker diff` reports on:

```sh
docker exec box sh -c 'echo hi > /root/note; rm /etc/motd'
up=$(grep "$(docker inspect -f '{{.Id}}' box)" /proc/mounts | tr ',' '\n' | sed -n 's/^upperdir=//p')
find $up
docker diff box
```

```console
/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/10/fs
…/snapshots/10/fs/etc
…/snapshots/10/fs/etc/motd
…/snapshots/10/fs/root
…/snapshots/10/fs/root/note
C /etc
D /etc/motd
C /root
A /root/note
```

`etc/motd` in the upper directory is a whiteout, and `docker diff` shows it as `D`. `docker info` names this store's snapshotter as the storage driver, `overlayfs`. On hosts still using the older graph drivers, the same layout lives under `/var/lib/docker/overlay2`, and `docker inspect` lists its directories under `GraphDriver`.

```task
id: write-from-node
title: Write into a container from the node
goal: "Container **box** runs alpine. Without `docker exec` or `docker cp`, make the file `/from-node.txt` appear inside it, containing `hello from the node`, by writing into its upper directory."
hints:
  - "Find the mount for box's full ID in `/proc/mounts`; the `upperdir=` option is the directory."
setup: |
  docker rm -f box >/dev/null 2>&1
  docker run -d --name box alpine sleep 3000 >/dev/null
checks:
  - name: box sees /from-node.txt
    run: docker exec box cat /from-node.txt
    expect: hello from the node
  - name: docker diff lists it as added
    run: docker diff box | grep -x 'A /from-node.txt'
    expect: A /from-node.txt
solution: |
  up=$(grep "$(docker inspect -f '{{.Id}}' box)" /proc/mounts | tr ',' '\n' | sed -n 's/^upperdir=//p')
  echo "hello from the node" > $up/from-node.txt
```

```mistakes Common mistakes
- **Putting upperdir on an overlay.** It must be on a filesystem overlayfs supports as upper, such as ext4, xfs or tmpfs.
- **Reading the lowerdir list bottom first.** The leftmost directory is the top layer.
- **Changing a lower layer under a live mount.** The result is undefined. Lower layers are shared by every container of an image; they must not change.
```
