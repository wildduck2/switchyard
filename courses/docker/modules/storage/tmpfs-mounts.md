---
id: tmpfs-mounts
title: tmpfs mounts
summary: "A tmpfs mount keeps a folder's files in memory, private to one container and gone when it stops. Run every option on your node and read what it does: the mount line and Docker's own defaults, the mode that changes after a restart, what docker cp, commit and export see, how the files count against a memory limit (an OOM kill, a container you can no longer exec into, and data pushed to swap), the two flags and Compose's two keys with their traps, and a read-only nginx that starts because of two tmpfs mounts."
minutes: 30
objectives:
  - Create tmpfs mounts with `--tmpfs`, `--mount type=tmpfs` and Compose, and read their options in `/proc/mounts` and `docker inspect`
  - Choose size, inode, mode, owner and exec options, and know the defaults Docker adds (`nosuid`, `nodev`, `noexec`, half of RAM)
  - Predict what a restart, `docker cp`, `docker commit`, `docker export` and `--volumes-from` do with a tmpfs mount and its mode
  - Explain how tmpfs files count against `--memory`, what happens when they fill it, and when they can reach swap
  - Combine `--read-only` with tmpfs mounts for the paths an application must write
sources:
  - title: tmpfs mounts
    url: https://docs.docker.com/engine/storage/tmpfs/
  - title: "docker container run: --tmpfs"
    url: https://docs.docker.com/reference/cli/docker/container/run/#tmpfs
  - title: "Compose file reference: tmpfs"
    url: https://docs.docker.com/reference/compose-file/services/#tmpfs
resources:
  - title: "tmpfs: options for --mount"
    url: https://docs.docker.com/engine/storage/tmpfs/#options-for---mount
    kind: reference
    note: "tmpfs-size and tmpfs-mode, and the fuller option list of --tmpfs."
  - title: "tmpfs(5) manual page"
    url: https://man7.org/linux/man-pages/man5/tmpfs.5.html
    kind: reference
    note: "The Linux filesystem behind it: size, nr_blocks, nr_inodes, mode, uid and gid, and how its pages can go to swap."
  - title: "docker/for-linux#138: tmpfs permissions reset after restart"
    url: https://github.com/docker/for-linux/issues/138
    kind: reference
    note: "The issue the docs link for a tmpfs whose mode changes when the container restarts."
  - title: "Compose file reference: volumes, long syntax"
    url: https://docs.docker.com/reference/compose-file/services/#long-syntax-5
    kind: reference
    note: "The `tmpfs.size` and `tmpfs.mode` fields of a `type: tmpfs` volume entry."
  - title: "docker container run: --read-only"
    url: https://docs.docker.com/reference/cli/docker/container/run/#read-only
    kind: reference
    note: "Make the whole root filesystem read-only. [[security]] builds on it."
  - title: "Runtime metrics"
    url: https://docs.docker.com/engine/containers/runmetrics/
    kind: docs
    note: "Where to see memory use, which includes files kept in tmpfs mounts."
---

Everything in this lesson ran on your node: Docker 29.8.1, runc 1.5.1 and Compose v5.5.1, in a Linux VM with 1972 MB of RAM (a `MemTotal` of 2068389888 bytes) and 1023 MB of swap. Sizes that depend on RAM will differ on your own machine.

## Files that live in memory

A **tmpfs mount** is a folder whose files are kept in the kernel's memory, in the page cache, and nowhere else. They never reach the container's writable layer, a volume or a disk, unless the kernel swaps them out (see [memory, OOM and swap](#memory-oom-and-swap)). The docs (from the docs): "As opposed to volumes and bind mounts, a tmpfs mount is temporary, and only persisted in the host memory. When the container stops, the tmpfs mount is removed, and files written there won't be persisted." tmpfs is a Linux filesystem, so these mounts exist only for Linux containers.

Start a container with one:

```console runnable
$ docker run -d --name tm1 --tmpfs /scratch alpine:3.22 sleep 1d
f736b6a3f0c7d3d12ee6c5d3aca3b62739fd63a0a825aad0d44306d865636556
```

`--tmpfs /scratch` asks for an empty tmpfs at `/scratch`, with no options. The container sees it in `/proc/mounts`, the kernel's list of its mounts:

```console runnable
$ docker exec tm1 grep -E " /scratch | /dev/shm " /proc/mounts
shm /dev/shm tmpfs rw,nosuid,nodev,noexec,relatime,size=65536k 0 0
tmpfs /scratch tmpfs rw,nosuid,nodev,noexec,relatime 0 0
```

Each line has six fields: the source (`tmpfs`; a tmpfs has no device, so this is only a label), the mount point, the filesystem type, the mount options, and two zeros that only matter to `fstab` (dump and fsck order). Read the options of `/scratch`:

- `rw`: files can be written.
- `nosuid`, `nodev`, `noexec`: added by Docker, not asked for. Programs on this mount cannot run, device files on it do not work, and setuid bits on it are ignored. [Options, one by one](#options-one-by-one) shows each.
- `relatime`: the kernel's default for access times.
- No `size=`: the kernel's default size applies.

The first line is not yours: every container gets a tmpfs at `/dev/shm` for shared memory, 64 MB by default (`size=65536k`), with the same three options. It is covered at the end.

`df` shows the sizes:

```console runnable
$ docker exec tm1 df -h /scratch /dev/shm
Filesystem                Size      Used Available Use% Mounted on
tmpfs                   986.3M         0    986.3M   0% /scratch
shm                      64.0M         0     64.0M   0% /dev/shm
```

`986.3M` is half of the VM's 1972 MB. That is the kernel's default for a tmpfs without `size=`, and the docs say so for `--mount` (from the docs): "If unset, the default maximum size of a tmpfs volume is 50% of the host's total RAM." Nothing is used yet (`Used 0`): a tmpfs takes memory only for the files in it, and its size is a ceiling, not a reservation.

```console runnable
$ docker exec tm1 stat -c "%a %U:%G %n" /scratch /tmp
1777 root:root /scratch
1777 root:root /tmp
```

The mount's top folder has mode `1777` and belongs to root, the same as `/tmp`: everyone can create files, and the sticky bit (the `1`) stops users from deleting each other's. `1777` is the kernel's default for a new tmpfs. The next section shows it does not always stay that way.

Where does Docker record the mount?

```console runnable
$ docker inspect -f "{{json .HostConfig.Tmpfs}} {{json .HostConfig.Mounts}} {{json .Mounts}}" tm1
{"/scratch":""} null []
```

`--tmpfs` is stored in `HostConfig.Tmpfs`, a map from path to its option string (empty here). It is not in `HostConfig.Mounts`, where `--mount` goes, and not in `.Mounts`, the list most people look at. The docs' own example gets this wrong. They run nginx with `--tmpfs /app` and show `{"/app":""}` as the output of `docker inspect tmptest --format '{{ json .Mounts }}'`. Here is the real output of both of the docs' examples:

```console runnable
$ docker run -d -it --name tmptest --mount type=tmpfs,destination=/app nginx:latest
ad073dff67a0955c6ff6980cb3d52abe96f1bbb00d7ef7b9164921db0fd3f988
$ docker inspect tmptest --format "{{ json .Mounts }}"
[{"Type":"tmpfs","Source":"","Destination":"/app","Mode":"","RW":true,"Propagation":""}]
$ docker rm -f tmptest
tmptest
$ docker run -d -it --name tmptest --tmpfs /app nginx:latest
c78deb46b69f370f75a095ccd07b32ae94829552d779054bf6463b3f6ee6e374
$ docker inspect tmptest --format "{{ json .Mounts }}"
[]
$ docker inspect tmptest --format "{{ json .HostConfig.Tmpfs }}"
{"/app":""}
$ docker exec tmptest grep " /app " /proc/mounts
tmpfs /app tmpfs rw,nosuid,nodev,noexec,relatime 0 0
$ docker rm -f tmptest
tmptest
```

With `--mount`, `.Mounts` lists the tmpfs (`"Source":""` because a tmpfs has none, `"RW":true`). With `--tmpfs`, `.Mounts` is `[]`; the `{"/app":""}` the docs show comes from `.HostConfig.Tmpfs`. Both containers have the same tmpfs at `/app`. To check a container for tmpfs mounts, look at both fields, or at `/proc/mounts` inside it.

## How long the files last

Write one file to the tmpfs and one to the writable layer:

```console runnable
$ docker exec tm1 sh -c "echo hi > /scratch/f; echo layer > /root/g; ls /scratch /root"
/root:
g

/scratch:
f
$ docker restart tm1 >/dev/null; docker exec tm1 sh -c "ls -A /scratch | wc -l; cat /root/g"
0
layer
```

After `docker restart`, `/scratch` has `0` entries and `/root/g` is still there. A stop unmounts the tmpfs, which frees its memory and its files; the next start mounts a new, empty one. A stop and a start do the same:

```console runnable
$ docker exec tm1 sh -c "echo again > /scratch/f"; docker stop tm1 >/dev/null; docker start tm1 >/dev/null; docker exec tm1 ls -A /scratch | wc -l
0
```

So tmpfs has the shortest life of all mounts: a volume survives the container, the writable layer survives a restart, and a tmpfs survives neither. A crash, a restart policy bringing a container back, or a daemon restart that stops the containers all empty it. Keep there only what the application can rebuild or does not want kept: session files, secrets fetched at start, scratch space, caches.

```quiz
id: tmpfs-lifetime
question: Which event does NOT delete the files in a container's tmpfs mount?
options:
  - "`docker restart`"
  - "`docker stop` followed by `docker start`"
  - "The restart policy bringing the container back after its process crashed"
  - text: "`docker exec` into the container"
    correct: true
explain: "Every stop unmounts the tmpfs and every start mounts a new, empty one. An exec starts a process inside the running container and changes no mounts."
```

## The mode after a restart

The docs warn (from the docs): "Setting permissions on tmpfs may cause them to reset after container restart. In some cases setting the uid/gid can serve as a workaround." Here is what happens, starting with no `chmod` at all:

```console runnable
$ docker run -d --name m1 --tmpfs /scratch alpine:3.22 sleep 1d >/dev/null; docker exec m1 stat -c "%a %n" /scratch; docker restart m1 >/dev/null; docker exec m1 stat -c "%a %n" /scratch
1777 /scratch
755 /scratch
```

`1777` on the first start, `755` after the restart, and nobody changed it. `docker diff` shows why:

```console runnable
$ docker diff m1
A /scratch
```

`A /scratch`: the image has no `/scratch`, so on the first start the runtime (runc) created the mount point in the writable layer, with mode `755`, and mounted the tmpfs on it. The tmpfs got the kernel's default, `1777`. On every later start, `/scratch` already exists underneath, and when the options have no `mode=`, runc gives the new tmpfs the mode of the directory it covers: `755`. The same thing undoes a `chmod` made inside the container, because the `chmod` changed the tmpfs, which is thrown away, and not the directory underneath:

```console runnable
$ docker exec tm1 sh -c "chmod 700 /scratch; stat -c %a /scratch"; docker restart tm1 >/dev/null; docker exec tm1 stat -c %a /scratch
700
755
```

An explicit `mode=` is kept on every start:

```console runnable
$ docker run -d --name m2 --tmpfs /scratch:mode=1777 alpine:3.22 sleep 1d >/dev/null; docker exec m2 stat -c "%a %n" /scratch; docker restart m2 >/dev/null; docker exec m2 stat -c "%a %n" /scratch
1777 /scratch
1777 /scratch
```

The docs' uid/gid workaround only fixes the owner. `uid=` and `gid=` survive the restart, the mode still drops to `755`:

```console runnable
$ docker run -d --name m3 --tmpfs /scratch:uid=1000,gid=1000 alpine:3.22 sleep 1d >/dev/null; docker exec m3 stat -c "%a %u:%g %n" /scratch; docker restart m3 >/dev/null; docker exec m3 stat -c "%a %u:%g %n" /scratch
1777 1000:1000 /scratch
755 1000:1000 /scratch
```

For a user 1000 that writes there, `755` with owner 1000 still works. For several users sharing the folder, it does not: only `mode=1777` (or another explicit mode) keeps it world-writable.

`mode=` also wins over a directory that exists in the image. Alpine's `/tmp` is `1777`, and the tmpfs gets what was asked:

```console runnable
$ docker run --rm --tmpfs /tmp:mode=700 alpine:3.22 stat -c "%a %n" /tmp
700 /tmp
```

And without `mode=`, a directory made in the image passes on its mode, but not its owner or its files. This image makes `/data` with mode `700`, owner 1000 and one file:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN mkdir -m 700 /data && echo baked > /data/baked.txt && chown 1000:1000 /data
VOLUME /vol
$ docker build -q -t tmlab . >/dev/null; docker run --rm --tmpfs /data tmlab sh -c "stat -c \"%a %u:%g %n\" /data; ls -A /data | wc -l"
700 0:0 /data
0
```

The tmpfs root is `700` from the image's directory, owned by `0:0`, and empty. The rule: **always pass `mode=`** (and `uid=`/`gid=` for a non-root user) when the permissions of a tmpfs matter.

```quiz
id: tmpfs-mode-restart
question: "A container started with `--tmpfs /cache` shows mode `1777` on `/cache` the first time and `755` after `docker restart`, and its non-root process can no longer write there. The image has no `/cache`. What fixes it?"
options:
  - "`chmod 1777 /cache` in the container after it starts"
  - text: "`--tmpfs /cache:mode=1777`, so every new tmpfs gets that mode"
    correct: true
  - "`--tmpfs /cache:uid=0`"
  - "`docker restart` a second time"
explain: "The first start created `/cache` in the writable layer with `755`. Later starts copy that mode onto the new tmpfs unless the options name one. A chmod inside only changes the current tmpfs, which the next stop throws away."
```

## What sits under the mount

A tmpfs covers the directory it is mounted on, and tools that work on the container's filesystem from outside see that directory, not the tmpfs. Copy a file into `/scratch` while `tm1` is stopped:

```console runnable
$ docker stop tm1 >/dev/null; echo from-cp > ~/cp.txt; docker cp ~/cp.txt tm1:/scratch/cp.txt; docker start tm1 >/dev/null; docker exec tm1 ls -A /scratch | wc -l
0
```

The copy worked, and after the start `/scratch` is empty: `docker cp` into a stopped container writes to the writable layer, and the new tmpfs covers it. `docker diff` lists it:

```console runnable
$ docker diff tm1
A /scratch
A /scratch/cp.txt
C /root
A /root/g
```

`A /scratch/cp.txt` is in the layer, under the mount. Now read it back while the container runs, and try a file written through the tmpfs:

```console runnable
$ docker cp tm1:/scratch/cp.txt - | tar -xO
from-cp
$ docker exec tm1 sh -c "echo live > /scratch/live.txt"; docker cp tm1:/scratch/live.txt - | tar -xO
Error response from daemon: Could not find the file /scratch/live.txt in container tm1
tar: short read
```

`docker cp` returned `from-cp`, the hidden file no process in the container can see, and cannot find `live.txt`, which is in the tmpfs. `docker cp` mounts the container's filesystem with its volumes and bind mounts, but not its tmpfs mounts. (`tar: short read` is `tar` getting no archive on its standard input.)

`docker commit` and `docker export` also leave tmpfs files out:

```console runnable
$ docker run -d --name c1 --tmpfs /scratch alpine:3.22 sleep 1d >/dev/null; docker exec c1 sh -c "echo secret > /scratch/token; echo kept > /root/note"; docker commit c1 tmlab:snap >/dev/null; docker run --rm tmlab:snap sh -c "ls -A /scratch | wc -l; cat /root/note"
0
kept
```

The committed image has `/root/note` and an empty `/scratch`. `docker export` shows the same for a container like `c1` (captured with the same two files):

```console runnable
$ docker export c1 | tar -t | grep -E "^(scratch|root)/"
root/
root/note
scratch/
```

`scratch/` is in the tar as an empty directory (the mount point in the layer), with no `token`. This is the point of a tmpfs for secrets: nothing written there ends up in an image, an export, a `docker cp` or the layer on disk.

```quiz
id: tmpfs-cp
question: "A running container writes `report.txt` to `/scratch`, a tmpfs. What does `docker cp app:/scratch/report.txt .` do?"
options:
  - Copies the file from the tmpfs
  - text: "Fails with `Could not find the file /scratch/report.txt`, because `docker cp` reads the directory under the tmpfs"
    correct: true
  - Copies an empty file
  - Stops the container to copy it
explain: "`docker cp` sees the container's layers, volumes and bind mounts, not its tmpfs mounts. `docker exec app cat /scratch/report.txt > report.txt` reads it through the container."
```

## Mounting over existing data

A tmpfs mounted on a directory that has files hides them, and starts empty. The docs compare it to a USB drive mounted on `/mnt`, and add (from the docs): "With containers, there's no straightforward way of removing a mount to reveal the obscured files again. Your best option is to recreate the container without the mount."

```console runnable
$ docker run --rm nginx:alpine ls /usr/share/nginx/html
50x.html
index.html
$ docker run -d --name tm2 -p 8090:80 --tmpfs /usr/share/nginx/html nginx:alpine >/dev/null; sleep 1; docker exec tm2 ls -A /usr/share/nginx/html | wc -l; curl -s -o /dev/null -w "%{http_code}\n" localhost:8090/
0
403
```

The image has `50x.html` and `index.html`. With a tmpfs on the folder, it has `0` files, and nginx answers `403` because there is no index to serve. Over a folder the program needs to start, the container fails:

```console runnable
$ docker rm -f -v tm2 >/dev/null; docker run --rm --tmpfs /etc/nginx nginx:alpine 2>&1 | tail -n 2
2026/09/30 14:00:22 [emerg] 1#1: open() "/etc/nginx/nginx.conf" failed (2: No such file or directory)
nginx: [emerg] open() "/etc/nginx/nginx.conf" failed (2: No such file or directory)
```

And over a folder of optional configuration, it starts and serves nothing. nginx loads its servers from `/etc/nginx/conf.d`; with that folder empty, nothing listens on port 80 and `curl` gets no connection (`000`):

```console runnable
$ docker run -d --name ng -p 8092:80 --tmpfs /etc/nginx/conf.d nginx:alpine >/dev/null; sleep 2; curl -s -o /dev/null -w "%{http_code}\n" localhost:8092/; docker exec ng ls -A /etc/nginx/conf.d | wc -l
000
0
```

A tmpfs also takes the place of a volume the image declares. This image has `VOLUME /vol`:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
VOLUME /vol
$ docker volume ls -q | wc -l; docker run -d --name v0 tmvol sleep 1d >/dev/null; docker volume ls -q | wc -l
0
1
$ docker run -d --name v1 --tmpfs /vol tmvol sleep 1d >/dev/null; docker volume ls -q | wc -l; docker exec v1 grep " /vol " /proc/mounts; docker inspect -f "{{json .Mounts}}" v1
1
tmpfs /vol tmpfs rw,nosuid,nodev,noexec,relatime 0 0
[]
$ docker rm -f -v v0 v1 >/dev/null; docker volume ls -q | wc -l
0
```

`v0` got an anonymous volume at `/vol` (the count went from 0 to 1). `v1`, with `--tmpfs /vol`, got a tmpfs there and no volume: the count stayed at 1, and `.Mounts` is `[]`. Removing both with `-v` leaves no volume. A tmpfs is a way to run an image that declares a `VOLUME` without leaving volumes behind.

## The two syntaxes

The docs (from the docs): "In general, `--mount` is preferred. The main difference is that the `--mount` flag is more explicit. On the other hand, `--tmpfs` is less verbose and gives you more flexibility as it lets you set more mount options." The same 16 MB tmpfs with mode `750`, both ways, with an owner added to the first:

```console runnable
$ docker run --rm --tmpfs /x:size=16m,mode=750,uid=1000,gid=1000 alpine:3.22 sh -c "grep \" /x \" /proc/mounts; stat -c \"%a %u:%g\" /x"
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=16384k,mode=750,uid=1000,gid=1000 0 0
750 1000:1000
$ docker run --rm --mount type=tmpfs,dst=/x,tmpfs-size=16m,tmpfs-mode=750 alpine:3.22 sh -c "grep \" /x \" /proc/mounts; stat -c \"%a %u:%g\" /x"
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=16384k,mode=750 0 0
750 0:0
```

`--tmpfs PATH:OPTIONS` passes a comma-separated list of options that end up in the kernel's mount call, so `size=16m`, `mode=750`, `uid=1000` and `gid=1000` all show in the mount line. `--mount type=tmpfs` has exactly three keys for a tmpfs: the path (`destination`, `dst` or `target`), `tmpfs-size` and `tmpfs-mode`. There is no owner key, so the second mount belongs to `0:0`, and asking for one fails in the CLI:

```console runnable
$ docker run --rm --mount type=tmpfs,dst=/x,uid=1000 alpine:3.22 true
invalid argument "type=tmpfs,dst=/x,uid=1000" for "--mount" flag: unknown option 'uid' in 'uid=1000'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

The docs describe `tmpfs-size` as the "Size of the tmpfs mount in bytes" (from the docs), and it accepts units as well: `16m`, `16777216` and even `1.5m` work. `tmpfs-mode` is octal, with or without a leading `0`:

```console runnable
$ docker run --rm --mount type=tmpfs,dst=/x,tmpfs-size=16777216 alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=16384k 0 0
$ docker run --rm --mount type=tmpfs,dst=/x,tmpfs-size=1.5m,tmpfs-mode=0750 alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=1536k,mode=750 0 0
```

`docker inspect` stores `--mount` in `HostConfig.Mounts`, with the size in bytes and the mode as a plain number:

```console runnable
$ docker run -d --name i1 --mount type=tmpfs,dst=/x,tmpfs-size=16m,tmpfs-mode=750 alpine:3.22 sleep 1d >/dev/null; docker inspect -f "{{json .HostConfig.Mounts}}" i1; docker rm -f -v i1 >/dev/null
[{"Type":"tmpfs","Target":"/x","TmpfsOptions":{"SizeBytes":16777216,"Mode":488}}]
```

`"Mode":488` is `0750` written in decimal (7×64 + 5×8 = 488). JSON has no octal numbers, so the API and anything that reads it use the decimal value.

The docs' two examples:

```console runnable
$ docker run --rm --tmpfs /data:noexec,size=1024,mode=1777 alpine:3.22 grep " /data " /proc/mounts
tmpfs /data tmpfs rw,nosuid,nodev,noexec,relatime,size=4k 0 0
$ docker rm -f -v api2 api3 >/dev/null 2>&1; docker run --rm --mount type=tmpfs,dst=/x,tmpfs-mode=1770,tmpfs-size=21474836480 alpine:3.22 sh -c "grep \" /x \" /proc/mounts; df -h /x"
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=20971520k,mode=1770 0 0
Filesystem                Size      Used Available Use% Mounted on
tmpfs                    20.0G         0     20.0G   0% /x
```

(The first part of the second command only removes two containers left by the API test further down.) `size=1024` asks for 1024 bytes and gets `size=4k`: the kernel rounds up to whole memory pages of 4 KiB. `mode=1777` is missing from the line because the kernel prints `mode=` only when it differs from `1777`. The second example asks for 20 GiB on a VM with 2 GB of RAM, and `df` reports `20.0G` without complaint: the size is only a limit. Filling it would run the VM out of memory long before 20 GiB.

Both flags accept `ro` (with `--mount`, the key is `readonly`):

```console runnable
$ docker run --rm --mount type=tmpfs,dst=/x,tmpfs-mode=1777,readonly alpine:3.22 sh -c "grep \" /x \" /proc/mounts; touch /x/f"
touch: /x/f: Read-only file system
tmpfs /x tmpfs ro,nosuid,nodev,noexec,relatime 0 0
$ docker run --rm --tmpfs /x:ro alpine:3.22 sh -c "grep \" /x \" /proc/mounts; touch /x/f"
touch: /x/f: Read-only file system
tmpfs /x tmpfs ro,nosuid,nodev,noexec,relatime 0 0
```

(The `touch` error comes first because it goes to standard error, which is not buffered.) A read-only tmpfs is always empty, so it is only useful to hide a directory.

### Errors, and who reports them

```console runnable
$ docker run --rm --tmpfs x alpine:3.22 true
docker: Error response from daemon: invalid mount path: 'x' mount path must be absolute

Run 'docker run --help' for more information
$ docker run --rm --mount type=tmpfs,dst=/x,tmpfs-mode=abc alpine:3.22 true
invalid argument "type=tmpfs,dst=/x,tmpfs-mode=abc" for "--mount" flag: invalid value for tmpfs-mode: abc

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
$ docker run --rm --mount type=tmpfs,src=foo,dst=/x alpine:3.22 true
docker: Error response from daemon: invalid mount config for type "tmpfs": field Source must not be specified

Run 'docker run --help' for more information
$ docker run --rm --tmpfs /x:colour=blue alpine:3.22 true 2>&1 | head -n 1 | cut -c1-80; docker run --rm --tmpfs /x:colour=blue alpine:3.22 true 2>&1 | grep -oE "data=.*"
docker: Error response from daemon: invalid tmpfs option "colour"
$ docker run --rm --tmpfs /x:size=abc alpine:3.22 true
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error mounting "tmpfs" to rootfs at "/x": mount src=tmpfs, dst=/x, dstFd=/proc/thread-self/fd/11, flags=MS_NOSUID|MS_NODEV|MS_NOEXEC, data=size=abc: invalid argument

Run 'docker run --help' for more information
```

- A relative path is refused by the daemon (`mount path must be absolute`).
- A bad `tmpfs-mode` is refused by the CLI before anything is sent (`invalid value for tmpfs-mode`), like the unknown `uid` key above.
- A `src=` is refused by the daemon: a tmpfs has no source.
- An option name the daemon does not know (`colour`) is refused with `invalid tmpfs option`. The second command found no `data=` in that error, because the daemon stopped before any mount was tried.
- A known option with a bad value (`size=abc`) passes the daemon and fails when runc makes the mount. The error shows the whole mount call: the flags `MS_NOSUID|MS_NODEV|MS_NOEXEC` (Docker's three defaults) and the data `size=abc`, which the kernel refused with `invalid argument`.

### Two mounts at one path

```console runnable
$ docker run --rm --tmpfs /x:size=1m --tmpfs /x:size=2m alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=2048k 0 0
$ docker run --rm --tmpfs /x:size=1m --mount type=tmpfs,dst=/x,tmpfs-size=2m alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=1024k 0 0
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=2048k 0 0
$ docker create --name d1 --tmpfs /x:size=1m --mount type=tmpfs,dst=/x,tmpfs-size=2m alpine:3.22 >/dev/null; docker inspect -f "{{json .HostConfig.Tmpfs}} {{json .HostConfig.Mounts}}" d1; docker rm d1 >/dev/null
{"/x":"size=1m"} [{"Type":"tmpfs","Target":"/x","TmpfsOptions":{"SizeBytes":2097152}}]
```

Two `--tmpfs` at the same path: the map keeps the last one, one mount of 2 MB. One `--tmpfs` and one `--mount` at the same path: no error, and the container gets **two tmpfs mounts stacked** at `/x`, the 2 MB one on top, because Docker keeps them in two different fields and never compares them. Against a volume, the daemon does compare:

```console runnable
$ docker run --rm -v lab-data:/x --tmpfs /x alpine:3.22 true; docker volume ls -q --filter name=lab-data
docker: Error response from daemon: Duplicate mount point: /x

Run 'docker run --help' for more information
$ docker run --rm -v lab-data:/x --mount type=tmpfs,dst=/x alpine:3.22 true; docker volume ls --format "{{.Name}} {{.Driver}}"
docker: Error response from daemon: Duplicate mount point: /x

Run 'docker run --help' for more information
lab-data local
$ docker volume rm lab-data
lab-data
```

Both are refused with `Duplicate mount point: /x`. With `--tmpfs`, no volume was made. With `--mount`, the named volume `lab-data` was created before the check failed and stays behind.

```command
id: tmpfs-cmd
question: Run `alpine:3.22` in the background as `worker`, running `sleep 1d`, with a 64 MB tmpfs at `/cache` using the `--tmpfs` flag.
accept:
  - docker run -d --name worker --tmpfs /cache:size=64m alpine:3.22 sleep 1d
  - docker run -d --tmpfs /cache:size=64m --name worker alpine:3.22 sleep 1d
  - docker run -d --name worker --tmpfs /cache:rw,size=64m alpine:3.22 sleep 1d
pattern: '^docker (container )?run (-d --name worker --tmpfs /cache:(rw,)?size=64m|-d --tmpfs /cache:(rw,)?size=64m --name worker|--name worker -d --tmpfs /cache:(rw,)?size=64m) alpine:3\.22 sleep 1d$'
```

```command
id: tmpfs-mount-cmd
question: The same `worker` container, with its 64 MB tmpfs at `/cache` made with the `--mount` flag instead.
accept:
  - docker run -d --name worker --mount type=tmpfs,dst=/cache,tmpfs-size=64m alpine:3.22 sleep 1d
  - docker run -d --name worker --mount type=tmpfs,destination=/cache,tmpfs-size=64m alpine:3.22 sleep 1d
  - docker run -d --name worker --mount type=tmpfs,target=/cache,tmpfs-size=67108864 alpine:3.22 sleep 1d
pattern: '^docker (container )?run -d --name worker --mount type=tmpfs,(dst|destination|target)=/cache,tmpfs-size=(64m|67108864) alpine:3\.22 sleep 1d$'
```

## Options, one by one

The docs' table for `--tmpfs` lists `suid`, `rw` and `async` as "(default behavior)". That is the kernel's default. Docker adds `nosuid`, `nodev` and `noexec` to every tmpfs it makes, as every mount line above shows, and an option you pass replaces its opposite:

```console runnable
$ docker run --rm --tmpfs /x:rw,exec,suid,dev,sync,dirsync alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,sync,dirsync,relatime 0 0
```

`exec`, `suid` and `dev` removed Docker's three defaults, and `sync` and `dirsync` were added (every write, and every change to a folder, goes through before the call returns; on a tmpfs there is no disk behind, so they change little).

### exec and noexec

```console runnable
$ docker run --rm --tmpfs /work alpine:3.22 sh -c "printf \"#!/bin/sh\necho ran\n\" > /work/x.sh; chmod +x /work/x.sh; /work/x.sh; echo exit=\$?"
sh: /work/x.sh: Permission denied
exit=126
$ docker run --rm --tmpfs /work:exec alpine:3.22 sh -c "grep \" /work \" /proc/mounts; printf \"#!/bin/sh\necho ran\n\" > /work/x.sh; chmod +x /work/x.sh; /work/x.sh"
tmpfs /work tmpfs rw,nosuid,nodev,relatime 0 0
ran
```

Under `noexec`, running the script fails with `Permission denied` and exit code `126` (found but not runnable), even with its execute bit set. With `exec`, it runs. The same holds for a binary. Here busybox is copied into the tmpfs as `bb`:

```console runnable
$ docker run --rm --tmpfs /work alpine:3.22 sh -c "cp /bin/busybox /work/bb; /work/bb echo from-tmpfs"
sh: /work/bb: Permission denied
$ docker run --rm --tmpfs /work:exec alpine:3.22 sh -c "cp /bin/busybox /work/bb; /work/bb echo from-tmpfs"
bb: applet not found
```

Without `exec`: `Permission denied`. With it, the binary runs. `bb: applet not found` is busybox itself answering, because busybox picks its command from the name it was started as, and it has no `bb` command.

`noexec` only stops the kernel from starting files on the mount. A program that reads a file and runs it itself is not stopped:

```console runnable
$ docker run --rm --tmpfs /work alpine:3.22 sh -c "printf \"#!/bin/sh\necho ran\n\" > /work/x.sh; sh /work/x.sh"
ran
```

`sh /work/x.sh` runs `/bin/sh`, which is not on the tmpfs, and the shell reads the script as data. So `noexec` is a guard against mistakes and against dropped binaries, not a wall against scripts.

`--mount` has no key for `exec`: the CLI knows only the three keys above.

```console runnable
$ docker run --rm --mount type=tmpfs,dst=/x,tmpfs-options=exec alpine:3.22 true
invalid argument "type=tmpfs,dst=/x,tmpfs-options=exec" for "--mount" flag: unknown option 'tmpfs-options' in 'tmpfs-options=exec'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

The Engine API has one: `TmpfsOptions.Options`, a list of options, each a list of one or two strings (a flag, or a key and a value). Create a container with it directly on the socket:

```console runnable
$ cat body.json
{"Image":"alpine:3.22","Cmd":["grep"," /x ","/proc/mounts"],
 "HostConfig":{"Mounts":[{"Type":"tmpfs","Target":"/x",
   "TmpfsOptions":{"SizeBytes":8388608,"Mode":448,"Options":[["exec"]]}}]}}
$ curl -s --unix-socket /var/run/docker.sock -H "Content-Type: application/json" -d @body.json "http://localhost/containers/create?name=api1"; echo; docker start -a api1
{"Id":"8a2a0914a3759737ebd2974a7109953dc7384017264cd2a9f518bcc898ba7695","Warnings":[]}

tmpfs /x tmpfs rw,nosuid,nodev,relatime,size=8192k,mode=700 0 0
$ docker inspect -f "{{json .HostConfig.Mounts}}" api1
[{"Type":"tmpfs","Target":"/x","TmpfsOptions":{"SizeBytes":8388608,"Mode":448,"Options":[["exec"]]}}]
```

`"Mode":448` is `0700` in decimal, and `[["exec"]]` removed `noexec` from the mount line. The daemon accepts only a short list of options there:

```console runnable
$ docker rm -f -v api1 >/dev/null; sed -i "s/\[\[\"exec\"\]\]/[[\"uid\",\"1000\"]]/" body.json; grep -o "Options.*" body.json; curl -s --unix-socket /var/run/docker.sock -H "Content-Type: application/json" -d @body.json "http://localhost/containers/create?name=api2"
Options":{"SizeBytes":8388608,"Mode":448,"Options":[["uid","1000"]]}}]}}
{"message":"invalid mount config for type \"tmpfs\": invalid option: uid"}
$ cat opts.txt | sed -E "s/[0-9a-f]{64}/<id>/"
noexec: {"Id":"<id>","Warnings":[]}
suid: {"message":"invalid mount config for type \"tmpfs\": invalid option: suid"}
nosuid: {"message":"invalid mount config for type \"tmpfs\": invalid option: nosuid"}
dev: {"message":"invalid mount config for type \"tmpfs\": invalid option: dev"}
nodev: {"message":"invalid mount config for type \"tmpfs\": invalid option: nodev"}
noatime: {"message":"invalid mount config for type \"tmpfs\": invalid option: noatime"}
ro: {"message":"invalid mount config for type \"tmpfs\": invalid option: ro"}
huge: {"message":"invalid mount config for type \"tmpfs\": invalid option: huge"}
```

The last command printed the results of a loop that sent one option at a time:

```bash runnable
for o in noexec suid nosuid dev nodev noatime ro huge; do
  printf '{"Image":"alpine:3.22","HostConfig":{"Mounts":[{"Type":"tmpfs","Target":"/x","TmpfsOptions":{"Options":[["%s"]]}}]}}' "$o" > o.json
  echo "$o: $(curl -s --unix-socket /var/run/docker.sock -H 'Content-Type: application/json' -d @o.json 'http://localhost/containers/create' | cut -c1-90)"
done > opts.txt
```

`exec` and `noexec` are the only two it accepts; `uid`, `suid`, `nosuid`, `dev`, `nodev`, `noatime`, `ro` and `huge` are all refused. Compose's `type: tmpfs` entries have no field for it (see [Compose](#compose)), and `docker service create --mount` has the same three keys as `docker run --mount`. Only `--tmpfs`, and Compose's `tmpfs:` key, which is the same thing, can pass the other options.

### nodev

```console runnable
$ docker run --rm --tmpfs /d alpine:3.22 sh -c "mknod /d/null c 1 3 && ls -l /d/null && echo x > /d/null"
crw-r--r--    1 root     root        1,   3 Sep 30 14:03 /d/null
sh: can't create /d/null: Permission denied
$ docker run --rm --tmpfs /d:dev alpine:3.22 sh -c "mknod /d/null c 1 3 && echo x > /d/null && echo write-ok"
write-ok
```

`mknod /d/null c 1 3` creates a character device with the numbers of `/dev/null` (major 1, minor 3). Root in a container may do this (it has `CAP_MKNOD`), and `ls -l` shows the device. Under `nodev`, opening it fails with `Permission denied`: "Device files can be created but are not functional", as the docs put it (from the docs). With `dev`, the write goes to the null device. Leave `nodev` on unless a program really must create device nodes.

`nosuid` works the same way for setuid and setgid bits: a setuid program on the mount runs with the rights of whoever starts it, not of its owner.

### size, nr_inodes and nr_blocks

```console runnable
$ docker run --rm --tmpfs /x:size=8m alpine:3.22 sh -c "dd if=/dev/zero of=/x/big bs=1M count=20 2>&1 | tail -n 2; df -h /x"
8+0 records out
8388608 bytes (8.0MB) copied, 0.005116 seconds, 1.5GB/s
Filesystem                Size      Used Available Use% Mounted on
tmpfs                     8.0M      8.0M         0 100% /x
```

`dd` asked for 20 blocks of 1 MiB and wrote 8 (`8+0 records out`, 8388608 bytes) before the mount was full. The last two lines of its output are shown; the line before them was the `No space left on device` error. `df` shows the mount at `100%`. A full tmpfs behaves like a full disk.

```console runnable
$ docker run --rm --tmpfs /x:size=10%,nr_inodes=400k,noatime alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,nosuid,nodev,noexec,noatime,size=201992k,nr_inodes=409600 0 0
$ docker run --rm --tmpfs /x:nr_blocks=1024 alpine:3.22 grep " /x " /proc/mounts
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,size=4096k 0 0
```

- `size=10%` is a share of RAM: 10% of 2019912 KiB, rounded up to whole pages, is `size=201992k`.
- `nr_inodes=400k` limits the number of files and folders; `k` means ×1024, so the kernel shows `409600`.
- `noatime` stops access-time updates.
- `nr_blocks=1024` is another way to write the size: 1024 pages of 4 KiB, shown as `size=4096k`.

A tmpfs can run out of inodes before it runs out of space:

```console runnable
$ docker run --rm --tmpfs /x:nr_inodes=5 alpine:3.22 sh -c "grep \" /x \" /proc/mounts; for i in 1 2 3 4 5 6; do touch /x/f\$i || break; done; ls /x; df -i /x"
tmpfs /x tmpfs rw,nosuid,nodev,noexec,relatime,nr_inodes=5 0 0
touch: /x/f5: No space left on device
f1
f2
f3
f4
Filesystem              Inodes      Used Available Use% Mounted on
tmpfs                        5         5         0 100% /x
```

With 5 inodes, the fifth file fails with `No space left on device` although nothing is stored: the mount's root folder takes one inode, and four files take the rest. `df -i` shows `5` used out of `5`. The same error for two different causes: check `df -h` and `df -i`.

```quiz
id: tmpfs-noexec
question: A container downloads a helper binary to `/work`, a tmpfs mount made with `--tmpfs /work`, and gets `Permission denied` when running it, even after `chmod +x`. What fixes it?
options:
  - "`--mount type=tmpfs,dst=/work,tmpfs-mode=755`"
  - text: "`--tmpfs /work:exec`, because Docker mounts every tmpfs with `noexec` unless told otherwise"
    correct: true
  - "`--tmpfs /work:rw`"
  - "Running the container with `--privileged`"
explain: "`/proc/mounts` shows `noexec` on the mount. The mode only sets the permission bits; `exec` removes the mount flag. `--mount` has no key for it."
```

## Memory, OOM and swap

The docs (from the docs): "Because tmpfs stores data in memory, that usage counts against the container's memory cgroup limit (`--memory` / Compose `mem_limit`). Setting a large `tmpfs-size` (or host-mounted tmpfs) does not give the container extra RAM outside that limit — filling the mount can still OOM the container."

A memory limit does not change the default size, which is still half of the VM's RAM:

```console runnable
$ docker run --rm --memory 64m --tmpfs /x alpine:3.22 df -h /x
Filesystem                Size      Used Available Use% Mounted on
tmpfs                   986.3M         0    986.3M   0% /x
```

So the size of a tmpfs and the memory limit of its container are two separate ceilings, and the lower one wins. Give a container a 64 MB limit and no swap (`--memory-swap` equal to `--memory`), and a 200 MB tmpfs:

```console runnable
$ docker run -d --name tm5 --memory 64m --memory-swap 64m --tmpfs /x:size=200m alpine:3.22 sleep 1d
4a383c8bb2b43917cfedfdb27a56ebccca4c8e1ec99c051e9fa56ed59c21b2e4
$ docker exec tm5 sh -c "cat /sys/fs/cgroup/memory.max; dd if=/dev/zero of=/x/a bs=1M count=20 2>&1 | tail -n 1; grep -E \"^(anon|file|shmem) \" /sys/fs/cgroup/memory.stat"
67108864
20971520 bytes (20.0MB) copied, 0.013240 seconds, 1.5GB/s
anon 94208
file 20971520
shmem 20971520
```

`memory.max` is the limit, 67108864 bytes (64 MiB), in the container's cgroup. After writing 20 MiB to the tmpfs, the cgroup's `memory.stat` counts them as `file` (page cache), and within that as `shmem`, the part of the page cache that belongs to tmpfs and shared memory. `anon`, the memory the processes themselves use, is only 94208 bytes. `docker stats` counts the same memory:

```console runnable
$ docker stats --no-stream --format "{{.Name}} {{.MemUsage}}" tm5
tm5 20.57MiB / 64MiB
$ docker exec tm5 sh -c "rm /x/a; grep -E \"^shmem \" /sys/fs/cgroup/memory.stat"
shmem 0
```

`20.57MiB / 64MiB`: a container that does nothing but keep files in a tmpfs uses that much memory. Deleting the file frees it at once (`shmem 0`).

Now write more than the limit:

```console runnable
$ docker run -d --name o1 --memory 64m --memory-swap 64m --tmpfs /x:size=200m alpine:3.22 sleep 1d >/dev/null; docker exec o1 sh -c "dd if=/dev/zero of=/x/b bs=1M count=100 2>/dev/null; echo exit=\$?; ls -l /x/b; grep -E \"^shmem \" /sys/fs/cgroup/memory.stat"
exit=137
-rw-rw-rw-    1 root     root      64712704 Sep 30 14:08 /x/b
shmem 64712704
```

The kernel's OOM killer stopped `dd` with SIGKILL (exit code `137`, 128 + 9) when the cgroup reached its limit. The file stays: 64712704 bytes, and the same number in `shmem`. Killing a process frees that process's memory, not files in a tmpfs, and with no swap the kernel cannot move them anywhere.

```console runnable
$ docker inspect -f "{{.State.Status}} OOMKilled={{.State.OOMKilled}}" o1; docker top o1 -o pid,comm
running OOMKilled=true
PID                 COMMAND
8326                sleep
```

The container is still `running`, with `OOMKilled=true`: Docker sets the flag on any OOM kill in the container's cgroup, not only when the main process dies. `sleep` is alive. But the container is now almost useless:

```console runnable
$ docker exec o1 sh -c "rm /x/b; grep -E \"^shmem \" /sys/fs/cgroup/memory.stat"
OCI runtime exec failed: exec failed: unable to start container process: procReady not received (possibly OOM-killed)
```

Starting any new process in the cgroup needs memory it no longer has, so even the `rm` that would fix it cannot start: runc gave up waiting for the new process (`procReady not received (possibly OOM-killed)`). The only way out is to stop or remove the container, which unmounts the tmpfs. The daemon's events show the OOM kill (an excerpt, from the first container `tm5`, which hit its limit the same way; the `exec_create`, `exec_start` and `exec_die` lines are left out):

```console runnable
$ docker events --since 60s --until 0s --filter container=tm5 --format "{{.Action}}" | sort | uniq -c
      1 create
      1 oom
      1 start
```

Set the size of a tmpfs **below** the container's memory limit, with room for the application, so that a full tmpfs gives `No space left on device` (which the application can handle) instead of OOM kills.

### When tmpfs data reaches a disk

The docs warn (from the docs): "tmpfs mounts in Docker map directly to tmpfs in the Linux kernel. As such, the temporary data may be written to a swap file, and thereby persisted to the filesystem." Allow the same container 192 MB of swap (`--memory-swap 256m` is memory plus swap):

```console runnable
$ docker rm -f -v o1 >/dev/null; docker run -d --name o2 --memory 64m --memory-swap 256m --tmpfs /x:size=200m alpine:3.22 sleep 1d >/dev/null; docker exec o2 sh -c "dd if=/dev/zero of=/x/b bs=1M count=100 2>&1 | tail -n 1; cat /sys/fs/cgroup/memory.swap.max /sys/fs/cgroup/memory.current /sys/fs/cgroup/memory.swap.current; grep -E \"^(shmem|shmem_swapped) \" /sys/fs/cgroup/memory.stat"
104857600 bytes (100.0MB) copied, 0.072007 seconds, 1.4GB/s
201326592
66138112
40353792
shmem 64503808
$ docker inspect -f "OOMKilled={{.State.OOMKilled}}" o2; docker rm -f -v o2 >/dev/null
OOMKilled=false
```

The 100 MiB were written, and nothing was killed. The four numbers:

- `memory.swap.max` 201326592: 192 MiB of swap allowed.
- `memory.current` 66138112: about 63 MiB in RAM, at the limit.
- `memory.swap.current` 40353792: about 38.5 MiB of the file moved to swap.
- `shmem` 64503808: the part of the tmpfs still in RAM. 64503808 + 40353792 = 104857600, exactly the 100 MiB written.

(This kernel has no `shmem_swapped` line, so the `grep` printed only `shmem`.) The swapped-out part is on the swap device of the machine that runs the containers. A secret kept in a tmpfs is safe from images, exports and `docker cp`, but not from swap, unless the container runs with `--memory-swap` equal to `--memory` (no swap), or the host has none or encrypts it.

```quiz
id: tmpfs-oom
question: "A container runs with `--memory 64m --memory-swap 64m --tmpfs /x:size=200m`, and a job writes 100 MB to `/x`. What happens?"
options:
  - The write fails with `No space left on device` at 64 MB
  - The data goes to swap and the write succeeds
  - text: "The job is OOM-killed at about 62 MB, the file stays in `/x`, and new `docker exec` processes fail until the container is stopped"
    correct: true
  - Docker refuses to start a container whose tmpfs is larger than its memory limit
explain: "The tmpfs allows 200 MB, but its pages count against the 64 MB cgroup limit. Killing the writer does not free tmpfs files, and without swap nothing can be moved, so the cgroup stays full. A size below the limit gives a clean ENOSPC instead."
```

## Read-only root plus tmpfs

`--read-only` mounts the container's whole root filesystem read-only. Programs, libraries and configuration cannot be changed, not even by root in the container, and nothing written survives a restart. Most programs need a few writable folders, and a tmpfs for each is the usual answer.

```console runnable
$ docker run --rm --read-only alpine:3.22 sh -c "touch /etc/x; touch /tmp/x; touch /dev/shm/x && echo shm-ok; grep -E \" / | /dev/shm \" /proc/mounts"
touch: /etc/x: Read-only file system
touch: /tmp/x: Read-only file system
shm-ok
overlay / overlay ro,relatime,lowerdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/72/fs:/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/21/fs,upperdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/73/fs,workdir=/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/73/work 0 0
shm /dev/shm tmpfs rw,nosuid,nodev,noexec,relatime,size=65536k 0 0
```

The overlay root is mounted `ro`, so `/etc` and `/tmp` refuse writes (`Read-only file system`). `/dev/shm` still works, because it is its own tmpfs. Add one for `/tmp`:

```console runnable
$ docker run --rm --read-only --tmpfs /tmp alpine:3.22 sh -c "touch /tmp/ok && echo tmp-ok; touch /etc/x"
tmp-ok
touch: /etc/x: Read-only file system
```

A real program tells you what it needs. nginx, read-only:

```console runnable
$ docker run -d --name ro-nginx --read-only nginx:alpine >/dev/null; sleep 2; docker logs ro-nginx 2>&1 | tail -n 2; docker inspect -f "{{.State.Status}}" ro-nginx
2026/09/30 14:03:21 [emerg] 1#1: mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
exited
```

nginx exits at start because it cannot create its temporary folders under `/var/cache/nginx`. It also writes its PID file to `/run`. Give it both:

```console runnable
$ docker run -d --name ro-nginx -p 8091:80 --read-only --tmpfs /var/cache/nginx --tmpfs /run nginx:alpine >/dev/null; sleep 2; docker logs ro-nginx 2>&1 | grep -E "read-only|start worker process" | head -n 2; curl -s -o /dev/null -w "%{http_code}\n" localhost:8091/
10-listen-on-ipv6-by-default.sh: info: can not modify /etc/nginx/conf.d/default.conf (read-only file system?)
2026/09/30 14:08:10 [notice] 1#1: start worker processes
200
```

It answers `200`. The first log line is the image's entrypoint script noticing it cannot add IPv6 to `default.conf` and moving on, which is harmless. Inside:

```console runnable
$ docker exec ro-nginx sh -c "grep tmpfs /proc/mounts; ls /var/cache/nginx /run"
tmpfs /dev tmpfs rw,nosuid,size=65536k,mode=755 0 0
shm /dev/shm tmpfs rw,nosuid,nodev,noexec,relatime,size=65536k 0 0
tmpfs /run tmpfs rw,nosuid,nodev,noexec,relatime,mode=755 0 0
tmpfs /var/cache/nginx tmpfs rw,nosuid,nodev,noexec,relatime,mode=755 0 0
tmpfs /proc/interrupts tmpfs rw,nosuid,size=65536k,mode=755 0 0
tmpfs /proc/kcore tmpfs rw,nosuid,size=65536k,mode=755 0 0
tmpfs /proc/keys tmpfs rw,nosuid,size=65536k,mode=755 0 0
tmpfs /proc/scsi tmpfs ro,relatime,size=4k,nr_inodes=1 0 0
tmpfs /proc/timer_list tmpfs rw,nosuid,size=65536k,mode=755 0 0
tmpfs /sys/firmware tmpfs ro,relatime,size=4k,nr_inodes=1 0 0
/run:
nginx.pid

/var/cache/nginx:
client_temp
fastcgi_temp
proxy_temp
scgi_temp
uwsgi_temp
```

The two mounts asked for have `mode=755`, taken from the image's own folders as shown earlier, and nginx has filled them: its PID file in `/run`, its five temporary folders in `/var/cache/nginx`. The other tmpfs lines are Docker's own: `/dev` is a tmpfs, and several `/proc` and `/sys` paths are covered with small empty tmpfs mounts so that the container cannot read the host's information through them (`/proc/scsi` and `/sys/firmware` read-only, 4k, one inode). [[security]] builds on `--read-only`.

## Compose

Compose has both forms. The service key `tmpfs:` is `--tmpfs` (a path with an optional option string). A `volumes:` entry with `type: tmpfs` is `--mount`, with `tmpfs.size` and `tmpfs.mode`:

```console runnable
$ cat compose.yaml
name: tmc
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    read_only: true
    tmpfs:
      - /run
      - /tmp:size=16m,mode=1777
    volumes:
      - type: tmpfs
        target: /cache
        tmpfs:
          size: 8m
          mode: 0750
      - type: tmpfs
        target: /cache2
        tmpfs:
          size: 8388608
          mode: 750
$ docker compose config
name: tmc
services:
  app:
    command:
      - sleep
      - 1d
    image: alpine:3.22
    networks:
      default: null
    read_only: true
    tmpfs:
      - /run
      - /tmp:size=16m,mode=1777
    volumes:
      - type: tmpfs
        target: /cache
        tmpfs:
          size: "8388608"
          mode: 488
      - type: tmpfs
        target: /cache2
        tmpfs:
          size: "8388608"
          mode: 750
networks:
  default:
    name: tmc_default
```

`docker compose config` shows what Compose will send. The `tmpfs:` strings pass through untouched. The sizes became bytes (`"8388608"`). The modes are a trap: `mode: 0750` is read by YAML as an octal number and becomes `488`, but `mode: 750` is the decimal number 750, sent as it is:

```console runnable
$ docker compose up -d 2>&1 | tail -n 1; docker compose exec app sh -c "grep -E \" /(run|tmp|cache|cache2) \" /proc/mounts"
 Container tmc-app-1 Started
tmpfs /cache tmpfs rw,nosuid,nodev,noexec,relatime,size=8192k,mode=750 0 0
tmpfs /cache2 tmpfs rw,nosuid,nodev,noexec,relatime,size=8192k,mode=1356 0 0
tmpfs /run tmpfs rw,nosuid,nodev,noexec,relatime,mode=755 0 0
tmpfs /tmp tmpfs rw,nosuid,nodev,noexec,relatime,size=16384k 0 0
$ docker compose exec app stat -c "%a %n" /cache /cache2
750 /cache
1356 /cache2
```

`/cache2` has mode `1356`, because decimal 750 is octal 1356 (sticky bit, then `356`: the owner cannot read, the group can write and run). Always write a Compose tmpfs mode with a leading `0`. The `tmpfs:` entries show the other rules of this lesson: `/tmp` asked for `mode=1777`, which the kernel does not print, and `/run` got `mode=755` from the image's `/run`. `read_only: true` is `--read-only`.

```console runnable
$ docker inspect -f "{{json .HostConfig.Tmpfs}}" tmc-app-1; docker inspect -f "{{json .HostConfig.Mounts}}" tmc-app-1
{"/run":"","/tmp":"size=16m,mode=1777"}
[{"Type":"tmpfs","Target":"/cache","TmpfsOptions":{"SizeBytes":8388608,"Mode":488}},{"Type":"tmpfs","Target":"/cache2","TmpfsOptions":{"SizeBytes":8388608,"Mode":750}}]
```

The same split as with `docker run`: `tmpfs:` in `HostConfig.Tmpfs`, `type: tmpfs` volumes in `HostConfig.Mounts`. A single path can be a string, and Compose turns it into a list:

```console runnable
$ cat compose.yaml; docker compose config | grep -A1 tmpfs
name: tmc
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    tmpfs: /run
    tmpfs:
      - /run
```

Three mistakes, and where each is caught:

```console runnable
$ cat compose.yaml; docker compose config 2>&1 | sed -n "/volumes:/,/target/p"
name: tmc
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    volumes:
      - type: tmpfs
        source: cache
        target: /cache
    volumes:
      - type: tmpfs
        source: cache
        target: /cache
$ docker compose up -d 2>&1 | tail -n 2
 service:app:1 Error response from daemon: invalid mount config for type "tmpfs": field Source must not be specified
Error response from daemon: invalid mount config for type "tmpfs": field Source must not be specified
```

A `source:` on a tmpfs entry passes `config` and is refused by the daemon at `up`, as with `docker run`.

```console runnable
$ grep -A2 "tmpfs:" compose.yaml; docker compose config 2>&1 | head -n 3
        tmpfs:
          size: 8m
          exec: true
validating /home/learner/lab/tm/compose.yaml: services.app.volumes.0.tmpfs additional properties 'exec' not allowed
```

`exec` is not a field of Compose's `tmpfs:` block (only `size` and `mode` are), and the schema refuses it before anything runs. For an executable tmpfs in Compose, use the `tmpfs:` key: `tmpfs: ["/work:exec,size=64m"]`.

```console runnable
$ cat compose.yaml; docker compose up -d 2>&1 | tail -n 2
name: tmc
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    volumes:
      - /cache
    tmpfs:
      - /cache
services.app.volumes[0]: target /cache already mounted as services.app.tmpfs[0]
```

A volume and a tmpfs at the same path are caught by Compose itself, with the two entries named.

```quiz
id: tmpfs-compose-mode
question: "A Compose file has a `type: tmpfs` volume at `/cache` with `tmpfs: {size: 8m, mode: 750}`. What mode does `/cache` get?"
options:
  - "`750`"
  - "`1777`, the default"
  - text: "`1356`, because 750 is read as a decimal number"
    correct: true
  - Compose refuses the file
explain: "YAML reads `750` as decimal, and 750 in octal is 1356. Write `mode: 0750`, which YAML reads as octal (488 in decimal, 0750 on the mount)."
```

## Sharing and services

The docs (from the docs): "Unlike volumes and bind mounts, you can't share tmpfs mounts between containers." `--volumes-from`, which copies another container's volumes, shows how:

```console runnable
$ docker run -d --name s1 --tmpfs /a alpine:3.22 sleep 1d >/dev/null; docker exec s1 sh -c "echo one > /a/f"; docker run --rm --volumes-from s1 alpine:3.22 sh -c "grep -c \" /a \" /proc/mounts; ls -A /a | wc -l"
0
0
ls: /a: No such file or directory
```

A `--tmpfs` mount is not copied at all: the new container has no mount at `/a` and no `/a` (`No such file or directory`; `wc` counted nothing). A `--mount` tmpfs is worse:

```console runnable
$ docker run -d --name s2 --mount type=tmpfs,dst=/b alpine:3.22 sleep 1d >/dev/null; docker run --rm --volumes-from s2 alpine:3.22 true
Unable to find image 'alpine:3.22' locally
3.22: Pulling from library/alpine
Digest: sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Status: Image is up to date for alpine:3.22
docker: Error response from daemon: get: no such volume

Run 'docker run --help' for more information
$ docker inspect -f "{{json .Mounts}}" s2
[{"Type":"tmpfs","Source":"","Destination":"/b","Mode":"","RW":true,"Propagation":""}]
```

The daemon tries to look up a volume for the tmpfs entry (its `Source` is empty) and fails with `get: no such volume`. The CLI treats any "not found" answer to a create as a missing image, so it prints `Unable to find image 'alpine:3.22' locally`, pulls the image it already had (`Image is up to date`), and tries again, with the same error. To share memory-backed files between containers, use a **volume** with the local driver's `type=tmpfs` option, which the lesson *Volume drivers and options* in this module shows.

Swarm services have no `--tmpfs` flag, as the docs say (from the docs): "The `--tmpfs` flag cannot be used with swarm services. You must use `--mount`."

```console runnable
$ docker service create --tmpfs /x alpine:3.22 2>&1 | head -n 2
unknown flag: --tmpfs
$ docker service create -q -d --name tsvc --mount type=tmpfs,dst=/cache,tmpfs-size=8m alpine:3.22 sleep 1d >/dev/null; sleep 4; docker exec $(docker ps -q -f label=com.docker.swarm.service.name=tsvc) grep " /cache " /proc/mounts
tmpfs /cache tmpfs rw,nosuid,nodev,noexec,relatime,size=8192k 0 0
$ docker service inspect -f "{{json .Spec.TaskTemplate.ContainerSpec.Mounts}}" tsvc
[{"Type":"tmpfs","Target":"/cache","TmpfsOptions":{"SizeBytes":8388608}}]
```

(This ran on a one-node swarm made for the test.) The service's task container got the 8 MB tmpfs, and the service spec stores it like `HostConfig.Mounts`.

## Other ways to get a tmpfs

The docs mention the manual way for options Docker does not pass: mount one yourself inside a privileged container. Without privileges, `mount` is not allowed:

```console runnable
$ docker run --rm alpine:3.22 sh -c "mkdir /m && mount -t tmpfs -o size=8m tmpfs /m"
mount: permission denied (are you root?)
$ docker run --rm --privileged alpine:3.22 sh -c "mkdir /m && mount -t tmpfs -o size=8m tmpfs /m && grep \" /m \" /proc/mounts"
tmpfs /m tmpfs rw,relatime,size=8192k 0 0
```

With `--privileged` it works, and the mount has none of Docker's `nosuid`, `nodev` and `noexec`. The docs warn that `--privileged` "can expose the host system to security risks" (from the docs); every option this lesson used is available without it.

`/dev/shm` is the tmpfs every container already has. `--shm-size` sets its size:

```console runnable
$ docker run --rm --shm-size 256m alpine:3.22 df -h /dev/shm
Filesystem                Size      Used Available Use% Mounted on
shm                     256.0M         0    256.0M   0% /dev/shm
```

Programs that use POSIX shared memory (databases, browsers, some machine-learning tools) keep it there, and 64 MB is often too small for them.

```mistakes
- **Storing anything you need later in tmpfs.** A stop, a restart and a crash all empty it.
- **Leaving out `mode=`.** The first start gives `1777`; every later start copies the mode of the folder underneath, usually `755`. A `chmod` inside does not last.
- **Running programs from a tmpfs without `exec`.** Docker mounts it `noexec`. `--mount` cannot change that; `--tmpfs PATH:exec` can.
- **Trusting `noexec` as a security wall.** `sh script` and interpreters run files from it.
- **A tmpfs larger than the memory limit.** Filling it OOM-kills the writer, keeps the files and can leave the container unable to run `docker exec`. Keep the size below the limit.
- **Keeping secrets in a tmpfs on a container that may swap.** Its pages can go to the swap device. Use `--memory-swap` equal to `--memory`.
- **Looking for a `--tmpfs` mount in `.Mounts`.** It is in `.HostConfig.Tmpfs`.
- **Reading a tmpfs with `docker cp`.** It reads the folder underneath. Use `docker exec ... cat`.
- **`mode: 750` in Compose.** That is decimal; write `0750`.
- **Mounting a tmpfs over a folder the image fills.** Its files are hidden; nginx serves `403` or does not start.
- **Expecting two containers to share a tmpfs.** `--volumes-from` skips or fails on it. Use a volume with `type=tmpfs`.
```

## Practice

```task
id: tmpfs-demo
title: Memory-only scratch space
goal: |
  Run `alpine:3.22` in the background as `tmpfs-demo`, running `sleep 1d`, with a tmpfs at `/scratch` of **16 MB** whose mode stays **1777** across restarts. Write a file into `/scratch`, then restart the container and see that the file is gone and the mode is still `1777`.
hints:
  - "Without `mode=`, the mode after a restart comes from the folder the first start created."
  - "`--tmpfs /scratch:size=16m,mode=1777`"
checks:
  - name: /scratch is a 16 MB tmpfs
    run: docker exec tmpfs-demo sh -c "grep ' /scratch ' /proc/mounts"
    match: 'tmpfs /scratch tmpfs \S*size=16384k\S* 0 0'
  - name: After the restart, /scratch is empty
    run: docker exec tmpfs-demo sh -c 'ls -A /scratch | wc -l'
    expect: "0"
  - name: The container has been restarted and /scratch still has mode 1777
    run: c=$(docker inspect -f '{{.Created}}' tmpfs-demo | cut -c1-19 | tr T ' '); s=$(docker inspect -f '{{.State.StartedAt}}' tmpfs-demo | cut -c1-19 | tr T ' '); if [ $(( $(date -d "$s" +%s) - $(date -d "$c" +%s) )) -ge 3 ]; then r=restarted; else r=not-restarted; fi; echo "$r $(docker exec tmpfs-demo stat -c %a /scratch)"
    expect: restarted 1777
solution: |
  docker run -d --name tmpfs-demo --tmpfs /scratch:rw,size=16m,mode=1777 alpine:3.22 sleep 1d
  docker exec tmpfs-demo sh -c 'echo hi > /scratch/f; ls /scratch'
  docker restart tmpfs-demo
```

```task
id: tmpfs-exec
title: A private, executable work folder
goal: |
  Run `alpine:3.22` in the background as `builder`, running `sleep 1d`, with a tmpfs at `/work` that is **8 MB**, has mode **700**, and **allows running programs**. Check it by running a small script from `/work`.
hints:
  - "`--mount` has no way to turn off `noexec`. Use `--tmpfs`."
  - "`--tmpfs /work:exec,size=8m,mode=700`"
checks:
  - name: /work is an 8 MB tmpfs with mode 700 and without noexec
    run: docker exec builder sh -c "grep ' /work ' /proc/mounts" | awk '{n=split($4,o,","); r=""; for(i=1;i<=n;i++) if(o[i]=="noexec"||o[i]=="size=8192k"||o[i]=="mode=700") r=r o[i]" "; print r}'
    expect: size=8192k mode=700
  - name: A script in /work runs
    run: docker exec builder sh -c 'printf "#!/bin/sh\necho ran\n" > /work/x.sh && chmod +x /work/x.sh && /work/x.sh'
    expect: ran
solution: |
  docker run -d --name builder --tmpfs /work:exec,size=8m,mode=700 alpine:3.22 sleep 1d
  docker exec builder sh -c 'printf "#!/bin/sh\necho ran\n" > /work/x.sh && chmod +x /work/x.sh && /work/x.sh'
```

```task
id: tmpfs-ro-web
title: A read-only nginx that still starts
goal: |
  Run `nginx:alpine` in the background as `ro-web`, publishing host port **8156** to port 80, with a **read-only root filesystem**. Give nginx tmpfs mounts for the two folders it must write, so that it starts and answers with `200`.
hints:
  - "Start it with only `--read-only` and read `docker logs ro-web` to see what it cannot create."
  - "nginx writes to `/var/cache/nginx` and `/run`."
  - "`--read-only --tmpfs /var/cache/nginx --tmpfs /run`"
checks:
  - name: The root filesystem is read-only
    run: docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' ro-web
    expect: "true"
  - name: /var/cache/nginx and /run are tmpfs mounts
    run: docker exec ro-web sh -c "grep -cE ' /(var/cache/nginx|run) tmpfs ' /proc/mounts"
    expect: "2"
  - name: nginx answers on port 8156
    run: curl -s -o /dev/null -w '%{http_code}' localhost:8156/
    expect: "200"
    within: 20
solution: |
  docker run -d --name ro-web -p 8156:80 --read-only --tmpfs /var/cache/nginx --tmpfs /run nginx:alpine
```
