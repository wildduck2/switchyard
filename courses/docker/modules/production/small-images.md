---
id: small-images
title: Small and lean images
summary: "Smaller images pull faster, start faster, cost less to store, and carry fewer packages that can be vulnerable. This lesson measures everything: the three sizes Docker reports (disk usage, content size, and each layer unpacked) and where they come from; what seven common base images weigh and contain; why a file deleted in a later layer, or a `chmod` in a later `RUN`, still costs its full size; what `apk --no-cache`, `--no-install-recommends` and pip's cache change, with the missing certificates that `--no-install-recommends` can cause; and multi-stage builds that take a 439 MB image down to 79 MB, onto `scratch` and distroless."
minutes: 30
objectives:
  - Read an image's size three ways, from `docker images`, `docker history` and the manifest, and know which one a pull downloads
  - Choose a base image by what it contains, such as the C library, a shell, a package manager, certificates and users
  - Keep files out of layers with one `RUN` per create-and-delete, `COPY --chmod`/`--chown`, package manager flags, and cache and bind mounts
  - Ship only the result with a multi-stage build, including on `scratch` and distroless, and know why a binary copied there may not start
sources:
  - title: Building best practices
    url: https://docs.docker.com/build/building/best-practices/
  - title: "Building best practices: choose the right base image"
    url: https://docs.docker.com/build/building/best-practices/#choose-the-right-base-image
  - title: "Building best practices: don't install unnecessary packages"
    url: https://docs.docker.com/build/building/best-practices/#dont-install-unnecessary-packages
  - title: "Building best practices: apt-get"
    url: https://docs.docker.com/build/building/best-practices/#apt-get
  - title: "Building best practices: ADD or COPY"
    url: https://docs.docker.com/build/building/best-practices/#add-or-copy
resources:
  - title: "docker image ls"
    url: https://docs.docker.com/reference/cli/docker/image/ls/
    kind: reference
    note: "The columns, `--tree` and the filters used here."
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Explore each layer and see wasted space, such as files added and deleted later."
  - title: "distroless images"
    url: https://github.com/GoogleContainerTools/distroless
    kind: tool
    note: "Runtime-only base images for statically and dynamically linked applications, with `:nonroot` and `:debug` tags."
  - title: "Docker Hardened Images"
    url: https://docs.docker.com/dhi/
    kind: docs
    note: "Minimal bases with SBOMs, from Docker; [[supply-chain-security]] covers them."
---

## Why size matters

"When building your own image from a Dockerfile, ensure you choose a minimal base image that matches your requirements. A smaller base image not only offers portability and fast downloads, but also shrinks the size of your image and minimizes the number of vulnerabilities introduced through the dependencies" (from the docs). And: "Avoid installing extra or unnecessary packages just because they might be nice to have. For example, you don't need to include a text editor in a database image" (from the docs).

Every node that runs the image pulls it, every registry stores it, every scanner reads it. This lesson measures where the bytes come from, in a node with Docker Engine 29.8.1 and the containerd image store, on arm64.

## Three sizes

Seven images, pulled:

```console runnable
$ docker images
IMAGE                                      ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22                                5291449c3df7       13.4MB         4.21MB
busybox:latest                             fd7dc98638c8       6.22MB         1.92MB
debian:trixie-slim                         a99cfc517144        142MB         32.2MB
gcr.io/distroless/static-debian12:latest   d75cdd72874d       6.18MB          721kB
nginx:alpine                               df221db836e1       93.9MB         27.1MB
node:22-slim                               43ac6c60b8f8        349MB         82.5MB
python:3.12-alpine                         4c47124a8391       79.5MB         19.2MB
```

- **`CONTENT SIZE`** is the size of the blobs in the content store: the compressed layers, the config and the manifests, as they came from the registry. A pull downloads this much, a push uploads it.
- **`DISK USAGE`** is that plus the **unpacked** layers, the snapshots containers start from. The daemon adds them up (from the source): "totalSize is the size of the image's packed layers and snapshots (unpacked layers) combined."
- **`EXTRA`** shows `U` when a container uses the image ("In Use", from the CLI's source).

`docker image inspect` and the `{{.Size}}` placeholder give the same total, `docker history` the unpacked size of each layer, and the manifest the compressed size of each layer:

```console runnable
$ docker image inspect -f '{{.Size}}' alpine:3.22
13328448
$ docker history alpine:3.22
IMAGE          CREATED       CREATED BY                                      SIZE      COMMENT
5291449c3df7   12 days ago   CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      12 days ago   ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …   9.2MB     buildkit.dockerfile.v0
$ crane manifest --insecure --platform linux/arm64 mirror:5000/library/alpine:3.22 | jq '.layers[] | {mediaType, size}'
{
  "mediaType": "application/vnd.oci.image.layer.v1.tar+gzip",
  "size": 4123084
}
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       13.4MB         4.21MB
├─ linux/amd64          3e9b4b680bfc           0B             0B
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

- Alpine has one layer: 9.2 MB unpacked, 4,123,084 bytes as gzip. 9.2 MB + 4.12 MB is the 13.3 MB of `Size`.
- `crane manifest` reads the manifest from the node's registry mirror; `docker buildx imagetools inspect --raw` shows the same from a registry. Each layer's `size` is what gets downloaded.
- `--tree` lists the platforms of the image's index. Only `linux/arm64/v8` was pulled; the other seven cost nothing here.
- `CONTENT SIZE` at the top (4.21 MB) is more than the platform's 4.12 MB. The Engine API's image list, with `manifests=1`, shows why: the pull also fetched the attestation manifest (the image's SBOM and provenance) for that platform, 86,582 bytes.

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/images/json?manifests=1' | jq -c '.[] | select(.RepoTags[0] == "alpine:3.22") | .Manifests[] | select(.Available) | {Kind, Size: .Size.Content, For: .AttestationData.For}'
{"Kind":"image","Size":4124736,"For":null}
{"Kind":"attestation","Size":86582,"For":"sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f"}
```

- Docker writes sizes in decimal units: 1 MB is 1,000,000 bytes.

`docker system df` sums everything:

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          7         0         676MB     662.4MB (97%)
Containers      0         0         0B        0B
Local Volumes   0         0         0B        0B
Build Cache     8         0         69.58MB   32.93kB
```

676 MB is less than the 690 MB of the `DISK USAGE` column, because layers shared between images are counted once. `nginx:alpine` is built on `alpine:3.22` and shares its layer; the API reports it as `SharedSize` when asked with `shared-size=1` (the list below was taken after the builds later in this lesson, which share layers with their bases too):

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/images/json?shared-size=1' | jq -c '.[] | select(.RepoTags[0] | test("^(debian|node|nginx|python|alpine|busybox|gcr)")) | {tag: .RepoTags[0], Size, SharedSize}'
{"tag":"node:22-slim","Size":348571463,"SharedSize":0}
{"tag":"nginx:alpine","Size":93853879,"SharedSize":13501963}
{"tag":"debian:trixie-slim","Size":141688901,"SharedSize":139704443}
{"tag":"python:3.12-alpine","Size":79521075,"SharedSize":78861950}
{"tag":"alpine:3.22","Size":13415030,"SharedSize":13326796}
{"tag":"busybox:latest","Size":6224125,"SharedSize":0}
{"tag":"gcr.io/distroless/static-debian12:latest","Size":6177010,"SharedSize":6171600}
{"tag":"gcr.io/distroless/static-debian12:nonroot","Size":6177026,"SharedSize":6171600}
```

`docker system df -v` prints the same per image. The cleanup lesson in this module goes through `docker system df` and pruning.

## Base images

What each one weighs and holds:

| Base | Content (pulled) | On disk | C library | Package manager | Shell |
| --- | --- | --- | --- | --- | --- |
| `gcr.io/distroless/static-debian12` | 721 kB | 6.18 MB | none | none | none |
| `busybox` | 1.92 MB | 6.22 MB | glibc | none | BusyBox `sh` |
| `alpine:3.22` | 4.21 MB | 13.4 MB | musl | `apk` | BusyBox `sh` |
| `python:3.12-alpine` | 19.2 MB | 79.5 MB | musl | `apk`, `pip` | BusyBox `sh` |
| `nginx:alpine` | 27.1 MB | 93.9 MB | musl | `apk` | BusyBox `sh` |
| `debian:trixie-slim` | 32.2 MB | 142 MB | glibc | `apt`, `dpkg` | `bash`, `dash` |
| `node:22-slim` | 82.5 MB | 349 MB | glibc | `apt`, `npm` | `bash`, `dash` |

The C library is the one to watch: a program compiled against glibc does not run on musl, and native modules (Python wheels, npm addons) are built for one of them. The dynamic loader shows which one an image has:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'ls /lib/ld-* /lib/*/ld-* 2>/dev/null; command -v apk apt-get dpkg bash; cat /etc/os-release 2>/dev/null | grep PRETTY'
/lib/ld-musl-aarch64.so.1
/sbin/apk
PRETTY_NAME="Alpine Linux v3.22"
$ docker run --rm busybox sh -c 'ls /lib/ld-* /lib/*/ld-* 2>/dev/null; command -v apk apt-get dpkg bash; cat /etc/os-release 2>/dev/null | grep PRETTY'
/lib/ld-linux-aarch64.so.1
$ docker run --rm python:3.12-alpine sh -c 'ls /lib/ld-* /lib/*/ld-* 2>/dev/null; command -v apk apt-get dpkg bash; cat /etc/os-release 2>/dev/null | grep PRETTY'
/lib/ld-musl-aarch64.so.1
/sbin/apk
PRETTY_NAME="Alpine Linux v3.24"
```

- `alpine:3.22`: musl's loader, `apk`, no `bash`.
- `busybox` (the default tag is the glibc build): glibc's loader, no package manager, no `/etc/os-release`.
- `python:3.12-alpine` is built on Alpine 3.24, not 3.22: a language image's `-alpine` tag follows its own Alpine version. Pin `python:3.12-alpine3.22` when it matters.
- The docs' advice on where bases come from: "When choosing an image, ensure it's built from a trusted source and keep it small", with Docker Official Images, Verified Publisher and Docker-Sponsored Open Source images as the trusted programs (from the docs).

### Distroless

Distroless images hold a runtime's dependencies and nothing to run commands with:

```console runnable
$ docker run --rm gcr.io/distroless/static-debian12 sh
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sh": executable file not found in $PATH

Run 'docker run --help' for more information
$ docker image inspect -f '{{.Config.User}} {{json .Config.Entrypoint}} {{json .Config.Cmd}}' gcr.io/distroless/static-debian12
0 null null
$ docker image inspect -f '{{json .Config.Env}}' gcr.io/distroless/static-debian12
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt"]
```

No `sh`, no `Entrypoint` or `Cmd` (so `docker create` without a command fails with `no command specified`), user 0. To look inside, copy a statically linked BusyBox into it (`busybox-static` from Alpine; the next section shows why it has to be static):

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS bb
RUN apk add --no-cache busybox-static

FROM gcr.io/distroless/static-debian12
COPY --from=bb /bin/busybox.static /busybox
ENTRYPOINT ["/busybox"]
$ docker build -q -t dl-look . > /dev/null && docker run --rm dl-look ls /
bin
boot
busybox
dev
etc
home
lib
proc
root
run
sbin
sys
tmp
usr
var
$ docker run --rm dl-look find /usr/bin /bin /sbin /usr/sbin -type f
$ docker run --rm dl-look ls /var/lib/dpkg/status.d
base-files
base-files.md5sums
ca-certificates
ca-certificates.md5sums
media-types
media-types.md5sums
netbase
netbase.md5sums
tzdata
tzdata.md5sums
$ docker run --rm dl-look cat /etc/passwd
root:x:0:0:root:/root:/sbin/nologin
nobody:x:65534:65534:nobody:/nonexistent:/sbin/nologin
nonroot:x:65532:65532:nonroot:/home/nonroot:/sbin/nologin
$ docker run --rm dl-look ls /etc/ssl/certs
ca-certificates.crt
$ docker run --rm dl-look find /usr/share/zoneinfo -type f | wc -l
900
$ docker run --rm dl-look du -sh /etc/ssl /usr/share/zoneinfo /usr/share/doc /var/lib/dpkg
228.0K	/etc/ssl
3.8M	/usr/share/zoneinfo
200.0K	/usr/share/doc
124.0K	/var/lib/dpkg
$ docker pull -q gcr.io/distroless/static-debian12:nonroot && docker image inspect -f '{{.Config.User}} {{.Config.WorkingDir}}' gcr.io/distroless/static-debian12:nonroot
gcr.io/distroless/static-debian12:nonroot
65532 /home/nonroot
```

- A Debian file layout with no programs at all: the four `bin` folders are empty.
- Five Debian packages, recorded one file each in `status.d` so scanners can find them: `base-files`, `ca-certificates`, `media-types`, `netbase` and `tzdata`.
- What a static program needs from a system: users in `/etc/passwd` (`nonroot` is 65532), CA certificates (and `SSL_CERT_FILE` pointing at them), and time zones (900 files, 3.8 MB of the image).
- The `:nonroot` tag is the same image with `USER 65532` and `WORKDIR /home/nonroot`. Other variants carry glibc (`base`), libstdc++ (`cc`) or a language runtime; `:debug` tags add a BusyBox shell.

### scratch

`FROM scratch` is the empty image: no files at all. Copy BusyBox from the `busybox` image into it:

```console runnable
$ cat Dockerfile
FROM busybox AS src

FROM scratch
COPY --from=src /bin/busybox /bin/busybox
ENTRYPOINT ["/bin/busybox"]
CMD ["echo", "hello from scratch"]
$ docker build -q -t from-scratch . > /dev/null && docker run --rm from-scratch
exec /bin/busybox: no such file or directory
$ docker run --rm busybox sh -c 'strings /bin/busybox | grep ^/lib/ld'
/lib/ld-linux-aarch64.so.1
$ docker run --rm busybox ls -l /lib/ld-linux-aarch64.so.1 /lib/libc.so.6
-rwxr-xr-x    1 root     root        201344 May 13 02:21 /lib/ld-linux-aarch64.so.1
-rwxr-xr-x    1 root     root       1716616 May 13 02:21 /lib/libc.so.6
```

`/bin/busybox` is there, and the error says "no such file or directory". The missing file is the one the binary names as its interpreter: this BusyBox is dynamically linked, and the kernel needs `/lib/ld-linux-aarch64.so.1` to load it, and the loader then needs `libc.so.6`. Neither is in `scratch`. A binary for `scratch` must be **statically linked**, such as Go built with `CGO_ENABLED=0`, Rust for a `musl` target, or Alpine's `busybox-static`:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS src
RUN apk add --no-cache busybox-static

FROM scratch
COPY --from=src /bin/busybox.static /bin/busybox
ENTRYPOINT ["/bin/busybox"]
CMD ["echo", "hello from scratch"]
$ docker build -q -t from-scratch . > /dev/null && docker run --rm from-scratch
hello from scratch
$ docker run --rm from-scratch ls /
bin
dev
etc
proc
sys
$ docker run --rm from-scratch sh -c 'id; date; echo $PATH'
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
sh: id: not found
sh: date: not found
$ docker history --format '{{.Size}}\t{{.CreatedBy}}' from-scratch
0B	CMD ["echo" "hello from scratch"]
0B	ENTRYPOINT ["/bin/busybox"]
1.13MB	COPY /bin/busybox.static /bin/busybox # buil…
$ docker image inspect -f '{{.Size}} {{len .RootFS.Layers}} {{.Config.Env}}' from-scratch
1813571 1 [PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin]
```

- One layer of 1.13 MB, and 1.8 MB on disk in all.
- `/dev`, `/etc`, `/proc` and `/sys` are not in the image: the runtime creates them for the container (`/etc` for the `hosts`, `hostname` and `resolv.conf` files Docker mounts).
- `busybox ls /` works, because `ls` is an argument to the one binary. Its `sh` finds no `id` or `date` in `PATH`, because there are no links named after its applets. `scratch` has exactly what you copy in.
- BuildKit gives every Linux image a default `PATH`, even from `scratch`.

A script needs its interpreter in the image too:

```console runnable
$ cat script.Dockerfile
FROM scratch
COPY app.sh /app.sh
CMD ["/app.sh"]
$ docker build -q -f script.Dockerfile -t scratch-script . > /dev/null && docker run --rm scratch-script; echo "exit $?"
exec /app.sh: no such file or directory
exit 255
```

`app.sh` starts with `#!/bin/sh`, and there is no `/bin/sh`: the same message, for the same reason.

## Deleting later does not make it smaller

Each `RUN`, `COPY` and `ADD` becomes a layer, and that is where most wasted space comes from. A 20 MB file created in one `RUN` and removed in the next:

```console runnable
$ cat two.Dockerfile
FROM alpine:3.22
RUN dd if=/dev/urandom of=/big bs=1M count=20
RUN rm /big
$ docker build -q -f two.Dockerfile -t del-two . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' del-two
4.1kB	RUN /bin/sh -c rm /big # buildkit
21MB	RUN /bin/sh -c dd if=/dev/urandom of=/big bs…
0B	CMD ["/bin/sh"]
9.2MB	ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …
$ cat one.Dockerfile
FROM alpine:3.22
RUN dd if=/dev/urandom of=/big bs=1M count=20 && rm /big
$ docker build -q -f one.Dockerfile -t del-one . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' del-one
4.1kB	RUN /bin/sh -c dd if=/dev/urandom of=/big bs…
0B	CMD ["/bin/sh"]
9.2MB	ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …
$ docker image ls --format 'table {{.Repository}}\t{{.Size}}' --filter 'reference=del-*'
REPOSITORY   SIZE
del-one      13.3MB
del-two      55.3MB
```

The `rm` layer cannot take anything out of the layer below it; it can only record that the file is gone. `docker save` writes the image as an OCI layout, where the layers can be listed:

```console runnable
$ docker save del-two -o del-two.tar && mkdir -p two && tar -xf del-two.tar -C two && ls two
blobs
index.json
manifest.json
oci-layout
$ jq -r '.[0].Layers[]' two/manifest.json
blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
blobs/sha256/7668d136111dda8a29263b506f43e65d9cdb0559022e9a13a492e45850e134a4
blobs/sha256/73f6162edcdb9bedd9c077e0bdace75b9338a6ac22f295e8eb2bdf33fd18c981
$ tar -tzvf two/$(jq -r '.[0].Layers[-2]' two/manifest.json)
-rw-r--r-- 0/0        20971520 2026-09-30 08:59 big
$ tar -tzvf two/$(jq -r '.[0].Layers[-1]' two/manifest.json)
---------- 0/0               0 1970-01-01 00:00 .wh.big
$ ls -l two/blobs/sha256 | awk '{print $5, $9}' | sort -n | tail -3
1090 83093368ebde855536c25e7bc1e82f0e39156f586d734a75b6bd7214f766e6f0
4123084 16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306
20978090 7668d136111dda8a29263b506f43e65d9cdb0559022e9a13a492e45850e134a4
```

- `manifest.json` lists the three layers, bottom first: Alpine, the `dd` layer, the `rm` layer.
- The `dd` layer holds `big`, all 20,971,520 bytes. The `rm` layer holds only `.wh.big`, an empty **whiteout** file that tells the runtime to hide `big` from the layers below.
- Random data does not compress: the gzip blob is 20,978,090 bytes, a little more than the file. Every pull downloads it, for a file no container ever sees.
- In one `RUN`, the file is created and removed before the layer is taken, and the layer is nearly empty (4.1 kB).

## Changing a file copies it

The same happens to a file that is only changed. A layer records whole files, so a new owner or mode in a later `RUN` puts the whole file in that layer again:

```console runnable
$ cat run.Dockerfile
FROM alpine:3.22
COPY big.bin /big.bin
RUN chmod 600 /big.bin
RUN chown nobody /big.bin
$ docker build -q -f run.Dockerfile -t perm-run . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' perm-run
20MB	RUN /bin/sh -c chown nobody /big.bin # build…
20MB	RUN /bin/sh -c chmod 600 /big.bin # buildkit
20MB	COPY big.bin /big.bin # buildkit
0B	CMD ["/bin/sh"]
9.2MB	ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …
$ cat copy.Dockerfile
FROM alpine:3.22
COPY --chown=nobody --chmod=600 big.bin /big.bin
$ docker build -q -f copy.Dockerfile -t perm-copy . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' perm-copy
20MB	COPY --chown=nobody --chmod=600 big.bin /big…
0B	CMD ["/bin/sh"]
9.2MB	ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …
$ docker run --rm perm-copy ls -l /big.bin
-rw-------    1 nobody   nobody    20000000 Sep 30 08:59 /big.bin
$ docker image ls --format 'table {{.Repository}}\t{{.Size}}' --filter 'reference=perm-*'
REPOSITORY   SIZE
perm-copy    53.3MB
perm-run     133MB
```

- `big.bin` is 20,000,000 random bytes in the build context. Three layers with 20 MB each: the copy, the `chmod` and the `chown`.
- `COPY --chown` and `--chmod` set the owner and mode as the file is written, in one layer. `--chown` "Sets ownership of copied files. Without this flag, files are created with UID and GID of 0" (from the reference). `ADD` takes the same flags.
- The same goes for `RUN touch`, `sed -i` or any edit of a file from an earlier layer.

## Package managers

A package manager leaves its index and its downloads behind unless told not to. Alpine:

```console runnable
$ cat apk-a.Dockerfile
FROM alpine:3.22
RUN apk update && apk add curl
$ docker build -q -f apk-a.Dockerfile -t apk-a . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' apk-a | head -1
8.04MB	RUN /bin/sh -c apk update && apk add curl # …
$ docker run --rm apk-a ls -l /var/cache/apk
total 2516
-rw-r--r--    1 root     root        501406 Sep 30 09:00 APKINDEX.3ec923cb.tar.gz
-rw-r--r--    1 root     root       2072492 Sep 30 09:00 APKINDEX.96d0d294.tar.gz
$ cat apk-b.Dockerfile
FROM alpine:3.22
RUN apk add --no-cache curl
$ docker build -q -f apk-b.Dockerfile -t apk-b . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' apk-b | head -1
5.45MB	RUN /bin/sh -c apk add --no-cache curl # bui…
$ docker run --rm apk-b ls -l /var/cache/apk
total 0
$ docker run --rm apk-b apk info 2>/dev/null | sort > b.txt; docker run --rm alpine:3.22 apk info 2>/dev/null | sort > base.txt; comm -13 base.txt b.txt
brotli-libs
c-ares
curl
libcurl
libidn2
libpsl
libunistring
nghttp2-libs
zstd-libs
```

- `apk update` stores the package indexes of the `main` and `community` repositories in `/var/cache/apk`: 2.5 MB in the layer for nothing.
- `apk add --no-cache` fetches the indexes, uses them and keeps nothing: 5.45 MB, which is `curl` and its eight libraries.

Debian, with the recommendation from the docs and without:

```console runnable
$ cat apt-a.Dockerfile
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y curl
$ docker build -q -f apt-a.Dockerfile -t apt-a . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' apt-a | head -1
52.3MB	RUN /bin/sh -c apt-get update && apt-get ins…
$ docker run --rm apt-a du -sh /var/lib/apt/lists /var/cache/apt
21M	/var/lib/apt/lists
12K	/var/cache/apt
$ cat apt-b.Dockerfile
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*
$ docker build -q -f apt-b.Dockerfile -t apt-b . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' apt-b | head -1
14.4MB	RUN /bin/sh -c apt-get update && apt-get ins…
$ for i in debian:trixie-slim apt-b apt-a; do echo "$i $(docker run --rm $i dpkg-query -f '${binary:Package}\n' -W | wc -l)"; done
debian:trixie-slim 78
apt-b 101
apt-a 108
$ docker run --rm apt-a dpkg-query -W -f '${binary:Package}\n' | sort > a.txt; docker run --rm apt-b dpkg-query -W -f '${binary:Package}\n' | sort > b.txt; comm -13 b.txt a.txt
bash-completion
ca-certificates
krb5-locales
libldap-common
libsasl2-modules:arm64
openssl
publicsuffix
$ docker image ls --format 'table {{.Repository}}\t{{.Size}}' --filter 'reference=apk-*' --filter 'reference=apt-*'
REPOSITORY   SIZE
apt-b        159MB
apt-a        219MB
apk-b        21.2MB
apk-a        26.4MB
```

- **`/var/lib/apt/lists`** holds the package lists `apt-get update` downloaded: 21 MB. "when you clean up the apt cache by removing `/var/lib/apt/lists` it reduces the image size, since the apt cache isn't stored in a layer" (from the docs). It has to be in the same `RUN`.
- **`/var/cache/apt`** is already empty (12 kB): "Official Debian and Ubuntu images automatically run `apt-get clean`, so explicit invocation is not required" (from the docs). The image does it with a config file:

```console runnable
$ docker run --rm apt-a cat /etc/apt/apt.conf.d/docker-clean
# Since for most Docker users, package installs happen in "docker build" steps,
# they essentially become individual layers due to the way Docker handles
# layering, especially using CoW filesystems.  What this means for us is that
# the caches that APT keeps end up just wasting space in those layers, making
# our layers unnecessarily large (especially since we'll normally never use
# these caches again and will instead just "docker build" again and make a brand
# new image).

# Ideally, these would just be invoking "apt-get clean", but in our testing,
# that ended up being cyclic and we got stuck on APT's lock, so we get this fun
# creation that's essentially just "apt-get clean".
DPkg::Post-Invoke { "rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin || true"; };
APT::Update::Post-Invoke { "rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin || true"; };

Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";

# Note that we do realize this isn't the ideal way to do this, and are always
# open to better suggestions (https://github.com/debuerreotype/debuerreotype/issues).
```

- **`--no-install-recommends`** installs dependencies only, not the packages the author recommends: seven fewer packages. One of them is `ca-certificates`, and without it `curl` cannot check any HTTPS server:

```console runnable
$ docker run --rm apt-b curl -sSI https://deb.debian.org/ | head -1; echo "exit ${PIPESTATUS[0]}"
curl: (77) error setting certificate file: /etc/ssl/certs/ca-certificates.crt
exit 77
$ docker run --rm apt-a curl -sSI https://deb.debian.org/ | head -1
HTTP/2 200
```

So `--no-install-recommends` goes with testing, and with naming what the program needs: `apt-get install -y --no-install-recommends ca-certificates curl`.

Also from the docs: "Always combine `RUN apt-get update` with `apt-get install` in the same `RUN` statement"; an `apt-get update` in its own `RUN` stays cached while the install line changes, and installs from old lists. [[writing-dockerfiles]] covers the cache side.

## Language package caches

pip keeps its downloads in `/root/.cache/pip`:

```console runnable
$ cat requirements.txt pip-a.Dockerfile
requests==2.32.5
FROM python:3.12-alpine
COPY requirements.txt .
RUN pip install -r requirements.txt
$ docker build -q -f pip-a.Dockerfile -t pip-a . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' pip-a | head -2
14.9MB	RUN /bin/sh -c pip install -r requirements.t…
8.19kB	COPY requirements.txt . # buildkit
$ docker run --rm pip-a du -sh /root/.cache/pip
1.5M	/root/.cache/pip
$ cat pip-b.Dockerfile
FROM python:3.12-alpine
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
$ docker build -q -f pip-b.Dockerfile -t pip-b . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' pip-b | head -1
13.4MB	RUN /bin/sh -c pip install --no-cache-dir -r…
```

`--no-cache-dir` saves the 1.5 MB, and throws the downloads away, so the next build downloads again. A **cache mount** keeps them for the next build and out of the image, and a **bind mount** reads `requirements.txt` without a `COPY` layer. "Bind mounts are more efficient than `COPY` for including files from the build context in the container. Note that bind-mounted files are only added temporarily for a single `RUN` instruction, and don't persist in the final image" (from the docs):

```console runnable
$ cat pip-c.Dockerfile
FROM python:3.12-alpine
RUN --mount=type=bind,source=requirements.txt,target=/tmp/requirements.txt \
    --mount=type=cache,target=/root/.cache/pip \
    pip install -r /tmp/requirements.txt
$ docker build -q -f pip-c.Dockerfile -t pip-c . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' pip-c | head -1
13.4MB	RUN /bin/sh -c pip install -r /tmp/requireme…
$ docker run --rm pip-c sh -c 'ls /root/.cache 2>&1; ls /tmp; python -c "import requests; print(requests.__version__)"'
ls: /root/.cache: No such file or directory
2.32.5
$ docker buildx du --filter type=exec.cachemount --verbose | grep -E '^(ID|Description|Size|Type):'
ID:           0oc2ypu4y6eneyc25ngzx3t67
Size:         1.536MB
Description:  cached mount /root/.cache/pip from exec /bin/sh -c pip install -r /tmp/requirements.txt with id "//root/.cache/pip"
Type:         exec.cachemount
$ docker image ls --format 'table {{.Repository}}\t{{.Size}}' --filter 'reference=pip-*'
REPOSITORY   SIZE
pip-c        96.7MB
pip-b        96.7MB
pip-a        99.3MB
```

- The image has no `/root/.cache` and no `requirements.txt` in `/tmp`; the package works.
- The 1.5 MB of downloads live in the builder's cache, as an `exec.cachemount` record, until `docker builder prune` removes them. [[buildkit-builds]] covers cache mounts for `apt`, `npm`, Go and others.
- npm (`npm ci --omit=dev`, `npm cache clean --force`), Go (`GOCACHE`, `GOMODCACHE`) and the rest follow the same rule: no cache in the layer.

## Multi-stage builds

"Multi-stage builds let you reduce the size of your final image, by creating a cleaner separation between the building of your image and the final output. Split your Dockerfile instructions into distinct stages to make sure that the resulting output only contains the files that are needed to run the application" (from the docs). A Python package with a C extension, compiled from source (`--no-binary markupsafe`) so that it needs a compiler:

```console runnable
$ cat single.Dockerfile
FROM python:3.12-alpine
RUN apk add --no-cache build-base
RUN pip install --no-cache-dir --no-binary markupsafe markupsafe==3.0.3
CMD ["python", "-c", "import markupsafe; print(markupsafe.escape('<b>'))"]
$ docker build -q -f single.Dockerfile -t ms-single . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' ms-single | head -3
0B	CMD ["python" "-c" "import markupsafe; print…
11.2MB	RUN /bin/sh -c pip install --no-cache-dir --…
256MB	RUN /bin/sh -c apk add --no-cache build-base…
$ docker run --rm ms-single
&lt;b&gt;
$ docker run --rm ms-single sh -c 'command -v gcc; gcc --version | head -1'
/usr/bin/gcc
gcc (Alpine 15.2.0) 15.2.0
```

`build-base` (gcc, make, the C headers) is 256 MB, needed for one minute and shipped forever. Build into a virtual environment in one stage, and copy only the environment:

```console runnable
$ cat multi.Dockerfile
FROM python:3.12-alpine AS build
RUN apk add --no-cache build-base
RUN python -m venv /venv \
    && /venv/bin/pip install --no-cache-dir --no-binary markupsafe markupsafe==3.0.3

FROM python:3.12-alpine
COPY --from=build /venv /venv
ENV PATH=/venv/bin:$PATH
CMD ["python", "-c", "import markupsafe; print(markupsafe.escape('<b>'))"]
$ docker build -q -f multi.Dockerfile -t ms-multi . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' ms-multi | head -3
0B	CMD ["python" "-c" "import markupsafe; print…
0B	ENV PATH=/venv/bin:/usr/local/bin:/usr/local…
13.7MB	COPY /venv /venv # buildkit
$ docker run --rm ms-multi
&lt;b&gt;
$ docker run --rm ms-multi python -c 'from markupsafe import _speedups; print(_speedups.__file__)'
/venv/lib/python3.12/site-packages/markupsafe/_speedups.cpython-312-aarch64-linux-musl.so
$ docker run --rm ms-multi sh -c 'command -v gcc || echo no gcc'
no gcc
$ docker run --rm ms-multi du -sh /venv/lib/python3.12/site-packages/pip /venv/lib/python3.12/site-packages/markupsafe
12.7M	/venv/lib/python3.12/site-packages/pip
164.0K	/venv/lib/python3.12/site-packages/markupsafe
```

- The compiled extension (`_speedups…-linux-musl.so`) is in the final image; the compiler is not.
- Both stages start from the same `python:3.12-alpine`, so the extension finds the same Python and the same musl it was built against. Copying it into a glibc image would fail.
- Most of the 13.7 MB is the copy of pip that `venv` puts in every environment. The environment does not need it: create it `--without-pip` and let the base image's pip install into it with `--python`:

```console runnable
$ cat nopip.Dockerfile
FROM python:3.12-alpine AS build
RUN apk add --no-cache build-base
RUN python -m venv --without-pip /venv \
    && pip --python /venv/bin/python install --no-cache-dir --no-binary markupsafe markupsafe==3.0.3

FROM python:3.12-alpine
COPY --from=build /venv /venv
ENV PATH=/venv/bin:$PATH
CMD ["python", "-c", "import markupsafe; print(markupsafe.escape('<b>'))"]
$ docker build -q -f nopip.Dockerfile -t ms-nopip . > /dev/null && docker history --format '{{.Size}}\t{{.CreatedBy}}' ms-nopip | head -3
0B	CMD ["python" "-c" "import markupsafe; print…
0B	ENV PATH=/venv/bin:/usr/local/bin:/usr/local…
262kB	COPY /venv /venv # buildkit
$ docker run --rm ms-nopip
&lt;b&gt;
$ docker run --rm ms-nopip ls /venv/lib/python3.12/site-packages
markupsafe
markupsafe-3.0.3.dist-info
$ docker image ls --format 'table {{.Repository}}\t{{.Size}}' --filter 'reference=ms-*'
REPOSITORY   SIZE
ms-nopip     79.2MB
ms-multi     96.5MB
ms-single    439MB
```

From 439 MB to 79.2 MB, with 262 kB on top of the base image. The docs also suggest "two types of base image: one for building and unit testing, and another (typically slimmer) image for production" (from the docs), which is what the two stages are. [[buildkit-builds]] covers stages, `--target` and `COPY --from` in full.

Other habits that add up:

- A `.dockerignore` that keeps `.git`, `node_modules`, build output and local data out of the context and out of any `COPY . .` ([[writing-dockerfiles]]).
- No editors, debuggers or `curl` "just in case"; debug from outside with `docker debug` or a sidecar ([[debugging]]).
- "Each container should have only one concern" (from the docs): one application per image.

```quiz
id: rm-layer
question: A Dockerfile downloads a 200 MB archive in one RUN, extracts it, and deletes it in the next RUN. How much does the archive add to the image?
options:
  - Nothing, it was deleted
  - text: 200 MB, because the first layer still contains it; the later layer only adds a whiteout
    correct: true
  - 100 MB, because layers are compressed
  - It depends on the storage driver
explain: "`del-two` kept its 20 MB `dd` layer, and the `rm` layer held only `.wh.big`. Download, extract and delete in the same RUN, or use a multi-stage build."
```

```quiz
id: chmod-layer
question: "`COPY app.bin /app.bin` (50 MB) is followed by `RUN chmod +x /app.bin`. How much do the two layers weigh?"
options:
  - text: "About 100 MB: the chmod layer holds the whole file again"
    correct: true
  - "50 MB: a mode change is metadata only"
  - "50 MB plus a whiteout"
  - "Nothing extra, because BuildKit merges the two"
explain: "Layers record whole files. `COPY --chmod=755 app.bin /app.bin` sets the mode in the one layer."
```

```quiz
id: content-size
question: "`docker images` shows `DISK USAGE 142MB` and `CONTENT SIZE 32.2MB` for an image. How much does a node download to pull it?"
options:
  - text: "About 32.2 MB: the compressed blobs; the rest is the unpacked copy made on the node"
    correct: true
  - "142 MB"
  - "174 MB, the two added up"
  - "It depends on the number of containers"
explain: "Disk usage is the content plus the unpacked snapshots. The manifest's layer sizes are what moves over the network."
```

```quiz
id: scratch-busybox
question: "A binary copied from a Debian-based image into `FROM scratch` fails with `exec /app: no such file or directory`, although `/app` is there. Why?"
options:
  - text: "It is dynamically linked, and its loader and C library are not in scratch"
    correct: true
  - "scratch images cannot run binaries"
  - "The file needs `chmod +x`"
  - "The ENTRYPOINT must be in shell form"
explain: "The kernel looks for the interpreter the binary names, such as `/lib/ld-linux-aarch64.so.1`. Build it statically, or use a base with the libraries (distroless `base`, `cc`)."
```

```quiz
id: no-recommends
question: "After switching to `apt-get install -y --no-install-recommends curl`, `curl https://…` fails with error 77. What is missing?"
options:
  - text: "`ca-certificates`, which curl only recommends"
    correct: true
  - "`openssl`, a hard dependency that was skipped"
  - "The apt lists, which were removed"
  - "Nothing; error 77 is a network error"
explain: "Seven recommended packages were dropped, among them `ca-certificates`. Name what the program needs: `--no-install-recommends ca-certificates curl`."
```

```quiz
id: smallest-base
question: A Go program compiled as a static binary needs no shell or libraries. What is the smallest base for its final stage?
options:
  - "`alpine`"
  - "`debian:slim`"
  - text: "`scratch`, or distroless `static` for users, certificates and time zones"
    correct: true
  - "`golang`"
explain: "scratch holds only what you copy in. `gcr.io/distroless/static-debian12` adds `/etc/passwd` with `nonroot`, CA certificates and tzdata for 721 kB."
```

```command
id: history-size-cmd
question: Show the size and the creating instruction of every layer of `app:1`, separated by a tab.
accept:
  - docker history --format '{{.Size}}\t{{.CreatedBy}}' app:1
  - docker image history --format '{{.Size}}\t{{.CreatedBy}}' app:1
  - docker history --format "{{.Size}}\t{{.CreatedBy}}" app:1
pattern: '^docker (image )?history --format[ =](''|")\{\{\.Size\}\}\\t\{\{\.CreatedBy\}\}(''|") app:1$'
```

```mistakes Common mistakes
- **Deleting files in a later `RUN`** and expecting a smaller image. The file stays in the earlier layer; a whiteout hides it.
- **`chmod`, `chown` or edits in a later `RUN`.** Each copies the whole file into a new layer; use `COPY --chmod`/`--chown`.
- **Build tools in the runtime image.** Use a multi-stage build and copy only the result.
- **`apk update` or `apt-get update` without cleanup in the same `RUN`.** Use `apk add --no-cache`, and `rm -rf /var/lib/apt/lists/*` in the install's `RUN`.
- **`--no-install-recommends` without testing.** Add what was only recommended and is needed, such as `ca-certificates`.
- **Package caches in layers** (`/root/.cache/pip`, npm's cache). Use `--no-cache-dir` or a cache mount.
- **Copying a dynamically linked binary into `scratch`**, then reading "no such file or directory" as a missing binary.
- **Mixing C libraries**: extensions built on Debian (glibc) copied into Alpine (musl), or the other way round. Build and run on the same base.
- **Choosing the smallest base without testing**, then chasing musl or missing-library bugs in production.
- **Comparing `DISK USAGE` with download sizes.** Pulls move `CONTENT SIZE`.
```

## Practice

```task
id: lean
title: The 20 MB that should not be there
goal: |
  `~/lab/m11/lean/Dockerfile` creates a 20 MB file in one `RUN` and deletes it in the next. Fix it so the file never lands in a layer, keeping the `CMD`, and build it as `lean:1.0`. The button below writes the original Dockerfile.
setup: |
  mkdir -p /home/learner/lab/m11/lean && cd /home/learner/lab/m11/lean
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big bs=1M count=20\nRUN rm /big\nCMD ["echo", "lean ok"]\n' > Dockerfile
checks:
  - name: lean:1.0 runs
    run: docker run --rm lean:1.0
    expect: lean ok
  - name: It is less than 5 MB bigger than alpine:3.22
    run: '[ "$(docker image inspect -f "{{.Size}}" lean:1.0)" -lt "$(( $(docker image inspect -f "{{.Size}}" alpine:3.22) + 5000000 ))" ] && echo lean'
    expect: lean
solution: |
  cd /home/learner/lab/m11/lean
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big bs=1M count=20 && rm /big\nCMD ["echo", "lean ok"]\n' > Dockerfile
  docker build -t lean:1.0 .
  cd /home/learner
```

```exercise
id: slim-build
title: Keep the toolchain out
prompt: |
  This Dockerfile needs a 30 MB "toolchain" to produce a tiny artifact, and ships both. Rewrite it so the final image contains only the artifact on top of `alpine:3.22`, still printing it by default.

  The checker compares the size with `alpine:3.22` and searches the image for the toolchain.
file: /home/learner/lab/m11/slim/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  WORKDIR /build
  RUN head -c 30000000 /dev/urandom > toolchain.bin
  RUN sha256sum toolchain.bin | cut -c1-16 > /artifact.txt
  CMD ["cat", "/artifact.txt"]
lint:
  - name: Uses a build stage
    match: '^FROM .* AS '
checks:
  - name: It prints a 16-character artifact
    run: cd /home/learner/lab/m11/slim && docker build -q -t slim:check . >/dev/null && docker run --rm slim:check
    match: '[0-9a-f]{16}'
  - name: It is less than 1 MB bigger than alpine:3.22
    run: '[ "$(docker image inspect -f "{{.Size}}" slim:check)" -lt "$(( $(docker image inspect -f "{{.Size}}" alpine:3.22) + 1000000 ))" ] && echo slim'
    expect: slim
  - name: The toolchain is nowhere in the image
    run: docker run --rm slim:check sh -c 'find / -name toolchain.bin -not -path "/proc/*" 2>/dev/null | wc -l'
    expect: "0"
solution: |
  FROM alpine:3.22 AS build
  WORKDIR /build
  RUN head -c 30000000 /dev/urandom > toolchain.bin && sha256sum toolchain.bin | cut -c1-16 > /artifact.txt

  FROM alpine:3.22
  COPY --from=build /artifact.txt /artifact.txt
  CMD ["cat", "/artifact.txt"]
```
