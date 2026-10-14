---
id: platforms-and-manifest-lists
title: Platforms and image indexes
summary: "One tag, such as `alpine:3.22`, names an index: a list of images, one per platform, plus the attestations that describe them. Learn to read platform strings and indexes, how Docker chooses the image your host runs, and how to pull, run, save and remove one platform on purpose."
minutes: 28
objectives:
  - Read a platform string, and match it to the hardware and to what `uname -m` prints
  - Read an image index, and tell images from attestations
  - Predict which platform Docker runs, and choose another with `--platform` or `DOCKER_DEFAULT_PLATFORM`
  - Keep, save and remove single platforms of one image
sources:
  - title: Multi-platform builds
    url: https://docs.docker.com/build/building/multi-platform/
  - title: "docker image ls: --tree"
    url: https://docs.docker.com/reference/cli/docker/image/ls/
  - title: "docker image rm"
    url: https://docs.docker.com/reference/cli/docker/image/rm/
  - title: OCI image index specification
    url: https://github.com/opencontainers/image-spec/blob/main/image-index.md
resources:
  - title: "Attestation storage"
    url: https://docs.docker.com/build/metadata/attestations/attestation-storage/
    kind: docs
    note: "How SBOM and provenance attestations sit in an index next to the images they describe."
  - title: "Official Images: architectures other than amd64"
    url: https://github.com/docker-library/official-images#architectures-other-than-amd64
    kind: reference
    note: "Which architectures the Docker Official Images are built for, and how."
---

## One tag, many images

[[images-and-registries]] showed that `alpine:3.22` points to an **index** rather than to one image. The index lists one image manifest per **platform**, and each manifest names that platform's config and layers:

```diagram image-anatomy
```

A platform is written `OS/ARCHITECTURE[/VARIANT]`:

| Platform | Runs on |
| --- | --- |
| `linux/amd64` | Intel and AMD servers and PCs |
| `linux/arm64`, also written `linux/arm64/v8` | Apple silicon, AWS Graviton, a Raspberry Pi 4 or 5 with a 64-bit OS |
| `linux/arm/v7`, or just `linux/arm` | 32-bit ARM, such as a Raspberry Pi with a 32-bit OS |
| `linux/arm/v6` | the oldest Raspberry Pi boards |
| `linux/386` | 32-bit x86 PCs |
| `linux/ppc64le`, `linux/s390x`, `linux/riscv64` | IBM Power, IBM Z mainframes, RISC-V boards |
| `windows/amd64` | Windows containers, which a Linux engine never runs |

Inside a container, `uname -m` uses the kernel's names instead. Every platform of `alpine:3.22`, run on an arm64 host that can emulate the rest:

```console runnable
$ docker version -f '{{.Server.Os}}/{{.Server.Arch}}'
linux/arm64
$ for p in linux/amd64 linux/arm64 linux/arm/v7 linux/arm/v6 linux/386 linux/ppc64le linux/s390x linux/riscv64; do
    printf '%-16s %s\n' "$p" "$(docker run --rm --platform $p alpine:3.22 uname -m)"
  done
linux/amd64      x86_64
linux/arm64      aarch64
linux/arm/v7     armv7l
linux/arm/v6     armv7l
linux/386        i686
linux/ppc64le    ppc64le
linux/s390x      s390x
linux/riscv64    riscv64
```

Note `arm/v6` and `arm/v7` both answer `armv7l`: the variant distinguishes the instruction set the image was **built** for, and the kernel reports what it is executing on. Nothing here printed a warning, because each run named its platform.

## Reading an index

`docker buildx imagetools inspect` asks the registry for the index and prints every entry, with its annotations. `--raw` gives the JSON itself, which `jq` shortens to what matters here:

```console runnable
$ docker buildx imagetools inspect --raw alpine:3.22 | jq -c '.manifests[] | {platform, type: .annotations["vnd.docker.reference.type"]}'
{"platform":{"architecture":"amd64","os":"linux"},"type":null}
{"platform":{"architecture":"unknown","os":"unknown"},"type":"attestation-manifest"}
{"platform":{"architecture":"arm","os":"linux","variant":"v6"},"type":null}
{"platform":{"architecture":"unknown","os":"unknown"},"type":"attestation-manifest"}
…
```

`alpine:3.22` has sixteen entries: eight images, for amd64, arm/v6, arm/v7, arm64/v8, 386, ppc64le, riscv64 and s390x, and after each one an **attestation manifest**. Its platform is `unknown/unknown`, so no engine ever runs it, and its annotation `vnd.docker.reference.digest` names the image it describes. It holds the image's SBOM and build provenance, which [[security]] reads.

The ID `docker image ls` shows for `alpine:3.22` is the digest of the index, the same on every host. Each platform's image has its own digest.

```quiz
id: attestation-entries
question: "An index lists eight entries with platform `unknown/unknown`. What are they?"
options:
  - text: Attestations, such as the SBOM and provenance of the image each one names
    correct: true
  - text: Images for platforms Docker does not recognize
    why: "Their `vnd.docker.reference.type` annotation says `attestation-manifest`."
  - text: Broken entries that make pulls fail
    why: "Docker skips them when it chooses an image to run."
  - text: Layers shared by all platforms
    why: "Layers are listed in each image's manifest, never in the index."
explain: "`vnd.docker.reference.digest` in each one names the image it describes."
```

## Which platform runs

Unless told otherwise, Docker pulls and runs the image for **the Engine's own platform**. Three things change that:

- **`--platform`** on `pull`, `run`, `create`, `build`, `save`, `history`, `image inspect` and `image rm` chooses one explicitly.
- **`DOCKER_DEFAULT_PLATFORM`**, an environment variable of the CLI, sets the default for every command that has `--platform`.
- **The only one the host holds.** When the host holds one platform of an image and it is not the Engine's own, `docker run` runs that one and warns you. It does not pull the Engine's platform, even when the index lists it.

Here `amd-only` was built from a Dockerfile with `FROM alpine:3.22` and `CMD ["uname", "-m"]`, for amd64 only:

```console runnable
$ DOCKER_DEFAULT_PLATFORM=linux/amd64 docker run --rm alpine:3.22 uname -m
x86_64
$ docker build -q --platform linux/amd64 -t amd-only .
$ docker run --rm amd-only
WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
x86_64
```

Both ran because this host can **emulate** amd64, which the next lesson looks at. A Linux server without emulation fails them with `exec format error`.

Two details in that output are worth separating. The warning went to **stderr**, not stdout, so a script that captures only stdout never sees it:

```console runnable
$ docker run --rm amd-only > out 2> err
$ cat out
x86_64
$ cat err
WARNING: The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
```

And it is tied to this image being a plain single-platform image, not to running something foreign. Save one foreign platform of an index to an archive, load it into an engine that holds nothing else, and the same mismatch is silent:

```console runnable
$ docker load -i armv7.tar
Loaded image: alpine:3.22
$ docker image ls --tree alpine:3.22
IMAGE                 ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22           947bab19f99a       9.25MB         3.21MB
└─ linux/arm/v7       947bab19f99a       9.25MB         3.21MB
$ docker run --rm alpine:3.22 uname -m > out 2> err
$ cat out; cat err
armv7l
```

`armv7l` on an arm64 host, nothing on stderr. The archive carries an index with one entry, so Docker **selected** the only platform on offer rather than noticing a mismatch, and selection is normal operation. Worth knowing before you rely on that warning to catch a wrong-architecture image in CI.

### What the emulation costs, by platform

"This host can emulate the rest" hides a 9× range. The same counting loop in each platform's `alpine:3.22`, best of three:

```console runnable
$ docker run --rm --platform $p alpine:3.22 sh -c 'i=0; while [ $i -lt 200000 ]; do i=$((i+1)); done'
linux/arm64     0.55s    1.0x native
linux/amd64     0.68s    1.2x native
linux/riscv64   3.90s    7.0x native
linux/arm/v7    4.00s    7.2x native
linux/arm/v6    4.08s    7.4x native
linux/ppc64le   4.38s    7.9x native
linux/s390x     4.54s    8.2x native
linux/386       4.92s    8.9x native
```

Two mechanisms, visible in one column. **amd64 at 1.2× is not emulation in the usual sense** - on Apple silicon Docker Desktop routes it through Rosetta, which translates x86-64 ahead of time; everything else goes through qemu at seven to nine times native. So the platform most people need to emulate is the cheap one, and a CI job that builds `linux/s390x` by emulation on an arm64 runner is paying eightfold for every compiler invocation. That is the argument for native runners or remote builders in *CI caching and multi-platform*.

It also refines a claim that is easy to make about compatible platforms: an arm64 CPU **may** execute 32-bit ARM code natively, but Apple silicon dropped AArch32 at the hardware level, so `linux/arm/v7` here is qemu at 7.2×, not a native run. Measure it rather than assume it; one `time` tells you which side of that line your host is on.

Pulling is stricter. If the index has no image for the platform you ask for, the pull fails:

```console runnable
$ docker pull --platform linux/mips64le alpine:3.22
Error response from daemon: no matching manifest for linux/mips64le in the manifest list entries: no match for platform in manifest: not found
```

That goes for one-platform builds too. Docker 29 pushes them as an index, holding the image and its attestation, so once `amd-only` has gone through a registry, a host of another platform finds no entry for itself:

```console runnable
$ docker tag amd-only localhost:5000/learn/amd-only:1
$ docker push -q localhost:5000/learn/amd-only:1
localhost:5000/learn/amd-only:1
$ docker image rm localhost:5000/learn/amd-only:1
Untagged: localhost:5000/learn/amd-only:1
$ docker run --rm localhost:5000/learn/amd-only:1
Unable to find image 'localhost:5000/learn/amd-only:1' locally
docker: Error response from daemon: no matching manifest for linux/arm64/v8 in the manifest list entries: no match for platform in manifest: not found
$ docker run --rm --platform linux/amd64 localhost:5000/learn/amd-only:1
Unable to find image 'localhost:5000/learn/amd-only:1' locally
…
x86_64
```

Only an image pushed as a plain manifest, without an index, by older tools or with `--provenance=false`, is pulled whatever its platform, and then runs with the warning.

```quiz
id: amd-on-arm
question: "Your amd64 CI builds `app:1` with Docker 29, without `--platform`, and pushes it. A teammate runs `docker run app:1` on an arm64 server. What happens?"
options:
  - text: "The pull fails with `no matching manifest for linux/arm64/v8`"
    correct: true
  - text: It starts, then fails with `exec format error`
    why: "Docker never downloads the amd64 image: the index has no arm64 entry, so the pull stops first."
  - text: It runs under emulation, with a warning
    why: "That happens to an image pushed as a plain manifest, without an index. Docker 29's builds push an index."
  - text: Docker builds an arm64 variant on the fly
    why: "Docker runs what the registry has; it never rebuilds images."
explain: "The pushed index holds the amd64 image and its attestation. Build for every platform your users run, as the rest of this module shows."
```

## Several platforms side by side

The containerd image store keeps any number of platforms of one image. `docker image ls --tree` shows them all, with `0B` for platforms the index lists but this host has not downloaded:

```console runnable
$ docker pull -q --platform linux/amd64 alpine:3.22
docker.io/library/alpine:3.22
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       26.3MB         8.09MB
├─ linux/amd64          3e9b4b680bfc       12.8MB         3.79MB
├─ linux/arm/v6         450c744b1ef4           0B             0B
├─ linux/arm/v7         947bab19f99a           0B             0B
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432           0B             0B
├─ linux/ppc64le        d3f9354d41e5           0B             0B
├─ linux/riscv64        ddd567990d0f           0B             0B
└─ linux/s390x          5fd1c1a839a5           0B             0B
```

Pull them all and every row has a size, with the tag's row showing the total:

```console runnable
$ for p in amd64 arm/v6 arm/v7 arm64 386 ppc64le s390x riscv64; do docker pull -q --platform linux/$p alpine:3.22 >/dev/null; done
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22             5291449c3df7       95.6MB         29.7MB
├─ linux/amd64          3e9b4b680bfc       12.8MB         3.79MB
├─ linux/arm/v6         450c744b1ef4         11MB          3.5MB
├─ linux/arm/v7         947bab19f99a       9.25MB         3.21MB
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
├─ linux/386            1136d3a02432       11.3MB         3.61MB
├─ linux/ppc64le        d3f9354d41e5       13.4MB         3.72MB
├─ linux/riscv64        ddd567990d0f       11.2MB         3.51MB
└─ linux/s390x          5fd1c1a839a5       12.7MB         3.64MB
```

95.6 MB for one tag of a 3 MB base image, which is the cost of keeping every platform of everything. `docker image ls` without `--tree` shows that single total and nothing about where it went.

`U` in `EXTRA` marks a platform a container uses, which is also what stops it being pruned:

```console runnable
$ docker run -d --name pin --platform linux/amd64 alpine:3.22 sleep 120
$ docker image ls --tree alpine:3.22
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
├─ linux/amd64          3e9b4b680bfc       12.8MB         3.79MB   U
├─ linux/arm64/v8       2e1a7aa4cbc4       13.3MB         4.12MB
```

`docker run --platform` pulls a platform it does not have yet, and `history` and `image inspect` take `--platform` to show one. Each really is a different image:

```console runnable
$ docker history --platform linux/amd64 alpine:3.22
IMAGE          CREATED       CREATED BY                                      SIZE      COMMENT
5291449c3df7   10 days ago   CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      10 days ago   ADD alpine-minirootfs-3.22.6-x86_64.tar.gz /…   8.97MB    buildkit.dockerfile.v0
$ docker history --platform linux/s390x alpine:3.22 | tail -1
<missing>      2 weeks ago   ADD alpine-minirootfs-3.22.6-s390x.tar.gz / …   9.05MB    buildkit.dockerfile.v0
$ docker image inspect --platform linux/386 alpine:3.22 -f '{{.Os}}/{{.Architecture}} {{.Size}} bytes, {{len .RootFS.Layers}} layer'
linux/386 11340075 bytes, 1 layer
$ docker image inspect --platform linux/mips64le alpine:3.22
Error response from daemon: image with reference alpine:3.22 was found but does not provide the specified platform (linux/mips64le)
```

Two different rootfs tarballs, named for their architecture, built by the same Dockerfile - the index is the only thing the eight have in common.

```command
id: tree-view
question: "Show every platform of `alpine:3.22`, and how much of each this host holds."
accept:
  - docker image ls --tree alpine:3.22
  - docker images --tree alpine:3.22
pattern: '^docker (image ls|image list|images) --tree alpine:3\.22$'
placeholder: docker image ls …
```

### Removing and saving one platform

`docker image rm --platform` frees one platform and keeps the tag. It refuses without `--force`, because content shared by other tags would go too, and it takes a comma-separated list:

```console runnable
$ docker image rm --platform linux/riscv64 alpine:3.22
Error response from daemon: Content will be removed from all images referencing this variant. Use —-force to force delete.
$ docker image rm --force --platform linux/riscv64,linux/s390x alpine:3.22
Deleted: sha256:ddd567990d0fe41158fd851e03e23f1a65c60cb9dd152afe318c9476ecb85e7f
Deleted: sha256:5fd1c1a839a5c24fe563cb20862fca94368fa229800ad960bdc22fe166b06d6c
```

The rows stay in the tree, back at `0B`, because the index still lists them.

`docker save` writes every platform the host holds. `--platform` writes one, which is what a device without internet access needs:

```console runnable
$ docker save --platform linux/arm/v7 -o alpine-armv7.tar alpine:3.22
$ du -h alpine-armv7.tar
3.2M	alpine-armv7.tar
$ docker save --platform linux/s390x -o s390x.tar alpine:3.22
Error response from daemon: no suitable export target found: image with reference alpine:3.22 was found but does not provide the specified platform (linux/s390x)
```

A platform must be pulled before it can be saved. What is in the archive is an OCI layout:

```console runnable
$ tar tf armv7.tar | head -4
blobs/
blobs/sha256/
blobs/sha256/07acbb22bc89fa54231febcd982103373c9a1199bc23a4581d7a330633a63bd3
blobs/sha256/947bab19f99aef448855af6d1886613d95d311a1b8bf9d32e7b329eb76ab4e44
$ tar xOf armv7.tar index.json | jq -c '.manifests[] | {mediaType, annotations}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":{"com.docker.official-images.bashbrew.arch":"arm32v7",…}}
```

`947bab19f99a` in the blob list is the arm/v7 manifest's own digest, the same ID the tree printed for that row. `docker load` on the device brings back `alpine:3.22` with that one platform - and the tag's ID is then `947bab19f99a`, the manifest, rather than `5291449c3df7`, the index it came from. A tag's ID tells you which of the two you are holding.

## Practice

```task
id: platform-list
title: The platforms of an image
goal: |
  Write every platform `alpine:3.22` is published for into `~/lab/mp/platforms.txt`, one per line, in the order the index lists them, written as the index writes them (for example `linux/arm64/v8`). Leave out the attestation entries.
hints:
  - "`docker buildx imagetools inspect alpine:3.22` prints a `Platform:` line for every entry."
  - "`awk '/Platform:/ && $2 != \"unknown/unknown\" {print $2}'` keeps the platforms of the images."
setup: mkdir -p /home/learner/lab/mp && rm -f /home/learner/lab/mp/platforms.txt
checks:
  - name: platforms.txt lists the images' platforms, in the index's order
    run: |
      docker buildx imagetools inspect alpine:3.22 | awk '/Platform:/ && $2 != "unknown/unknown" {print $2}' > /tmp/want.txt
      cmp -s /tmp/want.txt /home/learner/lab/mp/platforms.txt && echo same
    expect: same
  - name: No attestation entries are listed
    run: grep -c unknown /home/learner/lab/mp/platforms.txt
    expect: "0"
solution: |
  docker buildx imagetools inspect alpine:3.22 | awk '/Platform:/ && $2 != "unknown/unknown" {print $2}' > /home/learner/lab/mp/platforms.txt
```

```task
id: offline-armv7
title: An image for a device without internet
goal: |
  A Raspberry Pi running a 32-bit OS, platform `linux/arm/v7`, has no internet access. Save **only** its platform of `busybox:1.37` to `~/lab/mp/busybox-armv7.tar`, ready for `docker load` on the Pi.
hints:
  - "`docker save --platform` writes one platform, but only one this host already holds."
  - "`docker pull --platform linux/arm/v7 busybox:1.37` fetches it; it does not need emulation."
setup: |
  mkdir -p /home/learner/lab/mp && rm -f /home/learner/lab/mp/busybox-armv7.tar
  docker image rm --force --platform linux/arm/v7 busybox:1.37 >/dev/null 2>&1; true
checks:
  - name: The archive holds one image, for linux/arm/v7
    run: tar -xOf /home/learner/lab/mp/busybox-armv7.tar index.json | jq -r '.manifests[] | select(.platform) | .platform.os + "/" + .platform.architecture + "/" + .platform.variant'
    expect: linux/arm/v7
  - name: It loads as busybox:1.37
    run: tar -xOf /home/learner/lab/mp/busybox-armv7.tar manifest.json | jq -r '.[].RepoTags[]'
    expect: busybox:1.37
solution: |
  docker pull -q --platform linux/arm/v7 busybox:1.37
  docker save --platform linux/arm/v7 -o /home/learner/lab/mp/busybox-armv7.tar busybox:1.37
```

```task
id: drop-platforms
title: Free the platforms you do not run
goal: |
  Someone pulled the `linux/riscv64` and `linux/s390x` images of `alpine:3.22` onto this host. Free both, keeping the tag `alpine:3.22` and the image for this host's own platform.
hints:
  - "`docker image ls --tree alpine:3.22` shows what each platform takes."
  - "`docker image rm --platform` needs `--force`, and takes a comma-separated list."
setup: |
  docker pull -q --platform linux/riscv64 alpine:3.22 >/dev/null
  docker pull -q --platform linux/s390x alpine:3.22 >/dev/null
  docker pull -q alpine:3.22 >/dev/null
checks:
  - name: riscv64 and s390x are no longer on this host
    run: |
      for p in linux/riscv64 linux/s390x; do docker save --platform $p alpine:3.22 >/dev/null 2>&1 && echo "$p still here"; done; echo checked
    expect: checked
  - name: alpine:3.22 still runs this host's platform
    run: docker run --rm --pull never alpine:3.22 echo runs
    expect: runs
solution: |
  docker image rm --force --platform linux/riscv64,linux/s390x alpine:3.22
```

```mistakes Common mistakes
- **Reading `uname -m` as a platform.** `aarch64` is `linux/arm64` and `x86_64` is `linux/amd64`; tools that take `--platform` want Docker's names.
- **Pushing an image built on one machine for everyone.** Without `--platform`, it is built for that machine's platform only, and hosts of other platforms fail to pull it with `no matching manifest`.
- **Leaving `DOCKER_DEFAULT_PLATFORM` set in a shell profile.** Every build and run of that shell quietly uses it.
- **Pulling another platform for a quick test, and forgetting it.** If the host holds only that platform, `docker run` keeps using it under emulation instead of pulling the host's own.
- **Saving a platform you have not pulled.** `docker save --platform` only writes what the host holds.
- **Relying on the platform warning in a script.** It goes to stderr, and it does not appear at all when the tag resolves through an index to its only entry - a loaded single-platform archive runs foreign and silent.
- **Treating "it can emulate" as one speed.** On this host amd64 costs 1.2× native through Rosetta and every other platform 7-9× through qemu. A multi-platform build that compiles under qemu pays that on every invocation.
- **Assuming an arm64 CPU runs `linux/arm/v7` natively.** Apple silicon dropped 32-bit ARM, so those images are emulated too. Time one run rather than reasoning from the architecture.
- **Keeping every platform of every image.** Eight platforms of `alpine:3.22` is 95.6 MB of a 3 MB base image, and `docker image ls` reports only the total.
```
