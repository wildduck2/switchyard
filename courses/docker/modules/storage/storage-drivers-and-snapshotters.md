---
id: storage-drivers-and-snapshotters
title: Storage drivers and snapshotters
summary: "Every image layer and every container's writable layer lives somewhere on the host, put there by a storage driver. Docker has two ways of doing it: the containerd image store with its snapshotters, the default since Engine 29, and the classic store with graph drivers such as overlay2. Find the layers of each on disk, switch between them, and see what copy-on-write saves and what it costs."
minutes: 18
objectives:
  - Tell the containerd image store and its snapshotters from the classic store and its graph drivers
  - Find an image's blobs and layers and a container's writable layer on disk, in either store
  - Switch the daemon between the stores, knowing that images do not move between them
  - Explain copy-on-write, what a copy-up costs, and why write-heavy data belongs in volumes
sources:
  - title: containerd image store
    url: https://docs.docker.com/engine/storage/containerd/
  - title: Storage drivers
    url: https://docs.docker.com/engine/storage/drivers/
  - title: Select a storage driver
    url: https://docs.docker.com/engine/storage/drivers/select-storage-driver/
  - title: OverlayFS storage driver
    url: https://docs.docker.com/engine/storage/drivers/overlayfs-driver/
resources:
  - title: containerd snapshotters
    url: https://github.com/containerd/containerd/tree/main/docs/snapshotters
    kind: reference
    note: "The snapshotters containerd ships, and the remote ones that pull layers lazily."
  - title: "Overlay filesystem"
    url: https://docs.kernel.org/filesystems/overlayfs.html
    kind: reference
    note: "The kernel's own description of lower, upper and work directories, whiteouts and copy-up."
---

## Two stores

A **storage driver** keeps image layers on disk and gives each container a root filesystem made of them, plus a writable layer of its own. Docker has two kinds:

- The **containerd image store**, the default for new installations since Engine 29. containerd keeps the images, and a **snapshotter** unpacks their layers. `overlayfs` is the default snapshotter.
- The **classic store**, where Docker keeps images itself, with a **graph driver**. `overlay2` is the usual one.

`docker info` names the one in use:

```console
$ docker info | sed -n '/Storage Driver/,/Logging Driver/p'
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
 Logging Driver: json-file
```

Both use the kernel's overlay filesystem, which [[under-the-hood]] mounted by hand, so containers behave the same on both. The difference is what is stored, and where.

## The containerd image store

A pull stores each layer twice: compressed, as it came from the registry, in containerd's **content store**, and unpacked, in a **snapshot**:

```diagram image-store
```

`docker image ls` counts both: `CONTENT SIZE` is the compressed blobs, and `DISK USAGE` adds the unpacked layers. On disk, they are two directories under `/var/lib/docker/containerd/daemon`:

```console
$ docker image ls
IMAGE          ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22    5291449c3df7       13.4MB         4.21MB
nginx:alpine   df221db836e1       93.9MB         27.1MB
$ cd /var/lib/docker/containerd/daemon
$ du -sh io.containerd.content.v1.content io.containerd.snapshotter.v1.overlayfs
30.9M	io.containerd.content.v1.content
72.6M	io.containerd.snapshotter.v1.overlayfs
```

Keeping the compressed blobs is what lets this store push an image again without recompressing it, keep every platform of a multi-platform index and the attestations beside it, and hand the same images to anything else that speaks containerd. It costs disk: `alpine:3.22` takes 13.4 MB here, and 8.54 MB in the classic store.

A container gets two snapshots on top of the image's: `<id>-init`, where Docker writes files such as `/etc/hosts`, and `<id>`, its writable layer. containerd's `ctr` shows the chain, in the `moby` namespace Docker uses, and the root filesystem is mounted under `/var/lib/docker/rootfs`:

```console
$ docker run -d --name st2 alpine:3.22 sleep 1d
$ id=$(docker inspect -f '{{.Id}}' st2)
$ ctr -n moby snapshots info $id | grep -E '"(Kind|Parent)"'
    "Kind": "Active",
    "Parent": "14b0aec6d38e4818f74e55339c7f52114c9a959138f782fc3726c2f4dda2e517-init",
$ grep $id /proc/mounts | cut -d' ' -f1-3
overlay /var/lib/docker/rootfs/overlayfs/14b0aec6d38e4818f74e55339c7f52114c9a959138f782fc3726c2f4dda2e517 overlay
```

`docker inspect` has no paths for this store: `.GraphDriver` is `null`, and `/proc/mounts` has the `upperdir=`, as [[under-the-hood]] showed.

## The classic store

Turn the containerd store off in `daemon.json` and restart the daemon, and it uses the classic store. In this sandbox, `sandbox-dockerd restart` restarts the daemon; on an ordinary host, it is `systemctl restart docker`.

```json
{
  "features": { "containerd-snapshotter": false }
}
```

```console
$ docker info | sed -n '/Storage Driver/,/Logging Driver/p'
 Storage Driver: overlay2
  Backing Filesystem: extfs
  Supports d_type: true
  Using metacopy: false
  Native Overlay Diff: true
  userxattr: false
 Logging Driver: json-file
$ docker image ls -q | wc -l
0
$ docker pull -q alpine:3.22 && docker image ls
docker.io/library/alpine:3.22
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   e09dd31eab4f       8.54MB             0B
```

The images are gone from view, not deleted: each store has its own, and nothing moves between them. Pull again, or `docker save` from one and `docker load` into the other. The pulled image has no content size, because this store keeps only the unpacked layers, and another ID, because it is the ID of the platform's image config rather than of the multi-platform index.

In this store, `docker inspect` shows a container's directories under `GraphDriver`, in `/var/lib/docker/overlay2`:

```console
$ docker run -d --name cl alpine:3.22 sleep 1d
$ docker inspect -f '{{json .GraphDriver.Data}}' cl | jq -r 'to_entries[] | "\(.key)=\(.value)"'
ID=545825a86427393bb60d007e142c20e4a8bf97dd4b68d9e6bcd7c27095dd3517
LowerDir=/var/lib/docker/overlay2/74fd5541ee34…-init/diff:/var/lib/docker/overlay2/e308728a4752…/diff
MergedDir=/var/lib/docker/overlay2/74fd5541ee34…/merged
UpperDir=/var/lib/docker/overlay2/74fd5541ee34…/diff
WorkDir=/var/lib/docker/overlay2/74fd5541ee34…/work
```

**Going back takes more than deleting the setting.** A daemon that finds data in `/var/lib/docker/overlay2` keeps using it, and says so in its log:

```console
$ sandbox-dockerd logs 50 | grep -e 'prior storage' -e 'Docker daemon' | tail -2
time="2026-09-28T06:47:33.430204044Z" level=info msg="[graphdriver] using prior storage driver: overlay2"
time="2026-09-28T06:47:34.153254961Z" level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=false storage-driver=overlay2 version=29.8.1
```

Set `"containerd-snapshotter": true` and restart, and the containerd store's images are back, as they were. This is also how a host upgraded from an older Engine keeps its images: it stays on the classic store until you switch it.

```quiz
id: store-switch
question: "You switch a daemon to the containerd image store and restart it. `docker image ls` is empty, though the host had forty images. What happened?"
options:
  - text: "The images are in the classic store, which the daemon no longer reads; pull them again, or save and load them"
    correct: true
  - text: "The switch deleted them"
    why: "The classic store's data stays in /var/lib/docker until you remove it."
  - text: "The containerd store needs a docker image migrate"
    why: "There is no migration command; each store keeps its own images."
  - text: "The images are there but hidden until the next pull"
    why: "The daemon reads one store; the other's images do not appear."
explain: "Switching back shows them again."
```

## Copy-on-write, and what it saves

Overlay layers are shared: a container's writable layer starts empty, and reading a file reads it from the image's layer. The `native` snapshotter, chosen with `"storage-driver": "native"` in `daemon.json` while the containerd store is on, has no overlay and copies every layer instead:

```console
$ du -sh io.containerd.snapshotter.v1.native     # the image unpacked, and one container
26.4M	io.containerd.snapshotter.v1.native
$ for i in 1 2 3; do docker run -d --name nat$i alpine:3.22 sleep 1d; done
$ du -sh io.containerd.snapshotter.v1.native
79.0M	io.containerd.snapshotter.v1.native
```

Three more alpine containers took 52.6 MB with `native`. With `overlayfs`, the same three took 0.1 MB. `native`, and the classic store's `vfs`, are for filesystems overlay cannot run on, such as some nested setups; the other choices are `btrfs` and `zfs` on those filesystems, and `fuse-overlayfs` for rootless Docker on old kernels.

## What copy-on-write costs

A container that changes a file from the image first copies the whole file into its writable layer, the **copy-up**. The image here has a 50 MB `/data/big.bin`; `touchy` appended one line to it, and `reader` read it and appended to a small file:

```console
$ docker ps -s --format 'table {{.Names}}\t{{.Size}}'
NAMES     SIZE
reader    12.3kB (virtual 59.2MB)
touchy    50MB (virtual 109MB)
$ docker diff touchy
C /data
C /data/big.bin
```

`SIZE` is the writable layer, and `virtual` adds the image's layers. One byte cost 50 MB, and the first write to a large file waits for the copy. A volume avoids both: it is a plain directory, filled once from the image when it is new, and written in place:

```console
$ docker run -d --name vol -v bigdata:/data bigfile sleep 1d
$ docker exec vol sh -c 'echo >> /data/big.bin'
$ docker ps -s --format 'table {{.Names}}\t{{.Size}}' -f name=vol
NAMES     SIZE
vol       4.1kB (virtual 59.2MB)
```

Databases, logs and caches, anything written often, belong in volumes, as this module's earlier lessons put it; the writable layer is for small, disposable changes.

```command
id: ps-size
question: List the running containers with the size of each one's writable layer.
accept:
  - docker ps -s
  - docker ps --size
  - docker container ls -s
  - docker container ls --size
pattern: '^docker (ps|container ls|container ps) (-s|--size)$'
placeholder: docker ps …
```

```quiz
id: copy-up
question: "A container appends one line to a 2 GB file that came with its image. What happens in the writable layer?"
options:
  - text: "The whole 2 GB file is copied into it first, then the line is appended"
    correct: true
  - text: "Only the new line is stored"
    why: "Overlay copies whole files, not blocks, on the first write."
  - text: "Nothing: the image's layer is changed"
    why: "Image layers are read-only and shared by every container."
  - text: "The write fails, because image files are read-only"
    why: "The copy-up makes the file writable in the container."
explain: "Put the file on a volume, and the write happens in place."
```

## Practice

```task
id: classic-store
title: The classic store
goal: |
  Switch node1's daemon to the classic store and restart it with `sandbox-dockerd restart`. Then run **classic** from `alpine:3.22`, detached, with `sleep 1d`, and write the path of its writable layer, its upper directory, to `/root/lab/m06/drivers/upper.txt`.
hints:
  - "`\"features\": {\"containerd-snapshotter\": false}` in `/etc/docker/daemon.json`."
  - "`docker inspect -f '{{.GraphDriver.Data.UpperDir}}' classic`"
setup: |
  mkdir -p /root/lab/m06/drivers && rm -f /root/lab/m06/drivers/upper.txt
checks:
  - name: The daemon uses overlay2
    run: docker info -f '{{.Driver}}'
    expect: overlay2
  - name: classic runs alpine:3.22
    run: docker inspect -f '{{.State.Running}} {{.Config.Image}}' classic
    expect: true alpine:3.22
  - name: upper.txt names classic's upper directory
    run: test "$(cat /root/lab/m06/drivers/upper.txt)" = "$(docker inspect -f '{{.GraphDriver.Data.UpperDir}}' classic)" && test -d "$(cat /root/lab/m06/drivers/upper.txt)" && echo match
    expect: match
solution: |
  jq '. + {"features": {"containerd-snapshotter": false}}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd restart
  docker run -d --name classic alpine:3.22 sleep 1d
  docker inspect -f '{{.GraphDriver.Data.UpperDir}}' classic > /root/lab/m06/drivers/upper.txt
```

```task
id: store-back
title: The containerd store, back again
goal: |
  node1's daemon was switched to the classic store, and `nginx:alpine`, which it had pulled before, no longer shows up. Bring back the containerd image store, so that `nginx:alpine` is listed again, without pulling it.
hints:
  - "Deleting the setting is not enough: the daemon keeps a store it has data in."
  - "`\"features\": {\"containerd-snapshotter\": true}`, then `sandbox-dockerd restart`."
setup: |
  jq '.features."containerd-snapshotter" = true' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd restart >/dev/null
  docker pull -q nginx:alpine >/dev/null
  jq '.features."containerd-snapshotter" = false' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd restart >/dev/null
  docker pull -q alpine:3.22 >/dev/null
checks:
  - name: The daemon uses the containerd image store
    run: docker info -f '{{.Driver}} {{json .DriverStatus}}'
    expect: 'overlayfs [["driver-type","io.containerd.snapshotter.v1"]]'
  - name: nginx:alpine is listed
    run: docker image ls --format '{{.Repository}}:{{.Tag}}' nginx:alpine
    expect: nginx:alpine
solution: |
  jq '.features."containerd-snapshotter" = true' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd restart
```

```task
id: stop-the-copy-up
title: Stop the copy-up
goal: |
  **app** runs the image `bigfile`, whose command appends a line to the 50 MB `/data/big.bin` every two seconds, and its writable layer has grown to 50 MB. Run it again as **app**, from the same image and with its default command, with `/data` on a volume named **appdata**, so that its writable layer stays small and `/data/big.bin` keeps the image's content.
hints:
  - "A new, empty volume is filled from the image's `/data` the first time it is mounted."
setup: |
  docker rm -f app >/dev/null 2>&1; docker volume rm appdata >/dev/null 2>&1
  mkdir -p /root/lab/m06/copyup && cd /root/lab/m06/copyup
  printf 'FROM alpine:3.22\nRUN mkdir /data && head -c 50000000 /dev/urandom > /data/big.bin\nCMD ["sh", "-c", "while true; do date >> /data/big.bin; sleep 2; done"]\n' > Dockerfile
  docker build -q -t bigfile . >/dev/null
  docker run -d --name app bigfile >/dev/null
checks:
  - name: app runs bigfile with /data on the appdata volume
    run: docker inspect -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' app
    expect: true bigfile volume appdata /data
  - name: /data/big.bin keeps the image's 50 MB
    run: docker exec app sh -c 'test $(stat -c %s /data/big.bin) -ge 50000000 && echo kept'
    expect: kept
  - name: app's writable layer is under a megabyte
    run: docker ps -s -f name=^app$ --format '{{.Size}}' | cut -d' ' -f1
    match: '[0-9.]+k?B'
    wait: 3
solution: |
  docker rm -f app
  docker run -d --name app -v appdata:/data bigfile
```

```mistakes Common mistakes
- **Expecting images to follow a switch of store.** Each store has its own; pull again, or save and load.
- **Deleting `containerd-snapshotter: false` to switch back.** The daemon keeps the classic store while it has data there; set it to `true`.
- **Reading `.GraphDriver` in the containerd store.** It is `null`; use `/proc/mounts` or `ctr -n moby snapshots`.
- **Writing a large image file in place.** The first write copies it whole into the writable layer; use a volume.
- **`vfs` or `native` in production.** Every container copies every layer.
```
