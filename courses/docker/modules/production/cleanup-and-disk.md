---
id: cleanup-and-disk
title: Cleanup and disk management
summary: "Docker hosts fill up quietly: stopped containers, old images, forgotten volumes, build cache and container logs. This lesson measures a host with `docker system df` and reads every number, finds what it does not count, then runs each prune command and shows exactly what it deleted and what it left: containers, volumes, networks, dangling and unused images, build cache, and `docker system prune`. It tests the filters (two label filters are ANDed, whatever the docs say), caps logs and cache, and ends with a cleanup script that cannot delete data."
minutes: 25
objectives:
  - Measure disk use with `docker system df`, `-v`, `docker ps --size` and `docker buildx du`, and explain SIZE, ACTIVE and RECLAIMABLE
  - Know what each prune command removes by default, and what `-a`, `--volumes` and the filters change
  - Find the disk use that `docker system df` does not show, such as container logs, and cap it
  - Write a cleanup routine that never touches named volumes or images still in use
sources:
  - title: Prune unused Docker objects
    url: https://docs.docker.com/engine/manage-resources/pruning/
  - title: docker system prune
    url: https://docs.docker.com/reference/cli/docker/system/prune/
  - title: docker system df
    url: https://docs.docker.com/reference/cli/docker/system/df/
  - title: docker image prune
    url: https://docs.docker.com/reference/cli/docker/image/prune/
  - title: docker buildx prune
    url: https://docs.docker.com/reference/cli/docker/buildx/prune/
resources:
  - title: "docker container prune"
    url: https://docs.docker.com/reference/cli/docker/container/prune/
    kind: reference
    note: "Stopped containers, with the until and label filters."
  - title: "docker volume prune"
    url: https://docs.docker.com/reference/cli/docker/volume/prune/
    kind: reference
    note: "Anonymous volumes by default, named ones only with --all."
  - title: "docker network prune"
    url: https://docs.docker.com/reference/cli/docker/network/prune/
    kind: reference
    note: "Networks no container uses."
  - title: "Build garbage collection"
    url: https://docs.docker.com/build/cache/garbage-collection/
    kind: docs
    note: "Let BuildKit keep its cache under a size limit automatically; [[multi-platform-and-cache]] covers it."
  - title: "Object labels"
    url: https://docs.docker.com/engine/manage-resources/labels/
    kind: docs
    note: "Label what you create so cleanups can target it precisely."
---

"Docker takes a conservative approach to cleaning up unused objects (often referred to as "garbage collection"), such as images, containers, volumes, networks, and build cache. These objects are generally not removed unless you explicitly ask Docker to do so" (from the docs). This lesson measures, then asks.

## Measure first

The node (Docker Engine 29.8.1 with the containerd image store) was given a bit of everything:

```bash runnable
docker build -q -t lab/big:1 .     # alpine plus a 20 MB file, and a cache mount
docker build -q .                  # alpine plus an 8 MB file, no tag: dangling
docker run -d --name web nginx:alpine
docker run --name done1 alpine:3.22 sh -c 'dd if=/dev/zero of=/junk bs=1M count=5 2>/dev/null'
docker run --name done2 --label lifecycle=temp alpine:3.22 true
docker volume create data          # then 3 MB written into it
docker run --name anonsrc -v /scratch alpine:3.22 sh -c 'dd if=/dev/zero of=/scratch/f bs=1M count=2 2>/dev/null'
docker rm anonsrc                  # without -v: the anonymous volume stays
docker network create labnet
```

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          5         2         205.6MB   98.32MB (47%)
Containers      3         1         5.333MB   5.251MB (98%)
Local Volumes   2         0         5.243MB   5.243MB (100%)
Build Cache     7         0         42.76MB   16.38kB
```

"The `docker system df` command displays information regarding the amount of disk space used by the Docker daemon" (from the reference). One row per kind of object:

- **`TOTAL`**: how many there are. **`ACTIVE`**: how many are in use: images with a container (running or stopped), running containers, volumes a container mounts, and cache records in use by a build right now.
- **`SIZE`**: bytes on disk, each shared byte counted once.
- **`RECLAIMABLE`**: what removing the inactive ones would free.

Where each number comes from, with `-v` ("Show detailed information on space usage", from the help):

```console runnable
$ docker system df -v
Images space usage:

REPOSITORY   TAG       IMAGE ID       CREATED         SIZE      SHARED SIZE   UNIQUE SIZE   CONTAINERS
<none>       <none>    fc82a7f43063   5 seconds ago   21.7MB    13.33MB       8.404MB       0
lab/big      1         ac85d7f0e59c   6 seconds ago   34.3MB    13.33MB       21MB          0
registry     3         ddf754342cfc   5 days ago      82.4MB    13.5MB        68.91MB       0
nginx        alpine    df221db836e1   7 days ago      93.9MB    13.5MB        80.35MB       1
alpine       3.22      5291449c3df7   12 days ago     13.4MB    13.33MB       88.23kB       2

Containers space usage:

CONTAINER ID   IMAGE          COMMAND                  LOCAL VOLUMES   SIZE      CREATED         STATUS                              NAMES
d6fb14047e22   alpine:3.22    "true"                   0               4.1kB     1 second ago    Exited (0) Less than a second ago   done2
f49e11b35c6b   alpine:3.22    "sh -c 'dd if=/dev/z…"   0               5.25MB    1 second ago    Exited (0) Less than a second ago   done1
bb87654da5ce   nginx:alpine   "/docker-entrypoint.…"   0               81.9kB    3 seconds ago   Up 2 seconds                        web

Local Volumes space usage:

VOLUME NAME                                                        LINKS     SIZE
data                                                               0         3.146MB
63cc0c801effa7e4b15794ea8908f98777cfaefd672a2c96eb1f0eec09ac330f   0         2.097MB

Build cache usage: 42.76MB

CACHE ID       CACHE TYPE        SIZE      CREATED         LAST USED                USAGE     SHARED
kvbqhtjsvosz   regular           8.22kB    6 seconds ago   6 seconds ago            1         true
11oi5fis4e2y   regular           21MB      6 seconds ago   6 seconds ago            1         true
jlmr12jc0nrj   source.local      8.19kB    8 seconds ago   5 seconds ago            2         false
hd0e99vy4wg6   regular           13.3MB    7 seconds ago   5 seconds ago            2         true
jh3vlxhxwd19   source.local      4.1kB     7 seconds ago   5 seconds ago            2         false
pfn5gf8qyppo   regular           8.41MB    5 seconds ago   5 seconds ago            1         true
503ldvfc903c   exec.cachemount   4.1kB     6 seconds ago   Less than a second ago   2         false
```

- **Images**: "`SHARED SIZE` is the amount of space that an image shares with another one (i.e. their common data)", "`UNIQUE SIZE` is the amount of space that's only used by a given image", and "`SIZE` is the virtual size of the image, it's the sum of `SHARED SIZE` and `UNIQUE SIZE`" (from the reference). `lab/big` is 13.33MB of Alpine 3.22, shared with `alpine:3.22` and the dangling image, plus its own 21MB file.
  - The summary's 205.6MB counts each byte once: the unique sizes (8.404 + 21 + 68.91 + 80.35 + 0.088 = 178.75MB) plus each shared base once (13.33MB for Alpine 3.22, 13.5MB for the Alpine base that `registry:3` and `nginx:alpine` share).
  - `ACTIVE 2`: `alpine:3.22` has two containers and `nginx:alpine` one (`CONTAINERS`).
  - `RECLAIMABLE 98.32MB` is the unique size of the three images without a container: 8.404 + 21 + 68.91. Their shared base stays, because `alpine:3.22` is in use.
- **Containers**: `SIZE` is the container's writable layer. `done1` wrote 5 MB (5.25MB); `web` changed 81.9kB. The two stopped ones are reclaimable: 5.251MB, 98%.
- **Local Volumes**: `LINKS` counts the containers that use a volume. Both are 0, so both are reclaimable, named `data` included: `docker system df` does not know that a named volume is precious.
- **Build cache**: one line per BuildKit cache record, with its type, how often it was used, and `SHARED true` when its data is also an image layer.

`--format` takes a Go template or `json`:

```console runnable
$ docker system df --format json
{"Active":"2","Reclaimable":"98.32MB (47%)","Size":"205.6MB","TotalCount":"5","Type":"Images"}
{"Active":"1","Reclaimable":"5.251MB (98%)","Size":"5.333MB","TotalCount":"3","Type":"Containers"}
{"Active":"0","Reclaimable":"5.243MB (100%)","Size":"5.243MB","TotalCount":"2","Type":"Local Volumes"}
{"Active":"0","Reclaimable":"16.38kB","Size":"42.76MB","TotalCount":"7","Type":"Build Cache"}
```

The reference warns: "Running the `system df` command can be resource-intensive. It traverses the filesystem of every image, container, and volume in the system." Do not run it in a tight monitoring loop on a busy host.

### Container sizes

```console runnable
$ docker ps -a --size --format 'table {{.Names}}\t{{.Status}}\t{{.Size}}'
NAMES     STATUS                              SIZE
done2     Exited (0) Less than a second ago   4.1kB (virtual 9.23MB)
done1     Exited (0) 1 second ago             5.25MB (virtual 14.5MB)
web       Up 2 seconds                        81.9kB (virtual 66.8MB)
```

The first number is the writable layer, the one `docker container prune` frees; `virtual` adds the image underneath, which is shared and not freed by removing the container.

### Build cache: why only 16.38kB is reclaimable

`docker system df` said Build Cache 42.76MB, reclaimable 16.38kB. `docker buildx du` shows why:

```console runnable
$ docker buildx du
ID                           RECLAIMABLE   SIZE       LAST ACCESSED
503ldvfc903cbvo66dzo424fg*   true          4.096kB    Less than a second ago
jh3vlxhxwd19ct8sij6x3mxd4*   true          4.096kB    5 seconds ago
jlmr12jc0nrjb2p0roeqz75kf*   true          8.192kB    5 seconds ago
kvbqhtjsvoszszgb65qq95wh2    true          8.224kB*   6 seconds ago
pfn5gf8qyppobo9d955yii76z    true          8.405MB*   5 seconds ago
hd0e99vy4wg6babgz4ax62pul    true          13.33MB*   5 seconds ago
11oi5fis4e2y8vzgig11tan8d    true          21MB*      6 seconds ago
Shared:		42.74MB
Private:	16.38kB
Reclaimable:	42.76MB
Total:		42.76MB
```

- A `*` after the **ID** marks a mutable record: local build contexts (`source.local`) and cache mounts (`exec.cachemount`). A `*` after the **SIZE** marks a shared one.
- **Shared** records (42.74MB) are also image layers: deleting the record frees nothing while `lab/big:1` still holds the layer. Only the **Private** 16.38kB would really be freed, and that is what `docker system df` reports.
- `docker buildx du` counts all of it as `Reclaimable`, because the cache itself can drop every record.

Every field of a record, with `--verbose` and a filter (the builder filters are explained below):

```console runnable
$ docker buildx du --verbose --filter type=exec.cachemount
ID:           eud9ocd1nowfboqujvzcurbqv
Created at:   2026-09-30 09:22:04.904080923 +0000 UTC
Mutable:      true
Reclaimable:  true
Shared:       false
Size:         8.192kB
Description:  cached mount /cache from exec /bin/sh -c echo hi > /cache/x with id "//cache"
Usage count:  2
Last used:    Less than a second ago
Type:         exec.cachemount
```

### What `docker system df` does not show

The files on the daemon's side, in its root directory:

```console runnable
$ docker info --format '{{.DockerRootDir}} {{.Driver}}'
/var/lib/docker overlayfs
$ sudo sh -c 'du -sh /var/lib/docker/* 2>/dev/null' | sort -h
4.0K	/var/lib/docker/engine-id
4.0K	/var/lib/docker/runtimes
4.0K	/var/lib/docker/swarm
4.0K	/var/lib/docker/tmp
12K	/var/lib/docker/plugins
28K	/var/lib/docker/image
56K	/var/lib/docker/network
116K	/var/lib/docker/containers
196K	/var/lib/docker/buildkit
5.0M	/var/lib/docker/volumes
64M	/var/lib/docker/rootfs
231M	/var/lib/docker/containerd
```

- **`containerd`**: the containerd image store: compressed image blobs, their unpacked snapshots, and the build cache's snapshots. The driver `overlayfs` is containerd's snapshotter.
- **`rootfs`**: where the root filesystems of running containers are mounted. `du` walks through `web`'s mounted filesystem (64 MiB, about `web`'s `virtual 66.8MB`; `du -h` rounds up), bytes that really live in `containerd`: `du` counts them twice.
- **`volumes`**: the 5.0 MiB of the two volumes.
- **`containers`**: each container's configuration and **logs**.
- **`buildkit`**: BuildKit's own state; its cache data is in containerd's snapshots.

Logs are the classic surprise. A container that prints 2 MB of `hello` lines:

```console runnable
$ docker info --format '{{.LoggingDriver}}'
json-file
$ docker run -d --name chatty alpine:3.22 sh -c 'yes hello | head -c 2000000; sleep 3600' >/dev/null && sleep 3 && docker ps --size --filter name=chatty --format '{{.Names}} {{.Size}}'
chatty 4.1kB (virtual 9.23MB)
$ sudo du -h $(docker inspect -f '{{.LogPath}}' chatty)
25M	/var/lib/docker/containers/2f54c60c2e1db23397a57e0c6f1b2cffdcc3f93d4b76cd425a84e2d0637dd227/2f54c60c2e1db23397a57e0c6f1b2cffdcc3f93d4b76cd425a84e2d0637dd227-json.log
$ docker system df --format '{{.Type}} {{.Size}}' | grep Containers
Containers 86.02kB
```

- The `json-file` driver writes every line as a JSON object (`{"log":"hello\n","stream":"stdout","time":"…"}`), so 2 MB of six-byte lines became a file of about 24 MiB (`du -h` rounds up to `25M`).
- The container's `SIZE` is 4.1kB and `docker system df` says 86.02kB for all containers: **logs are not counted**, and no prune removes them while the container exists.
- The fix is a cap. `max-size` rotates the file, `max-file` keeps that many:

```console runnable
$ docker run -d --name quiet --log-opt max-size=500k --log-opt max-file=2 alpine:3.22 sh -c 'yes hello | head -c 2000000; sleep 3600' >/dev/null && sleep 3 && sudo ls -l $(dirname $(docker inspect -f '{{.LogPath}}' quiet)) | grep json.log
-rw-r----- 1 root root 292068 Sep 30 09:21 29a456d94aa055dd2f39c094f174068fe24a26b2ecd05a9e377b38d0d0bac480-json.log
-rw-r----- 1 root root 500004 Sep 30 09:21 29a456d94aa055dd2f39c094f174068fe24a26b2ecd05a9e377b38d0d0bac480-json.log.1
```

At most two files of about 500 kB (`500k` is 500,000 bytes); older lines are gone. Set it for every container in `daemon.json` with `"log-opts": {"max-size": "10m", "max-file": "3"}`; [[debugging]] covers logging drivers and [[engine-administration]] the daemon configuration.

## Seeing what a prune would remove

Prune commands have no dry run. The positive filters of the listing commands show the same set:

```console runnable
$ docker volume ls --filter dangling=true
DRIVER    VOLUME NAME
local     63cc0c801effa7e4b15794ea8908f98777cfaefd672a2c96eb1f0eec09ac330f
local     data
$ docker network ls --filter dangling=true
NETWORK ID     NAME      DRIVER    SCOPE
7c80387e023a   labnet    bridge    local
$ docker image ls --filter dangling=true
IMAGE        ID             DISK USAGE   CONTENT SIZE   EXTRA
<untagged>   fc82a7f43063       21.7MB         4.13MB        
```

- `dangling=true` means unused for volumes and networks, and untagged for images. The volume list includes the named `data`, which `docker volume prune` skips unless given `-a`.
- Negative filters (`label!=…`) cannot be previewed: "`docker image ls` doesn't support negative filtering, so it difficult to predict what images will actually be removed" (from the reference).

Without `-f` every prune asks first. Answering `n` shows the warning and changes nothing:

```console runnable
$ echo n | docker system prune; echo "exit $?"
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all dangling images
  - unused build cache

Are you sure you want to continue? [y/N] exit 0
$ echo n | docker system prune -a --volumes; echo "exit $?"
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all anonymous volumes not used by at least one container
  - all images without at least one container associated to them
  - all build cache

Are you sure you want to continue? [y/N] exit 0
```

The list is the exact scope: `-a` turns "dangling images" into "images without at least one container", and `--volumes` adds anonymous volumes only. Scripts need `-f`, or they wait for an answer (here `echo` supplied it).

## Each prune, one at a time

### Containers

"A stopped container's writable layers still take up disk space" (from the docs). `docker container prune` removes stopped containers, and the filters narrow that:

```console runnable
$ docker container prune -f --filter label=lifecycle=temp
Deleted Containers:
d6fb14047e224001bd3ecd5431faace14fd1e3ab0acdeb6e52776e0adb03d97c

Total reclaimed space: 4.096kB
$ docker container prune -f --filter until=1h
Total reclaimed space: 0B
$ docker container prune -f
Deleted Containers:
f49e11b35c6b3be1982544b6b813cfec664816b731ce63aac197f767740e8f11

Total reclaimed space: 5.247MB
$ docker ps -a --format '{{.Names}} {{.Status}}'
web Up 37 seconds
```

- The label filter deleted `done2` only (its 4.096kB).
- `until=1h` means "created more than an hour ago": nothing qualified.
- Without a filter, every stopped container: `done1`, with its 5.247MB layer. The running `web` is never a candidate.

### Volumes

"Volumes are never removed automatically, because to do so could destroy data" (from the docs). By default `docker volume prune` removes only **anonymous** unused volumes:

```console runnable
$ docker volume prune -f
Deleted Volumes:
63cc0c801effa7e4b15794ea8908f98777cfaefd672a2c96eb1f0eec09ac330f

Total reclaimed space: 2.097MB
$ docker volume ls
DRIVER    VOLUME NAME
local     data
$ docker volume create --label keep=yes precious
precious
$ docker volume prune -af --filter 'label!=keep'
Deleted Volumes:
data

Total reclaimed space: 3.146MB
$ docker volume ls
DRIVER    VOLUME NAME
local     precious
```

- The anonymous volume `anonsrc` left behind went (2.097MB); the named `data` stayed.
- `-a` makes named volumes candidates too, and `label!=keep` protects the ones labelled `keep`: `data` was deleted, `precious` was not. Labelling volumes you care about makes `-a` safer; [[storage]] covers volumes in depth.

### Networks

Networks take almost no disk, but "they do create `iptables` rules, bridge network devices, and routing table entries" (from the docs):

```console runnable
$ docker network prune -f
Deleted Networks:
labnet
$ docker network ls --format '{{.Name}} {{.Driver}}'
bridge bridge
host host
none null
```

The predefined `bridge`, `host` and `none` networks are never pruned.

### Images

By default only **dangling** images: "A dangling image is one that isn't tagged, and isn't referenced by any container" (from the docs).

```console runnable
$ docker image prune -f
Deleted Images:
untagged: sha256:fc82a7f430633e27c89cd9f93712ab4a8e70c89f054d913319b952252f268d92
deleted: sha256:fc82a7f430633e27c89cd9f93712ab4a8e70c89f054d913319b952252f268d92
deleted: sha256:19d0a1a51c3f6f20cb068ec34c1a0a4a6d076f9a3193307e3818f2da4e39559c
deleted: sha256:22c2970771f1e1d92b6992fe3cdf9de916bc7f565dfffc7ebb47d0858d225e91

Total reclaimed space: 8.397MB
```

With the containerd image store an image is an index with manifests. The three `deleted` lines of another dangling build, matched against what `docker save` shows of it:

```console runnable
$ docker build -q . | tee id.txt
sha256:ede0e8d755f02838cc7f8ab25563cda1910a7967c3f1ea37f33bc81db1f8977c
$ docker save $(cat id.txt) | tar -xO index.json | jq -c '.manifests[] | {digest, mediaType}'
{"digest":"sha256:ede0e8d755f02838cc7f8ab25563cda1910a7967c3f1ea37f33bc81db1f8977c","mediaType":"application/vnd.oci.image.index.v1+json"}
$ docker save $(cat id.txt) | tar -xO blobs/sha256/$(cat id.txt | cut -c8-) | jq -c '.manifests[] | {digest, mediaType, platform}'
{"digest":"sha256:62179f81832dbc24518f1a9ff633ff43c650495602fb032deb287f11a7ce4943","mediaType":"application/vnd.oci.image.manifest.v1+json","platform":{"architecture":"arm64","os":"linux"}}
{"digest":"sha256:cbb232f7c5be419685287521917ee941624725d4f937f3f2ddd74d741167c3b2","mediaType":"application/vnd.oci.image.manifest.v1+json","platform":{"architecture":"unknown","os":"unknown"}}
$ docker image prune -f
Deleted Images:
untagged: sha256:ede0e8d755f02838cc7f8ab25563cda1910a7967c3f1ea37f33bc81db1f8977c
deleted: sha256:ede0e8d755f02838cc7f8ab25563cda1910a7967c3f1ea37f33bc81db1f8977c
deleted: sha256:62179f81832dbc24518f1a9ff633ff43c650495602fb032deb287f11a7ce4943
deleted: sha256:cbb232f7c5be419685287521917ee941624725d4f937f3f2ddd74d741167c3b2

Total reclaimed space: 12.32kB
```

The index `ede0…`, the `linux/arm64` image manifest `6217…` and the attestation manifest `cbb2…` (platform `unknown/unknown`). The reclaimed 12.32kB is the one small layer: the Alpine layer under it is still used by `alpine:3.22`.

`-a` removes "all images without at least one container associated to them" (from the docs), tagged or not. A stopped container counts:

```console runnable
$ docker build -q --label stage=old -t lab/old:1 . && sed -i 's/1/2/' Dockerfile && docker build -q --label stage=old -t lab/old:2 .
sha256:a223526a07a13480043b5a6854eb6c8ec4a2a3b9cf17dc7bfc7c270db0b27f50
sha256:61c3e88993194f2436839e52f3bc4a9626d10d6404eac6eb981a129fcdd81f31
$ docker create --name holder lab/old:2
3611224f81de1e0a6071c48eda17143ccd0a9df669ce150045ae8d68a65e7688
$ docker image ls --filter label=stage=old --format '{{.Repository}}:{{.Tag}} {{.CreatedSince}}'
lab/old:1 Less than a second ago
lab/old:2 Less than a second ago
$ docker image prune -af --filter label=stage=old --filter until=1h
Total reclaimed space: 0B
$ docker image prune -af --filter label=stage=old
Deleted Images:
untagged: lab/old:1
deleted: sha256:a223526a07a13480043b5a6854eb6c8ec4a2a3b9cf17dc7bfc7c270db0b27f50
deleted: sha256:b378c478742aef7a782f92af45aaae04813baaca70939f12a0133eb598f2c4b1
deleted: sha256:d4135560a7589d7c47eca26041293f014431dbb0ddbad5e20a88f8ffa8e95a05

Total reclaimed space: 12.54kB
$ docker image ls --filter label=stage=old --format '{{.Repository}}:{{.Tag}}'
lab/old:2
```

- `label=stage=old` plus `until=1h`: both must hold ("Multiple filters with **different keys** are combined using AND logic", from the reference), and the images were seconds old, so nothing went.
- With the label alone, `lab/old:1` was untagged and deleted; `lab/old:2` stayed because the **stopped** container `holder` uses it.
- `until` for images is the image's creation time, which for a pulled image is when its publisher built it: `alpine:3.22` showed `12 days ago` above although it had been pulled seconds earlier. `docker image prune -a --filter until=240h` can delete a base image pulled a minute ago.

### Build cache

`docker builder prune` is Buildx's `docker buildx prune`, which "removes the build cache for the currently selected builder" (from the docs):

```console runnable
$ docker builder prune --help | head -20
Usage:  docker buildx prune

Remove build cache

Options:
  -a, --all                    Include internal/frontend images
      --builder string         Override the configured builder instance
                               (default "default")
  -D, --debug                  Enable debug logging
      --filter filter          Provide filter values
  -f, --force                  Do not prompt for confirmation
      --max-used-space bytes   Maximum amount of disk space allowed to
                               keep for cache
      --min-free-space bytes   Target amount of free disk space after pruning
      --reserved-space bytes   Amount of disk space always allowed to
                               keep for cache
      --timeout duration       Override the default timeout for loading
                               builder status (default 20s)
      --verbose                Provide a more verbose output
```

The node's cache before, and three prunes:

```console runnable
$ docker buildx du
ID                           RECLAIMABLE   SIZE       LAST ACCESSED
503ldvfc903cbvo66dzo424fg*   true          4.096kB    About a minute ago
hmczlmd3hrtfxhw8fxdyoprsg*   true          4.096kB    12 seconds ago
jh3vlxhxwd19ct8sij6x3mxd4*   true          4.096kB    About a minute ago
jlmr12jc0nrjb2p0roeqz75kf*   true          8.192kB    About a minute ago
uzqexywqbas7ztviogavoc2dh*   true          8.192kB    12 seconds ago
kvbqhtjsvoszszgb65qq95wh2    true          8.224kB*   About a minute ago
mlbkv7esqjxf5jldy3cqnb1bi    true          12.38kB    13 seconds ago
mp1vq1zs1rkguxv46hcfkmvdq    true          12.38kB    13 seconds ago
1bzn8uxymtgfy0r1wkj77ohvi    true          12.39kB    12 seconds ago
pfn5gf8qyppobo9d955yii76z    true          8.405MB    About a minute ago
hd0e99vy4wg6babgz4ax62pul    true          13.33MB*   12 seconds ago
11oi5fis4e2y8vzgig11tan8d    true          21MB*      About a minute ago
Shared:		34.34MB
Private:	8.471MB
Reclaimable:	42.81MB
Total:		42.81MB
$ docker builder prune -f --filter type=exec.cachemount
ID						RECLAIMABLE	SIZE		LAST ACCESSED
503ldvfc903cbvo66dzo424fg*              	true 		4.096kB   	About a minute ago
Total:	4.096kB
$ docker builder prune -f --filter until=24h
Total:	0B
$ docker builder prune -f
ID						RECLAIMABLE	SIZE		LAST ACCESSED
hmczlmd3hrtfxhw8fxdyoprsg*              	true 		4.096kB   	12 seconds ago
uzqexywqbas7ztviogavoc2dh*              	true 	8.192kB   	12 seconds ago
mlbkv7esqjxf5jldy3cqnb1bi               	true 	12.38kB   	13 seconds ago
mp1vq1zs1rkguxv46hcfkmvdq               	true 	12.38kB   	13 seconds ago
1bzn8uxymtgfy0r1wkj77ohvi               	true 	12.39kB   	12 seconds ago
jh3vlxhxwd19ct8sij6x3mxd4*              	true 	4.096kB   	About a minute ago
jlmr12jc0nrjb2p0roeqz75kf*              	true 	8.192kB   	About a minute ago
pfn5gf8qyppobo9d955yii76z               	true 	8.405MB   	About a minute ago
Total:	8.467MB
$ docker buildx du
ID                          RECLAIMABLE   SIZE       LAST ACCESSED
kvbqhtjsvoszszgb65qq95wh2   true          8.224kB*   About a minute ago
hd0e99vy4wg6babgz4ax62pul   true          13.33MB*   13 seconds ago
11oi5fis4e2y8vzgig11tan8d   true          21MB*      About a minute ago
Shared:		34.34MB
Private:	0B
Reclaimable:	34.34MB
Total:		34.34MB
```

- `type=exec.cachemount` removed just the cache mount (`RUN --mount=type=cache`). The other types are `internal`, `frontend`, `source.local`, `source.git.checkout` and `regular` (from the reference).
- **`until` means something else here**: "keep records that have been used in the last duration time" (from the reference). Everything had been used within 24 hours, so `0B`.
- Without filters it removed every **private** record (8.467MB). The shared ones, which are image layers, stayed.

`-a` removes everything, and the result shows why shared records do not count as reclaimable:

```console runnable
$ docker builder prune -af
ID						RECLAIMABLE	SIZE		LAST ACCESSED
11oi5fis4e2y8vzgig11tan8d               	true 		21MB      	About a minute ago
kvbqhtjsvoszszgb65qq95wh2               	true 	8.224kB   	About a minute ago
hd0e99vy4wg6babgz4ax62pul               	true 	13.33MB   	13 seconds ago
Total:	34.34MB
$ docker buildx du
ID        RECLAIMABLE   SIZE      LAST ACCESSED
Reclaimable:	0B
Total:		0B
```

It reports `Total: 34.34MB`, but the 21MB and 13.33MB records were `lab/big:1`'s layers, and the image still has them. The images' `SIZE` at the end of the lesson is 197.2MB, 8.4MB less than at the start: exactly the dangling image, and none of these 34.34MB. The next build of that Dockerfile starts with an empty cache, and the disk is no emptier.

The size-based flags delete the least recently used records until a limit holds:

```console runnable
$ docker rmi lab/lru:6 lab/lru:12 >/dev/null && docker buildx du
ID                           RECLAIMABLE   SIZE       LAST ACCESSED
1arecr9zu7zdwv6qhob795qrg*   true          4.096kB    Less than a second ago
tfcpam2cglfmltjw3f68t208j*   true          8.192kB    Less than a second ago
necgqsbu884czzlaekwscudv9    true          4.123MB*   Less than a second ago
su63dwnauifhb793ato4a164g    true          6.306MB    Less than a second ago
nbt7clkmzca7wrsnhwzznib7w    true          12.6MB     Less than a second ago
Shared:		4.123MB
Private:	18.92MB
Reclaimable:	23.04MB
Total:		23.04MB
$ docker builder prune -f --max-used-space 10mb
ID						RECLAIMABLE	SIZE		LAST ACCESSED
su63dwnauifhb793ato4a164g               	true 		6.306MB   	Less than a second ago
nbt7clkmzca7wrsnhwzznib7w               	true 	12.6MB    	Less than a second ago
Total:	18.91MB
$ docker buildx du
ID                           RECLAIMABLE   SIZE       LAST ACCESSED
1arecr9zu7zdwv6qhob795qrg*   true          4.096kB    Less than a second ago
tfcpam2cglfmltjw3f68t208j*   true          8.192kB    Less than a second ago
necgqsbu884czzlaekwscudv9    true          4.123MB*   Less than a second ago
Shared:		4.123MB
Private:	12.29kB
Reclaimable:	4.135MB
Total:		4.135MB
```

- `--max-used-space`: "If the cache is using more disk space than this value, the least recently used cache records are deleted until the total used space is less than or equal to the specified value" (from the reference). 23.04MB had to get under 10MB, so both private records went, leaving 4.135MB.
- `--min-free-space` deletes until the disk has that much free, and `--reserved-space` is an amount the cache may always keep.

BuildKit also does this by itself. The policies of the `docker` driver's builder on this node:

```console runnable
$ docker buildx inspect default | sed -n '/GC Policy/,$p'
GC Policy rule#0:
 All:            false
 Filters:        type==source.local type==exec.cachemount type==source.git.checkout
 Keep Duration:  48h0m0s
 Max Used Space: 2.96GiB
GC Policy rule#1:
 All:            false
 Keep Duration:  1440h0m0s
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
GC Policy rule#2:
 All:            false
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
GC Policy rule#3:
 All:            true
 Reserved Space: 21.42GiB
 Max Used Space: 166.7GiB
 Min Free Space: 41.91GiB
```

Rule 0 drops local contexts, cache mounts and Git checkouts unused for 48 hours once they exceed 2.96GiB; rule 1 anything unused for 60 days (1440h); rules 2 and 3 enforce the size limits, unshared records first. The sizes are derived from the disk. The lesson on build garbage collection in [[multi-platform-and-cache]] configures them in `daemon.json`.

## Everything at once: `docker system prune`

"A shortcut that prunes images, containers, networks, and unused build cache (including BuildKit cache mounts). Volumes aren't pruned by default" (from the docs). A stopped container, an unused network, a dangling image, an unused named volume and an orphaned anonymous volume, then:

```console runnable
$ docker system prune -f
Deleted Containers:
320a7c6b70488d151cbb3e2023031bc072f9a8be263a5def26034af176a75688

Deleted Networks:
unused-net

Deleted Images:
untagged: sha256:6f1791895bbdee1c8dce3faf4fcf56929cf29d5b206f0c61c5756b836acbe86b
deleted: sha256:6f1791895bbdee1c8dce3faf4fcf56929cf29d5b206f0c61c5756b836acbe86b
deleted: sha256:f69d44a56ee739c4954ba9a8a80965ab367b9aa73bea42ffc9661146dd4fae1c
deleted: sha256:166743c0c4a152af1ddbb02fd0f2792bb59fb56ec85a310faa55660ed97f2781

Deleted build cache objects:
tfcpam2cglfmltjw3f68t208j
oqmecs29c8vrgasstyjm85kx9
p7525wutqqmdzwkmsrpk78c70
1arecr9zu7zdwv6qhob795qrg
4bh4waf74gcj6k1pud7r8kdkv

Total reclaimed space: 53.37kB
$ docker system prune -f --volumes
Deleted Volumes:
260a2af7cb88593cac1585d8e0e8f571ffcdc185d249918ccac57134319171fe

Total reclaimed space: 0B
$ docker volume ls --format '{{.Name}}'; docker image ls --format '{{.Repository}}:{{.Tag}}'
named-unused
lab/big:1
registry:3
nginx:alpine
alpine:3.22
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          4         1         197.2MB   90MB (45%)
Containers      1         1         81.92kB   0B (0%)
Local Volumes   1         0         0B        0B
Build Cache     1         0         4.123MB   0B
```

- The output has one section per kind, and build cache records are listed by ID.
- `--volumes` removed the anonymous volume only. `named-unused` stays: "Named unused volumes are left alone; use `docker volume prune --all` if you intend to delete those too" (from the docs).
- `lab/big:1` and `registry:3` are tagged and unused: kept without `-a`. They are the 90MB still reclaimable.

| Command | Removes by default | Adds |
| --- | --- | --- |
| `docker container prune` | stopped containers | |
| `docker image prune` | dangling images | `-a`: every image no container (running or stopped) uses |
| `docker volume prune` | unused anonymous volumes | `-a`: unused named volumes |
| `docker network prune` | networks no container uses | |
| `docker builder prune` | unshared build cache records | `-a`: all records, shared ones too, and internal and frontend images |
| `docker system prune` | stopped containers, unused networks, dangling images, unused build cache | `-a`: unused images; `--volumes`: unused anonymous volumes |

```quiz
id: system-prune
question: What does `docker system prune -f` NOT remove?
options:
  - Stopped containers
  - Dangling images
  - text: Named volumes, and tagged images that no container uses
    correct: true
  - Unused build cache
explain: "`-a` adds unused images, `--volumes` adds anonymous volumes; named volumes need `docker volume prune -a` or `docker volume rm`."
```

```quiz
id: image-prune-a
question: "`lab/old:2` has no running container, only a stopped one. Does `docker image prune -af` remove it?"
options:
  - text: "No: any container, running or stopped, keeps its image"
    correct: true
  - "Yes, because nothing runs it"
  - "Yes, and the stopped container too"
  - "Only if it is dangling"
explain: "The run above kept `lab/old:2` while `holder` existed. Remove the container first, or prune containers before images."
```

```quiz
id: cache-reclaimable
question: "`docker system df` shows Build Cache 42.76MB but RECLAIMABLE 16.38kB. Why so little?"
options:
  - text: "Most records are shared with images; deleting them frees nothing while the images exist"
    correct: true
  - "The cache is in use by a running build"
  - "Cache mounts can never be pruned"
  - "system df only counts the last build"
explain: "`docker buildx du` shows Shared and Private; only the Private part would free disk."
```

```quiz
id: logs-hidden
question: "The disk is full but `docker system df` shows little. A container prints many lines per second. Where is the space?"
options:
  - text: "In its log file under `/var/lib/docker/containers/<id>/`, which `system df` does not count"
    correct: true
  - "In its writable layer"
  - "In the build cache"
  - "In an anonymous volume"
explain: "Set `max-size` and `max-file` for the `json-file` driver, per container or in `daemon.json`."
```

## Filters

All prune commands except `builder prune` take the same two filters (from the reference):

- **`until`**: "only remove containers, images, and networks created before given timestamp". A Go duration (`10m`, `1h30m`, `24h`), a Unix timestamp, or a date such as `2006-01-02T15:04:05`, relative to the daemon's clock. `docker volume prune` has no `until`.
- **`label`**: `label=<key>`, `label=<key>=<value>`, `label!=<key>` or `label!=<key>=<value>`, for containers, images, networks and volumes.

The docs say filters with different keys are ANDed and "Multiple filters with the **same key** are combined using OR logic. An item is pruned if it matches any of the values for that key". The Engine does something else for labels:

```console runnable
$ docker ps -a --filter label=a --filter label=b --format '{{.Names}}'
c-ab
$ docker container prune -f --filter label=a --filter label=b
Deleted Containers:
288fcb7634e46746ca50a37de654f99181202d3ec2f3e0affacd300b6edd57de

Total reclaimed space: 4.096kB
$ docker ps -a --format '{{.Names}}' | sort
c-a
c-b
c-none
web
$ docker container prune -f --filter 'label!=a'
Deleted Containers:
202131e00f56cb884a7faaf262a92bbf053e67ae0ccd627f89067804c4993cd8
fb69274223c6d7e31b92544809161aef6e5ebea3ab8a8d92fddde35e95099d99

Total reclaimed space: 8.192kB
$ docker ps -a --format '{{.Names}}' | sort
c-a
web
```

- Four stopped containers: `c-a` (label `a`), `c-b` (`b`), `c-ab` (both) and `c-none`. Two label filters deleted `c-ab` only: **AND**. `docker ps` with the same filters shows the same one, so `ps` previews it correctly.
- `label!=a` deleted `c-b` and `c-none`, everything without `a`.

Volumes behave the same:

```console runnable
$ docker volume prune -af --filter label=a --filter label=b
Deleted Volumes:
v-ab

Total reclaimed space: 0B
$ docker volume ls --format '{{.Name}}' | sort
precious
v-a
v-b
```

To prune "a or b", run two commands.

`docker builder prune` has its own syntax: `<key><op><value>` with `=`, `!=` and `~=` (a regular expression), keys such as `until`, `id`, `description`, `type`, `inuse`, `shared` and `private`, and "Multiple `--filter` flags are ANDed together" (from the reference).

```quiz
id: label-and
question: "Which stopped containers does `docker container prune -f --filter label=team=a --filter label=env=test` remove?"
options:
  - text: "Those with both labels"
    correct: true
  - "Those with either label"
  - "Those with neither label"
  - "It is an error to repeat --filter"
explain: "Label filters are ANDed, as the run above showed with c-ab. Preview with `docker ps -a` and the same filters."
```

## Automating it

A weekly job on a build or development host:

```bash
#!/bin/sh
set -e
docker container prune -f --filter label=lifecycle=temp
docker image prune -f
docker volume prune -f                          # anonymous only
docker builder prune -f --filter until=72h      # cache unused for 3 days
```

- Everything here is either temporary by label or has no name.
- Never run `docker system prune -a --volumes` unattended. On production hosts, clean up after deployments rather than on a timer, and never prune named volumes automatically.
- Cap logs in `daemon.json`, and let BuildKit's garbage collection cap the cache.

```command
id: prune-label-cmd
question: Without a prompt, remove every stopped container labeled `lifecycle=temp`.
accept:
  - docker container prune -f --filter label=lifecycle=temp
  - docker container prune --force --filter label=lifecycle=temp
  - docker container prune -f --filter "label=lifecycle=temp"
  - docker container prune --filter label=lifecycle=temp -f
pattern: '^docker container prune ((-f|--force) --filter[ =]"?label=lifecycle=temp"?|--filter[ =]"?label=lifecycle=temp"? (-f|--force))$'
```

```mistakes Common mistakes
- **`docker system prune -a --volumes` in a cron job.** One day it deletes what someone needed.
- **Pruning without measuring**, then wondering where the space went. Run `docker system df -v` and `docker buildx du` first.
- **Forgetting logs.** `docker system df` does not count them; set `max-size` and `max-file`.
- **Trusting build cache "reclaimed" numbers.** Records shared with images free nothing while the images exist.
- **`until` on images meaning "pulled before".** It is the image's creation time, set by whoever built it.
- **`until` on build cache meaning "created before".** It keeps records *used* within the duration.
- **Two label filters expected to mean "either".** They mean "both"; run two prunes.
- **No labels on temporary objects**, so cleanups cannot tell them apart.
- **Forgetting `-f` in scripts**, which then wait for an answer.
- **`docker rm` without `-v`** for containers with anonymous volumes, which leaves the volumes behind.
```

## Practice

```task
id: junk
title: Prune by label
goal: |
  Create three stopped containers `junk1`, `junk2` and `junk3` from `alpine:3.22` (running `true`) with the label `lab=junk`, and one stopped container `keeper` without it. Then remove only the labeled ones with a prune command.
checks:
  - name: No junk containers are left, keeper remains
    run: docker ps -aq --filter label=lab=junk | wc -l; docker inspect -f '{{.State.Status}}' keeper
    expect: |-
      0
      exited
solution: |
  for i in 1 2 3; do docker run --label lab=junk --name junk$i alpine:3.22 true; done
  docker run --name keeper alpine:3.22 true
  docker container prune -f --filter label=lab=junk
```

```task
id: dangling
title: Remove dangling images only
goal: |
  The button below builds two images without a tag, which leaves them dangling, and one tagged image `keepme:1` that no container uses. Remove the dangling images, and nothing else.
setup: |
  mkdir -p /home/learner/lab/m11/dangling && cd /home/learner/lab/m11/dangling
  for v in a b; do printf 'FROM alpine:3.22\nRUN echo %s > /v\n' "$v" > Dockerfile; docker build -q . >/dev/null; done
  printf 'FROM alpine:3.22\nRUN echo keep > /v\n' > Dockerfile; docker build -q -t keepme:1 . >/dev/null
checks:
  - name: No dangling images are left
    run: docker image ls -q --filter dangling=true | wc -l
    expect: "0"
  - name: keepme:1 is still there
    run: docker image inspect -f '{{index .RepoTags 0}}' keepme:1
    expect: keepme:1
solution: |
  docker image prune -f
```

```exercise
id: weekly-cleanup
title: A cleanup that cannot hurt
prompt: |
  Write `cleanup.sh` for a shared development host. It must, without prompts:

  - remove stopped containers labeled `lifecycle=temp`
  - remove dangling images
  - remove unused anonymous volumes

  and must **not** remove unlabeled containers, tagged images, or named volumes. The checker prepares one of each.
file: /home/learner/lab/m11/cleanup.sh
lang: shell
starter: |
  #!/bin/sh
  # weekly cleanup
lint:
  - name: Never prunes everything at once
    not: 'system prune.*(-a|--all)'
before: |
  docker rm -f t-temp t-keep >/dev/null 2>&1
  docker volume rm -f named-keep >/dev/null 2>&1
  docker run --name t-temp --label lifecycle=temp alpine:3.22 true
  docker run --name t-keep alpine:3.22 true
  docker volume create named-keep >/dev/null
  docker create --name anon-src -v /scratch alpine:3.22 >/dev/null && docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' anon-src > /tmp/anon-vol && docker rm anon-src >/dev/null
  mkdir -p /tmp/dang && cd /tmp/dang && printf 'FROM alpine:3.22\nRUN echo dangling > /v\n' > Dockerfile && docker build -q . >/dev/null
  printf 'FROM alpine:3.22\nRUN echo tagged > /v\n' > Dockerfile && docker build -q -t tagged-keep:1 . >/dev/null
checks:
  - name: The script runs
    run: sh /home/learner/lab/m11/cleanup.sh >/dev/null 2>&1; echo done
    expect: done
  - name: The temporary container, the dangling image and the anonymous volume are gone
    run: docker ps -aq --filter name=t-temp | wc -l; docker image ls -q --filter dangling=true | wc -l; docker volume inspect "$(cat /tmp/anon-vol)" >/dev/null 2>&1 && echo anon-left || echo anon-gone
    expect: |-
      0
      0
      anon-gone
  - name: The unlabeled container, the tagged image and the named volume remain
    run: docker inspect -f '{{.Name}}' t-keep; docker image inspect -f '{{index .RepoTags 0}}' tagged-keep:1; docker volume inspect -f '{{.Name}}' named-keep
    expect: |-
      /t-keep
      tagged-keep:1
      named-keep
solution: |
  #!/bin/sh
  # weekly cleanup
  docker container prune -f --filter label=lifecycle=temp
  docker image prune -f
  docker volume prune -f
```
