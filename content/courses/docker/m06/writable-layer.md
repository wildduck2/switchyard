---
id: writable-layer
title: The container writable layer
summary: Every file a container creates, changes or deletes lands in a thin writable layer that belongs to that one container and dies with it. Learn how that layer sits on top of the read-only image, how to see what is in it, how to get files out, and why real data belongs somewhere else.
minutes: 12
objectives:
  - Explain the writable layer, copy-on-write and why image layers stay untouched
  - Read `docker diff` output and the size columns of `docker ps -s`
  - Copy files out of a container with `docker cp` before it is removed
  - Name the mount types Docker offers for data that must outlive a container
sources:
  - title: Storage
    url: https://docs.docker.com/engine/storage/
  - title: docker container diff
    url: https://docs.docker.com/reference/cli/docker/container/diff/
  - title: "docker container ls: --size"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#size
resources:
  - title: "Storage drivers"
    url: https://docs.docker.com/engine/storage/drivers/
    kind: docs
    note: "How layers, copy-on-write and the container layer work on disk, with diagrams."
  - title: "containerd image store"
    url: https://docs.docker.com/engine/storage/containerd/
    kind: docs
    note: "The storage backend Docker Engine 29 uses by default, and what changed from the classic drivers."
  - title: "OverlayFS storage driver"
    url: https://docs.docker.com/engine/storage/drivers/overlayfs-driver/
    kind: docs
    note: "The kernel filesystem behind the writable layer: lowerdir, upperdir and copy-up explained."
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

- Reads look through the layers from top to bottom and find the newest version of each file.
- Writes go to the writable layer. Changing a file from the image first **copies it up** into the writable layer, then changes the copy. This is called **copy-on-write**.
- Deleting a file from the image does not delete anything in the image. The writable layer records a marker that hides it.

Two containers from the same image share all of the image layers and differ only in their writable layers. That is why starting ten containers from a 200 MB image does not use 2 GB.

## Seeing the writable layer

`docker diff` lists what a container changed compared to its image. `A` means added, `C` changed (usually a folder whose contents changed) and `D` deleted:

```console
$ docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d'
$ docker diff scratchpad
C /etc
D /etc/motd
C /root
A /root/note.txt
```

`docker ps -s` adds a size column. The first number is the writable layer, the second (`virtual`) includes the image layers underneath:

```console
$ docker ps -s --format '{{.Names}} {{.Size}}'
scratchpad 20.5kB (virtual 9.01MB)
```

A container whose writable layer keeps growing is usually writing something that belongs in a volume or in its logs.

```quiz
id: diff-letters
question: "`docker diff web` prints `D /usr/share/nginx/html/index.html`. What happened?"
options:
  - The file was deleted from the nginx image
  - text: The container deleted it; the image still has it, hidden by a marker in the writable layer
    correct: true
  - The file was downloaded
  - The file is a directory
explain: Image layers never change. A new container from the same image has the file again.
```

## The writable layer dies with the container

Stopping a container keeps its writable layer; `docker start` brings everything back. **Removing** the container deletes the layer for good. There is no undo, and no other container can read it.

To rescue a file first, copy it out:

```sh
docker cp scratchpad:/root/note.txt ./note.txt
```

`docker cp` works on running and stopped containers, in both directions, and `-` streams a tar archive instead of writing a file.

The writable layer is also slower than the alternatives, because every write goes through the copy-on-write filesystem (overlayfs on Linux). That makes it the wrong place for anything you care about, and anything that writes a lot.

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

## Where data should go instead

Docker offers mounts that live **outside** the writable layer:

```diagram mount-types
```

| Mount | Data lives | Survives `docker rm` | Typical use |
| --- | --- | --- | --- |
| **volume** | in storage managed by Docker | yes | databases, uploads, anything the app owns |
| **bind mount** | at a path you choose on the host | yes | source code in development, config files |
| **tmpfs** | in memory | no, not even a restart | secrets, scratch files, caches |

The rest of this module takes each one in turn. Whichever you pick, the application inside sees an ordinary folder.

```command
id: diff-cmd
question: Show which files the container `web` has added, changed or deleted compared to its image.
accept:
  - docker diff web
  - docker container diff web
pattern: '^docker (container )?diff web$'
```

```mistakes
- **Keeping data in the writable layer** and losing it on the next `docker rm` or redeploy.
- **Expecting a change in one container to appear in another** from the same image. Each has its own writable layer.
- **Thinking a deleted file shrinks the image.** Only the container's view changes.
- **Letting logs or caches grow inside the container.** Watch `docker ps -s`, and send them to a volume or to standard output.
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
  docker diff scratchpad
```

```task
id: rescue-note
title: Rescue a file before removing the container
goal: |
  Copy `/root/note.txt` out of `scratchpad` into `/root/lab/m06/note.txt`, then remove the container. The button below recreates `scratchpad` if it is gone.
hints:
  - "`docker cp scratchpad:/root/note.txt /root/lab/m06/note.txt`"
setup: |
  mkdir -p /root/lab/m06
  docker inspect scratchpad >/dev/null 2>&1 || docker run -d --name scratchpad alpine:3.22 sh -c 'echo note > /root/note.txt; rm /etc/motd; sleep 1d' >/dev/null
  sleep 1
checks:
  - name: The note was copied to the host
    run: cat /root/lab/m06/note.txt
    expect: note
  - name: scratchpad is removed
    run: docker ps -aq --filter name='^scratchpad$' | wc -l
    expect: "0"
solution: |
  mkdir -p /root/lab/m06
  docker cp scratchpad:/root/note.txt /root/lab/m06/note.txt
  docker rm -f scratchpad
```
