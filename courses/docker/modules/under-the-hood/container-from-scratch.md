---
id: container-from-scratch
title: A container from scratch
summary: "Put the last four lessons together: an exported root filesystem, new namespaces, pivot_root and a cgroup make a container with no Docker in sight. See what chroot leaves shared, why pivot_root says Device or resource busy, what an empty /dev does, and why memory.max alone does not kill. Then hand the same job to runc and read what its default bundle adds, and find Docker's containers in runc's own list."
minutes: 42
objectives:
  - "Export a root filesystem from an image, and explain the files Docker's -init layer leaves in it"
  - "Show what chroot changes and what it leaves shared with the node"
  - "Switch roots with pivot_root inside a new mount namespace, and explain its Device or resource busy failures"
  - "Write a start script that becomes PID 1 of new namespaces, and run it inside a cgroup"
  - "Explain why a container needs its own /dev, and why a memory limit needs swap limited too"
  - "Run, exec into, pause, kill and delete a container with runc, and read what its default config.json adds"
  - "Find Docker's containers, bundles and shims through runc's state directory"
sources:
  - title: pivot_root(2)
    url: https://man7.org/linux/man-pages/man2/pivot_root.2.html
  - title: chroot(2)
    url: https://man7.org/linux/man-pages/man2/chroot.2.html
  - title: unshare(1)
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: OCI runtime bundle
    url: https://github.com/opencontainers/runtime-spec/blob/main/bundle.md
  - title: docker container export
    url: https://docs.docker.com/reference/cli/docker/container/export/
resources:
  - title: "Containers from scratch (Liz Rice)"
    url: https://github.com/lizrice/containers-from-scratch
    kind: lab
    note: "The same exercise in about 70 lines of Go, from the well-known conference talk."
  - title: "OCI runtime config.json"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config.md
    kind: spec
    note: "Everything a config.json can say, including what runc spec leaves at its defaults."
  - title: "runc"
    url: https://github.com/opencontainers/runc
    kind: tool
    note: "The runtime itself; libcontainer/rootfs_linux.go builds /dev, masks paths and pivots the root."
  - title: "util-linux: sys-utils/unshare.c"
    url: https://github.com/util-linux/util-linux/blob/master/sys-utils/unshare.c
    kind: reference
    note: "How unshare forks, sets propagation, and passes a child's fatal signal on to its caller."
---
## The recipe

The last four lessons took a container apart. Put back together, it is:

1. **A root filesystem**, unpacked from an image.
2. **New namespaces**, so the process has its own PIDs, hostname, network, IPC and mounts (*Namespaces by hand*).
3. **A new root**, switched to with `pivot_root`, so the node's files are out of reach.
4. **A cgroup**, so its resource use is limited (*Cgroups by hand*).

Build one from those four with nothing but `unshare`, `mount` and `pivot_root`, then see what runc does on top: a populated `/dev`, dropped capabilities, masked `/proc` files, a read-only root. Docker adds more again (a seccomp profile, AppArmor, a network); [[security]] covers those.

## A root filesystem

`docker export` writes a container's whole filesystem as one tar stream, every layer merged. `docker create` makes a container to export without starting it:

```console runnable
$ cd /home/learner/lab/scratch; mkdir rootfs; c=$(docker create alpine:3.22); docker export $c | sudo tar -xC rootfs; docker rm $c > /dev/null; ls -A rootfs; sudo du -sh rootfs; ls -l rootfs/.dockerenv rootfs/etc/hostname rootfs/etc/resolv.conf; ls rootfs/proc rootfs/sys | wc -l
.dockerenv
bin
dev
etc
home
lib
media
mnt
opt
proc
root
run
sbin
srv
sys
tmp
usr
var
8.8M	rootfs
-rwxr-xr-x 1 root root 0 Oct  5 17:21 rootfs/.dockerenv
-rwxr-xr-x 1 root root 0 Oct  5 17:21 rootfs/etc/hostname
-rwxr-xr-x 1 root root 0 Oct  5 17:21 rootfs/etc/resolv.conf
3
```

- **`bin` … `var`**: Alpine's tree, **8.8M** unpacked.
- **`.dockerenv`**, **`etc/hostname`**, **`etc/resolv.conf`**: empty files, **0** bytes. They come from the container's `-init` layer (*Overlay filesystems by hand*): `export` merges every layer of the container, Docker's own included.
- **`3`**: `ls` of two empty directories prints only `rootfs/proc:`, a blank line and `rootfs/sys:`. `proc` and `sys` are empty mount points; something must mount them.

## chroot, and what it leaves shared

`chroot` changes the directory a process resolves `/` against. That is all it does: "This call changes an ingredient in the pathname resolution process and does nothing else. In particular, it is not intended to be used for any kind of security purpose, neither to fully sandbox a process nor to restrict filesystem system calls" (from the man page, `chroot(2)`).

```console runnable
$ sudo chroot /home/learner/lab/scratch/rootfs /bin/sh -c 'cat /etc/alpine-release; hostname; ls /proc | wc -l; ps'; echo "exit $?"
3.22.6
node1
0
PID   USER     TIME  COMMAND
exit 0
```

- **`3.22.6`**: `/etc/alpine-release` is Alpine's, so `/` now means the rootfs.
- **`node1`**: the hostname is the node's.
- **`0`** entries in `/proc` and a `ps` that prints only its header: nothing mounted `/proc` in here. BusyBox `ps` reads `/proc` and finds no processes.

The same process, seen from the node:

```console runnable
$ sudo chroot /home/learner/lab/scratch/rootfs /bin/sleep 4100 & sleep 0.5; P=$(pgrep -xf '/bin/sleep 4100'); sudo readlink /proc/$P/root; for n in mnt uts ipc pid net cgroup; do [ $(sudo readlink /proc/$P/ns/$n) = $(readlink /proc/self/ns/$n) ] && echo "$n: the node's"; done; cat /proc/$P/cgroup; sudo kill $P
/home/learner/lab/scratch/rootfs
mnt: the node's
uts: the node's
ipc: the node's
pid: the node's
net: the node's
cgroup: the node's
0::/init
```

- **`~/lab/scratch/rootfs`**: `/proc/<pid>/root` is the process's root directory, a path in the node's tree.
- **`mnt`, `uts`, `ipc`, `pid`, `net`, `cgroup`: the node's**: every namespace link is the same as the shell's own.
- **`0::/init`**: the node's cgroup, with no limits of its own.

Mount `/proc` inside the chroot:

```console runnable
$ sudo chroot /home/learner/lab/scratch/rootfs /bin/sh -c 'mount -t proc proc /proc; ps | wc -l; wc -l < /proc/mounts'; grep scratch /proc/mounts; sudo umount /home/learner/lab/scratch/rootfs/proc; grep -c scratch /proc/mounts
14
1
proc /home/learner/lab/scratch/rootfs/proc proc rw,relatime 0 0
0
```

- **`14`**: `ps` now prints a header and **13** processes, every process on the node.
- **`1`**: the chroot's `/proc/mounts` has one line. It lists only mounts under the process's root, so the node's other mounts are hidden, not gone.
- **`proc ~/lab/scratch/rootfs/proc`** in the node's `/proc/mounts`: the mount was made in the node's mount namespace, at the path the chroot calls `/proc`.
- **`0`** after `umount`: removed again from the node.

A chroot shares everything except the meaning of `/`. Isolation comes from namespaces, and the root switch that works with them is `pivot_root`.

## pivot_root

"pivot_root() changes the root mount in the mount namespace of the calling process. More precisely, it moves the root mount to the directory put_old and makes new_root the new root mount" (from the man page, `pivot_root(2)`). Where `chroot` changes one process's view, `pivot_root` changes the mount table: once the old root is unmounted, no path leads back to it. The restrictions that matter here:

- "new_root and put_old must not be on the same mount as the current root."
- "put_old must be at or underneath new_root".
- "new_root must be a path to a mount point, but can't be "/". A path that is not already a mount point can be converted into one by bind mounting the path onto itself."
- "The propagation type of the parent mount of new_root and the parent mount of the current root directory must not be MS_SHARED".

`pivot_root` swaps the root of a whole mount namespace, so it always runs inside `unshare --mount`. `unshare` also makes the new namespace's mounts private: "unshare since util-linux version 2.27 automatically sets propagation to private in a new mount namespace to make sure that the new namespace is really unshared" (from the man page, `unshare(1)`), which satisfies the last rule.

Try it on the plain directory first:

```console runnable
$ cd /home/learner/lab/scratch/rootfs; sudo unshare --mount sh -c 'mkdir -p .oldroot; pivot_root . .oldroot'; echo "exit $?"
pivot_root: failed to change root from `.' to `.oldroot': Device or resource busy
exit 1
```

**`Device or resource busy`**, exit **1**: `rootfs` is a directory on the node's root mount, the `EBUSY` case: "new_root or put_old is on the current root mount" (from the man page).

Bind-mount it onto itself, still from inside it:

```console runnable
$ cd /home/learner/lab/scratch/rootfs; sudo unshare --mount sh -c 'mount --bind /home/learner/lab/scratch/rootfs /home/learner/lab/scratch/rootfs; pivot_root . .oldroot'; echo "exit $?"
pivot_root: failed to change root from `.' to `.oldroot': Device or resource busy
exit 1
```

The same **`Device or resource busy`**. The shell's working directory was opened before the bind mount, so `.` still means the directory underneath it, on the root mount. The mount is a new layer on top of that path, and only a fresh `cd` enters it:

```console runnable
$ cd /home/learner/lab/scratch/rootfs; sudo unshare --mount sh -c 'mount --bind /home/learner/lab/scratch/rootfs /home/learner/lab/scratch/rootfs; cd /home/learner/lab/scratch/rootfs; pivot_root . .oldroot; echo "exit $?"; cd /; ls /; ls -d /.oldroot/var/lib/docker; wc -l < /.oldroot/proc/mounts; umount -l /.oldroot; ls /.oldroot | wc -l'; grep -c scratch /proc/mounts
exit 0
bin
dev
etc
home
lib
media
mnt
opt
proc
root
run
sbin
srv
sys
tmp
usr
var
/.oldroot/var/lib/docker
19
0
0
```

- **`exit 0`**: the pivot worked.
- **`bin` … `var`**: `/` is now Alpine's tree.
- **`/.oldroot/var/lib/docker`** and **`19`**: the old root, the node's whole tree, still mounted under `/.oldroot`, with the node's `/proc` and its 19 mounts.
- **`0`** after `umount -l /.oldroot`: empty. `-l` (lazy) detaches it even while something still uses it. Nothing under the new root leads back to the node's files any more.
- **`0`** on the node: none of this appeared in the node's mount table. The mounts stayed in the private namespace, which ended with the shell.

```quiz
id: pivot-vs-chroot
question: Why do container runtimes switch roots with pivot_root rather than chroot?
options:
  - text: "pivot_root moves the root mount of a mount namespace, so the old root can be unmounted and nothing in the namespace leads back to it"
    correct: true
  - text: chroot does not work on overlay filesystems
    why: "The capture ran `chroot` into a directory on the node's overlay without trouble."
  - text: pivot_root also creates a new PID namespace
    why: "pivot_root only changes mounts. Namespaces come from `clone` or `unshare`."
  - text: chroot needs a network namespace
    why: "It needs none, and changes none: every namespace stayed the node's."
explain: "chroot changes how one process resolves `/`, and its mounts land in the node's mount table. pivot_root inside a new mount namespace changes the root mount itself, and `umount -l` on the old root takes the node's files out of reach."
```

## The script that becomes PID 1

`unshare` creates the namespaces, but some code has to run inside them before the real program: bind-mount the root, pivot, mount `/proc`, drop the old root, set the hostname. runc does the same in its short-lived `runc init`. As a shell script:

```console runnable
$ cat /home/learner/lab/scratch/start.sh
#!/bin/sh
# PID 1 of the new namespaces, still on the node's filesystem
set -e
mount --bind /home/learner/lab/scratch/rootfs /home/learner/lab/scratch/rootfs
cd /home/learner/lab/scratch/rootfs
mkdir -p .oldroot
pivot_root . .oldroot
cd /
mount -t proc proc /proc
umount -l /.oldroot
rmdir /.oldroot
hostname scratch
exec "$@"
```

- **`set -e`**: stop at the first failing step instead of running the program on the wrong root.
- **`mount --bind`** then **`cd`**: make the rootfs a mount point, then enter the mount, as the failures above require.
- **`pivot_root . .oldroot`**, **`cd /`**: switch roots. `pivot_root` "does not change the caller's current working directory (unless it is on the old root directory), and thus it should be followed by a chdir("/") call" (from the man page).
- **`mount -t proc proc /proc`**: a `/proc` for the new PID namespace, so `ps` sees only the container.
- **`umount -l /.oldroot`**, **`rmdir`**: drop the node's tree.
- **`hostname scratch`**: allowed, since the UTS namespace is new.
- **`exec "$@"`**: replace the script with the program, which keeps PID 1.

```exercise
id: start-script
title: Write the container's init
prompt: |
  Write `start.sh`. `unshare` will run it as PID 1 of new mount, UTS, IPC, network and PID namespaces, still on the node's filesystem. It must:

  1. make `~/lab/scratch/rootfs` a mount point by bind-mounting it onto itself, and change into it;
  2. `pivot_root` into it, keeping the old root in `.oldroot`;
  3. mount a fresh `/proc`;
  4. unmount the old root (lazily, with `umount -l`) and remove its directory;
  5. set the hostname to **scratch**;
  6. replace itself with the command it was given, with `exec "$@"`.

  The checks run it like this: `unshare --mount --uts --ipc --net --pid --fork ~/lab/scratch/start.sh <command>`
file: /home/learner/lab/scratch/start.sh
lang: shell
starter: |
  #!/bin/sh
  # PID 1 of the new namespaces, still on the node's filesystem
  set -e
lint:
  - name: Switches root with pivot_root
    match: 'pivot_root'
  - name: Mounts a new /proc
    match: 'mount -t proc'
  - name: Hands over to the command with exec "$@"
    match: 'exec "\$@"'
setup: |
  if [ ! -e /home/learner/lab/scratch/rootfs/bin/busybox ]; then
    mkdir -p /home/learner/lab/scratch/rootfs
    c=$(docker create alpine:3.22); docker export $c | sudo tar -xC /home/learner/lab/scratch/rootfs; docker rm -v $c >/dev/null
  fi
  echo inside > /home/learner/lab/scratch/rootfs/etc/scratch-marker
checks:
  - name: The command runs as PID 1 on host scratch
    run: sudo unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sh -c 'echo $$ $(hostname)'
    expect: 1 scratch
  - name: Its root is the alpine rootfs
    run: sudo unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh cat /etc/scratch-marker
    expect: inside
  - name: Only the new root and /proc are mounted, so the old root is gone
    run: sudo unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh cat /proc/mounts | wc -l
    expect: "2"
  - name: ps sees nothing but itself
    run: sudo unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh ps | wc -l
    expect: "2"
  - name: The node's mounts and hostname are untouched
    run: echo "$(grep -c /home/learner/lab/scratch/rootfs /proc/mounts) $([ "$(hostname)" = "$(cat /etc/hostname)" ] && echo same)"
    expect: 0 same
solution: |
  #!/bin/sh
  # PID 1 of the new namespaces, still on the node's filesystem
  set -e
  sudo mount --bind /home/learner/lab/scratch/rootfs /home/learner/lab/scratch/rootfs
  cd /home/learner/lab/scratch/rootfs
  mkdir -p .oldroot
  sudo pivot_root . .oldroot
  cd /
  sudo mount -t proc proc /proc
  sudo umount -l /.oldroot
  rmdir /.oldroot
  hostname scratch
  exec "$@"
```

Run a shell command through it:

```console runnable
$ sudo unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sh -c 'echo "PID $$ on $(hostname)"; ps; cut -d" " -f1-3 /proc/mounts; ip link show lo; ip route | wc -l; ls -a /; ls -l /dev'
PID 1 on scratch
PID   USER     TIME  COMMAND
    1 root      0:00 sh -c echo "PID $$ on $(hostname)"; ps; cut -d" " -f1-3 /proc/mounts; ip link show lo; ip route | wc -l; ls -a /; ls -l /dev
   10 root      0:00 ps
overlay / overlay
proc /proc proc
1: lo: <LOOPBACK> mtu 65536 qdisc noop state DOWN qlen 1000
    link/loopback 00:00:00:00:00:00 brd 00:00:00:00:00:00
0
.
..
.dockerenv
bin
dev
etc
home
lib
media
mnt
opt
proc
root
run
sbin
srv
sys
tmp
usr
var
total 8
-rwxr-xr-x    1 root     root             0 Oct  5 17:21 console
drwxr-xr-x    2 root     root          4096 Oct  5 17:21 pts
drwxr-xr-x    2 root     root          4096 Oct  5 17:21 shm
```

- **`PID 1 on scratch`**: the command is PID 1, on its own hostname.
- **`ps`**: PID **1** and `ps` as PID **10**. PIDs 2 to 9 went to the script's commands before `exec`, and to the `$(hostname)` subshell.
- **`overlay / overlay`** and **`proc /proc proc`**: two mounts. The root is a bind mount of a directory on the node's overlay, so it reports the overlay's type.
- **`lo`**, **`state DOWN`**, and **`0`** routes: a new network namespace, with nothing connected. Wiring it to the node takes a veth pair (*Namespaces by hand*).
- **`.dockerenv` … `var`**: Alpine's tree, no `.oldroot`.
- **`console`**, **`pts`**, **`shm`**: `/dev` holds only the empty `-init` placeholders.

```console runnable
$ hostname; grep -c scratch /proc/mounts; ls -a /home/learner/lab/scratch/rootfs | grep -c oldroot
node1
0
0
```

**`node1`**, **`0`**, **`0`**: on the node, the hostname, the mount table and the rootfs (no `.oldroot` left) are as before.

## The missing /dev

An empty `/dev` is not harmless:

```console runnable
$ sudo unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sh -c 'echo hi > /dev/null; ls -l /dev/null; cat /dev/null'; ls -l /home/learner/lab/scratch/rootfs/dev/null; sudo rm /home/learner/lab/scratch/rootfs/dev/null
-rw-r--r--    1 root     root             3 Oct  5 17:21 /dev/null
hi
-rw-r--r-- 1 root root 3 Oct  5 17:21 /home/learner/lab/scratch/rootfs/dev/null
```

- **`-rw-r--r-- ... 3 ... /dev/null`**: `echo hi > /dev/null` created a regular file, since there is no device to write to.
- **`hi`**: and reading it back returns the data.
- The same 3-byte file in **`~/lab/scratch/rootfs/dev/null`** on the node: written into the image's files. Programs that send output to `/dev/null` would fill the root filesystem.

A Docker container's `/dev`, for comparison:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ls /dev; grep -E " /dev(/pts|/shm|/mqueue)? " /proc/mounts | cut -d" " -f1-3'
core
fd
full
mqueue
null
ptmx
pts
random
shm
stderr
stdin
stdout
tty
urandom
zero
tmpfs /dev tmpfs
devpts /dev/pts devpts
mqueue /dev/mqueue mqueue
shm /dev/shm tmpfs
```

- **`null`**, **`zero`**, **`full`**, **`random`**, **`urandom`**, **`tty`**, **`ptmx`**, and **`fd`**, **`stdin`**, **`stdout`**, **`stderr`**, **`core`**.
- **`tmpfs /dev`**: a fresh tmpfs, not the image's directory, with the device nodes created in it.
- **`devpts /dev/pts`**, **`mqueue /dev/mqueue`**, **`shm /dev/shm`**: their own filesystems.

The runtime spec lists the devices every container must get (*The OCI specs, by hand*), and the runtime builds them. runc does, below.

```quiz
id: scratch-empty-dev
question: "In the hand-built container, `echo hi > /dev/null` succeeds and `cat /dev/null` prints `hi`. What actually happened, and why does it matter?"
options:
  - text: "With an empty `/dev` there is no device node, so the shell created an ordinary 3-byte file - inside the image's own directory on the node - and anything that discards output into `/dev/null` would slowly fill the root filesystem"
    correct: true
  - text: "The kernel supplies `/dev/null` to every mount namespace, and the data was read from a kernel buffer"
    why: "`ls -l` shows a regular file of 3 bytes, and the same file is visible at `rootfs/dev/null` on the node afterwards."
  - text: "The write was silently discarded and `cat` read a cached copy"
    why: "Nothing was discarded: the file persisted outside the container."
  - text: "`/dev/null` was inherited from the parent shell through the fork"
    why: "A path is resolved in the namespace's own filesystem, not inherited."
explain: "This is why the runtime spec lists the devices every container must get, and why Docker's `/dev` is a fresh `tmpfs` rather than the image's directory - with `null`, `zero`, `full`, `random`, `urandom`, `tty`, `ptmx` and the `fd`/`stdin`/`stdout`/`stderr` links created in it, plus `devpts` on `/dev/pts`, `mqueue` and a tmpfs on `/dev/shm`. A runtime builds all of that; a hand-made rootfs has none of it."
```

## Add a cgroup

A process can be moved into a cgroup before `unshare` runs, and everything it starts is born inside. `sh -c 'echo $$ > …/cgroup.procs; exec unshare …'` writes the shell's own PID, then replaces the shell with `unshare`, which keeps that PID:

```console runnable
$ sudo mkdir /sys/fs/cgroup/scratch; echo 32M | sudo tee /sys/fs/cgroup/scratch/memory.max >/dev/null; cat /sys/fs/cgroup/scratch/memory.max; sudo sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001' > /dev/null 2>&1 & sleep 1; cat /sys/fs/cgroup/scratch/cgroup.procs; ps -o pid,ppid,args --forest -p $(cat /sys/fs/cgroup/scratch/cgroup.procs | tr '\n' ',' | sed 's/,$//')
33554432
28601
28603
    PID    PPID COMMAND
  28601   28598 unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001
  28603   28601  \_ sleep 4001
```

- **`33554432`**: `32M` in bytes.
- **`28601`** and **`28603`**: two processes in the cgroup, `unshare` (the moved shell, after `exec`) and its child.
- **`28601 28598 unshare …`** and **`28603 28601 \_ sleep 4001`**: `--fork` made `sleep` a child, and `start.sh` became `sleep` with `exec`.

```console runnable
$ P=$(pgrep -xf 'sleep 4001'); sudo lsns -p $P; grep NSpid /proc/$P/status; cat /proc/$P/cgroup; sudo nsenter -t $P -u hostname; sudo readlink /proc/$P/root
        NS TYPE   NPROCS   PID USER COMMAND
4026531837 user       13     1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533377 cgroup     13     1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533506 time       13     1 root /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533510 mnt         2 28601 root ├─unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001
4026533511 uts         2 28601 root ├─unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001
4026533512 ipc         2 28601 root ├─unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001
4026533513 pid         1 28603 root │ └─sleep 4001
4026533640 net         2 28601 root └─unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001
NSpid:	28603	1
0::/scratch
scratch
/
```

- **`user`**, **`cgroup`**, **`time`** with **13** processes and PID **1**: the node's, shared by every process on it. The script asked for none of them.
- **`mnt`**, **`uts`**, **`ipc`**, **`net`** with **2** processes: `unshare` creates the namespaces and joins them before it forks, so it shares them with `sleep`.
- **`pid`** with **1** process: only `sleep`. A new PID namespace takes effect for the children, not for `unshare` itself.
- **`NSpid: 28603 1`**: PID 28603 on the node, **1** inside.
- **`0::/scratch`**, **`scratch`**: its cgroup and hostname.
- **`/`**: `readlink /proc/<pid>/root` gives the root as a path in the process's own mount namespace. After `pivot_root` there is no node path to print.

Now a process that needs more than 32 MiB, a 64,000,000-byte string kept in a shell variable:

```console runnable
$ sudo sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sh -c "x=\$(yes | head -c 64000000); echo \${#x}"'; echo "exit $?"; grep -E '^(oom|oom_kill) ' /sys/fs/cgroup/scratch/memory.events; cat /sys/fs/cgroup/scratch/memory.swap.max /sys/fs/cgroup/scratch/memory.swap.peak
63999999
exit 0
oom 0
oom_kill 0
max
128315392
```

- **`63999999`**: the shell holds the whole string (the last newline is dropped by `$( )`), and **`exit 0`**.
- **`oom 0`**, **`oom_kill 0`**: no OOM.
- **`max`** and **`128315392`**: `memory.swap.max` is unlimited, and the cgroup's swap use peaked at about 122 MiB. `memory.max` caps RAM only; the rest went to swap. `docker run -m` sets `memory.swap.max` too (*Cgroups by hand*).

With swap set to 0:

```console runnable
$ echo 0 | sudo tee /sys/fs/cgroup/scratch/memory.swap.max >/dev/null; sudo sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sh -c "x=\$(yes | head -c 64000000); echo \${#x}"'; echo "exit $?"; grep -E '^(oom|oom_kill) ' /sys/fs/cgroup/scratch/memory.events
bash: line 1: 28729 Killed                     sudo sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sh -c "x=\$(yes | head -c 64000000); echo \${#x}"'
exit 137
oom 2
oom_kill 1
```

- **`Killed`**, exit **137**: 128 + 9, SIGKILL. The OOM killer killed the shell inside, and `unshare`, which waits for its child, killed itself with the same signal so the caller sees it (from the source, util-linux `sys-utils/unshare.c`):

```c
		if (WIFSIGNALED(status)) {

			/* Ensure the signal that terminated the child will
			 * also terminate the parent. */

			int termsig = WTERMSIG(status);

			if (termsig != SIGKILL && signal(termsig, SIG_DFL) == SIG_ERR)
				err(EXIT_FAILURE,
					_("signal handler reset failed"));
			if (sigemptyset(&sigset) != 0 ||
				sigaddset(&sigset, termsig) != 0 ||
				sigprocmask(SIG_UNBLOCK, &sigset, NULL) != 0)
				err(EXIT_FAILURE,
					_("sigprocmask unblock failed"));

			kill(getpid(), termsig);
```

- **`oom 2`**: the cgroup hit its limit twice. **`oom_kill 1`**: one process killed.

```console runnable
$ echo 1 | sudo tee /sys/fs/cgroup/scratch/cgroup.kill >/dev/null; sleep 0.5; cat /sys/fs/cgroup/scratch/cgroup.procs | wc -l; sudo rmdir /sys/fs/cgroup/scratch; ls -d /sys/fs/cgroup/scratch
0
ls: cannot access '/sys/fs/cgroup/scratch': No such file or directory
```

**`0`** processes after `cgroup.kill`, then `rmdir` removes the cgroup (**No such file or directory** afterwards).

```task
id: scratch-container
title: Run it as a container
goal: "Start `sleep 4001` in the background as a container of your own: new mount, UTS, IPC, network and PID namespaces, the root filesystem `~/lab/scratch/rootfs`, hostname **scratch**, inside the cgroup `/sys/fs/cgroup/scratch` with a memory limit of **32M**."
hints:
  - "`sudo sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare … ~/lab/scratch/start.sh sleep 4001' &`"
setup: |
  if [ ! -e /home/learner/lab/scratch/rootfs/bin/busybox ]; then
    mkdir -p /home/learner/lab/scratch/rootfs
    c=$(docker create alpine:3.22); docker export $c | sudo tar -xC /home/learner/lab/scratch/rootfs; docker rm -v $c >/dev/null
  fi
  if [ ! -x /home/learner/lab/scratch/start.sh ]; then
    printf '%s\n' '#!/bin/sh' 'set -e' 'mount --bind /home/learner/lab/scratch/rootfs /home/learner/lab/scratch/rootfs' 'cd /home/learner/lab/scratch/rootfs' \
      'mkdir -p .oldroot' 'pivot_root . .oldroot' 'cd /' 'mount -t proc proc /proc' 'umount -l /.oldroot' 'rmdir /.oldroot' \
      'hostname scratch' 'exec "$@"' > /home/learner/lab/scratch/start.sh
    chmod +x /home/learner/lab/scratch/start.sh
  fi
checks:
  - name: sleep 4001 is PID 1 of its own PID namespace
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      awk '/^NSpid/ {print $NF}' /proc/$P/status
    expect: "1"
  - name: Its hostname is scratch
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      sudo nsenter -t $P -u hostname
    expect: scratch
  - name: Its root is ~/lab/scratch/rootfs
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      [ -n "$P" ] && [ "$(sudo stat -Lc %d:%i /proc/$P/root)" = "$(stat -c %d:%i /home/learner/lab/scratch/rootfs)" ] && echo same
    expect: same
  - name: It is in the cgroup scratch, limited to 32M
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      echo "$(cat /proc/$P/cgroup) $(cat /sys/fs/cgroup/scratch/memory.max)"
    expect: 0::/scratch 33554432
solution: |
  sudo mkdir -p /sys/fs/cgroup/scratch
  echo 32M | sudo tee /sys/fs/cgroup/scratch/memory.max >/dev/null
  sudo sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork /home/learner/lab/scratch/start.sh sleep 4001' > /dev/null 2>&1 &
```

## The same, with runc

runc does this job for Docker, driven by a bundle's `config.json` instead of a script. *The OCI specs, by hand* reads that file field by field and walks `runc create`, `start`, `kill` and `delete`; here, the default `runc spec` file against the script, and runc's everyday commands.

```console runnable
$ mkdir -p /home/learner/lab/tiny/rootfs && cd /home/learner/lab/tiny && c=$(docker create alpine:3.22) && docker export $c | sudo tar -xC rootfs && docker rm $c > /dev/null; runc spec; ls; jq -c '{ociVersion, root, hostname}' config.json; jq -c '.process | {terminal, args, cwd, env, user}' config.json
config.json
rootfs
{"ociVersion":"1.3.0","root":{"path":"rootfs","readonly":true},"hostname":"runc"}
{"terminal":true,"args":["sh"],"cwd":"/","env":["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","TERM=xterm"],"user":{"uid":0,"gid":0}}
```

- **`config.json`** next to **`rootfs`**: a bundle.
- **`"root":{"path":"rootfs","readonly":true}`**: the root filesystem, mounted read-only. The script's was writable.
- **`"hostname":"runc"`**: the default hostname.
- **`"terminal":true`**, **`"args":["sh"]`**: an interactive shell on a pseudo-terminal.
- **`"env"`** with `PATH` and `TERM=xterm`, **`"user":{"uid":0,"gid":0}`**, **`"cwd":"/"`**.

```console runnable
$ cd /home/learner/lab/tiny; jq -c '.process | {bounding: .capabilities.bounding, effective: .capabilities.effective, rlimits, noNewPrivileges}' config.json; jq -c '[.linux.namespaces[].type]' config.json; jq -r '.mounts[] | "\(.destination) \(.type) \(.options // [] | join(","))"' config.json
{"bounding":["CAP_AUDIT_WRITE","CAP_KILL","CAP_NET_BIND_SERVICE"],"effective":["CAP_AUDIT_WRITE","CAP_KILL","CAP_NET_BIND_SERVICE"],"rlimits":[{"type":"RLIMIT_NOFILE","hard":1024,"soft":1024}],"noNewPrivileges":true}
["pid","network","ipc","uts","mount","cgroup"]
/proc proc
/dev tmpfs nosuid,strictatime,mode=755,size=65536k
/dev/pts devpts nosuid,noexec,newinstance,ptmxmode=0666,mode=0620,gid=5
/dev/shm tmpfs nosuid,noexec,nodev,mode=1777,size=65536k
/dev/mqueue mqueue nosuid,noexec,nodev
/sys sysfs nosuid,noexec,nodev,ro
/sys/fs/cgroup cgroup nosuid,noexec,nodev,relatime,ro
```

- **`bounding`** and **`effective`**: three capabilities, **`CAP_AUDIT_WRITE`**, **`CAP_KILL`**, **`CAP_NET_BIND_SERVICE`**. The script's process kept every capability of root.
- **`RLIMIT_NOFILE`** 1024, **`noNewPrivileges`** `true`: no gaining privileges through setuid programs.
- **`["pid","network","ipc","uts","mount","cgroup"]`**: the script's five namespaces, plus `cgroup`.
- The mounts: **`/proc`**; **`/dev tmpfs`** with `size=65536k` (64 MiB); **`/dev/pts devpts`** with `newinstance`, a devpts instance of its own, apart from the node's terminals; **`/dev/shm tmpfs`**; **`/dev/mqueue mqueue`**; **`/sys sysfs ... ro`**; **`/sys/fs/cgroup cgroup ... ro`**. The `/dev` the script lacked.

```console runnable
$ cd /home/learner/lab/tiny; jq -c '.linux | {maskedPaths, readonlyPaths, resources}' config.json
{"maskedPaths":["/proc/acpi","/proc/asound","/proc/kcore","/proc/keys","/proc/latency_stats","/proc/timer_list","/proc/timer_stats","/proc/sched_debug","/sys/firmware","/proc/scsi"],"readonlyPaths":["/proc/bus","/proc/fs","/proc/irq","/proc/sys","/proc/sysrq-trigger"],"resources":{"devices":[{"allow":false,"access":"rwm"}]}}
```

- **`maskedPaths`**: ten paths in `/proc` and `/sys` hidden from the container, such as **`/proc/kcore`** (the kernel's memory, as an ELF core file) and **`/proc/keys`**.
- **`readonlyPaths`**: five, such as **`/proc/sys`** and **`/proc/sysrq-trigger`**, readable but not writable.
- **`"devices":[{"allow":false,"access":"rwm"}]`**: the cgroup device rule: deny read, write and mknod on every device. runc adds allow rules for the devices it creates.

### runc run

```console runnable
$ cd /home/learner/lab/tiny; sudo runc run -d tiny; echo "exit $?"; sudo runc list
time="2026-10-05T17:21:47Z" level=error msg="runc run failed: cannot allocate tty if runc will detach without setting console socket"
exit 1
ID          PID         STATUS      BUNDLE      CREATED     OWNER
```

**`cannot allocate tty if runc will detach without setting console socket`**, exit **1**: with `"terminal": true`, a detached runc must hand the terminal's master side to someone over a socket (`--console-socket`). The empty **`runc list`** shows nothing was left behind.

Turn off the terminal, give it a command and a hostname:

```console runnable
$ cd /home/learner/lab/tiny; jq '.process.terminal = false | .process.args = ["sleep", "3600"] | .hostname = "tiny"' config.json > config.tmp && mv config.tmp config.json; sudo runc run -d tiny > /dev/null 2>&1 < /dev/null; echo "exit $?"; sudo runc list
exit 0
ID          PID         STATUS      BUNDLE                   CREATED                          OWNER
tiny        29593       running     /home/learner/lab/tiny   2026-10-05T17:21:47.983822011Z   root
```

- **`exit 0`**: `runc run -d` returned once the container was running.
- **`tiny  29593  running  ~/lab/tiny  2026-10-05T…  root`**: ID, PID on the node, status, bundle, creation time, owner.

```console runnable
$ sudo runc state tiny; echo
{
  "ociVersion": "1.3.0",
  "id": "tiny",
  "pid": 29593,
  "status": "running",
  "bundle": "/home/learner/lab/tiny",
  "rootfs": "/home/learner/lab/tiny/rootfs",
  "created": "2026-10-05T17:21:47.983822011Z",
  "owner": ""
}
```

The state the runtime spec defines: **`ociVersion`**, **`id`**, **`pid`**, **`status`**, **`bundle`**, plus runc's **`rootfs`**, **`created`** and **`owner`**.

```console runnable
$ P=$(sudo runc state tiny | jq .pid); ps -o pid,ppid,args -p $P; cat /proc/$P/cgroup; cat /sys/fs/cgroup/tiny/cgroup.procs; sudo ls /run/runc/tiny
    PID    PPID COMMAND
  29593       1 sleep 3600
0::/tiny
29593
state.json
```

- **`29593  1  sleep 3600`**: the parent is PID 1. runc itself has exited, so the container was handed to the node's init. Under Docker, a containerd shim is the parent instead (below).
- **`0::/tiny`** and **`29593`** in `/sys/fs/cgroup/tiny/cgroup.procs`: runc made a cgroup named after the container.
- **`state.json`** in **`/run/runc/tiny`**: runc's own record, in its default root directory.

```quiz
id: scratch-runc-parent
question: "`runc state tiny` reports PID 29593, and `ps` shows that process's parent is PID 1. Where did runc go, and how does Docker differ?"
options:
  - text: "runc exits once the container is running, so the container is reparented to the node's init; under Docker a containerd shim is the parent instead, which is what keeps the container attached to something that can reap it and hold its streams"
    correct: true
  - text: "runc is still running as PID 1 inside the container, which is what `ps` is showing"
    why: "The PID shown is the node's view - 29593 - and the command is `sleep 3600`. runc is gone from the process table."
  - text: "runc daemonizes and the `1` is runc's own PID after it detached"
    why: "runc is not a daemon; `/run/runc/tiny/state.json` is its only remaining trace."
  - text: "The parent is 1 because `--detach` reparents to init deliberately, and Docker does exactly the same"
    why: "The reparenting is a consequence of runc exiting, and Docker specifically does not leave it that way."
explain: "One other thing that run showed: with `\"terminal\": true` a detached `runc run -d` refuses outright - `cannot allocate tty if runc will detach without setting console socket` - because the terminal's master side has to be handed to someone over `--console-socket`. It exits 1 and `runc list` stays empty, so nothing is left half-created."
```

### runc exec

```console runnable
$ sudo runc exec tiny ps; sudo runc exec tiny hostname; sudo runc exec tiny ip -o link | cut -d' ' -f2; sudo runc exec tiny touch /x; echo "exit $?"; sudo runc exec tiny ls /dev
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 3600
    7 root      0:00 ps
tiny
lo:
tunl0@NONE:
gre0@NONE:
gretap0@NONE:
erspan0@NONE:
ip_vti0@NONE:
ip6_vti0@NONE:
sit0@NONE:
ip6tnl0@NONE:
ip6gre0@NONE:
touch: /x: Read-only file system
exit 1
core
fd
full
mqueue
null
ptmx
pts
random
shm
stderr
stdin
stdout
tty
urandom
zero
```

- **`1 sleep 3600`** and **`7 ps`**: `runc exec` runs a process in the container's namespaces; `sleep` is PID 1.
- **`tiny`**: the hostname from `config.json`.
- **`lo:`** and the fallback tunnels: a new network namespace with no interface for traffic.
- **`touch: /x: Read-only file system`**, exit **1**: `"readonly": true`.
- **`core`** … **`zero`**: the same `/dev` as the Docker container's, built by runc on its `/dev` tmpfs.

```console runnable
$ sudo runc exec tiny grep -E '^(CapEff|NoNewPrivs|Seccomp):' /proc/1/status; sudo runc exec tiny cat /proc/kcore; echo "exit $?"; sudo runc exec tiny grep -E ' /proc/(kcore|keys|sys|bus) ' /proc/mounts; sudo runc exec tiny cat /proc/1/cgroup
CapEff:	0000000020000420
NoNewPrivs:	1
Seccomp:	0
exit 0
proc /proc/bus proc ro,relatime 0 0
proc /proc/sys proc ro,relatime 0 0
tmpfs /proc/kcore tmpfs rw,nosuid,size=65536k,mode=755 0 0
tmpfs /proc/keys tmpfs rw,nosuid,size=65536k,mode=755 0 0
0::/
```

- **`CapEff: 0000000020000420`**: bits 5, 10 and 29, `CAP_KILL`, `CAP_NET_BIND_SERVICE` and `CAP_AUDIT_WRITE`.
- **`NoNewPrivs: 1`**: set.
- **`Seccomp: 0`**: no seccomp filter. The default `runc spec` file has none; Docker adds its default profile to every container ([[security]]).
- An empty **`/proc/kcore`** and **`exit 0`**: the file reads as empty.
- **`proc /proc/bus proc ro`**, **`proc /proc/sys proc ro`**: read-only paths are read-only bind mounts of themselves.
- **`tmpfs /proc/kcore`**, **`tmpfs /proc/keys`**: masked files are covered by `/dev/null`, which lives on the container's `/dev` tmpfs (from the source, runc's `libcontainer/rootfs_linux.go`):

```go
// maskPaths masks the top of the specified paths inside a container to avoid
// security issues from processes reading information from non-namespace aware
// mounts ( proc/kcore ).
// For files, maskPath bind mounts /dev/null over the top of the specified path.
// For directories, maskPath mounts read-only tmpfs over the top of the specified path.
```

- **`0::/`**: inside its cgroup namespace, the container's own cgroup is the root.

```console runnable
$ sudo runc ps tiny; sudo runc events --stats tiny | jq -c '.data | {pids: .pids.current, memory: .memory.usage.usage, cpu_ns: .cpu.usage.total}'
UID          PID    PPID  C STIME TTY          TIME CMD
root       29593       1  0 17:21 ?        00:00:00 sleep 3600
{"pids":1,"memory":1396736,"cpu_ns":20753000}
```

- **`runc ps`**: the container's processes, as `ps -ef` columns, by node PID.
- **`runc events --stats`**: one sample of the cgroup's counters, **`pids`** 1, **`memory`** in bytes, **`cpu_ns`** of CPU time.

```console runnable
$ sudo runc pause tiny; sudo runc list | tail -1 | tr -s ' ' | cut -d' ' -f1-3; cat /sys/fs/cgroup/tiny/cgroup.freeze; sudo runc resume tiny; sudo runc list | tail -1 | tr -s ' ' | cut -d' ' -f1-3
tiny 29593 paused
1
tiny 29593 running
```

**`paused`** with **`cgroup.freeze`** at **`1`**: `runc pause` freezes the cgroup, as `docker pause` does (*Cgroups by hand*). `runc resume` sets it back to `running`.

```console runnable
$ sudo runc delete tiny; echo "exit $?"; sudo runc kill tiny KILL; sleep 0.5; sudo runc list | tail -1 | tr -s ' ' | cut -d' ' -f1-3; sudo runc delete tiny; sudo runc list; sudo ls -d /sys/fs/cgroup/tiny /run/runc/tiny
time="2026-10-05T17:21:48Z" level=error msg="cannot delete container tiny that is not stopped: running"
exit 1
tiny 0 stopped
ID          PID         STATUS      BUNDLE      CREATED     OWNER
ls: /sys/fs/cgroup/tiny: No such file or directory
ls: /run/runc/tiny: No such file or directory
```

- **`cannot delete container tiny that is not stopped: running`**, exit **1**: `delete` needs a stopped container (or `-f`).
- **`tiny 0 stopped`**: after `runc kill tiny KILL`, the PID is 0.
- After `runc delete`, an empty list, and **`No such file or directory`** for both `/sys/fs/cgroup/tiny` and `/run/runc/tiny`: the cgroup and the state are gone.

### Docker's containers in runc's list

dockerd's runc keeps its state under its own root:

```console runnable
$ docker run -d --name box alpine:3.22 sleep 3000 > /dev/null; id=$(docker inspect -f '{{.Id}}' box); sudo runc --root /var/run/docker/runtime-runc/moby list | sed "s/$id/<id>/g" | tr -s ' '
ID PID STATUS BUNDLE CREATED OWNER
<id> 29935 running /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id> 2026-10-05T17:21:48.649287762Z root
```

- **`<id>`**: the container's full ID is the runc ID.
- **`/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/<id>`**: the bundle, written by containerd in the `moby` namespace.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' box); P=$(sudo runc --root /var/run/docker/runtime-runc/moby state $id | jq .pid); ps -o pid,ppid,args -p $P,$(ps -o ppid= -p $P | tr -d ' ') | sed "s/$id/<id>/g"; sudo ls /var/run/docker/runtime-runc/moby/$id; docker rm -f -v box > /dev/null
    PID    PPID COMMAND
  29911       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id <id> -address /var/run/docker/containerd/containerd.sock
  29935   29911 sleep 3000
state.json
```

- **`sleep 3000`** with PPID **29911**: the container's process.
- **`29911 1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id <id> -address /var/run/docker/containerd/containerd.sock`**: its parent is the shim, containerd's process for this one container (*The Engine's moving parts*). The shim's own parent is PID 1.
- **`state.json`**: the same record as `tiny`'s.

```task
id: runc-bundle
title: Your own bundle
goal: "Make an OCI bundle at `~/lab/tiny` from an exported `alpine:3.22` root filesystem, and run it with runc as container **tiny**, running `sleep 3600` in the background with the hostname **tiny**."
hints:
  - "`runc spec` in the bundle directory writes config.json."
  - "`runc run -d` needs `process.terminal` set to false."
setup: |
  sudo runc delete -f tiny >/dev/null 2>&1
  sudo rm -rf /home/learner/lab/tiny
  true
checks:
  - name: tiny is running from ~/lab/tiny
    run: sudo runc state tiny | jq -r '"\(.status) \(.bundle)"'
    expect: running /home/learner/lab/tiny
  - name: It runs sleep 3600 as its PID 1
    run: sudo runc exec tiny cat /proc/1/cmdline | tr '\0' ' '
    expect: sleep 3600
  - name: Its hostname is tiny
    run: sudo runc exec tiny hostname
    expect: tiny
solution: |
  mkdir -p /home/learner/lab/tiny/rootfs && cd /home/learner/lab/tiny
  c=$(docker create alpine:3.22); docker export $c | sudo tar -xC rootfs; docker rm -v $c
  runc spec
  jq '.process.terminal = false | .process.args = ["sleep", "3600"] | .hostname = "tiny"' config.json > config.tmp && mv config.tmp config.json
  sudo runc run -d tiny > /dev/null 2>&1 < /dev/null
  cd /home/learner/lab
```

```mistakes Common mistakes
- **pivot_root: Device or resource busy.** Either the new root is not a mount point, or the shell is still in the directory beneath the bind mount. Bind-mount, then `cd` again.
- **Running the script without unshare --mount.** The bind mount and the pivot would happen in the node's mount namespace. Always start it through `unshare --mount`.
- **Treating chroot as isolation.** It changes how `/` resolves and nothing else: namespaces, mounts, hostname and cgroup stay the node's.
- **Forgetting /dev.** An exported rootfs has no device nodes; writes to `/dev/null` land in the image's files.
- **Setting memory.max alone.** With swap available, the process swaps instead of being killed. Set `memory.swap.max` too.
- **runc run -d with terminal true.** A detached container cannot have runc's terminal without `--console-socket`. Set `process.terminal` to false.
- **runc delete on a running container.** Kill it first, or use `runc delete -f`.
```
