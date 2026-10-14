---
id: cache-and-bind-mounts
title: RUN cache, bind and tmpfs mounts
summary: "Three `RUN --mount` types make builds faster and images smaller: cache mounts keep a package manager's downloads on the builder between builds, bind mounts let a step read files without copying them into a layer, and tmpfs mounts give a step scratch space in memory. This lesson covers every option, what each one does to the build cache, and the errors you will meet, all shown with real builds."
minutes: 45
objectives:
  - Keep pip, apt and other package caches between builds with `RUN --mount=type=cache`, and find them on the builder with `docker buildx du`
  - Choose a cache's `id`, `sharing` mode, owner and seed, and know which changes rerun the step and which give you an empty cache
  - Know every way a cache mount ends up empty, from `--no-cache` and pruning to a new builder in CI
  - Read context files, stage files and image files in one step with `RUN --mount=type=bind`, and explain what that does to the cache and to the context upload
  - Give a step scratch space in memory with `RUN --mount=type=tmpfs` and a size limit
  - Read every `--mount` error and fix it
sources:
  - title: Optimize cache usage in builds
    url: https://docs.docker.com/build/cache/optimize/
  - title: Build cache invalidation
    url: https://docs.docker.com/build/cache/invalidation/
  - title: "Dockerfile reference: RUN --mount"
    url: https://docs.docker.com/reference/dockerfile/#run---mount
  - title: "Dockerfile reference: RUN --mount=type=cache"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypecache
  - title: "Dockerfile reference: RUN --mount=type=bind"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypebind
  - title: "Dockerfile reference: RUN --mount=type=tmpfs"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypetmpfs
  - title: Build garbage collection
    url: https://docs.docker.com/build/cache/garbage-collection/
resources:
  - title: Cache storage backends
    url: https://docs.docker.com/build/cache/backends/
    kind: docs
    note: "Layer cache can be exported to registries and CI caches. Cache mounts cannot, as this lesson shows."
  - title: "Cache management with GitHub Actions: cache mounts"
    url: https://docs.docker.com/build/ci/github-actions/cache/#cache-mounts
    kind: docs
    note: "The docs' workaround for CI, buildkit-cache-dance, which copies cache mount contents in and out of the Actions cache."
  - title: docker buildx du
    url: https://docs.docker.com/reference/cli/docker/buildx/du/
    kind: reference
    note: "Lists build cache records. `--filter type=exec.cachemount` shows only cache mounts."
  - title: docker builder prune
    url: https://docs.docker.com/reference/cli/docker/builder/prune/
    kind: reference
    note: "Removes unused build cache, cache mounts included, even without a filter."
  - title: "BuildKit source: the RUN --mount parser"
    url: https://github.com/moby/buildkit/blob/master/frontend/dockerfile/instructions/commands_runmount.go
    kind: reference
    note: "Every option name, the read-only defaults and each error message this lesson shows."
  - title: "BuildKit source: turning mounts into build steps"
    url: https://github.com/moby/buildkit/blob/master/frontend/dockerfile/dockerfile2llb/convert_runmount.go
    kind: reference
    note: "The default cache id, the namespace prefix, relative targets and the cache permissions step."
  - title: "BuildKit source: the cache mount manager"
    url: https://github.com/moby/buildkit/blob/master/solver/llbsolver/mounts/mount.go
    kind: reference
    note: "How shared, locked and private find or create a cache folder, and why a seeded cache is a separate one."
  - title: reproducible-containers/buildkit-cache-dance
    url: https://github.com/reproducible-containers/buildkit-cache-dance
    kind: tool
    note: "The GitHub Action the docs point to for keeping cache mounts between CI runs."
---

## The problem with reinstalling

The build cache from [[writing-dockerfiles]] is all or nothing per step. Change one line of `requirements.txt` and `RUN pip install -r requirements.txt` runs again from zero, downloading every package, even the 49 of 50 that did not change. The package manager would reuse its download cache, but that cache lived in the previous layer, which was thrown away.

`RUN --mount` fixes this, and a few related problems, by giving one step extra folders that are not part of the image.

## RUN --mount

The syntax (from the reference):

```dockerfile
RUN --mount=[type=<TYPE>][,option=<value>[,option=<value>]...]
```

There are five types (from the reference):

| Type | Description |
| --- | --- |
| `bind` (default) | Bind-mount context directories (read-only). |
| `cache` | Mount a temporary directory to cache directories for compilers and package managers. |
| `tmpfs` | Mount a `tmpfs` in the build container. |
| `secret` | Allow the build container to access secure files such as private keys without baking them into the image or build cache. |
| `ssh` | Allow the build container to access SSH keys via SSH agents, with support for passphrases. |

This lesson covers `cache`, `bind` and `tmpfs`. `secret` and `ssh` have the build secrets lesson of this module.

```diagram build-mounts
```

BuildKit's Dockerfile parser (`commands_runmount.go`) reads a `--mount` value like this (from the source):

- The value is split on commas like one line of a CSV file, so a value that contains a comma must be quoted.
- Each part is `key=value`. Keys are lower-cased first, so `TARGET=/c` works too.
- Only `ro`, `readonly`, `rw`, `readwrite` and, for `secret` and `ssh`, `required` may stand alone without `=`. Any other bare word is an error.
- `target` can also be spelled `dst` or `destination`, and `source` can be spelled `src`.
- Without a `type`, the mount is a `bind` mount.
- The parts are read from left to right. Options that belong to one type, such as `size` for `tmpfs`, are checked against the type read so far, so **write `type=` first**. The last section shows the error you get otherwise.
- Build arguments are expanded in the values, for example `id=cache-$TARGETARCH`. The exception is `from`.
- One `RUN` can have several `--mount` flags.
- A relative `target` is joined to the `WORKDIR`, and a target of `/` is refused.

## Cache mounts

A **cache mount** gives a `RUN` step a folder that survives between builds but never becomes part of the image. From the reference:

> Contents of the cache directories persists between builder invocations without invalidating the instruction cache. Cache mounts should only be used for better performance. Your build should work with any contents of the cache directory as another build may overwrite the files or GC may clean it if more storage space is needed.

Its options (from the reference):

| Option | Description |
| --- | --- |
| `id` | Optional ID to identify separate/different caches. Defaults to value of `target`. |
| `target`, `dst`, `destination` | Mount path. |
| `ro`, `readonly` | Read-only if set. |
| `sharing` | One of `shared`, `private`, or `locked`. Defaults to `shared`. A `shared` cache mount can be used concurrently by multiple writers. `private` creates a new mount if there are multiple writers. `locked` pauses the second writer until the first one releases the mount. |
| `from` | Build stage, context, or image name to use as a base of the cache mount. Defaults to empty directory. |
| `source` | Subpath in the `from` to mount. Defaults to the root of the `from`. |
| `mode` | File mode for new cache directory in octal. Default `0755`. |
| `uid` | User ID for new cache directory. Default `0`. |
| `gid` | Group ID for new cache directory. Default `0`. |

### A counter that survives builds

The smallest way to see a cache mount persist is a step that appends a line to a file in the mount and counts the lines. `BUST` is a build argument whose only job is to change the step, so it runs again:

```console runnable
$ cat Dockerfile
FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/cache echo "$BUST" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
$ docker build -q --build-arg BUST=1 -t cachemount .
sha256:48c9a97d6de8e6c0ca63fe6b4d506e0bd361ce1dd4da9f068e9e0a5db3745b88
$ docker run --rm cachemount cat /runs-count
1
$ docker build -q --build-arg BUST=2 -t cachemount .
sha256:4ec3e9c7885f920a867f6f242b0b876d6e3def2a2deeb354b6ede65c0a9c64bc
$ docker run --rm cachemount cat /runs-count
2
```

- The first build found an empty `/cache`, wrote one line and counted **1**.
- The second build had a different `BUST`, so the step ran again. It found the first build's line still in `/cache/runs.log`, added its own, and counted **2**.

Build again with the same `BUST`:

```console runnable
$ docker build --progress=plain --build-arg BUST=2 -t cachemount . 2>&1 | grep -E '^#[0-9]+ \[|CACHED'
#1 [internal] load build definition from Dockerfile
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
#4 [stage-0 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#5 [stage-0 2/2] RUN --mount=type=cache,target=/cache echo "2" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
#5 CACHED
$ docker run --rm cachemount cat /runs-count
2
$ docker run --rm cachemount ls -la /cache
ls: /cache: No such file or directory
```

- `#5 CACHED` means the step did not run at all. A cache mount does not stop the normal layer cache from working. What the mount holds is not part of the step's cache key, so the step was reused and the count stayed at **2**.
- The progress line shows the step with its `--mount` flag and with `$BUST` already replaced by `2`.
- The image has no `/cache` folder at all. BuildKit made the folder only as a mount point for the step and removed it afterwards.

### Finding the cache on the builder

The cache lives on the builder, as a build cache record. `docker buildx du` lists build cache records, and `--filter type=exec.cachemount` keeps only cache mounts:

```console runnable
$ docker buildx du --filter type=exec.cachemount
ID                           RECLAIMABLE   SIZE      LAST ACCESSED
7s2ifzogi8qimdnfgeroq3lcm*   true          8.192kB   1 second ago
$ docker buildx du --verbose --filter type=exec.cachemount
ID:           7s2ifzogi8qimdnfgeroq3lcm
Created at:   2026-09-29 18:26:07.06480767 +0000 UTC
Mutable:      true
Reclaimable:  true
Shared:       false
Size:         8.192kB
Description:  cached mount /cache from exec /bin/sh -c echo "$BUST" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count with id "//cache"
Usage count:  3
Last used:    Less than a second ago
Type:         exec.cachemount
```

- **ID** is the record's name on the builder. The `*` in the short list marks a mutable record, one that can still be written to. Every cache mount is mutable.
- **Reclaimable: true** means no build is using it right now, so a prune may delete it.
- **Shared: false** means no other record shares its data.
- **Size** is disk space, counted in whole disk blocks, which is why a few bytes of text show as 8.192kB.
- **Description** names the mount path, the command of the step that *created* the cache, and its **id**, here `//cache`. The id section below explains the two slashes.
- **Usage count** and **Last used** are what garbage collection looks at when it decides what to delete first.
- **Type: exec.cachemount** is the record type you filter on.

`docker system df` counts cache mounts in its `Build Cache` row, together with the layer cache:

```console runnable
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          1         0         13.34MB   13.34MB (99%)
Containers      0         0         0B        0B
Local Volumes   0         0         0B        0B
Build Cache     6         0         13.37MB   32.88kB
```

```quiz
id: cache-mount-image
question: A step uses `RUN --mount=type=cache,target=/root/.npm npm ci`. Where do the files in `/root/.npm` end up?
options:
  - In a layer of the image
  - text: In the builder's cache only, available to the next build
    correct: true
  - In the build context
  - They are deleted after each build
explain: Cache mounts persist on the builder as `exec.cachemount` records and never become part of the image.
```

### A real package manager: pip

Here pip installs `requests` with its download cache in a cache mount. `~/.cache/pip` is where pip keeps downloads when it runs as root:

```console runnable
$ cat requirements.txt Dockerfile
requests==2.32.3
FROM python:3.12-alpine
WORKDIR /app
COPY requirements.txt .
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt
$ docker build --progress=plain -t pipcache . 2>&1 | grep -E "^#8 [0-9]" | grep -E "Collecting|Downloading|Using cached|Successfully|DONE"
#8 2.946 Collecting requests==2.32.3 (from -r requirements.txt (line 1))
#8 3.177   Downloading requests-2.32.3-py3-none-any.whl.metadata (4.6 kB)
#8 3.511 Collecting charset-normalizer<4,>=2 (from requests==2.32.3->-r requirements.txt (line 1))
#8 3.593   Downloading charset_normalizer-3.5.1-cp312-cp312-musllinux_1_2_aarch64.whl.metadata (45 kB)
#8 3.792 Collecting idna<4,>=2.5 (from requests==2.32.3->-r requirements.txt (line 1))
#8 3.847   Downloading idna-3.20-py3-none-any.whl.metadata (7.2 kB)
#8 3.975 Collecting urllib3<3,>=1.21.1 (from requests==2.32.3->-r requirements.txt (line 1))
#8 4.095   Downloading urllib3-2.8.0-py3-none-any.whl.metadata (7.4 kB)
#8 4.260 Collecting certifi>=2017.4.17 (from requests==2.32.3->-r requirements.txt (line 1))
#8 4.334   Downloading certifi-2026.7.22-py3-none-any.whl.metadata (2.5 kB)
#8 4.523 Downloading requests-2.32.3-py3-none-any.whl (64 kB)
#8 4.702 Downloading certifi-2026.7.22-py3-none-any.whl (136 kB)
#8 5.026 Downloading charset_normalizer-3.5.1-cp312-cp312-musllinux_1_2_aarch64.whl (240 kB)
#8 5.281 Downloading idna-3.20-py3-none-any.whl (69 kB)
#8 5.440 Downloading urllib3-2.8.0-py3-none-any.whl (135 kB)
#8 5.897 Successfully installed certifi-2026.7.22 charset-normalizer-3.5.1 idna-3.20 requests-2.32.3 urllib3-2.8.0
```

The cache was empty, so every package and its metadata say **Downloading**. The number after `#8` is seconds since the step started.

Building again with nothing changed does not even run pip, because the layer cache matches:

```console runnable
$ docker build --progress=plain -t pipcache . 2>&1 | grep -E "^#8 "
#8 [stage-0 4/4] RUN --mount=type=cache,target=/root/.cache/pip     pip install -r requirements.txt
#8 CACHED
```

The cache mount matters when the step *has* to run again. Add two packages, which changes `requirements.txt`, so the `COPY` and everything after it rerun:

```console runnable
$ cat requirements.txt
requests==2.32.3
idna==3.10
six==1.17.0
$ docker build --progress=plain -t pipcache . 2>&1 | grep -E "^#8 [0-9]" | grep -E "Collecting|Downloading|Using cached|Successfully|DONE"
#8 2.793 Collecting requests==2.32.3 (from -r requirements.txt (line 1))
#8 2.794   Using cached requests-2.32.3-py3-none-any.whl.metadata (4.6 kB)
#8 2.859 Collecting idna==3.10 (from -r requirements.txt (line 2))
#8 3.148   Downloading idna-3.10-py3-none-any.whl.metadata (10 kB)
#8 3.226 Collecting six==1.17.0 (from -r requirements.txt (line 3))
#8 3.295   Downloading six-1.17.0-py2.py3-none-any.whl.metadata (1.7 kB)
#8 3.468 Collecting charset-normalizer<4,>=2 (from requests==2.32.3->-r requirements.txt (line 1))
#8 3.470   Using cached charset_normalizer-3.5.1-cp312-cp312-musllinux_1_2_aarch64.whl.metadata (45 kB)
#8 3.563 Collecting urllib3<3,>=1.21.1 (from requests==2.32.3->-r requirements.txt (line 1))
#8 3.564   Using cached urllib3-2.8.0-py3-none-any.whl.metadata (7.4 kB)
#8 3.638 Collecting certifi>=2017.4.17 (from requests==2.32.3->-r requirements.txt (line 1))
#8 3.639   Using cached certifi-2026.7.22-py3-none-any.whl.metadata (2.5 kB)
#8 3.645 Using cached requests-2.32.3-py3-none-any.whl (64 kB)
#8 3.701 Downloading idna-3.10-py3-none-any.whl (70 kB)
#8 3.825 Downloading six-1.17.0-py2.py3-none-any.whl (11 kB)
#8 3.833 Using cached certifi-2026.7.22-py3-none-any.whl (136 kB)
#8 3.834 Using cached charset_normalizer-3.5.1-cp312-cp312-musllinux_1_2_aarch64.whl (240 kB)
#8 3.836 Using cached urllib3-2.8.0-py3-none-any.whl (135 kB)
#8 4.193 Successfully installed certifi-2026.7.22 charset-normalizer-3.5.1 idna-3.10 requests-2.32.3 six-1.17.0 urllib3-2.8.0
```

- The four files pip already had say **Using cached**: requests, certifi, charset-normalizer and urllib3.
- Only the new versions say **Downloading**: idna 3.10, which replaces the 3.20 picked last time, and six.
- The step finished at 4.2 seconds instead of 5.9.

The cache is not in the image. Without the mount, it is:

```console runnable
$ docker run --rm pipcache sh -c 'ls /home/learner/.cache/pip 2>&1; pip list 2>/dev/null | grep -iE "^(requests|six|idna) "'
ls: /home/learner/.cache/pip: No such file or directory
idna               3.10
requests           2.32.3
six                1.17.0
$ cat Dockerfile.nomount
FROM python:3.12-alpine
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
$ docker build -q -f Dockerfile.nomount -t pipnomount . > /dev/null
$ docker run --rm pipnomount du -sh /home/learner/.cache/pip
1.5M	/home/learner/.cache/pip
$ docker image ls --format '{{.Repository}} {{.Size}}' | grep '^pip'
pipnomount 99.6MB
pipcache 97MB
```

Without the mount, pip's 1.5 MB of downloads became part of a layer, and the image is 2.6 MB bigger. With the mount you no longer need `--no-cache-dir` or a cleanup command. The builder keeps the cache instead, and `du` shows it:

```console runnable
$ docker buildx du --verbose --filter type=exec.cachemount | grep -E "^(Description|Size)"
Size:         1.708MB
Description:  cached mount /home/learner/.cache/pip from exec /bin/sh -c pip install -r requirements.txt with id "//root/.cache/pip"
```

### Where each tool keeps its cache

Every package manager keeps its cache in a different place. These are the docs' examples (from the docs):

| Tool | Mounts and command |
| --- | --- |
| Go | `--mount=type=cache,target=/go/pkg/mod` and `--mount=type=cache,target=/home/learner/.cache/go-build` for `go build` |
| Apt | `--mount=type=cache,target=/var/cache/apt,sharing=locked` and `--mount=type=cache,target=/var/lib/apt,sharing=locked` for `apt-get install` |
| Python | `--mount=type=cache,target=/home/learner/.cache/pip` for `pip install` |
| Ruby | `--mount=type=cache,target=/root/.gem` for `bundle install` |
| Rust | `--mount=type=cache,target=/app/target/` and `--mount=type=cache,target=/var/cache/cargo` for `CARGO_HOME=/var/cache/cargo cargo build` |
| .NET | `--mount=type=cache,target=/root/.nuget/packages` for `dotnet restore` |
| PHP | `--mount=type=cache,target=/tmp/cache` for `composer install` |
| Node | `--mount=type=cache,target=/root/.npm` for `npm install` |

About the Rust line (from the docs):

> The cache mount uses a single `CARGO_HOME` so concurrent builds coordinate access through Cargo's cache lock. Setting `CARGO_HOME` also changes where Cargo looks for global configuration and credentials. Project-level `.cargo/config.toml` files are unaffected.

These paths are for the root user. A step that runs as another user uses that user's home folder, and needs the owner options shown below. The docs add (from the docs): "It's important that you read the documentation for the build tool you're using to make sure you're using the correct cache mount options."

### apt: the image deletes what you cache

Debian and Ubuntu images ship a file that makes apt delete every package it downloads:

```console runnable
$ docker run --rm debian:trixie-slim cat /etc/apt/apt.conf.d/docker-clean
…
# Ideally, these would just be invoking "apt-get clean", but in our testing,
# that ended up being cyclic and we got stuck on APT's lock, so we get this fun
# creation that's essentially just "apt-get clean".
DPkg::Post-Invoke { "rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin || true"; };
APT::Update::Post-Invoke { "rm -f /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/*.deb /var/cache/apt/*.bin || true"; };

Dir::Cache::pkgcache "";
Dir::Cache::srcpkgcache "";
…
```

- `DPkg::Post-Invoke` runs after every package install and deletes the downloaded `.deb` files.
- `APT::Update::Post-Invoke` does the same after every `apt-get update`.
- The two `Dir::Cache` lines turn off apt's binary package caches, `pkgcache.bin` and `srcpkgcache.bin`.

That is right for a normal layer, but it empties a cache mount. Here is a Dockerfile with the cache mounts but nothing else changed, followed by a second Dockerfile that only lists the cached archive folder:

```console runnable
$ cat Dockerfile.naive
FROM debian:trixie-slim
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends jq
$ docker build --progress=plain -t aptnaive -f Dockerfile.naive . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ (Get|Hit|Fetched|Setting up)"
#5 0.530 Get:1 http://deb.debian.org/debian trixie InRelease [140 kB]
#5 0.721 Get:2 http://deb.debian.org/debian trixie-updates InRelease [47.3 kB]
#5 0.815 Get:3 http://deb.debian.org/debian-security trixie-security InRelease [43.4 kB]
#5 0.873 Get:4 http://deb.debian.org/debian trixie/main arm64 Packages [9614 kB]
#5 5.766 Get:5 http://deb.debian.org/debian trixie-updates/main arm64 Packages [4424 B]
#5 5.819 Get:6 http://deb.debian.org/debian-security trixie-security/main arm64 Packages [263 kB]
#5 7.054 Fetched 10.1 MB in 7s (1501 kB/s)
#5 9.506 Get:1 http://deb.debian.org/debian trixie/main arm64 libonig5 arm64 6.9.9-1+b1 [181 kB]
#5 9.697 Get:2 http://deb.debian.org/debian-security trixie-security/main arm64 libjq1 arm64 1.7.1-6+deb13u4 [152 kB]
#5 9.736 Get:3 http://deb.debian.org/debian-security trixie-security/main arm64 jq arm64 1.7.1-6+deb13u4 [78.4 kB]
#5 10.68 Fetched 411 kB in 0s (837 kB/s)
#5 11.00 Setting up libonig5:arm64 (6.9.9-1+b1) ...
#5 11.03 Setting up libjq1:arm64 (1.7.1-6+deb13u4) ...
#5 11.04 Setting up jq (1.7.1-6+deb13u4) ...
$ cat Dockerfile.look
FROM debian:trixie-slim
ARG BUST
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked ls /var/cache/apt/archives
$ docker build --progress=plain --build-arg BUST=1 -f Dockerfile.look . 2>&1 | grep -E "^#[0-9]+ [0-9]" | sed "s/^#[0-9]* [0-9.]* //"
lock
partial
```

- `apt-get update` downloaded 10.1 MB of package lists (`Get:1` to `Get:6`), and the install downloaded 411 kB of packages.
- The cached `archives` folder holds only `lock` and `partial`. `docker-clean` deleted the three `.deb` files, so that cache mount saves nothing.

The reference's recipe deletes `docker-clean` and tells apt to keep what it downloads:

```console runnable
$ cat Dockerfile
FROM debian:trixie-slim
RUN rm -f /etc/apt/apt.conf.d/docker-clean; \
    echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache
ARG BUST
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    apt-get update && apt-get install -y --no-install-recommends jq
$ docker build --progress=plain --build-arg BUST=1 -t aptcache . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ (Get|Hit|Fetched|Setting up)"
#6 0.351 Hit:1 http://deb.debian.org/debian trixie InRelease
#6 0.394 Hit:2 http://deb.debian.org/debian trixie-updates InRelease
#6 0.445 Hit:3 http://deb.debian.org/debian-security trixie-security InRelease
#6 2.041 Get:1 http://deb.debian.org/debian trixie/main arm64 libonig5 arm64 6.9.9-1+b1 [181 kB]
#6 2.355 Get:2 http://deb.debian.org/debian-security trixie-security/main arm64 libjq1 arm64 1.7.1-6+deb13u4 [152 kB]
#6 2.359 Get:3 http://deb.debian.org/debian-security trixie-security/main arm64 jq arm64 1.7.1-6+deb13u4 [78.4 kB]
#6 2.712 Fetched 411 kB in 1s (650 kB/s)
#6 2.889 Setting up libonig5:arm64 (6.9.9-1+b1) ...
#6 2.897 Setting up libjq1:arm64 (1.7.1-6+deb13u4) ...
#6 2.901 Setting up jq (1.7.1-6+deb13u4) ...
$ docker build --progress=plain --build-arg BUST=2 -f Dockerfile.look . 2>&1 | grep -E "^#[0-9]+ [0-9]" | sed "s/^#[0-9]* [0-9.]* //"
jq_1.7.1-6+deb13u4_arm64.deb
libjq1_1.7.1-6+deb13u4_arm64.deb
libonig5_6.9.9-1+b1_arm64.deb
lock
partial
$ docker build --progress=plain --build-arg BUST=2 -t aptcache . 2>&1 | grep -E "^#[0-9]+ [0-9.]+ (Get|Hit|Fetched|Setting up|Reading package lists)"
#6 0.382 Hit:1 http://deb.debian.org/debian trixie InRelease
#6 0.431 Hit:2 http://deb.debian.org/debian trixie-updates InRelease
#6 0.492 Hit:3 http://deb.debian.org/debian-security trixie-security InRelease
#6 0.507 Reading package lists...
#6 2.735 Reading package lists...
#6 4.742 Setting up libonig5:arm64 (6.9.9-1+b1) ...
#6 4.767 Setting up libjq1:arm64 (1.7.1-6+deb13u4) ...
#6 4.794 Setting up jq (1.7.1-6+deb13u4) ...
```

- **Hit** means the package lists in the `/var/lib/apt` cache were still current, so they were not downloaded again. That cache mount was already working in the naive build, because `docker-clean` does not touch the lists.
- In the first build of the fixed Dockerfile, the packages were still downloaded (`Get:1` to `Get:3`), because the naive build had deleted them. This time they stayed: the archive folder now holds the three `.deb` files.
- The second build has no `Get` and no `Fetched` line for packages. apt installed from the cache.

Removing `docker-clean` also turns `pkgcache.bin` and `srcpkgcache.bin` back on. Those two files are why this cache is bigger than the packages in it:

```console runnable
$ cat Dockerfile.sizes
FROM debian:trixie-slim
ARG BUST
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked --mount=type=cache,target=/var/lib/apt,sharing=locked du -sh /var/cache/apt/* /var/lib/apt/lists
$ docker build --progress=plain --build-arg BUST=$RANDOM -f Dockerfile.sizes . 2>&1 | grep -E "^#[0-9]+ [0-9]" | sed "s/^#[0-9]* [0-9.]* //"
420K	/var/cache/apt/archives
43M	/var/cache/apt/pkgcache.bin
43M	/var/cache/apt/srcpkgcache.bin
21M	/var/lib/apt/lists
```

All of it stays on the builder. In the image, `/var/lib/apt/lists` is an empty folder and `/var/cache/apt/archives` does not exist:

```console runnable
$ docker run --rm aptcache sh -c "ls /var/cache/apt/archives /var/lib/apt/lists | head; jq --version"
ls: cannot access '/var/cache/apt/archives': No such file or directory
/var/lib/apt/lists:
jq-1.7
```

Why `sharing=locked` for apt (from the reference): "Apt needs exclusive access to its data, so the caches use the option `sharing=locked`, which will make sure multiple parallel builds using the same cache mount will wait for each other and not access the same cache files at the same time. You could also use `sharing=private` if you prefer to have each build create another cache directory in this case."

### The id: which steps share a cache

Two steps share a cache mount when they have the same **id**. Where the id comes from (from the source, `convert_runmount.go`):

```go
if mount.CacheID == "" {
    mount.CacheID = path.Clean(mount.Target)
}
mountOpts = append(mountOpts, llb.AsPersistentCacheDir(opt.cacheIDNamespace+"/"+mount.CacheID, sharing))
```

- With no `id`, the id is the target path, cleaned up.
- BuildKit always prepends a namespace and a `/`. The namespace is empty unless you set the `BUILDKIT_CACHE_MOUNT_NS` build argument.
- So `target=/cache` becomes the id `//cache`: an empty namespace, a `/`, then `/cache`. That is the `with id "//cache"` in `du`.

Three Dockerfiles, on two different base images, show what that means:

```console runnable
$ head -n 50 Dockerfile.a Dockerfile.b Dockerfile.c
==> Dockerfile.a <==
FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/cache echo "a $BUST" >> /cache/log && cat /cache/log

==> Dockerfile.b <==
FROM busybox:1.37
ARG BUST
RUN --mount=type=cache,target=/data,id=/cache echo "b $BUST" >> /data/log && cat /data/log

==> Dockerfile.c <==
FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/data,id=cache echo "c $BUST" >> /data/log && cat /data/log
$ docker build --progress=plain --build-arg BUST=1 -f Dockerfile.a . 2>&1 | grep -E "^#5 [0-9]"
#5 0.377 a 1
$ docker build --progress=plain --build-arg BUST=1 -f Dockerfile.b . 2>&1 | grep -E "^#5 [0-9]"
#5 0.192 a 1
#5 0.192 b 1
$ docker build --progress=plain --build-arg BUST=1 -f Dockerfile.c . 2>&1 | grep -E "^#5 [0-9]"
#5 0.258 c 1
$ docker build --progress=plain --build-arg BUST=2 --build-arg BUILDKIT_CACHE_MOUNT_NS=project2 -f Dockerfile.a . 2>&1 | grep -E "^#5 [0-9]"
#5 0.231 a 2
$ docker build --progress=plain --build-arg BUST=3 -f Dockerfile.a . 2>&1 | grep -E "^#5 [0-9]"
#5 0.202 a 1
#5 0.202 b 1
#5 0.202 a 3
$ docker buildx du --verbose --filter type=exec.cachemount | grep -E "^Description"
Description:  cached mount /data from exec /bin/sh -c echo "c $BUST" >> /data/log && cat /data/log with id "/cache"
Description:  cached mount /cache from exec /bin/sh -c echo "a $BUST" >> /cache/log && cat /cache/log with id "project2//cache"
Description:  cached mount /cache from exec /bin/sh -c echo "a $BUST" >> /cache/log && cat /cache/log with id "//cache"
```

- **b** mounts the cache at `/data` in a busybox image, but `id=/cache` also becomes `//cache`. It saw a's line. The mount path and the base image do not matter; only the id does.
- **c** wrote `id=cache` without the leading slash. That becomes `/cache`, which is a different id, so c got a new, empty cache.
- **a with `BUILDKIT_CACHE_MOUNT_NS=project2`** used the id `project2//cache` and saw none of the earlier lines. You do not declare this argument with `ARG`, because the Dockerfile frontend reads it straight from the build arguments (from the source: `keyCacheNSArg = "build-arg:BUILDKIT_CACHE_MOUNT_NS"`). Use it to keep two projects on one builder from sharing caches.
- **a again, without the namespace**, is back in `//cache` with its own and b's lines.
- `du` lists three caches. Each Description names the step that created the cache, so the one b wrote to is still described with a's command.

Build arguments are expanded in the id. This gives each platform its own cache, which matters for caches of compiled files:

```console runnable
$ cat Dockerfile.v
FROM alpine:3.22
ARG TARGETARCH
RUN --mount=type=cache,target=/cache,id=cache-$TARGETARCH echo "$TARGETARCH" >> /cache/log
$ docker build -q -f Dockerfile.v . > /dev/null; docker buildx du --verbose --filter type=exec.cachemount | grep -E "^Description" | grep TARGETARCH
Description:  cached mount /cache from exec /bin/sh -c echo "$TARGETARCH" >> /cache/log with id "/cache-arm64"
```

On this arm64 node the id became `/cache-arm64`. An amd64 build of the same Dockerfile would use `/cache-amd64`.

```quiz
id: cache-id-default
question: "One Dockerfile has `--mount=type=cache,target=/cache` and another has `--mount=type=cache,target=/data,id=cache`. They build on the same builder. Do the steps share a cache?"
options:
  - Yes, because both names say cache
  - text: No. The first id is `//cache` and the second is `/cache`
    correct: true
  - No, because the targets differ
  - Only if both use the same base image
explain: "BuildKit prepends the namespace and a `/` to the id, and the default id is the target path. `id=/cache` would have matched; `id=cache` does not."
```

### sharing: two builds at the same time

`sharing` decides what happens when two steps want the same cache at the same time:

```diagram cache-sharing
```

Each Dockerfile here writes `start`, sleeps 3 seconds and writes `end`. Each mode uses its own target, so the three tests use three different caches:

```console runnable
$ cat Dockerfile.locked
FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/locked,sharing=locked echo "$BUST start" >> /locked/log && sleep 3 && echo "$BUST end" >> /locked/log
```

For each mode, a bash script empties the build cache, starts two builds half a second apart and times each one, then runs a third build that prints the log, and counts the cache mounts:

```bash runnable
t() { local s=$EPOCHREALTIME; docker build -q --build-arg BUST=$2 -f Dockerfile.$1 . > /dev/null; awk -v a=$s -v b=$EPOCHREALTIME -v n=$2 'BEGIN{printf "%s build: %.1fs\n", n, b-a}'; }
for mode in shared locked private; do
  docker builder prune -af > /dev/null
  printf '%s\n' "----- sharing=$mode"
  t $mode first &
  sleep 0.5
  t $mode second &
  wait
  cat > Dockerfile.read <<EOF
FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/$mode,sharing=private for f in /$mode/log; do echo "\$f:"; cat \$f; done
EOF
  docker build --progress=plain --build-arg BUST=$RANDOM -f Dockerfile.read . 2>&1 | grep -E "^#5 [0-9]" | sed 's/^#5 [0-9.]* //'
  docker buildx du --verbose --filter type=exec.cachemount | grep -c '^ID' | sed 's/^/cache mounts on the builder: /'
done
```

Its output:

```text
----- sharing=shared
first build: 4.5s
second build: 4.0s
/shared/log:
first start
second start
second end
first end
cache mounts on the builder: 1
----- sharing=locked
first build: 3.9s
second build: 7.9s
/locked/log:
first start
first end
second start
second end
cache mounts on the builder: 1
----- sharing=private
first build: 4.9s
second build: 4.4s
/private/log:
second start
second end
cache mounts on the builder: 2
```

- **shared**: both builds had the same folder open at the same time. Their lines are mixed together in one log, and both took about 4 seconds. That is fine for tools that lock their own files, like Cargo. It breaks tools that do not, like apt.
- **locked**: the second build waited for the first to finish with the cache. The log has one build's lines, then the other's, and the second build took 7.9 seconds. From the source, a waiting build tries again every 100 milliseconds.
- **private**: the second build found the folder busy and got a **new** one. `du` now counts 2 caches with the same id. Both are kept, and a later build takes whichever it finds free first. The read-back here found the second build's copy; the first build's lines are in the other one.

### Owner and permissions: uid, gid and mode

A new cache folder belongs to root with mode `0755`. A step that runs as another user cannot write to it:

```console runnable
$ cat Dockerfile.user
FROM alpine:3.22
RUN adduser -D -u 1000 app
USER app
RUN --mount=type=cache,target=/home/app/.cache ls -ldn /home/app/.cache && touch /home/app/.cache/x
$ docker build --progress=plain -f Dockerfile.user . 2>&1 | grep -E "^#6 [0-9]|ERROR|error:" | head -8
#6 0.164 drwxr-xr-x    2 0        0             4096 Sep 29 18:33 /home/app/.cache
#6 0.167 touch: /home/app/.cache/x: Permission denied
#6 ERROR: process "/bin/sh -c ls -ldn /home/app/.cache && touch /home/app/.cache/x" did not complete successfully: exit code: 1
ERROR: failed to build: failed to solve: process "/bin/sh -c ls -ldn /home/app/.cache && touch /home/app/.cache/x" did not complete successfully: exit code: 1
```

`ls -ldn` shows the owner as numbers: `0 0` is root, even though `app` owns `/home/app`. Give the cache an owner with `uid` and `gid`:

```console runnable
$ docker build --progress=plain -f Dockerfile.uid . 2>&1 | grep -E "^#[0-9]+ [0-9]|^#[0-9]+ \[" | grep -v "load\|internal\] load"
#4 [internal] setting cache mount permissions
#5 [stage-0 1/3] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [stage-0 2/3] RUN adduser -D -u 1000 app
#7 [stage-0 3/3] RUN --mount=type=cache,target=/home/app/.cache,uid=1000,gid=1000 ls -ldn /home/app/.cache && touch /home/app/.cache/x && echo wrote
#7 0.119 drwxr-xr-x    2 1000     1000          4096 Sep 29 18:33 /home/app/.cache
#7 0.121 wrote
```

- The folder is now `1000 1000`, and the write worked.
- `#4 [internal] setting cache mount permissions` is an extra build step. From the source, when `uid`, `gid` or `mode` is set, the frontend makes a folder `/cache` with that owner and mode in a tiny layer of its own, and the cache starts as a copy of that folder.
- Because the cache now starts from a different base, it is a **different cache** from the one without `uid`, even though both have the id `//home/app/.cache`. `du` lists both:

```console runnable
$ docker buildx du --verbose --filter type=exec.cachemount | grep -E "^Description"
Description:  cached mount /m from exec /bin/sh -c ls -ld /m with id "/modetest"
Description:  cached mount /home/app/.cache from exec /bin/sh -c ls -ldn /home/app/.cache && touch /home/app/.cache/x with id "//home/app/.cache"
Description:  cached mount /home/app/.cache from exec /bin/sh -c ls -ldn /home/app/.cache && touch /home/app/.cache/x && echo wrote with id "//home/app/.cache"
```

`mode` is read as an octal number:

```console runnable
$ cat Dockerfile.mode
FROM alpine:3.22
RUN --mount=type=cache,target=/m,id=modetest,mode=0777 ls -ld /m
$ docker build --progress=plain -f Dockerfile.mode . 2>&1 | grep -E "^#[0-9]+ [0-9]"
#6 0.131 drwxrwxrwx    2 root     root          4096 Sep 29 18:33 /m
```

These three options are silently ignored when `source` is set. They also hide a `from` seed when `source` is not set. Both are shown in the next section.

### ro: a cache you can only read

`ro` (or `readonly`) mounts the cache read-only:

```console runnable
$ cat Dockerfile.ro
FROM alpine:3.22
RUN --mount=type=cache,target=/c,ro touch /c/x
$ docker build --progress=plain -f Dockerfile.ro . 2>&1 | grep -E "^#5 [0-9]|ERROR" | head -3
#5 0.112 touch: /c/x: Read-only file system
#5 ERROR: process "/bin/sh -c touch /c/x" did not complete successfully: exit code: 1
ERROR: failed to build: failed to solve: process "/bin/sh -c touch /c/x" did not complete successfully: exit code: 1
```

That is useful when one step fills a cache and later steps must only read it.

### Seeding a cache with from and source

`from` names a stage, a build context or an image whose files a new cache starts with, and `source` picks a folder inside it:

```console runnable
$ cat Dockerfile.seed
FROM alpine:3.22 AS seed
ARG SEED=v1
RUN mkdir -p /out && echo "seeded $SEED" > /out/start.txt

FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/c,from=seed,source=/out echo "run $BUST" >> /c/start.txt && cat /c/start.txt
$ docker build --progress=plain --build-arg BUST=1 -f Dockerfile.seed . 2>&1 | grep -E '^#[0-9]+ [0-9]' | grep -v 'transferring\|DONE'
#6 0.152 seeded v1
#6 0.152 run 1
$ docker build --progress=plain --build-arg BUST=2 -f Dockerfile.seed . 2>&1 | grep -E '^#[0-9]+ [0-9]' | grep -v 'transferring\|DONE'
#6 0.121 seeded v1
#6 0.121 run 1
#6 0.121 run 2
$ docker build --progress=plain --build-arg BUST=3 --build-arg SEED=v2 -f Dockerfile.seed . 2>&1 | grep -E '^#[0-9]+ [0-9]' | grep -v 'transferring\|DONE'
#6 0.224 seeded v2
#6 0.224 run 3
```

- The first build's cache started with the seed's `start.txt`.
- The second build kept adding to that same cache.
- When the seed changed to `v2`, the cache started over from the new seed, and the `run 1` and `run 2` lines are gone. From the source, the cache is looked up by its id **plus the seed's own record id** (`key += ":" + ref.ID()`), so each version of the seed gets its own cache. The old one stays on the builder until it is pruned.

With the owner options, a seed behaves in two surprising ways:

```console runnable
$ cat Dockerfile
FROM alpine:3.22 AS seed
RUN mkdir -p /out && echo hi > /out/f
FROM alpine:3.22
RUN --mount=type=cache,target=/c,from=seed,source=/out,uid=1000,mode=0700 ls -lnd /c
RUN --mount=type=cache,target=/d,from=seed,uid=1000,mode=0700 ls -lnd /d; ls -ln /d
$ docker build --progress=plain --no-cache . 2>&1 | grep -E "^#[0-9]+ [0-9]|^#[0-9]+ \[" | grep -v "load\|FROM"
#5 [seed 2/2] RUN mkdir -p /out && echo hi > /out/f
#6 [internal] setting cache mount permissions
#7 [stage-1 2/3] RUN --mount=type=cache,target=/c,from=seed,source=/out,uid=1000,mode=0700 ls -lnd /c
#7 0.211 drwxr-xr-x    2 0        0             4096 Sep 29 18:42 /c
#8 [stage-1 3/3] RUN --mount=type=cache,target=/d,from=seed,uid=1000,mode=0700 ls -lnd /d; ls -ln /d
#8 0.315 drwx------    2 1000     0             4096 Sep 29 18:42 /d
#8 0.316 total 0
```

- With `source`, `uid=1000` and `mode=0700` were **ignored**: `/c` is still root's, with mode `0755`, like the seed's `/out`.
- Without `source`, the permissions step made a new, empty `/cache` folder inside the seed and mounted that. So `/d` has the right owner and mode, but it is **empty**: the seed's files are not there. `gid` was not set, so the group stayed `0`.

From the source, the frontend only runs the permissions step when there is no `source`, and then mounts the folder it made:

```go
if src := path.Join("/", mount.Source); src != "/" {
    mountOpts = append(mountOpts, llb.SourcePath(src))
} else if mount.UID != nil || mount.GID != nil || mount.Mode != nil {
    st = setCacheUIDGID(mount, st)
    mountOpts = append(mountOpts, llb.SourcePath("/cache"))
}
```

To get a seeded cache with a different owner, set the owner in the seed stage itself, for example with `chown` there.

### What reruns the step

Which cache mount changes make the step run again? This loop tries one change after another. After each build, it prints `ran` if the step's output line appeared and `cached` if it did not:

```console runnable
$ cat try.sh
for opts in '' '' ',id=one' ',id=two' ',id=two,sharing=locked' ',id=two,uid=1000' ',sharing=private' ',ro'; do
  printf 'FROM alpine:3.22\nRUN --mount=type=cache,target=/c%s echo ran\n' "$opts" > Dockerfile
  printf '%-26s ' "target=/c$opts"
  docker build --progress=plain . 2>&1 | grep -qE '^#[0-9]+ [0-9.]+ ran$' && echo ran || echo cached
done
$ bash try.sh
target=/c                  ran
target=/c                  cached
target=/c,id=one           ran
target=/c,id=two           cached
target=/c,id=two,sharing=locked cached
target=/c,id=two,uid=1000  ran
target=/c,sharing=private  cached
target=/c,ro               ran
```

- The first build ran, and the same line again was cached.
- **`id=one` ran.** Moving from the default id to any id you choose changes the cache key once.
- **`id=two` was cached**, and so was `sharing=locked`. BuildKit leaves the id and the sharing mode out of the step's cache key unless both are the defaults. From the source (`checkShouldClearCacheOpts` in the exec step), the defaults are kept only as a special case: "This is a dockerfile default cache mount. We are treating this as a special case so we don't cause a cache miss unintentionally."
- **`uid=1000` ran**, because the mount now starts from the permissions step, which is a different input.
- **`sharing=private` without an id was cached.** The id and the sharing mode are dropped from the key again, and there is no `uid` any more, so the key matches the `id=one` build.
- **`ro` ran.** Read-only is part of the key.

The practical result: **renaming an id does not rerun the step**. The cache under the new id stays empty until the step runs for some other reason. And what a cache holds never reruns a step, as the reference says, "without invalidating the instruction cache".

```quiz
id: cache-rename
question: "A step has `--mount=type=cache,target=/root/.npm,id=npm-a`. You change it to `id=npm-b` and rebuild with nothing else changed. What happens?"
options:
  - The step reruns with an empty `npm-b` cache
  - The step reruns and copies `npm-a` into `npm-b`
  - text: The step is CACHED, and `npm-b` stays empty until the step runs for another reason
    correct: true
  - The build fails because the id changed
explain: "BuildKit leaves a chosen id and the sharing mode out of the step's cache key, so the step is reused. Only moving from or to the default id, `uid`, `gid`, `mode`, `from` or `ro` changes the key."
```

### When a cache mount is empty

A cache mount can be empty at any time. Know every way it happens.

**`--no-cache` gives every cache mount a new, empty folder.** Later builds keep using the new one:

```console runnable
$ for b in 1 2; do docker build --progress=plain --build-arg BUST=$b -f Dockerfile.a . 2>&1 | grep -E "^#5 [0-9]"; done
#5 0.106 a 1
#5 0.090 a 1
#5 0.090 a 2
$ docker build --progress=plain --no-cache --build-arg BUST=3 -f Dockerfile.a . 2>&1 | grep -E "^#5 [0-9]"
#5 0.111 a 3
$ docker build --progress=plain --build-arg BUST=4 -f Dockerfile.a . 2>&1 | grep -E "^#5 [0-9]"
#5 0.106 a 3
#5 0.106 a 4
```

The `a 1` and `a 2` lines are gone for good, and `du` shows only one `//cache` record left. `--no-cache-filter` does the same for the stages it names:

```console runnable
$ cat Dockerfile.f
FROM alpine:3.22 AS build
ARG BUST
RUN --mount=type=cache,target=/cache echo "$BUST" >> /cache/log && cat /cache/log
$ for b in 1 2; do docker build --progress=plain --build-arg BUST=$b -f Dockerfile.f . 2>&1 | grep -E "^#5 [0-9]"; done
#5 0.108 1
#5 0.105 1
#5 0.105 2
$ docker build --progress=plain --no-cache-filter build --build-arg BUST=3 -f Dockerfile.f . 2>&1 | grep -E "^#5 [0-9]"
#5 0.093 3
```

To rerun a step *and keep* its cache mount, change a build argument it uses instead, like `BUST` here.

**Pruning removes cache mounts, even without a filter.** Starting from a counter at 2:

```console runnable
$ docker run --rm counter cat /runs-count
2
$ docker buildx du
ID                           RECLAIMABLE   SIZE       LAST ACCESSED
khuldj33fm4oslwkv57c32oi5*   true          4.096kB    Less than a second ago
oaq7m33gzdpinhkpqnmnwmoon    false         4.096kB    
5ukpx9limdots9lx4qjq7szag*   true          8.192kB    Less than a second ago
reczotoekrzfh3wnc4b75n0x1*   true          8.192kB    1 second ago
6cnrnv3vzk3xu4zkz5pkpwguz    true          12.4kB     2 seconds ago
xjduiet3n33sp4e690axya7rz    true          12.4kB*    Less than a second ago
7qaoyvfivnjk8b4836ki9qwzz    true          4.123MB*   Less than a second ago
Shared:		4.135MB
Private:	36.97kB
Reclaimable:	4.168MB
Total:		4.172MB
$ docker builder prune -f
ID						RECLAIMABLE	SIZE		LAST ACCESSED
khuldj33fm4oslwkv57c32oi5*              	true 		4.096kB   	1 second ago
5ukpx9limdots9lx4qjq7szag*              	true 	8.192kB   	1 second ago
reczotoekrzfh3wnc4b75n0x1*              	true 	8.192kB   	Less than a second ago
6cnrnv3vzk3xu4zkz5pkpwguz               	true 	12.4kB    	2 seconds ago
Total:	32.88kB
$ docker builder prune -f --filter type=exec.cachemount
Total:	0B
$ docker build -q --build-arg BUST=3 -t counter .
sha256:061f07ccde8db12092d58bcc488e411d4e36ca3503a350e49d45569339dfea9e
$ docker run --rm counter cat /runs-count
1
```

- `docker builder prune -f` removed four unused records, and the cache mount was one of them.
- The filtered prune then found nothing left to remove (`Total: 0B`).
- The next build started counting at **1** again.

`--filter type=exec.cachemount` removes only cache mounts and keeps the layer cache. Watch what that does to a step that was cached:

```console runnable
$ for i in 1 2; do docker build --progress=plain --build-arg BUST=1 -t counter . 2>&1 | grep -E "^#5 (CACHED|DONE)"; done
#5 DONE 0.3s
#5 CACHED
$ docker builder prune -f --filter type=exec.cachemount | tail -1
Total:	8.192kB
$ docker build --progress=plain --build-arg BUST=1 -t counter . 2>&1 | grep -E "^#5 (CACHED|DONE)"
#5 DONE 0.3s
$ docker run --rm counter cat /runs-count
1
```

With the same `BUST`, the step was `CACHED`. After only its cache mount was removed, the same build ran the step again (`DONE`) and refilled a new cache. So pruning cache mounts costs you both the cache contents and one rerun of each step that used them.

**Garbage collection removes them first.** The builder's automatic garbage collection starts with cache mounts. The first of the `docker` driver's default policies (from the docs) is: "Remove ephemeral, unused build cache older than 48 hours if it exceeds 13.8% of `defaultKeepStorage`, or at minimum 512MB." That policy's filter is `type=source.local,type=exec.cachemount,type=source.git.checkout`. So a cache mount nobody has used for two days is among the first things to go.

**Another builder has its own caches, and exporting the build cache does not take them along.** Here a `docker-container` builder exports its cache to a folder with `--cache-to`. The builder is then deleted and made again, and the new one imports the cache with `--cache-from`:

```console runnable
$ docker buildx create --name cmtest --driver docker-container --bootstrap 2>&1 | tail -1
cmtest
$ docker buildx build --builder cmtest -q --build-arg BUST=1 --cache-to type=local,dest=/home/learner/lab/cm/c10/exported,mode=max -o type=cacheonly .

$ docker buildx build --builder cmtest -q --build-arg BUST=2 --cache-to type=local,dest=/home/learner/lab/cm/c10/exported,mode=max -o type=cacheonly .

$ docker buildx rm cmtest
cmtest removed
$ docker buildx create --name cmtest --driver docker-container --bootstrap 2>&1 | tail -1
cmtest
$ docker buildx build --builder cmtest --progress=plain --build-arg BUST=2 --cache-from type=local,src=/home/learner/lab/cm/c10/exported --load -t counter . 2>&1 | grep -E "^#[0-9]+ (CACHED|\[stage)"
#5 [stage-0 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [stage-0 2/2] RUN --mount=type=cache,target=/cache echo "2" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
#6 CACHED
$ docker run --rm counter cat /runs-count
2
$ docker buildx build --builder cmtest --progress=plain --build-arg BUST=3 --cache-from type=local,src=/home/learner/lab/cm/c10/exported --load -t counter . 2>&1 | grep -E "^#[0-9]+ (CACHED|\[stage)"
#5 [stage-0 1/2] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [stage-0 2/2] RUN --mount=type=cache,target=/cache echo "3" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
$ docker run --rm counter cat /runs-count
1
```

- With `BUST=2`, the new builder imported the **layer** from the exported cache (`#6 CACHED`), and the image counts 2, as it did when it was built.
- With `BUST=3`, the step had to run, and its cache mount was **empty**: the count is 1. The two earlier lines of `runs.log` were never exported.

That is what happens on a CI runner that starts fresh for every job. The GitHub Actions page says so (from the docs): "BuildKit doesn't preserve cache mounts in the GitHub Actions cache by default." Its workaround is the `reproducible-containers/buildkit-cache-dance` action, which "creates temporary containers to extract and inject the cache mount data with your Docker build steps".

```quiz
id: cache-no-cache
question: "A build uses a cache mount for Go modules. You run `docker build --no-cache .` once, then a normal build. What does the normal build find in the cache mount?"
options:
  - Everything from before the `--no-cache` build
  - text: Only what the `--no-cache` build put there
    correct: true
  - Nothing, because `--no-cache` turns cache mounts off for good
  - The layer cache instead
explain: "`--no-cache` gives each cache mount a new, empty folder, and later builds keep using that new folder. The older contents are gone."
```

## Bind mounts

A **bind mount** makes files available to one `RUN` step without a `COPY`, so they never become a layer. Its options (from the reference):

| Option | Description |
| --- | --- |
| `target`, `dst`, `destination` | Mount path. |
| `source` | Source path in the `from`. Defaults to the root of the `from`. |
| `from` | Build stage, context, or image name for the root of the source. Defaults to the build context. |
| `rw`, `readwrite` | Allow writes on the mount. Written data will be discarded after the `RUN` instruction completes and will not be committed to the image layer. |

The reference adds: "A bind mount is read-only by default."

### What the step sees

A bind mount hides whatever was at its target, for that one step only. This is the docs' example, run on a context folder that holds `Dockerfile.hide` and `notes.txt`:

```console runnable
$ ls
Dockerfile.hide
notes.txt
$ cat Dockerfile.hide
FROM alpine:3.22
WORKDIR /work
RUN touch foo.txt
RUN --mount=type=bind,target=. ls -1
RUN ls -1
$ docker build --progress=plain -f Dockerfile.hide . 2>&1 | grep -E "^#[0-9]+ (\[stage|[0-9])"
#4 [stage-0 1/5] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#6 [stage-0 2/5] WORKDIR /work
#7 [stage-0 3/5] RUN touch foo.txt
#8 [stage-0 4/5] RUN --mount=type=bind,target=. ls -1
#8 0.137 Dockerfile.hide
#8 0.137 notes.txt
#9 [stage-0 5/5] RUN ls -1
#9 0.183 foo.txt
```

- `target=.` is relative, so it means the `WORKDIR`, `/work`.
- In step 4, `/work` shows the build context, and `foo.txt` from step 3 is hidden.
- In step 5 the mount is gone, and `foo.txt` is back. From the docs: "If the target directory is not empty, the contents of the target directory are hidden by the mounted files. The original contents are restored after the `RUN` instruction is done."

### Read-only unless rw

Here the `type` is left out, so it is `bind`. The target `src` is relative, and the step tries to write to the mount:

```console runnable
$ cat Dockerfile.ro
FROM alpine:3.22
WORKDIR /work
RUN --mount=target=src grep /work/src /proc/mounts; cat src/notes.txt; echo more >> src/notes.txt
$ docker build --progress=plain -f Dockerfile.ro . 2>&1 | grep -E "^#[0-9]+ [0-9]"
#7 0.125 /dev/vda1 /work/src ext4 ro,relatime,discard 0 0
#7 0.126 hello from the context
#7 0.126 /bin/sh: can't create src/notes.txt: Read-only file system
```

- `/proc/mounts` shows the mount at `/work/src`, the `WORKDIR` joined with `src`, with the option `ro`.
- Reading works. Writing fails with `Read-only file system`, and because it is the last command, the step fails.

With `rw`, writes work, but only for the step:

```console runnable
$ cat Dockerfile.rw
FROM alpine:3.22
RUN --mount=type=bind,target=/src,rw echo more >> /src/notes.txt && cat /src/notes.txt && touch /src/new.txt
RUN ls /src
$ docker build --progress=plain -f Dockerfile.rw . 2>&1 | grep -E "^#[0-9]+ [0-9]"
#6 0.113 hello from the context
#6 0.113 more
#7 0.161 ls: /src: No such file or directory
$ cat notes.txt
hello from the context
$ ls
Dockerfile.hide
Dockerfile.ro
Dockerfile.rw
notes.txt
```

- Inside the step, `notes.txt` got its extra line and `new.txt` was created.
- In the next step, `/src` does not exist at all. BuildKit made it only as the mount point and removed it afterwards.
- Nothing came back to your folder: `notes.txt` is unchanged and there is no `new.txt`. The docs put it this way: "even with the `rw` option, the changes are not persisted in the final image or the build cache."

```quiz
id: bind-mount-writes
question: "A step runs `RUN --mount=type=bind,source=.,target=/src,rw make -C /src`. What happens to the files `make` writes into `/src`?"
options:
  - They are written back to your project folder
  - They become a layer of the image
  - text: They are discarded after the step
    correct: true
  - The build fails because bind mounts are read-only
explain: With `rw`, writes are allowed but temporary. Write outputs somewhere outside the mount to keep them.
```

### Mounting from a stage, an image or a named context

`from` can name a stage, an image, or a named context given with `--build-context`:

```console runnable
$ cat Dockerfile.from
FROM alpine:3.22 AS gen
RUN mkdir /out && echo "made in a stage" > /out/msg.txt

FROM alpine:3.22
RUN --mount=type=bind,from=gen,source=/out,target=/a \
    --mount=type=bind,from=busybox:1.37,source=/bin/busybox,target=/b \
    --mount=type=bind,from=extra,source=msg.txt,target=/c \
    cat /a/msg.txt; ls -l /b; cat /c
$ docker build --progress=plain --build-context extra=./other -f Dockerfile.from . 2>&1 | grep -E "^#[0-9]+ [0-9]"
#10 0.135 made in a stage
#10 0.136 -rwxr-xr-x  406 root     root       1119808 Sep 26  2024 /b
#10 0.136 from a named context
```

- `/a` is the `gen` stage's `/out` folder.
- `/b` is a single file, `/bin/busybox` from the `busybox:1.37` image. `source` can be a file as well as a folder.
- `/c` is `msg.txt` from the folder `./other`, passed in as the named context `extra`.

This lets one step use a tool from another image, or a stage's output, without copying either into a layer.

### What a bind mount does to the cache and the upload

For the cache, a bind-mounted file counts like a copied file. From the docs: "For the `ADD` and `COPY` instructions, and for `RUN` instructions with bind mounts (`RUN --mount=type=bind`), the builder calculates a cache checksum from file metadata to determine whether cache is valid." and "The modification time of a file (`mtime`) is not taken into account when calculating the cache checksum."

This folder has a small `input.txt` and a 20 MB `big.bin`, and the Dockerfile mounts only `input.txt`. Each `b` below is this shell function, which builds and keeps the lines that matter:

```sh runnable
b() { docker build --progress=plain -t bindcache . 2>&1 | grep -E "transferring context:|^#[0-9]+ CACHED|^#[0-9]+ [0-9.]+ |^#[0-9]+ \[stage-0 2/2\]"; }
```

```console runnable
$ ls -l
total 19540
-rw-r--r-- 1 learner learner       94 Oct 13 09:00 Dockerfile
-rw-r--r-- 1 learner learner 20000000 Oct 13 09:00 big.bin
-rw-r--r-- 1 learner learner        3 Oct 13 09:00 input.txt
$ cat Dockerfile
FROM alpine:3.22
RUN --mount=type=bind,source=input.txt,target=/in.txt cat /in.txt > /out.txt
$ b
#3 transferring context: 2B done
#4 transferring context: 39B done
#6 [stage-0 2/2] RUN --mount=type=bind,source=input.txt,target=/in.txt cat /in.txt > /out.txt
$ touch input.txt
$ b
#3 transferring context: 2B done
#4 transferring context: 39B done
#6 [stage-0 2/2] RUN --mount=type=bind,source=input.txt,target=/in.txt cat /in.txt > /out.txt
#6 CACHED
$ printf "v2\n" > input.txt
$ b
#3 transferring context: 2B done
#4 transferring context: 39B done
#5 CACHED
#6 [stage-0 2/2] RUN --mount=type=bind,source=input.txt,target=/in.txt cat /in.txt > /out.txt
$ printf "changed\n" > other.txt
$ b
#3 transferring context: 2B done
#4 transferring context: 30B done
#6 [stage-0 2/2] RUN --mount=type=bind,source=input.txt,target=/in.txt cat /in.txt > /out.txt
#6 CACHED
```

- **`transferring context: 39B`**: only tens of bytes were uploaded, although the folder holds a 20 MB `big.bin`. From the source, the frontend records the path of every bind mount from the context, and the client uploads only the paths the build uses. (`#3` with `2B` is the upload of the `.dockerignore`.)
- **`touch`** changed only the modification time, so the step stayed `CACHED`.
- **New contents** (`v2`) made the step run again. `#5 CACHED` in that build is the `FROM` line.
- **A new file that is not mounted** (`other.txt`) changed nothing for this step.

```quiz
id: bind-upload
question: "A folder holds a 2 GB `data/` folder and a `go.mod`. The Dockerfile's only use of the context is `RUN --mount=type=bind,source=go.mod,target=/src/go.mod go mod download`. What does the build upload?"
options:
  - The whole folder, 2 GB and more
  - Nothing, because bind mounts read files directly from your disk
  - text: Only go.mod
    correct: true
  - Only the files not listed in .dockerignore
explain: "The frontend asks the client only for the paths the build uses. A `COPY . .` anywhere would upload everything not ignored."
```

### COPY versus a bind mount

A file that is copied and later deleted still takes space, in the layer where it was copied. The same work done through a bind mount leaves nothing:

```console runnable
$ cat Dockerfile.copy Dockerfile.bind
FROM alpine:3.22
COPY big.bin /tmp/big.bin
RUN sha256sum /tmp/big.bin | cut -c1-16 > /sum && rm /tmp/big.bin
FROM alpine:3.22
RUN --mount=type=bind,source=big.bin,target=/tmp/big.bin sha256sum /tmp/big.bin | cut -c1-16 > /sum
$ docker build -q -f Dockerfile.copy -t viacopy .
sha256:b7c5e09a529e5d7d26fdc06120a17f4de8cae29bb0b5175f77153a08e2b16dc1
$ docker build -q -f Dockerfile.bind -t viabind .
sha256:745a34a7dfb8266fbb1549ea68c8db3a31d05cc6c6f41b6541549c556ec0f785
$ docker image ls --format '{{.Repository}} {{.Size}}' | grep ^via
viabind 13.3MB
viacopy 53.4MB
$ docker history --format '{{.Size}}\t{{.CreatedBy}}' viacopy | head -3
12.3kB	RUN /bin/sh -c sha256sum /tmp/big.bin | cut …
20MB	COPY big.bin /tmp/big.bin # buildkit
0B	CMD ["/bin/sh"]
$ docker history --format '{{.Size}}\t{{.CreatedBy}}' viabind | head -2
8.19kB	RUN /bin/sh -c sha256sum /tmp/big.bin | cut …
0B	CMD ["/bin/sh"]
```

- The `COPY` layer is 20MB, and the `rm` in the next step cannot shrink it, because a later layer can only hide a file, not remove it from an earlier layer.
- The bind-mount version has no such layer. The docs say (from the docs): "If you use `COPY` to add the files to the build container, BuildKit will include all of those files in the cache, even if the files aren't used in the final image."

The docs' Go example combines both mount types. It bind-mounts the module files and the source instead of copying them, and caches the downloads and the compiler's output (from the docs):

```dockerfile
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=bind,source=go.mod,target=go.mod \
    --mount=type=bind,source=go.sum,target=go.sum \
    go mod download

RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    --mount=type=bind,target=. \
    go build -o /bin/app ./src
```

The first step reruns only when `go.mod` or `go.sum` change. The second writes its output to `/bin/app`, outside the read-only bind mount, because anything written inside the mount would be lost.

## tmpfs mounts

A **tmpfs mount** is an empty folder that lives in memory for one step. Its options (from the reference):

| Option | Description |
| --- | --- |
| `target`, `dst`, `destination` | Mount path. |
| `size` | Specify an upper limit on the size of the filesystem. |

```console runnable
$ cat Dockerfile
FROM alpine:3.22
RUN --mount=type=tmpfs,target=/scratch grep /scratch /proc/mounts && df -h /scratch | tail -1
RUN --mount=type=tmpfs,target=/scratch,size=64m grep /scratch /proc/mounts && echo kept > /scratch/f && head -c 100000000 /dev/zero > /scratch/big || echo "write failed"
RUN ls -la /scratch 2>&1
$ docker build --progress=plain --no-cache . 2>&1 | grep -E "^#[0-9]+ [0-9]"
#5 0.154 tmpfs /scratch tmpfs rw,nosuid,relatime 0 0
#5 0.156 tmpfs                   986.3M         0    986.3M   0% /scratch
#6 0.171 tmpfs /scratch tmpfs rw,nosuid,relatime,size=65536k 0 0
#6 0.829 head: standard output: I/O error
#6 0.831 write failed
#7 0.256 ls: /scratch: No such file or directory
$ docker run --rm alpine:3.22 grep MemTotal /proc/meminfo
…
MemTotal:        2019912 kB
```

- **Without `size`**, BuildKit passes no limit, so the kernel's default applies, which is half of memory: this machine has about 1.9 GiB (`MemTotal`), and the tmpfs is 986.3M. The mount has `nosuid`, which BuildKit always adds (from the source).
- **`size=64m`** becomes `size=65536k`. The value is parsed as a memory size, so `m` means mebibytes: 64 × 1024 KiB.
- Writing 100 MB into it failed once the 64 MiB were full. busybox's `head` reports that as `I/O error`.
- **Afterwards** the folder does not exist, like any other mount point.

Use a tmpfs mount for scratch files a step makes and throws away, such as an archive it unpacks, compiles from and deletes, or test runs that need a fast temporary folder. Nothing written there reaches a layer, even if the step forgets to clean up.

```command
id: tmpfs-cmd
question: Write the RUN instruction that runs `make test` with a tmpfs mount at `/tmp` limited to 256 MiB.
accept:
  - RUN --mount=type=tmpfs,target=/tmp,size=256m make test
  - RUN --mount=type=tmpfs,dst=/tmp,size=256m make test
  - RUN --mount=type=tmpfs,destination=/tmp,size=256m make test
pattern: '^RUN --mount=type=tmpfs,(target|dst|destination)=/tmp,size=256[mM] make test$'
```

## Errors in --mount lines

Every error below was produced by `docker build` on a one-line `RUN` after `FROM alpine:3.22`. The `ERROR: failed to build:` prefix is cut off:

| Line | Error | Why |
| --- | --- | --- |
| `RUN --mount=size=64m,type=tmpfs,target=/t true` | `failed to solve: unexpected key 'size' for mount type 'bind'` | `size` was read before `type=tmpfs`, while the type was still the default `bind`. Write `type=` first. |
| `RUN --mount=type=cahce,target=/c true` | `failed to solve: unsupported mount type "cahce" (did you mean cache?)` | A typo in the type. The parser suggests the closest name. |
| `RUN --mount=type=bind,target=/src,sharing=locked true` | `failed to solve: invalid cache sharing set for bind mount` | `sharing` is only for cache mounts. |
| `RUN --mount=type=bind,target=/src,uid=1000 true` | `failed to solve: uid not allowed for "bind" type mounts` | `uid`, `gid` and `mode` are for cache, secret and ssh mounts. |
| `RUN --mount=type=cache,target=/c,size=1g true` | `failed to solve: unexpected key 'size' for mount type 'cache'` | Only tmpfs has a size. A cache mount has no size limit of its own. |
| `RUN --mount=type=cache,target=/c,sharing=exclusive true` | `failed to solve: unsupported sharing value "exclusive"` | Only `shared`, `private` and `locked` exist. |
| `RUN --mount=type=cache,target=/c,readonly=yes true` | `failed to solve: invalid value for readonly: yes` | `ro`, `readonly`, `rw` and `readwrite` take `true` or `false`, or no value at all. |
| `RUN --mount=type=cache,target=/c,mode=755,uid=app true` | `failed to solve: invalid value app for uid` | `uid` and `gid` are numbers, not user names. |
| `RUN --mount=type=cache,target=/ true` | `failed to solve: invalid mount target "/"` | You cannot mount over the whole filesystem. |
| `RUN --mount=type=cache,trget=/c true` | `failed to solve: unexpected key 'trget' in 'trget=/c' (did you mean target?)` | A typo in an option name. |
| `RUN --mount=type=cache,target=/c,locked true` | `failed to solve: invalid field 'locked' must be a key=value pair` | A bare word other than `ro`, `rw` or `required`. Write `sharing=locked`. |

Four more come from where the files are:

```console runnable
$ cat Dockerfile.var
FROM alpine:3.22
ARG STAGE=gen
RUN --mount=from=$STAGE,target=/g true
$ docker build -q -f Dockerfile.var . 2>&1 | grep ERROR
ERROR: failed to build: failed to solve: dockerfile parse error on line 3: 'from' doesn't support variable expansion, define alias stage instead
$ cat Dockerfile.later
FROM alpine:3.22 AS app
RUN --mount=from=later,target=/l cat /l/msg

FROM alpine:3.22 AS later
RUN echo "from the stage below" > /msg
$ docker build --progress=plain --no-cache --target app -f Dockerfile.later . 2>&1 | grep -E "^#[0-9]+ (\[|[0-9])|ERROR"
#1 [internal] load build definition from Dockerfile.later
#2 [internal] load metadata for docker.io/library/alpine:3.22
#3 [internal] load .dockerignore
ERROR: failed to build: failed to solve: cannot mount from stage "later" to "/l", stage needs to be defined before current command
$ cat Dockerfile.nostage
FROM alpine:3.22
RUN --mount=from=nosuchstage,target=/l true
$ docker build -q -f Dockerfile.nostage . 2>&1 | grep ERROR
ERROR: failed to build: failed to solve: nosuchstage: failed to resolve source metadata for docker.io/library/nosuchstage:latest: docker.io/library/nosuchstage:latest: not found
$ cat Dockerfile.missing
FROM alpine:3.22
RUN --mount=type=bind,source=missing.txt,target=/m true
$ docker build -q -f Dockerfile.missing . 2>&1 | grep ERROR
ERROR: failed to build: failed to solve: failed to compute cache key: failed to calculate checksum of ref vso0o16aeq00wch82cgagvurr::ewlvkk8c7o0eo4bs6ol2um232: "/missing.txt": not found
```

- **`from=$STAGE`**: `from` is the one option that is not expanded. The fix the message suggests is an alias stage, `FROM ${STAGE} AS picked`, and then `from=picked`.
- **A stage defined later** cannot be mounted. Move the `later` stage above the step that uses it.
- **A name that is not a stage** is taken as an image name. `nosuchstage` became `docker.io/library/nosuchstage:latest`, which does not exist.
- **A missing source file** fails while BuildKit computes the step's cache key. The error names the path from the context root, `/missing.txt`.

```mistakes
- **Expecting a cache mount to be full.** `--no-cache`, `--no-cache-filter`, `docker builder prune`, garbage collection and a new builder all give you an empty one. It only makes things faster.
- **Using a cache mount for apt without removing `docker-clean`.** The lists get cached, but every `.deb` is deleted right after the install.
- **Leaving out `sharing=locked` for apt.** Two builds at once would change apt's files at the same time.
- **Writing `id=cache` and expecting it to match `target=/cache`.** The default id is `//cache`; `id=/cache` matches, `id=cache` does not.
- **Renaming an id and expecting the step to rerun.** A chosen id is not part of the step's cache key.
- **A cache mount for a non-root user without `uid` and `gid`.** A new cache folder belongs to root with mode 0755, so the user gets `Permission denied`.
- **Combining `from` with `uid`, `gid` or `mode`.** With `source` the owner options are ignored, and without it the seed's files are hidden.
- **Writing results into a bind mount.** They vanish after the step, even with `rw`. Write outside the mount.
- **Putting `size` before `type=tmpfs`.** The options are read from left to right.
- **Expecting CI to reuse cache mounts.** Exported build cache holds layers, not cache mounts. Keep a long-lived builder, or use buildkit-cache-dance.
```

```command
id: cache-mount-cmd
question: Write the RUN instruction that runs `pip install -r requirements.txt` with a cache mount at `~/.cache/pip`.
accept:
  - RUN --mount=type=cache,target=/root/.cache/pip pip install -r requirements.txt
  - RUN --mount=type=cache,target=/root/.cache/pip,sharing=locked pip install -r requirements.txt
pattern: '^RUN --mount=type=cache,target=/root/\.cache/pip(,[a-z]+=[a-z]+)* pip install -r requirements\.txt$'
```

## Practice

```task
id: cachemount
title: A cache that survives builds
goal: |
  In `~/lab/m05/cachemount`, write the counter Dockerfile shown above (a `BUST` build argument and a cache mount at `/cache`). Build it as `cachemount` **twice**, with two different `BUST` values, and check that the second image counts at least 2 runs.
hints:
  - Do not use `--no-cache`. It gives the cache mount a new, empty folder.
checks:
  - name: The second build saw the first build's line in the cache
    run: docker run --rm cachemount cat /runs-count | tr -d ' '
    match: '[2-9]|[1-9]\d+'
  - name: The cache itself is not in the image
    run: docker run --rm cachemount sh -c 'test ! -e /cache/runs.log && echo not-in-image'
    expect: not-in-image
solution: |
  mkdir -p /home/learner/lab/m05/cachemount && cd /home/learner/lab/m05/cachemount
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22
  ARG BUST
  RUN --mount=type=cache,target=/cache echo "$BUST" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
  EOF
  docker build --build-arg BUST=1 -t cachemount .
  docker build --build-arg BUST=2 -t cachemount .
  cd ~
```

```task
id: aptcache
title: An apt cache that keeps its packages
goal: |
  In `~/lab/m05/aptcache`, write a Dockerfile based on `debian:trixie-slim` that installs `jq` with `apt-get`. It needs cache mounts at `/var/cache/apt` and `/var/lib/apt` with `sharing=locked`. Before that, it must remove `/etc/apt/apt.conf.d/docker-clean` and turn on `Keep-Downloaded-Packages`, so the downloaded `.deb` files stay in the cache. Build it as `aptcache`.
hints:
  - The reference's recipe is two `RUN` lines. The first changes apt's settings, and the second installs.
  - "`rm -f /etc/apt/apt.conf.d/docker-clean; echo 'Binary::apt::APT::Keep-Downloaded-Packages \"true\";' > /etc/apt/apt.conf.d/keep-cache`"
checks:
  - name: jq works in the image
    run: docker run --rm aptcache jq --version
    match: 'jq-1\.\d+(\.\d+)*'
  - name: No .deb file is in the image
    run: docker run --rm aptcache sh -c 'find / -xdev -name "*.deb" | wc -l'
    expect: "0"
  - name: The builder's apt cache holds jq's package
    run: printf 'FROM debian:trixie-slim\nARG X\nRUN --mount=type=cache,target=/var/cache/apt,sharing=locked ls /var/cache/apt/archives\n' | docker build --progress=plain --build-arg X=$(cat /proc/sys/kernel/random/uuid) -o type=cacheonly - 2>&1 | grep -cE ' jq_[^ ]*\.deb$'
    expect: "1"
solution: |
  mkdir -p /home/learner/lab/m05/aptcache && cd /home/learner/lab/m05/aptcache
  cat > Dockerfile <<'EOF'
  FROM debian:trixie-slim
  RUN rm -f /etc/apt/apt.conf.d/docker-clean; \
      echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache
  RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
      --mount=type=cache,target=/var/lib/apt,sharing=locked \
      apt-get update && apt-get install -y --no-install-recommends jq
  EOF
  docker build -t aptcache .
  cd ~
```

```task
id: cacheowner
title: A cache for a user who is not root
goal: |
  In `~/lab/m05/cacheowner`, write a Dockerfile based on `alpine:3.22` that:

  - adds a user `app` with UID 1000 (`adduser -D -u 1000 app`) and switches to it with `USER app`
  - in one `RUN` step, mounts a cache at `/home/app/.cache` that `app` can write to, writes a file into it, and saves the cache folder's owner as `uid:gid` to `/home/app/owner` (for example with `stat -c %u:%g /home/app/.cache`)

  Build it as `cacheowner`.
hints:
  - Without options, a new cache folder belongs to root with mode 0755, so `app` gets `Permission denied`.
  - "`--mount=type=cache,target=/home/app/.cache,uid=1000,gid=1000`"
checks:
  - name: The cache folder belonged to app during the step
    run: docker run --rm cacheowner cat /home/app/owner
    expect: "1000:1000"
  - name: The image runs as app
    run: docker image inspect --format '{{.Config.User}}' cacheowner
    expect: app
  - name: The cache's contents are not in the image
    run: docker run --rm cacheowner sh -c 'ls -A /home/app/.cache 2>/dev/null | wc -l'
    expect: "0"
solution: |
  mkdir -p /home/learner/lab/m05/cacheowner && cd /home/learner/lab/m05/cacheowner
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22
  RUN adduser -D -u 1000 app
  USER app
  RUN --mount=type=cache,target=/home/app/.cache,uid=1000,gid=1000 \
      touch /home/app/.cache/used && stat -c %u:%g /home/app/.cache > /home/app/owner
  EOF
  docker build -t cacheowner .
  cd ~
```

```task
id: bindmount
title: Read a big file without keeping it
goal: |
  In `~/lab/m05/bindmount`, create a 1 MiB file `big.txt` (for example with `head -c 1048576 /dev/zero > big.txt`). Write a Dockerfile based on `alpine:3.22` that bind-mounts `big.txt` at `/tmp/big.txt` in one `RUN` step and writes its size in bytes to `/size`. Build it as `bindmount`.
hints:
  - "`RUN --mount=type=bind,source=big.txt,target=/tmp/big.txt wc -c < /tmp/big.txt > /size`"
checks:
  - name: The step measured 1048576 bytes
    run: docker run --rm bindmount sh -c 'tr -d " " < /size'
    expect: "1048576"
  - name: big.txt is not in the image
    run: docker run --rm bindmount sh -c 'test ! -e /tmp/big.txt && echo not-in-image'
    expect: not-in-image
  - name: The last step is the RUN, and no step is a COPY
    run: docker image history --no-trunc --format '{{.CreatedBy}}' bindmount | awk 'NR==1{top=$1} /^COPY/{c++} END{print top, c+0}'
    expect: RUN 0
solution: |
  mkdir -p /home/learner/lab/m05/bindmount && cd /home/learner/lab/m05/bindmount
  head -c 1048576 /dev/zero > big.txt
  printf 'FROM alpine:3.22\nRUN --mount=type=bind,source=big.txt,target=/tmp/big.txt wc -c < /tmp/big.txt > /size\n' > Dockerfile
  docker build -t bindmount .
  cd ~
```
