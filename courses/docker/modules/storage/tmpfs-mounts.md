---
id: tmpfs-mounts
title: tmpfs mounts
summary: Some data should never touch a disk, and some should not survive a restart. A tmpfs mount keeps files in memory, private to one container, gone when it stops. Learn the two syntaxes, the size, mode and exec options, how tmpfs counts against memory limits, and how it pairs with a read-only root filesystem.
minutes: 11
objectives:
  - Create tmpfs mounts with `--tmpfs` and with `--mount type=tmpfs`
  - Set size, mode and ownership, and know Docker's default `noexec`
  - Explain the lifetime of tmpfs data and its limits
  - Combine `--read-only` with tmpfs mounts for the paths an app must write
sources:
  - title: tmpfs mounts
    url: https://docs.docker.com/engine/storage/tmpfs/
  - title: "docker container run: --tmpfs"
    url: https://docs.docker.com/reference/cli/docker/container/run/#tmpfs
resources:
  - title: "tmpfs: options for --mount"
    url: https://docs.docker.com/engine/storage/tmpfs/#options-for---mount
    kind: reference
    note: "tmpfs-size and tmpfs-mode, and the fuller option list of --tmpfs."
  - title: "tmpfs(5) manual page"
    url: https://man7.org/linux/man-pages/man5/tmpfs.5.html
    kind: reference
    note: "The Linux filesystem behind it: sizes, inode limits, and how it can use swap."
  - title: "docker container run: --read-only"
    url: https://docs.docker.com/reference/cli/docker/container/run/#read-only
    kind: reference
    note: "Make the whole root filesystem read-only. [[security]] builds on it."
  - title: "Runtime metrics"
    url: https://docs.docker.com/engine/containers/runmetrics/
    kind: docs
    note: "Where to see memory use, which includes files kept in tmpfs mounts."
---

## Files that live in memory

A **tmpfs mount** is a folder backed by RAM. Files written there never reach the container's writable layer, a volume or the host's disk (unless the host swaps). Linux only.

```sh
docker run -d --name tmpfs-demo --tmpfs /scratch:rw,size=16m,mode=1777 alpine:3.22 sleep 1d
docker exec tmpfs-demo sh -c "grep ' /scratch ' /proc/mounts"
```

```console
tmpfs /scratch tmpfs rw,nosuid,nodev,noexec,relatime,size=16384k 0 0
```

Its lifetime is the shortest of all mounts: the data is gone when the container **stops or restarts**, not only when it is removed.

```console
$ docker exec tmpfs-demo sh -c 'echo hi > /scratch/f; ls /scratch'
f
$ docker restart tmpfs-demo
$ docker exec tmpfs-demo ls -A /scratch | wc -l
0
```

Good uses: secrets and session tokens that must not be written to disk, scratch space for processing, caches that are cheap to rebuild, and the writable paths of a container whose root filesystem is read-only.

## Two syntaxes

```sh
docker run --tmpfs /scratch:size=16m,mode=1777 alpine:3.22 ...
docker run --mount type=tmpfs,dst=/scratch,tmpfs-size=16777216,tmpfs-mode=1777 alpine:3.22 ...
```

`--mount` is explicit and accepts `tmpfs-size` (in bytes, or with a unit such as `8m`) and `tmpfs-mode`. `--tmpfs` takes Linux mount options directly, so it can do more:

| Option | Meaning |
| --- | --- |
| `size=64m` | the most the mount may hold. Without it, up to half of the host's RAM |
| `mode=700` | permissions of the mount's root folder, `1777` by default |
| `uid=1000`, `gid=1000` | owner of the mount's root folder, for non-root apps |
| `exec` / `noexec` | whether programs in it may run. **Docker's default is `noexec`**, plus `nosuid` and `nodev` |
| `ro` | read-only |

```quiz
id: tmpfs-noexec
question: A container downloads a helper script to `/work`, a tmpfs mount made with `--tmpfs /work`, and gets `Permission denied` when running it, even after `chmod +x`. Why?
options:
  - tmpfs does not support executable bits
  - text: Docker mounts tmpfs with `noexec` by default; add `exec` to the options
    correct: true
  - The mount is read-only
  - The container is not privileged
explain: Check the mount options in `/proc/mounts`.
```

## Limits

- A tmpfs belongs to one container. It cannot be shared or reused by another.
- Its contents **count against the container's memory limit**. `size=1g` does not give the container more RAM than `--memory` allows: filling the mount can get processes killed for running out of memory.
- There is nothing to back up and nothing to recover.

## Read-only root plus tmpfs

A strong pattern for production: make the whole container filesystem read-only with `--read-only`, then give the application tmpfs mounts for the few paths it must write, such as `/tmp` or `/run`:

```console
$ docker run --rm --read-only --tmpfs /tmp alpine:3.22 sh -c 'touch /tmp/ok && echo tmp-ok; touch /etc/x'
tmp-ok
touch: /etc/x: Read-only file system
```

An attacker who gets into such a container cannot modify its programs, and nothing it writes survives a restart. [[security]] returns to this.

```quiz
id: tmpfs-lifetime
question: Which event does NOT delete the files in a container's tmpfs mount?
options:
  - "`docker restart`"
  - "`docker stop` followed by `docker start`"
  - "`docker rm`"
  - text: "`docker exec` into the container"
    correct: true
explain: tmpfs data lives only as long as the running container.
```

```command
id: tmpfs-cmd
question: Run `alpine:3.22` in the background as `worker`, running `sleep 1d`, with a 64 MB tmpfs at `/cache` using the `--tmpfs` flag.
accept:
  - docker run -d --name worker --tmpfs /cache:size=64m alpine:3.22 sleep 1d
  - docker run -d --tmpfs /cache:size=64m --name worker alpine:3.22 sleep 1d
  - docker run -d --name worker --tmpfs /cache:rw,size=64m alpine:3.22 sleep 1d
pattern: '^docker (container )?run (-d --name worker --tmpfs /cache:(rw,)?size=64m|-d --tmpfs /cache:(rw,)?size=64m --name worker|--name worker -d --tmpfs /cache:(rw,)?size=64m) alpine:3\.22 sleep 1d$'
```

```mistakes
- **Storing anything you need later in tmpfs.** A restart empties it.
- **Running programs from a tmpfs without `exec`.** Docker mounts it `noexec`.
- **A huge `size=` on a container with a small memory limit.** The limit still applies.
- **Expecting two containers to share a tmpfs.** Use a volume for sharing.
```

## Practice

```task
id: tmpfs-demo
title: Memory-only scratch space
goal: |
  Run `alpine:3.22` in the background as `tmpfs-demo`, running `sleep 1d`, with a tmpfs at `/scratch` of **16 MB** and mode `1777`. Write a file into `/scratch`, then restart the container and see that it is gone.
checks:
  - name: /scratch is a 16 MB tmpfs
    run: docker exec tmpfs-demo sh -c "grep ' /scratch ' /proc/mounts"
    match: 'tmpfs /scratch tmpfs \S*size=16384k\S* 0 0'
  - name: After the restart, /scratch is empty
    run: docker exec tmpfs-demo sh -c 'ls -A /scratch | wc -l'
    expect: "0"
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
