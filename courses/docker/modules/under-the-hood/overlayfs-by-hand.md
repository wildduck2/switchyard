---
id: overlayfs-by-hand
title: Overlay filesystems by hand
summary: "A container's filesystem is read-only image layers with one writable directory on top, joined by overlayfs. Mount one yourself and watch copy-up, whiteouts, opaque directories, failed directory renames, metadata-only copy-up, broken hard links and volatile mounts happen file by file, then read a real container's layers, its -init layer and its upper directory."
minutes: 40
objectives:
  - "Mount an overlay from lower, upper and work directories, and read its options in /proc/mounts"
  - "Find copy-up, whiteouts (shared 0/0 devices) and opaque directories in the upper directory, with their xattrs"
  - "Explain why renaming an image directory fails with EXDEV, and what redirect_dir changes"
  - "Explain metadata-only copy-up, broken hard links and inode numbers across copy-up"
  - "Read why a mount fails from the kernel log, and what a volatile mount leaves behind"
  - "Find a container's snapshots, its -init layer and its upper directory, and match them to docker diff"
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
  - title: "Linux: fs/overlayfs/params.c"
    url: https://github.com/torvalds/linux/blob/v6.12/fs/overlayfs/params.c
    kind: reference
    note: "The checks behind \"not supported as upperdir\" and the other mount errors."
  - title: "containerd: overlay snapshotter"
    url: https://github.com/containerd/containerd/tree/v2.3.5/plugins/snapshots/overlay
    kind: reference
    note: "How containerd lays out snapshots/<n>/fs and work, and builds the mount options."
---
## Layers, joined

An image is a stack of read-only layers, and a container adds one writable layer on top ([[images-and-registries]]). The kernel feature that shows them as one root filesystem is **overlayfs**. "An overlay filesystem combines two filesystems - an 'upper' filesystem and a 'lower' filesystem. When a name exists in both filesystems, the object in the 'upper' filesystem is visible while the object in the 'lower' filesystem is either hidden or, in the case of directories, merged with the 'upper' object" (from the docs, the kernel's `overlayfs.rst`). A mount takes four directories:

| Option | Role |
| --- | --- |
| `lowerdir=a:b:c` | Read-only layers. "The specified lower directories will be stacked beginning from the rightmost one and going left": `a` is on top. |
| `upperdir=` | The writable layer. Every change lands here. |
| `workdir=` | "The "workdir" needs to be an empty directory on the same filesystem as upperdir": overlayfs's own scratch space. |
| mount point | The **merged** view the process sees. |

```diagram overlay-mount
Each file comes from the highest layer that has it. The lower layers never change.
```

## Mount one

The upper directory cannot be on overlayfs itself, and the sandbox node is a container whose root filesystem is an overlay. So the lab mounts a `tmpfs` first and builds the layers inside it. Mounting is root's job, so `mount` and `umount` run under `sudo`; the files in the layers stay yours:

```bash runnable
mkdir -p /home/learner/lab/ov && sudo mount -t tmpfs lab-ov /home/learner/lab/ov
cd /home/learner/lab/ov && mkdir lower1 lower2 upper work merged
echo "from lower1" > lower1/a.txt; echo "lower1 b" > lower1/b.txt
echo "from lower2" > lower2/a.txt; echo "lower2 c" > lower2/c.txt
mkdir lower1/etc lower2/etc && echo x > lower1/etc/old.conf && echo y > lower2/etc/two.conf
```

```warning Change into a directory after mounting on it
The `cd` comes after the tmpfs mount on purpose. A shell that was already inside `~/lab/ov` keeps pointing at the directory underneath the new mount, and `mkdir` there puts the layers back on the node's overlay.
```

```console runnable
$ cd /home/learner/lab/ov; find lower1 lower2 -type f | sort; sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged; echo "mount: $?"; ls merged merged/etc; cat merged/a.txt
lower1/a.txt
lower1/b.txt
lower1/etc/old.conf
lower2/a.txt
lower2/c.txt
lower2/etc/two.conf
mount: 0
merged:
a.txt
b.txt
c.txt
etc

merged/etc:
old.conf
two.conf
from lower2
```

- Six files in two lower layers. **`mount: 0`**: the overlay is mounted on `merged`.
- **`a.txt b.txt c.txt etc`**: the union of both layers' names.
- **`old.conf two.conf`**: `etc` exists in both lower layers, so it is a **merged directory**: "Where both upper and lower objects are directories, a merged directory is formed" (from the docs).
- **`from lower2`**: both layers have `a.txt`; `lower2` is listed first, so it is on top and its copy wins.

```console runnable
$ grep ' /home/learner/lab/ov/merged ' /proc/mounts | tr ',' '\n'
overlay /home/learner/lab/ov/merged overlay rw
relatime
lowerdir=lower2:lower1
upperdir=upper
workdir=work
uuid=on 0 0
```

- **`overlay ~/lab/ov/merged overlay rw`**: source name, mount point, type, read-write.
- **`lowerdir=lower2:lower1`**, **`upperdir=upper`**, **`workdir=work`**: the options as given, relative paths included.
- **`uuid=on`**: the kernel gave this overlay its own UUID; the default `auto` upgrades a new overlay to `on`, and "UUID is stored in xattr "trusted.overlay.uuid"" (from the docs, *UUID and fsid*).

```console runnable
$ cd /home/learner/lab/ov; ls -A upper work; ls -l work
upper:

work:
work
total 0
d--------- 2 root root 40 Oct 13 08:21 work
```

**`upper:`** is empty: nothing has changed yet. **`work`** already holds a folder `work`, mode `d---------`: overlayfs's scratch space, used below.

### Writes go up

Create, change and delete through `merged`, then look at `upper`:

```console runnable
$ cd /home/learner/lab/ov; echo new > merged/new.txt; echo changed >> merged/b.txt; rm merged/c.txt; ls -l upper; cat lower1/b.txt; cat merged/b.txt; ls merged
total 8
-rw-r--r-- 1 learner learner   17 Oct 13 08:21 b.txt
c--------- 2 root    root    0, 0 Oct 13 08:21 c.txt
-rw-r--r-- 1 learner learner    4 Oct 13 08:21 new.txt
lower1 b
lower1 b
changed
a.txt
b.txt
etc
new.txt
```

- **`new.txt`**, 4 bytes: a new file is simply created in `upper`.
- **`b.txt`**, 17 bytes: changing a lower file first **copies it up**: "When a file in the lower filesystem is accessed in a way the requires write-access, such as opening for write access, changing some metadata etc., the file is first copied from the lower filesystem to the upper filesystem (copy_up)" (from the docs). The copy then got the new line: `lower1 b` plus `changed`, 17 bytes. **`lower1 b`** alone in `lower1/b.txt`: the lower layer never changes.
- **`c---------  2 ... 0, 0 c.txt`**: a deleted file cannot be removed from a read-only layer, so overlayfs leaves a **whiteout**: "A whiteout is created as a character device with 0/0 device number or as a zero-size regular file with the xattr "trusted.overlay.whiteout"" (from the docs).
- **`a.txt b.txt etc new.txt`**: `c.txt` is gone from the merged view.

```console runnable
$ cd /home/learner/lab/ov; stat -c '%F, device %t,%T, %s bytes: %n' upper/c.txt; cat merged/c.txt; ls -l lower2/c.txt
character special file, device 0,0, 0 bytes: upper/c.txt
cat: merged/c.txt: No such file or directory
-rw-r--r-- 1 learner learner 9 Oct 13 08:21 lower2/c.txt
```

- **`character special file, device 0,0, 0 bytes`**: the whiteout, read by `stat`.
- **`No such file or directory`**: through `merged`, the name does not exist.
- **`lower2/c.txt`**, 9 bytes: still in its layer. "When a whiteout is found in the upper level of a merged directory, any matching name in the lower level is ignored, and the whiteout itself is also hidden" (from the docs).

```console runnable
$ cd /home/learner/lab/ov; sudo getfattr -d -m - upper/b.txt upper/new.txt 2>&1 | grep -v '^$'; echo; stat -c '%i %n' lower1/b.txt upper/b.txt merged/b.txt merged/a.txt lower2/a.txt
# file: upper/b.txt
trusted.overlay.origin=0sAPshAAFUR8bs3jROnIzeiaDTBihO3g/1QQgAAAAAAAAA

8 lower1/b.txt
20 upper/b.txt
8 merged/b.txt
9 merged/a.txt
9 lower2/a.txt
```

- **`trusted.overlay.origin=0s...`** on `upper/b.txt`: copy-up recorded where the file came from, a file handle of the lower inode ("On every copy_up, an NFS file handle of the lower inode, along with the UUID of the lower filesystem, are encoded and stored in an extended attribute "trusted.overlay.origin"", from the docs). `new.txt` has no xattrs: it never had a lower copy.
- **`8 lower1/b.txt`**, **`20 upper/b.txt`**, **`8 merged/b.txt`**: the copy is a new inode (20), yet `merged` still reports the lower's number 8. With all layers on one filesystem, objects report "st_ino from the underlying filesystem", and the kernel's table of inode properties promises a persistent `st_ino`: the copied-up file keeps the number it had. **`9 merged/a.txt`** and **`9 lower2/a.txt`**: an unchanged file reports its layer's inode.
- **`sudo getfattr`**: the `trusted.` attributes are visible to root only; as yourself, `getfattr` lists none.

### Opaque directories

Remove a directory that lower layers have, then create it again:

```console runnable
$ cd /home/learner/lab/ov; rm -r merged/etc; ls -l upper/etc; ls -i upper/c.txt upper/etc; sudo find work -type c -exec ls -li {} +; mkdir merged/etc; echo z > merged/etc/new.conf; ls merged/etc; sudo getfattr -d -m - upper/etc
c--------- 3 root root 0, 0 Oct 13 08:21 upper/etc
21 upper/c.txt
21 upper/etc
21 c--------- 3 root root 0, 0 Oct 13 08:21 work/work/#60bb
new.conf
# file: upper/etc
trusted.overlay.opaque="y"
```

- **`c--------- 3 ... upper/etc`**: after `rm -r`, `etc` is a whiteout too.
- **`21 upper/c.txt`**, **`21 upper/etc`** and **`21 ... work/work/#60bb`**: both whiteouts are the **same inode**, linked from a shared whiteout in the work directory, hence the link count 3.
- **`new.conf`** only: `old.conf` and `two.conf` stay hidden after `mkdir`.
- **`trusted.overlay.opaque="y"`**: "A directory is made opaque by setting the xattr "trusted.overlay.opaque" to "y". Where the upper filesystem contains an opaque directory, any directory in the lower filesystem with the same name is ignored" (from the docs).

### Renaming a directory

```console runnable
$ cd /home/learner/lab/ov; mkdir -p lower1/dir; echo in > lower1/dir/f; sudo umount merged; sudo rm -rf upper work; mkdir upper work; sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged; python3 -c 'import os; os.rename("merged/dir", "merged/dir2")'; mv merged/dir merged/dir2; echo "mv: $?"; ls -l upper; ls upper/dir2
Traceback (most recent call last):
  File "<string>", line 1, in <module>
    import os; os.rename("merged/dir", "merged/dir2")
               ~~~~~~~~~^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
OSError: [Errno 18] Invalid cross-device link: 'merged/dir' -> 'merged/dir2'
mv: 0
total 0
c--------- 2 root    root    0, 0 Oct 13 08:21 dir
drwxr-xr-x 2 learner learner   60 Oct 13 08:21 dir2
f
```

- **`OSError: [Errno 18] Invalid cross-device link`**: `rename(2)` of a directory that comes from a lower layer fails with `EXDEV`. "If this feature is disabled, then rename(2) on a lower or merged directory will fail with EXDEV ("Invalid cross-device link")" (from the docs; the feature is `redirect_dir`, off on this kernel: `/sys/module/overlay/parameters/redirect_dir` is `N`).
- **`mv: 0`**: `mv` handles `EXDEV` as it would between two disks: it copies the tree and deletes the original. Docker's page on the overlay driver: "Your application needs to be designed to handle EXDEV and fall back to a "copy and unlink" strategy" (from the docs, *OverlayFS storage driver*).
- **`c... dir`** and **`dir2`** with **`f`** inside: the upper layer now holds a whiteout for `dir` and a full copy of its contents. Renaming a big directory in a container copies all of it.

With `redirect_dir=on` as a mount option:

```console runnable
$ cd /home/learner/lab/ov; sudo umount merged; sudo rm -rf upper work; mkdir upper work; sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work,redirect_dir=on merged; python3 -c 'import os; os.rename("merged/dir", "merged/dir2"); print("renamed")'; ls -l upper; ls -A upper/dir2 | wc -l; ls merged/dir2; sudo getfattr -d -m - upper/dir2
renamed
total 0
c--------- 1 root    root    0, 0 Oct 13 08:21 dir
drwxr-xr-x 2 learner learner   40 Oct 13 08:21 dir2
0
f
# file: upper/dir2
trusted.overlay.origin=0sAPshAAFUR8bs3jROnIzeiaDTBihO4pngDxoAAAAAAAAA
trusted.overlay.redirect="dir"
```

- **`renamed`**: `rename(2)` succeeds.
- **`0`**: `upper/dir2` is empty. Only the directory was copied up, "but not the contents".
- **`f`** in `merged/dir2`: the contents still come from `lower1/dir`, found through **`trusted.overlay.redirect="dir"`**: "the "trusted.overlay.redirect" extended attribute is set to the path of the original location from the root of the overlay" (from the docs).

### Metadata-only copy-up

A 4 MiB file in `lower1`, and a `chmod` through `merged`:

```console runnable
$ cd /home/learner/lab/ov; sudo umount merged; sudo rm -rf upper work; mkdir upper work; head -c 4M /dev/zero > lower1/big; sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged; chmod 600 merged/big; du -k upper/big; ls -l upper/big
4096	upper/big
-rw------- 1 learner learner 4194304 Oct 13 08:21 upper/big
```

**`4096`** KiB in `upper/big`: changing only the mode copied the whole file.

```console runnable
$ cd /home/learner/lab/ov; sudo umount merged; sudo rm -rf upper work; mkdir upper work; sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work,metacopy=on merged; chmod 600 merged/big; du -k upper/big; ls -l upper/big; sudo getfattr -d -m - -e hex upper/big | cut -c1-60; echo x >> merged/big; du -k upper/big; sudo getfattr -d -m - upper/big | grep -c metacopy
0	upper/big
-rw------- 1 learner learner 4194304 Oct 13 08:21 upper/big
# file: upper/big
trusted.overlay.metacopy=0x
trusted.overlay.origin=0x00fb2100015447c6ecde344e9c8cde89a0d

4100	upper/big
0
```

- With **`metacopy=on`**: **`0`** KiB. Only the metadata was copied up; the size still reads **`4194304`**.
- **`trusted.overlay.metacopy=0x`**: "An upper file in this state is marked with "trusted.overlayfs.metacopy" xattr which indicates that the upper file contains no data" (from the docs; the name the kernel really uses is `trusted.overlay.metacopy`, as shown).
- After appending one byte: **`4100`** KiB, the data copied up, and **`0`** metacopy xattrs left: "The data will be copied up later when file is opened for WRITE operation".

### Hard links break

```console runnable
$ cd /home/learner/lab/ov; sudo umount merged; sudo rm -rf upper work; mkdir upper work; echo one > lower1/h1; ln lower1/h1 lower1/h2; sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged; stat -c '%h links, inode %i: %n' merged/h1 merged/h2; echo two >> merged/h1; cat merged/h1; echo ---; cat merged/h2; stat -c '%h links, inode %i: %n' merged/h1 merged/h2
2 links, inode 64: merged/h1
2 links, inode 64: merged/h2
one
two
---
one
1 links, inode 69: merged/h1
2 links, inode 64: merged/h2
```

- **`2 links, inode 64`** for both names: `h1` and `h2` are one file in `lower1`.
- **`one two`** through `h1`, but **`one`** through `h2`: copy-up gave `h1` a file of its own (**`1 links, inode 69`**), and `h2` still shows the lower file. "If this feature is disabled and a file with multiple hard links is copied up, then this will "break" the link" (from the docs; the feature is `index`, off here).

### Read-only overlays, and mounts that fail

Without `upperdir` and `workdir`, the overlay is read-only:

```console runnable
$ cd /home/learner/lab/ov; sudo umount merged; sudo mount -t overlay overlay -o lowerdir=lower2:lower1 merged; grep ' /home/learner/lab/ov/merged ' /proc/mounts | cut -d' ' -f4 | cut -d, -f1; touch merged/x; echo "touch: $?"; sudo umount merged
ro
touch: cannot touch 'merged/x': Read-only file system
touch: 1
```

**`ro`** in `/proc/mounts`, and **`Read-only file system`** on `touch`: "As the example shows, "upperdir=" and "workdir=" may be omitted. In that case the overlay will be read-only" (from the docs).

The node's root filesystem is an overlay, so it cannot be an upper layer:

```console runnable
$ awk '$5 == "/" {print $9}' /proc/self/mountinfo; cd /home/learner/lab/ov; mkdir -p /home/learner/lab/onroot/up /home/learner/lab/onroot/wk; sudo mount -t overlay overlay -o lowerdir=lower1,upperdir=/home/learner/lab/onroot/up,workdir=/home/learner/lab/onroot/wk merged; echo "exit $?"; sudo dmesg | grep 'overlay' | tail -1 | cut -d']' -f2-; rm -rf /home/learner/lab/onroot
overlay
mount: /home/learner/lab/ov/merged: wrong fs type, bad option, bad superblock on overlay, missing codepage or helper program, or other error.
       dmesg(1) may have more information after failed mount system call.
exit 32
 overlay: filesystem on /home/learner/lab/onroot/up not supported as upperdir
```

- **`overlay`**: the type of the node's `/`.
- **`wrong fs type, bad option, bad superblock …`**, exit **32**: all that `mount` reports, and it points at `dmesg(1)`.
- **`overlay: filesystem on ~/lab/onroot/up not supported as upperdir`**: the reason, in the kernel log (`dmesg`).

```console runnable
$ cd /home/learner/lab/ov; mkdir -p /home/learner/lab/ov2 && sudo mount -t tmpfs lab-ov2 /home/learner/lab/ov2 && mkdir /home/learner/lab/ov2/wk; sudo mount -t overlay overlay -o lowerdir=lower1,upperdir=upper,workdir=/home/learner/lab/ov2/wk merged; echo "exit $?"; sudo dmesg | grep 'overlay' | tail -1 | cut -d']' -f2-; sudo umount /home/learner/lab/ov2; rmdir /home/learner/lab/ov2
mount: /home/learner/lab/ov/merged: wrong fs type, bad option, bad superblock on overlay, missing codepage or helper program, or other error.
       dmesg(1) may have more information after failed mount system call.
exit 32
 overlayfs: workdir and upperdir must reside under the same mount
```

**`workdir and upperdir must reside under the same mount`**: `upper` is on one tmpfs, the work directory on another.

A **volatile** mount skips every `sync` to the upper filesystem, and marks the work directory so the next mount knows:

```console runnable
$ cd /home/learner/lab/ov; sudo rm -rf upper work; mkdir upper work; sudo mount -t overlay overlay -o lowerdir=lower1,upperdir=upper,workdir=work,volatile merged; sudo find work; sudo umount merged; sudo mount -t overlay overlay -o lowerdir=lower1,upperdir=upper,workdir=work,volatile merged; echo "exit $?"; sudo dmesg | grep 'overlay' | tail -1 | cut -d']' -f2-; sudo rm -r work/work/incompat/volatile; sudo mount -t overlay overlay -o lowerdir=lower1,upperdir=upper,workdir=work,volatile merged; echo "exit $?"; sudo umount merged
work
work/work
work/work/incompat
work/work/incompat/volatile
work/work/incompat/volatile/dirty
mount: /home/learner/lab/ov/merged: wrong fs type, bad option, bad superblock on overlay, missing codepage or helper program, or other error.
       dmesg(1) may have more information after failed mount system call.
exit 32
 overlayfs: overlay with incompat feature 'volatile' cannot be mounted
exit 0
```

- **`work/work/incompat/volatile/dirty`**: created at mount time.
- The second mount fails: **`overlay with incompat feature 'volatile' cannot be mounted`**. "During next mount, overlay checks for this directory and refuses to mount if present. This is a strong indicator that user should throw away upper and work directories and create fresh one" (from the docs).
- After removing `incompat/volatile`, the mount works (**`exit 0`**). A container's mount, below, has no `volatile`.

```quiz
id: whiteout
question: "A container deletes a file that came from its image. What happens on disk?"
options:
  - text: The file is removed from the image layer
    why: "Image layers are read-only and shared with other containers."
  - text: "A whiteout, a 0,0 character device with the same name, is created in the container's upper directory"
    correct: true
  - text: The file is moved into the upper directory
    why: "Nothing is moved. The upper directory gets a marker that hides the name."
  - text: Nothing until the container is committed
    why: "The upper directory changes at once; `docker diff` already shows a `D`."
explain: "The whiteout hides every lower copy of that name. `docker diff` reports it as a `D`."
```

```quiz
id: copy-up
question: "A container runs `chmod` on a 2 GB file that came from its image. On a default kernel (no metacopy), what is written to the upper directory?"
options:
  - text: "The whole 2 GB file, with the new mode"
    correct: true
  - text: "Only the new mode"
    why: "That is `metacopy=on`, off by default (0 KiB in the capture), and Docker's mounts do not set it."
  - text: "Nothing: modes are kept in the lower layer"
    why: "The lower layer never changes; any change to a lower file copies it up first."
explain: "Copy-up works on whole files, even for a metadata change (4096 KiB for a 4 MiB file above). Data that changes belongs in a volume."
```

```quiz
id: rename-dir
question: "A program in a container calls `rename(\"/etc/app\", \"/etc/app.old\")` on a directory from the image. What happens with Docker's default mount?"
options:
  - text: "rename fails with EXDEV, and the program must copy the tree and remove the original itself"
    correct: true
  - text: "The directory is renamed instantly"
    why: "Only with `redirect_dir=on`, which Docker's mounts do not set."
  - text: "rename succeeds after the kernel copies the tree"
    why: "The kernel does not copy; it returns `Invalid cross-device link`, and `mv` does the copying."
explain: "`mv` hides this by falling back to copy and delete, as the capture showed: the upper layer got a whiteout and a full copy."
```

```task
id: overlay-mount
title: Mount the layers
goal: "`~/lab/overlay` holds `lower1`, `lower2`, `upper`, `work` and `merged` on a tmpfs. Mount an overlay on `merged` with **lower2 above lower1**. Then, through `merged` only, delete `c.txt` and append a line to `b.txt`."
hints:
  - "`sudo mount -t overlay overlay -o lowerdir=…,upperdir=…,workdir=… merged`"
  - "The lowerdir listed first is on top."
setup: |
  sudo umount /home/learner/lab/overlay/merged 2>/dev/null
  sudo umount /home/learner/lab/overlay 2>/dev/null
  sudo rm -rf /home/learner/lab/overlay
  mkdir -p /home/learner/lab/overlay && sudo mount -t tmpfs tmpfs /home/learner/lab/overlay
  cd /home/learner/lab/overlay && mkdir lower1 lower2 upper work merged
  echo "from lower1" > lower1/a.txt; echo "lower1 b" > lower1/b.txt
  echo "from lower2" > lower2/a.txt; echo "lower2 c" > lower2/c.txt
checks:
  - name: merged is an overlay with lower2 above lower1
    run: awk '$2 == "/home/learner/lab/overlay/merged" {print $3; print $4}' /proc/mounts | tr ',' '\n' | grep -E '^(overlay|lowerdir=.*)$'
    match: 'overlay\nlowerdir=(/home/learner/lab/overlay/)?lower2:(/home/learner/lab/overlay/)?lower1'
  - name: c.txt is whited out in upper, and still in lower2
    run: echo "$(stat -c %F /home/learner/lab/overlay/upper/c.txt) $(cat /home/learner/lab/overlay/lower2/c.txt)"
    expect: character special file lower2 c
  - name: b.txt was copied up and changed, and lower1 keeps the original
    run: echo "$(wc -l < /home/learner/lab/overlay/upper/b.txt) $(cat /home/learner/lab/overlay/lower1/b.txt)"
    expect: 2 lower1 b
solution: |
  cd /home/learner/lab/overlay
  sudo mount -t overlay overlay -o lowerdir=lower2:lower1,upperdir=upper,workdir=work merged
  rm merged/c.txt
  echo "one more line" >> merged/b.txt
  cd /home/learner/lab
```

## A container's layers

On the containerd image store, each image layer is a **snapshot**, a directory under containerd's overlayfs snapshotter, and a container's root filesystem is an overlay of them. [[storage]] reads the store itself in *Storage drivers and snapshotters*; here, the mount. With `box` running `alpine:3.22` (the output writes `$S` for `/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots`):

```console runnable
$ grep $(docker inspect -f '{{.Id}}' box) /proc/mounts | cut -d' ' -f1-3; grep $(docker inspect -f '{{.Id}}' box) /proc/mounts | cut -d' ' -f4 | tr ',' '\n' | sed 's|/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots|$S|g'
overlay /var/lib/docker/rootfs/overlayfs/25148e6e57f1c6f6927989773b305eaa5c904a167a1ca059bf61e956adef2247 overlay
rw
relatime
lowerdir=$S/4772/fs:$S/1782/fs
upperdir=$S/4773/fs
workdir=$S/4773/work
```

- **`/var/lib/docker/rootfs/overlayfs/<id>`**: the mount point of the container's root filesystem on the node, named by the container ID.
- **`lowerdir=$S/4772/fs:$S/1782/fs`**: two lower layers. **`1782`** is Alpine's one image layer; **`4772`**, on top of it, is Docker's `-init` layer.
- **`upperdir=$S/4773/fs`** and **`workdir=$S/4773/work`**: the container's writable layer and its work directory, side by side in one snapshot folder, so on one filesystem.
- None of `redirect_dir=on`, `metacopy=on`, `index=on` or `volatile`: the container gets this kernel's defaults (`N` for each in `/sys/module/overlay/parameters`), with every behavior seen above.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' box); docker inspect -f '{{.Driver}} {{json .GraphDriver}}' box; sudo ctr -n moby snapshots ls | grep -E "^KEY|$id" | sed "s/$id/<id>/g" | tr -s ' '
overlayfs null
KEY PARENT KIND
<id> <id>-init Active
<id>-init sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500 Committed
```

- **`overlayfs null`**: `docker inspect` names the snapshotter as the driver; `GraphDriver` is empty on this store.
- **`<id> <id>-init Active`**: the container's own snapshot, writable (**Active**), whose parent is the `-init` snapshot.
- **`<id>-init sha256:9fd9b324... Committed`**: the `-init` layer, read-only (**Committed**), on top of the image's layer, named by its chain ID `sha256:9fd9b324...` (Alpine's single diff ID).

What `-init` holds:

```console runnable
$ S=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots; low=$(grep $(docker inspect -f '{{.Id}}' box) /proc/mounts | tr ',' '\n' | sed -n 's/^lowerdir=//p' | cut -d: -f1); sudo find $low | sed "s|$low|<init>|" | sort; sudo ls -l $low/etc
<init>
<init>/.dockerenv
<init>/dev
<init>/dev/console
<init>/dev/pts
<init>/dev/shm
<init>/etc
<init>/etc/hostname
<init>/etc/hosts
<init>/etc/mtab
<init>/etc/resolv.conf
total 0
-rwxr-xr-x 1 root root  0 Oct 13 08:21 hostname
-rwxr-xr-x 1 root root  0 Oct 13 08:21 hosts
lrwxrwxrwx 1 root root 12 Oct 13 08:21 mtab -> /proc/mounts
-rwxr-xr-x 1 root root  0 Oct 13 08:21 resolv.conf
```

`/.dockerenv`, `/dev/console`, `/dev/pts`, `/dev/shm`, and in `/etc` **`hostname`**, **`hosts`** and **`resolv.conf`**, empty files (**0** bytes), plus **`mtab -> /proc/mounts`**. Docker bind-mounts the real `hostname`, `hosts` and `resolv.conf` over them when the container starts (the `mounts` of its `config.json`, in *The OCI specs, by hand*); the empty files give those mounts a target in every image.

Change things in the container, then read the upper directory:

```console runnable
$ docker exec box sh -c 'echo hi > /root/note; rm /etc/motd; chmod 600 /etc/shells; mv /etc/apk /etc/apk2'; echo "exit $?"; up=$(grep $(docker inspect -f '{{.Id}}' box) /proc/mounts | tr ',' '\n' | sed -n 's/^upperdir=//p'); sudo bash -c "cd $up; find . | sort; stat -c '%F %t,%T: %n' etc/motd etc/apk; du -k etc/shells"
exit 0
.
./etc
./etc/apk
./etc/apk2
./etc/apk2/arch
./etc/apk2/keys
./etc/apk2/keys/alpine-devel@lists.alpinelinux.org-524d27bb.rsa.pub
./etc/apk2/keys/alpine-devel@lists.alpinelinux.org-58199dcc.rsa.pub
./etc/apk2/keys/alpine-devel@lists.alpinelinux.org-616a9724.rsa.pub
./etc/apk2/keys/alpine-devel@lists.alpinelinux.org-616adfeb.rsa.pub
./etc/apk2/keys/alpine-devel@lists.alpinelinux.org-616ae350.rsa.pub
./etc/apk2/protected_paths.d
./etc/apk2/repositories
./etc/apk2/world
./etc/motd
./etc/shells
./root
./root/note
character special file 0,0: etc/motd
character special file 0,0: etc/apk
4	etc/shells
```

- **`./root/note`**: a new file.
- **`./etc/motd`**, **`character special file 0,0`**: the whiteout for `rm /etc/motd`.
- **`./etc/shells`**, **`4`** KiB: `chmod 600` copied the whole file up.
- **`./etc/apk`**, a whiteout, and **`./etc/apk2/...`**, every file: `mv /etc/apk /etc/apk2` hit `EXDEV` and BusyBox's `mv` copied the tree.

```console runnable
$ docker diff box
C /etc
C /etc/shells
A /etc/apk2
A /etc/apk2/repositories
A /etc/apk2/world
A /etc/apk2/arch
A /etc/apk2/keys
A /etc/apk2/keys/alpine-devel@lists.alpinelinux.org-524d27bb.rsa.pub
A /etc/apk2/keys/alpine-devel@lists.alpinelinux.org-58199dcc.rsa.pub
A /etc/apk2/keys/alpine-devel@lists.alpinelinux.org-616a9724.rsa.pub
A /etc/apk2/keys/alpine-devel@lists.alpinelinux.org-616adfeb.rsa.pub
A /etc/apk2/keys/alpine-devel@lists.alpinelinux.org-616ae350.rsa.pub
A /etc/apk2/protected_paths.d
D /etc/apk
D /etc/motd
C /root
A /root/note
```

`docker diff` reads the same upper directory: **`A`** for every copied file under `/etc/apk2`, **`D /etc/apk`** and **`D /etc/motd`** for the whiteouts, **`C /etc/shells`** for the copy-up, **`C /etc`** and **`C /root`** for the directories that changed.

The upper directory is an ordinary folder on the node, and the overlay shows any change made there:

```console runnable
$ up=$(grep $(docker inspect -f '{{.Id}}' box) /proc/mounts | tr ',' '\n' | sed -n 's/^upperdir=//p'); echo 'hello from the node' | sudo tee $up/from-node.txt >/dev/null; docker exec box cat /from-node.txt; docker diff box | grep from-node
hello from the node
A /from-node.txt
```

**`hello from the node`** in the container, and **`A /from-node.txt`** in `docker diff`. Writing under a live overlay is what the kernel docs call a change to the underlying filesystem ("If the underlying filesystem is changed, the behavior of the overlay is undefined, though it will not result in a crash or deadlock"); adding a new file at the top works, but it is a debugging trick, not a way to ship files (use `docker cp`).

```console runnable
$ id=$(docker inspect -f '{{.Id}}' box); up=$(grep $id /proc/mounts | tr ',' '\n' | sed -n 's/^upperdir=//p'); docker stop -t 1 box >/dev/null; grep -c $id /proc/mounts; sudo ls $up; docker start box >/dev/null; grep $id /proc/mounts | tr ',' '\n' | grep -c "upperdir=$up"; docker rm -f -v box >/dev/null; sudo ls $up
0
etc
from-node.txt
root
1
ls: cannot access '/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/4773/fs': No such file or directory
```

- **`0`**: after `docker stop`, the overlay is unmounted.
- **`etc from-node.txt root`**: the upper directory stays, with every change. A stopped container keeps its writable layer.
- **`1`**: `docker start` mounts it again with the same `upperdir`.
- **`No such file or directory`**: `docker rm` removed the snapshot, and the changes with it.

```task
id: write-from-node
title: Write into a container from the node
goal: "Container **box** runs alpine. Without `docker exec` or `docker cp`, make the file `/from-node.txt` appear inside it, containing `hello from the node`, by writing into its upper directory."
hints:
  - "Find the mount for box's full ID in `/proc/mounts`; the `upperdir=` option is the directory."
  - "The directory belongs to root: `sudo tee` writes there."
setup: |
  docker rm -f -v box >/dev/null 2>&1
  docker run -d --name box alpine:3.22 sleep 3000 >/dev/null
checks:
  - name: box sees /from-node.txt
    run: docker exec box cat /from-node.txt
    expect: hello from the node
  - name: docker diff lists it as added
    run: docker diff box | grep -x 'A /from-node.txt'
    expect: A /from-node.txt
solution: |
  up=$(grep "$(docker inspect -f '{{.Id}}' box)" /proc/mounts | tr ',' '\n' | sed -n 's/^upperdir=//p')
  echo "hello from the node" | sudo tee $up/from-node.txt >/dev/null
```

```mistakes Common mistakes
- **Putting the upper directory on an overlay.** "filesystem on … not supported as upperdir": use ext4, xfs or tmpfs, and keep `workdir` on the same mount.
- **Reading the lowerdir list bottom first.** The leftmost directory is the top layer.
- **Stopping at `mount`'s "wrong fs type, bad option".** The reason is in the kernel log: `sudo dmesg | grep overlay`.
- **Expecting `chmod` or `chown` to be cheap in a container.** Without `metacopy`, they copy the whole file up.
- **Renaming image directories at run time.** `rename(2)` fails with `EXDEV`; `mv` copies the whole tree into the writable layer.
- **Relying on hard links across copy-up.** Without `index`, changing one name of a hard-linked image file splits it from the others.
- **Changing a lower layer under a live mount.** The result is undefined. Lower layers are shared by every container of an image; they must not change.
```
