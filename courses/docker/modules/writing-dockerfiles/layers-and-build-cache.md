---
id: layers-and-build-cache
title: Layers and the build cache
summary: "A rebuild after a one-line change should take a second. Rebuild one Dockerfile again and again, changing one thing at a time: which steps leave a layer and why a deleted file still weighs (down to the whiteout), what the COPY checksum counts (content and mode, not mtime, not the owner) from BuildKit's source, RUN matched on its text, ADD rechecking a URL with ETags, LABEL, ENV, ARG, secrets and SOURCE_DATE_EPOCH, the docs' own broken comment, --no-cache-filter, and what a prune frees."
minutes: 35
objectives:
  - Say which instructions leave a layer, and show why a file deleted in a later step still weighs
  - Predict a cache hit or miss for COPY and ADD (content, mode, owner, mtime, unused files), RUN, an ADD URL, LABEL, ENV, ARG and secrets
  - Explain why one miss reruns every step after it, and order a Dockerfile from rarely to often changing steps
  - Force rebuilds with `--no-cache` and `--no-cache-filter`, and read `docker buildx du` and `docker builder prune`
sources:
  - title: Docker build cache
    url: https://docs.docker.com/build/cache/
  - title: Build cache invalidation
    url: https://docs.docker.com/build/cache/invalidation/
  - title: Using the build cache
    url: https://docs.docker.com/get-started/docker-concepts/building-images/using-the-build-cache/
  - title: "Dockerfile reference: impact on build caching"
    url: https://docs.docker.com/reference/dockerfile/#impact-on-build-caching
resources:
  - title: "Optimize cache usage in builds"
    url: https://docs.docker.com/build/cache/optimize/
    kind: docs
    note: "Ordering, small contexts, cache mounts and external caches: the whole toolbox in one page."
  - title: "Cache storage backends"
    url: https://docs.docker.com/build/cache/backends/
    kind: docs
    note: "Share the build cache between machines and CI runs through a registry, GitHub Actions or local files."
  - title: "docker builder prune"
    url: https://docs.docker.com/reference/cli/docker/builder/prune/
    kind: reference
    note: "Remove build cache, all of it or only entries older than a given age."
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Shows wasted space: files added in one layer and deleted in a later one."
  - title: "BuildKit: cache/contenthash/tarsum.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/cache/contenthash/tarsum.go
    kind: reference
    note: "The header fields in a file's cache checksum, and the mtime field the current version leaves out."
  - title: "BuildKit: source/http/source.go"
    url: https://github.com/moby/buildkit/blob/v0.33.0/source/http/source.go
    kind: reference
    note: "How ADD rechecks a URL on every build with HEAD and If-None-Match."
---
## A build, step by step

"When you build the same Docker image multiple times, knowing how to optimize the build cache is a great tool for making sure the builds run fast" (from the docs). This lesson rebuilds a few small images again and again, changing one thing at a time, and reads which steps ran and which came from the cache.

BuildKit's plain progress output prints many lines per step. To keep each build to one line per step, the builds go through a small `awk` filter, `steps`:

```console runnable
$ cat ../steps; cat Dockerfile
#!/bin/sh
# one line per build step: its name, and CACHED or how long it ran,
# sorted by stage and step number
awk '
/^#[0-9]+ \[[^]]*[0-9]+\/[0-9]+\] / {
  id=$1; sub(/^#[0-9]+ /, "")
  if (!(id in name)) {
    n++; l=substr($0, 2); match(l, /[0-9]+\//)
    key[id]=sprintf("%s%03d %03d", substr(l, 1, RSTART-1), substr(l, RSTART, RLENGTH-1), n)
  }
  name[id]=substr($0, 1, 46); next }
/^#[0-9]+ CACHED$/ { st[$1]="CACHED"; next }
/^#[0-9]+ DONE / { if (st[$1]!="CACHED") st[$1]="ran " $3; next }
/^#[0-9]+ ERROR/ { st[$1]="ERROR" }
END { for (id in key) printf "%s\t%-46s  %s\n", key[id], name[id], st[id] | "sort | cut -f2-" }'
FROM alpine:3.22
WORKDIR /app
COPY deps.txt .
RUN sleep 3 && cp deps.txt /deps-installed
COPY app.sh .
RUN echo "built at $(date +%T)" > /stamp
CMD ["sh", "app.sh"]
```

- The first block of the filter catches the line that names a step, such as `#8 [4/6] RUN sleep 3 …`, and keeps its name, cut to 46 characters, under its id `#8`. It also builds a sort key from the stage name and the step number, because BuildKit runs independent steps in parallel and prints them in the order they finish.
- **`CACHED`**: BuildKit prints `#8 CACHED` for a step whose result it already had.
- **`ran 3.1s`**: otherwise the step ends with a line such as `#8 DONE 3.1s`, and the filter prints how long it took.

The Dockerfile is a typical one in miniature. `deps.txt` stands for a dependency list such as `requirements.txt`, and `RUN sleep 3 && cp …` stands for the slow install. The last `RUN` writes the time it ran into `/stamp`, so the image itself shows whether the step ran:

```console runnable
$ docker build --progress=plain -t cache-demo . 2>&1 | ../steps; docker run --rm cache-demo sh -c 'sh app.sh; cat /stamp'
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              ran 0.0s
[3/6] COPY deps.txt .                           ran 0.0s
[4/6] RUN sleep 3 && cp deps.txt /deps-install  ran 3.1s
[5/6] COPY app.sh .                             ran 0.0s
[6/6] RUN echo "built at $(date +%T)" > /stamp  ran 0.2s
app v1
built at 15:29:10
```

Every step ran on this first build. The `RUN sleep 3` step took **`3.1s`**, and **`built at 15:29:10`** is the time the last step ran. The `FROM` line is the base image, already in the image store, so nothing runs for it.

## Which steps leave a layer

"Each instruction in this Dockerfile translates to a layer in your final image. You can think of image layers as a stack, with each layer adding more content on top of the layers that came before it" (from the docs). The history shows the layers and their sizes:

```console runnable
$ docker image history cache-demo --format '{{.Size}}\t{{.CreatedBy}}' | head -6
0B	CMD ["sh" "app.sh"]
8.19kB	RUN /bin/sh -c echo "built at $(date +%T)" >…
12.3kB	COPY app.sh . # buildkit
8.19kB	RUN /bin/sh -c sleep 3 && cp deps.txt /deps-…
12.3kB	COPY deps.txt . # buildkit
8.19kB	WORKDIR /app
```

- **`0B CMD ["sh" "app.sh"]`**: `CMD` only changes the image's configuration and adds no files. `ENV`, `LABEL`, `EXPOSE`, `ARG`, `ENTRYPOINT`, `USER` and the other configuration instructions are the same, and *Image layers and history* in [[images-and-registries]] reads how the config marks them as `empty_layer`.
- **`WORKDIR /app`**, **`8.19kB`**: `WORKDIR` created the folder `/app`, so it has a layer.
- **`COPY`** and **`RUN`** rows: each one changed files and left a layer. The sizes count disk blocks of 4096 bytes, not bytes: the `COPY deps.txt .` layer holds a 15-byte file and shows 12.3 kB, three blocks.

### A deleted file still weighs

Layers are stacked and never change. A later step that deletes a file adds a layer that hides it, and the earlier layer keeps the file:

```console runnable
$ cat Dockerfile.waste Dockerfile.clean; docker build -q -f Dockerfile.waste -t layer-waste . >/dev/null; docker build -q -f Dockerfile.clean -t layer-clean . >/dev/null; docker image history layer-waste --format '{{.Size}}\t{{.CreatedBy}}' | head -2; docker image history layer-clean --format '{{.Size}}\t{{.CreatedBy}}' | head -1
FROM alpine:3.22
RUN dd if=/dev/urandom of=/big.bin bs=1M count=20
RUN rm /big.bin
FROM alpine:3.22
RUN dd if=/dev/urandom of=/big.bin bs=1M count=20 && rm /big.bin
4.1kB	RUN /bin/sh -c rm /big.bin # buildkit
21MB	RUN /bin/sh -c dd if=/dev/urandom of=/big.bi…
4.1kB	RUN /bin/sh -c dd if=/dev/urandom of=/big.bi…
```

- **`21MB RUN /bin/sh -c dd …`**: `layer-waste`'s first `RUN` wrote 20 MiB of random data.
- **`4.1kB RUN /bin/sh -c rm /big.bin`**: the second `RUN` deleted it, and its layer is one block.
- **`4.1kB RUN /bin/sh -c dd … && rm /big.bin`**: `layer-clean` did both in one step, so the file never reached a layer.

```console runnable
$ for i in layer-waste layer-clean alpine:3.22; do printf '%-12s %s\n' $i $(docker image inspect -f '{{.Size}}' $i); done; docker run --rm layer-waste ls /big.bin
layer-waste  55286573
layer-clean  13332469
alpine:3.22  13328448
ls: /big.bin: No such file or directory
```

- **`layer-waste 55286573`**: `.Size` counts both the compressed layers and the unpacked snapshots on the containerd image store, so the 20 MiB file is counted twice: 55,286,573 − 13,332,469 = 41,954,104 bytes, about 2 × 20.98 MB. Random data does not compress.
- **`layer-clean 13332469`**: 4,021 bytes more than **`alpine:3.22`**.
- **`ls: /big.bin: No such file or directory`**: in a container both images look the same.

The saved image shows where the bytes are. `docker save` writes each layer as a gzip-compressed tar file under `blobs/sha256/`; the loop lists every blob that is one, with its size and its first entries:

```console runnable
$ docker save layer-waste -o w.tar && mkdir x && tar -xf w.tar -C x && for b in x/blobs/sha256/*; do t=$(tar -tzf $b 2>/dev/null | head -3 | tr '\n' ' ') && [ -n "$t" ] && echo "$(stat -c %s $b) $t"; done | sort -n
77 .wh.big.bin
4123084 bin/ bin/arch bin/ash
20978067 big.bin
```

- **`4123084 bin/ bin/arch bin/ash`**: alpine's layer.
- **`20978067 big.bin`**: the first `RUN`'s layer, holding the whole file.
- **`77 .wh.big.bin`**: the second `RUN`'s layer, holding only a **whiteout**, an empty file whose name tells the storage driver to hide `big.bin` from the layers below. It is all a deletion can add.

Temporary files, package caches and build tools must be removed in the same `RUN` that created them, or kept out of the final image with a multi-stage build, from *Multi-stage builds* in [[buildkit-builds]].

## How the cache decides

"For each instruction, the builder checks whether it can reuse the instruction from the build cache" (from the docs). The first rule: "If no cached layer matches the instruction exactly, the cache is invalidated" (from the docs). With nothing changed, every step matches:

```console runnable
$ docker build --progress=plain -t cache-demo . 2>&1 | ../steps; docker run --rm cache-demo cat /stamp
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 && cp deps.txt /deps-install  CACHED
[5/6] COPY app.sh .                             CACHED
[6/6] RUN echo "built at $(date +%T)" > /stamp  CACHED
built at 15:29:10
```

All five steps after `FROM` say **`CACHED`**, and **`built at 15:29:10`** is the time of the first build: the last `RUN` did not run again, and its old layer was reused.

The second rule is the one that shapes every Dockerfile. "If a layer changes, all other layers that come after it are also affected" (from the docs). `app.sh` changes:

```console runnable
$ echo 'echo "app v2"' > app.sh; docker build --progress=plain -t cache-demo . 2>&1 | ../steps; docker run --rm cache-demo sh -c 'sh app.sh; cat /stamp'
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 && cp deps.txt /deps-install  CACHED
[5/6] COPY app.sh .                             ran 0.0s
[6/6] RUN echo "built at $(date +%T)" > /stamp  ran 0.2s
app v2
built at 15:29:12
```

- **`[5/6] COPY app.sh .`**, **`ran`**: the copied file changed.
- **`[6/6] RUN echo "built at …"`**, **`ran`**: its command did not change, but its parent layer did. "Once a layer changes, then all downstream layers need to be rebuilt as well. Even if they wouldn't build anything differently, they still need to re-run" (from the docs). **`built at 15:29:12`** is the new time.
- The slow `RUN sleep 3` came before the change, and stayed **`CACHED`**.

```diagram build-cache
```

### COPY and ADD: a checksum of the files

"For the `ADD` and `COPY` instructions, and for `RUN` instructions with bind mounts (`RUN --mount=type=bind`), the builder calculates a cache checksum from file metadata to determine whether cache is valid" (from the docs). Which metadata counts is easiest to see by changing one thing at a time on `deps.txt`. First its modification time:

```console runnable
$ touch -d '2020-01-01 00:00' deps.txt; ls -l --full-time deps.txt; docker build --progress=plain -t cache-demo . 2>&1 | ../steps
-rw-r--r-- 1 learner learner 15 2020-01-01 00:00:00.000000000 +0000 deps.txt
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 && cp deps.txt /deps-install  CACHED
[5/6] COPY app.sh .                             CACHED
[6/6] RUN echo "built at $(date +%T)" > /stamp  CACHED
```

`ls -l --full-time` shows the date **`2020-01-01 00:00:00`**, and every step stayed **`CACHED`**. "The modification time of a file (`mtime`) is not taken into account when calculating the cache checksum" (from the docs).

Then its permissions:

```console runnable
$ chmod 600 deps.txt; ls -l --full-time deps.txt; docker build --progress=plain -t cache-demo . 2>&1 | ../steps
-rw------- 1 learner learner 15 2020-01-01 00:00:00.000000000 +0000 deps.txt
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           ran 0.0s
[4/6] RUN sleep 3 && cp deps.txt /deps-install  ran 3.1s
[5/6] COPY app.sh .                             ran 0.0s
[6/6] RUN echo "built at $(date +%T)" > /stamp  ran 0.2s
```

**`-rw-------`**: mode 600 instead of 644, and **`COPY deps.txt .`** ran again, followed by every step after it, the slow one included.

Then its owner:

```console runnable
$ chown 1000:999 deps.txt; ls -ln --full-time deps.txt; docker build --progress=plain -t cache-demo . 2>&1 | ../steps; docker run --rm cache-demo ls -ln deps.txt
-rw------- 1 1000 999 15 2020-01-01 00:00:00.000000000 +0000 deps.txt
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 && cp deps.txt /deps-install  CACHED
[5/6] COPY app.sh .                             CACHED
[6/6] RUN echo "built at $(date +%T)" > /stamp  CACHED
-rw-------    1 0        0               15 Jan  1  2020 deps.txt
```

- **`1000 999`**: the file's group is now 999, the `docker` group you belong to. A user can only give a file to a group they are in, and the owner and group both go in the checksum's header.
- Every step stayed **`CACHED`**.
- **`-rw------- 1 0 0 … Jan 1 2020 deps.txt`**: in the image, the file belongs to root, keeps its mode 600, and keeps its 2020 date. `COPY` without `--chown` gives files to root, and it keeps the modification time.

The checksum is BuildKit's version of the old `tarsum`. For each file it hashes a set of tar header fields, then the content (from the source, `cache/contenthash/tarsum.go`):

```go
func v0TarHeaderSelect(h *tar.Header) (orderedHeaders [][2]string) {
	return [][2]string{
		{"name", h.Name},
		{"mode", strconv.FormatInt(h.Mode, 10)},
		{"uid", strconv.Itoa(h.Uid)},
		{"gid", strconv.Itoa(h.Gid)},
		{"size", strconv.FormatInt(h.Size, 10)},
		{"mtime", strconv.FormatInt(h.ModTime.UTC().Unix(), 10)},
		{"typeflag", string([]byte{h.Typeflag})},
		{"linkname", h.Linkname},
		{"uname", h.Uname},
		{"gname", h.Gname},
		{"devmajor", strconv.FormatInt(h.Devmajor, 10)},
		{"devminor", strconv.FormatInt(h.Devminor, 10)},
	}
}
```

The version used today drops one field:

```go
	// Copy all headers from v0 excluding the 'mtime' header (the 5th element).
	v0headers := v0TarHeaderSelect(h)
	orderedHeaders = append(orderedHeaders, v0headers[0:5]...)
	orderedHeaders = append(orderedHeaders, v0headers[6:]...)
```

So `mode`, `uid` and `gid` count, and `mtime` does not. The owner did not count in this build because the client resets it before sending each file from your disk (from the source, `client/solve.go`):

```go
	resetUIDAndGID := func(p string, st *fstypes.Stat) fsutil.MapResult {
		st.Uid = 0
		st.Gid = 0
		return fsutil.MapResultKeep
	}
```

Every file in a local context arrives as owned by 0:0, whoever owns it on your disk. A change of content always counts, even when the size stays the same:

```console runnable
$ chown 1000:1000 deps.txt; chmod 644 deps.txt; docker build -q -t cache-demo . >/dev/null; sed -i 's/32/33/' deps.txt; cat deps.txt; wc -c < deps.txt; docker build --progress=plain -t cache-demo . 2>&1 | ../steps
requests==2.33
15
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           ran 0.0s
[4/6] RUN sleep 3 && cp deps.txt /deps-install  ran 3.1s
[5/6] COPY app.sh .                             ran 0.0s
[6/6] RUN echo "built at $(date +%T)" > /stamp  ran 0.2s
```

**`requests==2.33`**, still **`15`** bytes, and **`COPY deps.txt .`** ran again.

Files that no step uses do not count at all:

```console runnable
$ echo notes > notes.txt; mkdir -p tmp && echo x > tmp/scratch; docker build --progress=plain -t cache-demo . 2>&1 | ../steps
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 && cp deps.txt /deps-install  CACHED
[5/6] COPY app.sh .                             CACHED
[6/6] RUN echo "built at $(date +%T)" > /stamp  CACHED
```

`notes.txt` and `tmp/scratch` are new, and every step is **`CACHED`**. The Dockerfile copies `deps.txt` and `app.sh` by name, so BuildKit asked the client for those two files only, as *Build context and .dockerignore* showed. With `COPY . .`, the same new files would invalidate that step.

### RUN: the command text only

"Aside from the `ADD` and `COPY` commands, cache checking doesn't look at the files in the container to determine a cache match", and "In that case just the command string itself is used to find a match" (from the docs). The command string means the exact text, so even one more space counts:

```console runnable
$ sed -i 's/sleep 3 \&\& cp/sleep 3 \&\&  cp/' Dockerfile; grep sleep Dockerfile; docker build --progress=plain -t cache-demo . 2>&1 | ../steps
RUN sleep 3 &&  cp deps.txt /deps-installed
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 &&  cp deps.txt /deps-instal  ran 3.1s
[5/6] COPY app.sh .                             ran 0.0s
[6/6] RUN echo "built at $(date +%T)" > /stamp  ran 0.2s
```

**`RUN sleep 3 &&  cp deps.txt …`** with two spaces ran again, 3.1 seconds, and so did every step after it.

What the parser removes before building does not count. The space goes back, the instruction is written in lower case, and a comment is added on top:

```console runnable
$ sed -i 's/sleep 3 \&\&  cp/sleep 3 \&\& cp/; s/^RUN sleep/run sleep/; 1i # a comment changes nothing' Dockerfile; head -5 Dockerfile; docker build --progress=plain -t cache-demo . 2>&1 | ../steps
# a comment changes nothing
FROM alpine:3.22
WORKDIR /app
COPY deps.txt .
run sleep 3 && cp deps.txt /deps-installed
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.0s
[2/6] WORKDIR /app                              CACHED
[3/6] COPY deps.txt .                           CACHED
[4/6] RUN sleep 3 && cp deps.txt /deps-install  CACHED
[5/6] COPY app.sh .                             CACHED
[6/6] RUN echo "built at $(date +%T)" > /stamp  CACHED
```

All **`CACHED`**: instruction keywords are not case-sensitive and the step is still `RUN`, which BuildKit names **`[4/6] RUN sleep 3 …`** in upper case. The comment line is removed before the build. Neither changes the step itself.

Because only the text is compared, a `RUN` that downloads something keeps the old download. "This doesn't mean that the version of `curl` in your image is always up-to-date. Rebuilding the image one week later will still get you the same packages as before" (from the docs). To see it, an nginx container named `web` serves a file `v.txt` on the default bridge, at `172.17.0.2`. One step downloads it with `wget` in a `RUN`, the next with `ADD`:

```console runnable
$ cat Dockerfile; docker build --progress=plain -t remote . 2>&1 | ../steps; docker run --rm remote
FROM busybox
RUN wget -qO /run.txt http://172.17.0.2/v.txt
ADD http://172.17.0.2/v.txt /add.txt
CMD cat /run.txt /add.txt
[1/3] FROM docker.io/library/busybox:latest@sh  CACHED
[2/3] RUN wget -qO /run.txt http://172.17.0.2/  ran 0.1s
[3/3] ADD http://172.17.0.2/v.txt /add.txt      ran 0.0s
[3/3] ADD http://172.17.0.2/v.txt /add.txt      ran 0.1s
v1
v1
```

The file holds **`v1`**, and both steps got it. The `ADD` step appears twice: BuildKit downloads the URL in one step and copies the result into the image in a second step with the same name. Now the server's file changes to `v2`:

```console runnable
$ echo v2 > srv/v.txt; docker build --progress=plain -t remote . 2>&1 | ../steps; docker run --rm remote
[1/3] FROM docker.io/library/busybox:latest@sh  ran 0.0s
[2/3] RUN wget -qO /run.txt http://172.17.0.2/  CACHED
[3/3] ADD http://172.17.0.2/v.txt /add.txt      ran 0.0s
[3/3] ADD http://172.17.0.2/v.txt /add.txt      ran 0.0s
v1
v2
```

- **`RUN wget …`**, **`CACHED`**, and the image's first line is still **`v1`**. The command text did not change, so the old layer was reused.
- **`ADD http://…`**, **`ran`**, and the second line is **`v2`**. For a URL, `ADD` asks the server whether the file changed on every build.

A third build, with nothing changed anywhere:

```console runnable
$ docker build --progress=plain -t remote . 2>&1 | ../steps; docker run --rm remote
[1/3] FROM docker.io/library/busybox:latest@sh  ran 0.0s
[2/3] RUN wget -qO /run.txt http://172.17.0.2/  CACHED
[3/3] ADD http://172.17.0.2/v.txt /add.txt      ran 0.0s
[3/3] ADD http://172.17.0.2/v.txt /add.txt      CACHED
v1
v2
```

The download step **`ran`**, the copy step was **`CACHED`**: BuildKit asked the server again, got the same file, and reused the layer.

`--no-cache` ignores the cache for every step:

```console runnable
$ docker build --progress=plain --no-cache -t remote . 2>&1 | ../steps; docker run --rm remote
[1/3] FROM docker.io/library/busybox:latest@sh  CACHED
[2/3] RUN wget -qO /run.txt http://172.17.0.2/  ran 0.1s
[3/3] ADD http://172.17.0.2/v.txt /add.txt      CACHED
[3/3] ADD http://172.17.0.2/v.txt /add.txt      ran 0.0s
v2
v2
```

**`RUN wget`** ran, and **`v2`** is finally in both lines. The download step is **`CACHED`** this time: the server said the file had not changed, and BuildKit reused the file it had downloaded. The copy into the image ran again.

nginx's log shows each request, in order: method, path, status and the client's name:

```console runnable
$ docker logs web 2>&1 | grep 'v.txt' | awk '{print $6, $7, $9, $12}'
"GET /v.txt 200 "buildkit/v0.33"
"GET /v.txt 200 "Wget"
"HEAD /v.txt 200 "buildkit/v0.33"
"GET /v.txt 200 "buildkit/v0.33"
"HEAD /v.txt 304 "buildkit/v0.33"
"HEAD /v.txt 304 "buildkit/v0.33"
"GET /v.txt 200 "Wget"
```

| Request | Build | Meaning |
| --- | --- | --- |
| `GET 200 buildkit`, `GET 200 Wget` | first | `ADD` downloaded the file, then `wget` did |
| `HEAD 200 buildkit`, `GET 200 buildkit` | second | `ADD` asked first with `HEAD`; the file had changed, so it downloaded it |
| `HEAD 304 buildkit` | third | `304 Not Modified`: same file, nothing downloaded |
| `HEAD 304 buildkit`, `GET 200 Wget` | `--no-cache` | the file was unchanged; `wget` ran again |

`wget` made a request only when its `RUN` ran, in the first and the last build. BuildKit made one on every build. Once it has a copy of the file, it sends a `HEAD` request carrying the copy's `ETag` in an `If-None-Match` header, which asks "is the file still this one?" (from the source, `source/http/source.go`):

```go
	// Some servers seem to have trouble supporting If-None-Match properly even
	// though they return ETag-s. So first, optionally try a HEAD request with
	// manual ETag value comparison.
	if len(m) > 0 {
		req.Method = "HEAD"
		// we need to add accept-encoding header manually because stdlib only adds it to GET requests
		// some servers will return different etags if Accept-Encoding header is different
		req.Header.Set("Accept-Encoding", "gzip")
```

nginx answered `304 Not Modified` when the file was the same, and `200` with the new `ETag` when it had changed, and only then did BuildKit download it again with `GET`.

```quiz
id: run-cache
question: "Your Dockerfile has `RUN apk add --no-cache curl`. A new curl was released last week. What does a rebuild without any Dockerfile changes install?"
options:
  - The new curl, because apk always fetches the latest
  - text: The old curl, from the cached layer
    correct: true
  - Nothing, the step is skipped and curl is missing
  - It depends on the file's modification time
explain: RUN steps match on their command text only. Use `--no-cache`, change an earlier step, or pin versions to control this.
```

### LABEL, ENV and ARG

Instructions that leave no layer still take part in the cache, in different ways. The test Dockerfile has a `RUN` after each:

```console runnable
$ cat Dockerfile; docker build --progress=plain --build-arg BUILD_NO=1 -t meta . 2>&1 | ../steps
FROM busybox
LABEL version=1
RUN echo one > /one
ENV MODE=a
RUN echo two > /two
ARG BUILD_NO
RUN echo three > /three
[1/4] FROM docker.io/library/busybox:latest@sh  ran 0.0s
[2/4] RUN echo one > /one                       ran 0.2s
[3/4] RUN echo two > /two                       ran 0.2s
[4/4] RUN echo three > /three                   ran 0.2s
```

Only four steps are listed: **`FROM`** and the three **`RUN`**s. `LABEL`, `ENV` and `ARG` are not steps BuildKit runs; they change the image's configuration, or the environment of the steps after them. The `LABEL` changes:

```console runnable
$ sed -i 's/version=1/version=2/' Dockerfile; docker build --progress=plain --build-arg BUILD_NO=1 -t meta . 2>&1 | ../steps; docker image inspect meta -f '{{.Config.Labels}}'
[1/4] FROM docker.io/library/busybox:latest@sh  ran 0.0s
[2/4] RUN echo one > /one                       CACHED
[3/4] RUN echo two > /two                       CACHED
[4/4] RUN echo three > /three                   CACHED
map[version:2]
```

All three `RUN`s are **`CACHED`**, and the image has the new label, **`map[version:2]`**. A `LABEL` only goes into the image's config, so the steps after it are the same steps.

`ENV` changes:

```console runnable
$ sed -i 's/MODE=a/MODE=b/' Dockerfile; docker build --progress=plain --build-arg BUILD_NO=1 -t meta . 2>&1 | ../steps
[1/4] FROM docker.io/library/busybox:latest@sh  ran 0.0s
[2/4] RUN echo one > /one                       CACHED
[3/4] RUN echo two > /two                       ran 0.2s
[4/4] RUN echo three > /three                   ran 0.2s
```

**`RUN echo two`** and **`RUN echo three`** ran: an `ENV` variable is part of the environment of every later `RUN`, so those steps are not the same any more. **`RUN echo one`**, before the `ENV`, stayed cached.

The build argument changes:

```console runnable
$ docker build --progress=plain --build-arg BUILD_NO=2 -t meta . 2>&1 | ../steps
[1/4] FROM docker.io/library/busybox:latest@sh  ran 0.0s
[2/4] RUN echo one > /one                       CACHED
[3/4] RUN echo two > /two                       CACHED
[4/4] RUN echo three > /three                   ran 0.1s
```

Only **`RUN echo three`** ran, although it never reads `BUILD_NO`. "In particular, all `RUN` instructions following an `ARG` instruction use the `ARG` variable implicitly (as an environment variable), thus can cause a cache miss" (from the docs). A build number declared at the top of a Dockerfile reruns every step; declared where it is needed, it reruns only those. *Build arguments and scope* in [[buildkit-builds]] goes further.

### Secrets do not count

"The contents of build secrets are not part of the build cache. Changing the value of a secret doesn't result in cache invalidation" (from the docs). The `RUN` reads a secret into the variable `TOKEN` and records only its length:

```console runnable
$ cat Dockerfile; TOKEN=labtoken docker build --progress=plain --secret id=TOKEN -t sec . 2>&1 | ../steps; docker run --rm sec
FROM busybox
ARG CACHEBUST
RUN --mount=type=secret,id=TOKEN,env=TOKEN echo "token is ${#TOKEN} characters" > /len
CMD ["cat", "/len"]
[stage-0 1/2] FROM docker.io/library/busybox:l  CACHED
[stage-0 2/2] RUN --mount=type=secret,id=TOKEN  ran 0.2s
token is 8 characters
```

**`token is 8 characters`**: `labtoken`. The secret's value changes:

```console runnable
$ TOKEN=labtoken-rotated docker build --progress=plain --secret id=TOKEN -t sec . 2>&1 | ../steps; docker run --rm sec
[stage-0 1/2] FROM docker.io/library/busybox:l  ran 0.0s
[stage-0 2/2] RUN --mount=type=secret,id=TOKEN  CACHED
token is 8 characters
```

The step is **`CACHED`**, and the image still says **`8 characters`**, from the old value. The docs' answer is a build argument that you change together with the secret: "Build arguments do result in cache invalidation" (from the docs):

```console runnable
$ TOKEN=labtoken-rotated docker build --progress=plain --secret id=TOKEN --build-arg CACHEBUST=1 -t sec . 2>&1 | ../steps; docker run --rm sec
[stage-0 1/2] FROM docker.io/library/busybox:l  CACHED
[stage-0 2/2] RUN --mount=type=secret,id=TOKEN  ran 0.1s
token is 16 characters
```

`--build-arg CACHEBUST=1` changed the step's environment, the step ran, and **`token is 16 characters`** is `labtoken-rotated`. "Properties of secrets such as IDs and mount paths do participate in the cache checksum, and result in cache invalidation if changed" (from the docs).

### WORKDIR and SOURCE_DATE_EPOCH

"The `WORKDIR` instruction respects the `SOURCE_DATE_EPOCH` build argument when determining cache validity. Changing `SOURCE_DATE_EPOCH` between builds invalidates the cache for `WORKDIR` and all subsequent instructions" (from the docs). Three builds of a three-step Dockerfile, with `SOURCE_DATE_EPOCH=0`, `0` again, then `1`:

```console runnable
$ docker build --progress=plain --build-arg SOURCE_DATE_EPOCH=0 -t sde . 2>&1 | ../steps; docker build --progress=plain --build-arg SOURCE_DATE_EPOCH=0 -t sde . 2>&1 | ../steps; docker build --progress=plain --build-arg SOURCE_DATE_EPOCH=1 -t sde . 2>&1 | ../steps
[1/3] FROM docker.io/library/busybox:latest@sh  CACHED
[2/3] WORKDIR /w                                ran 0.0s
[3/3] RUN echo x > f                            ran 0.2s
[1/3] FROM docker.io/library/busybox:latest@sh  ran 0.1s
[2/3] WORKDIR /w                                CACHED
[3/3] RUN echo x > f                            CACHED
[1/3] FROM docker.io/library/busybox:latest@sh  CACHED
[2/3] WORKDIR /w                                ran 0.0s
[3/3] RUN echo x > f                            ran 0.2s
```

The second build was all **`CACHED`**, and the third reran **`WORKDIR /w`** and the `RUN` after it. `SOURCE_DATE_EPOCH` sets the timestamps of the files a build creates, for reproducible builds; set it to a fixed value, or to the commit's time if a new commit should rebuild. *Reproducible builds* in [[buildkit-builds]] uses it.

## Order for the cache

The rules lead to one way of writing every Dockerfile: "try to make expensive steps appear near the beginning of the Dockerfile. Steps that change often should appear near the end of the Dockerfile, to avoid triggering rebuilds of layers that haven't changed" (from the docs). For almost every language that means:

1. the base image and system packages,
2. the dependency manifest only (`package.json`, `requirements.txt`, `go.mod`…),
3. the slow dependency install,
4. the application source, which changes on every commit,
5. metadata such as `CMD`.

That is the order of the Dockerfile at the top of this lesson, and why editing `app.sh` never reran the 3-second step. A Python version:

```dockerfile
FROM python:3.12-alpine
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY . .
CMD ["python", "app.py"]
```

Editing `app.py` reruns only the last `COPY`. Had `COPY . .` come before `pip install`, every code change would reinstall every dependency.

The docs show the same fix for Node, with the comments written at the end of each line:

```dockerfile
COPY package.json yarn.lock .    # Copy package management files
RUN npm install                  # Install dependencies
COPY . .                         # Copy over project files
```

Copied as written, those comments break the build. "BuildKit treats lines that begin with `#` as a comment, unless the line is a valid parser directive. A `#` marker anywhere else in a line is treated as an argument" (from the docs). After `RUN`, the shell reads it as a comment, so `RUN npm install   # …` works. `COPY` has no shell:

```console runnable
$ cat Dockerfile; docker build -q -t docs-comment . 2>&1 | tail -4
FROM busybox
WORKDIR /app
COPY . .          # Copy over all files in the current directory
   3 | >>> COPY . .          # Copy over all files in the current directory
   4 |
--------------------
ERROR: failed to build: failed to solve: lstat /#: no such file or directory
```

**`lstat /#: no such file or directory`**: `COPY` took `#`, `Copy`, `over` and the other words as more files to copy, and the first one, `#`, is not in the context. Put a comment on its own line.

```quiz
id: order-fix
question: "Which order lets you change `app.py` without reinstalling dependencies?"
options:
  - "`COPY . .` then `RUN pip install -r requirements.txt`"
  - text: "`COPY requirements.txt .`, `RUN pip install -r requirements.txt`, then `COPY . .`"
    correct: true
  - "`RUN pip install -r requirements.txt` before any `COPY`"
  - The order does not matter with BuildKit
explain: Only the step that copies the changed file, and those after it, miss the cache.
```

Ordering is the first technique of the docs' *Optimize cache usage in builds*. The others: a small context, from the last lesson; bind mounts and cache mounts for `RUN`, from *RUN cache, bind and tmpfs mounts* in [[buildkit-builds]]; and an external cache shared between machines, from [[multi-platform-and-cache]].

## Throwing the cache away

"To force a re-execution of the `RUN` instruction, you can: Make sure that a layer before it has changed; Clear the build cache ahead of the build using `docker builder prune`; Use the `--no-cache` or `--no-cache-filter` options" (from the docs). A two-stage Dockerfile shows the two flags:

```console runnable
$ cat Dockerfile; docker build --progress=plain -t stages . 2>&1 | ../steps
FROM busybox AS install
RUN sleep 2 && echo deps > /deps

FROM busybox
COPY --from=install /deps /deps
RUN echo "final at $(date +%T)" > /final
[install 1/2] FROM docker.io/library/busybox:l  CACHED
[install 2/2] RUN sleep 2 && echo deps > /deps  ran 2.2s
[stage-1 2/3] COPY --from=install /deps /deps   ran 0.0s
[stage-1 3/3] RUN echo "final at $(date +%T)"   ran 0.2s
```

The first build ran everything. **`[install 2/2] RUN sleep 2 …`** took 2.1 seconds. The second stage's `FROM busybox` does not appear: it is the same as the first stage's, so BuildKit ran it once.

"The `--no-cache-filter` option lets you specify a specific build stage to invalidate the cache for" (from the docs):

```console runnable
$ docker build --progress=plain --no-cache-filter install -t stages . 2>&1 | ../steps
[install 1/2] FROM docker.io/library/busybox:l  CACHED
[install 2/2] RUN sleep 2 && echo deps > /deps  ran 2.2s
[stage-1 2/3] COPY --from=install /deps /deps   CACHED
[stage-1 3/3] RUN echo "final at $(date +%T)"   CACHED
```

- **`[install 2/2] RUN sleep 2 …`**, **`ran 2.2s`**: the `install` stage ran again.
- **`[stage-1 2/3] COPY --from=install /deps /deps`**, **`CACHED`**: the stage produced the same `/deps`, with the same content, so the checksum of the copied file matched, and the second stage was reused. `--no-cache-filter` invalidates the named stage, not the ones that use it.

`--no-cache` takes every step:

```console runnable
$ docker build --progress=plain --no-cache -t stages . 2>&1 | ../steps
[install 1/2] FROM docker.io/library/busybox:l  CACHED
[install 2/2] RUN sleep 2 && echo deps > /deps  ran 2.2s
[stage-1 2/3] COPY --from=install /deps /deps   ran 0.0s
[stage-1 3/3] RUN echo "final at $(date +%T)"   ran 0.2s
```

Every step after `FROM` ran, and the `COPY --from` too.

### The cache on disk

The cache lives in the builder, and it takes space. `docker buildx du` sums it up:

```console runnable
$ docker buildx du | tail -4
Shared:		48.31MB
Private:	474.1kB
Reclaimable:	48.77MB
Total:		48.79MB
```

- **`Total: 48.79MB`**: all cache records of this builder.
- **`Shared: 48.31MB`**: records whose data an image also holds, here image layers. Deleting such a record frees nothing while the image exists.
- **`Private: 474.1kB`**: data only the cache holds.

`docker builder prune` deletes records. Without `-a` it removes the private records and skips the shared ones; `-a` removes those too:

```console runnable
$ docker builder prune -f | tail -1; docker buildx du | tail -1; docker builder prune -af | tail -1; docker buildx du | tail -1
Total:	453.6kB
Total:		48.33MB
Total:	48.31MB
Total:		20.48kB
```

- **`Total: 453.6kB`**: the plain prune removed 453.6 kB of private records, and `du` still reports **`48.33MB`**.
- **`Total: 48.31MB`**: `-a` removed the shared records too, and **`20.48kB`** is left. The images still hold those layers, so the disk is no emptier by 48.31 MB; only the cache forgot them.

*Build cache garbage collection* in [[multi-platform-and-cache]] reads every record and the rules that prune automatically, and *Cleanup and disk management* in [[production]] measures what a prune really frees. After the prune, nothing is cached:

```console runnable
$ docker build --progress=plain -t cache-demo . 2>&1 | ../steps
[1/6] FROM docker.io/library/alpine:3.22@sha25  ran 0.1s
[2/6] WORKDIR /app                              ran 0.0s
[3/6] COPY deps.txt .                           ran 0.0s
[4/6] RUN sleep 3 && cp deps.txt /deps-install  ran 3.2s
[5/6] COPY app.sh .                             ran 0.0s
[6/6] RUN echo "built at $(date +%T)" > /stamp  ran 0.2s
```

Every step ran, the slow one for **`3.2s`**.

| Command | Effect |
| --- | --- |
| `docker build --no-cache .` | ignore the cache for every step |
| `docker build --no-cache-filter NAME .` | ignore it for the stage `NAME` |
| `docker buildx du` | show how much space the build cache uses |
| `docker builder prune` | delete the private cache records |
| `docker builder prune -a` | delete the shared ones too |

```command
id: no-cache
question: Rebuild the current folder as `app:1` without using any cached steps.
accept:
  - docker build --no-cache -t app:1 .
  - docker build -t app:1 --no-cache .
  - docker buildx build --no-cache -t app:1 .
pattern: '^docker (buildx )?build (--no-cache (-t|--tag)[ =]app:1|(-t|--tag)[ =]app:1 --no-cache) \.$'
```

## Cleaning up

The images, the `web` container, the cache and the folders under `~/lab/m04` were removed:

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}}'
nginx:alpine
alpine:3.22
busybox:latest
```

```mistakes
- **`COPY . .` before installing dependencies.** Every code change reinstalls everything. Copy the dependency list, install, then copy the source.
- **Cleaning up in a separate `RUN`.** The file stays in the earlier layer, and the later one only adds a whiteout. Delete in the same `RUN`.
- **Expecting the cache to notice new upstream packages.** A `RUN` is matched on its command text only; `--no-cache` or a change before it reruns it.
- **Expecting a `chown` or a `touch` to rebuild a `COPY`.** Owners are reset to 0 when the context is sent and `mtime` is not in the checksum; only content, mode and the file list count.
- **Declaring a build number at the top.** Every `RUN` after an `ARG` reruns when its value changes. Declare it just before the step that uses it.
- **Rotating a secret and expecting a rebuild.** Secret values are not in the cache key; pass a changed build argument with it.
- **Writing comments at the end of an instruction line.** Only a `#` at the start of a line is a comment; after `COPY` the words become files to copy.
- **Running `docker builder prune` to fix a wrong result.** Usually the Dockerfile order or a missing file is the problem. Read the build output first.
```

## Practice

```exercise
id: reorder-cache
title: Reorder for the cache
prompt: |
  `~/lab/m04/cache` contains `deps.txt`, `app.sh`, and a Dockerfile that copies everything first, so every change to `app.sh` reruns the slow step. Reorder it so that changing `app.sh` reuses the cached `RUN sleep 5 …` step. The image must still work: the slow step copies `deps.txt` to `/deps-installed`, and the container runs `app.sh`.

  The checker builds it, appends a line to `app.sh`, rebuilds, and looks for `CACHED` on the slow step.
file: /home/learner/lab/m04/cache/Dockerfile
lang: dockerfile
starter: |
  FROM alpine:3.22
  WORKDIR /app
  COPY . .
  RUN sleep 5 && cp deps.txt /deps-installed
  CMD ["sh", "app.sh"]
lint:
  - name: Copies deps.txt on its own before the slow step
    match: '^COPY deps\.txt'
  - name: Keeps the slow step unchanged
    match: '^RUN sleep 5 && cp deps\.txt /deps-installed$'
before: |
  mkdir -p /home/learner/lab/m04/cache && cd /home/learner/lab/m04/cache
  echo "requests==2.32" > deps.txt
  echo 'echo "app v1"' > app.sh
checks:
  - name: A change to app.sh reuses the slow step
    run: cd /home/learner/lab/m04/cache && docker build -q -t cache-demo . >/dev/null && echo "# $(date +%s%N)" >> app.sh && docker build --progress=plain -t cache-demo . 2>&1 | awk '/RUN sleep 5/{id=$1} id!="" && $1==id && /CACHED/{print "cached"; exit}'
    expect: cached
  - name: The image still works
    run: docker run --rm cache-demo sh -c 'cat /deps-installed; sh app.sh'
    match: 'requests==2\.32\napp v1'
solution: |
  FROM alpine:3.22
  WORKDIR /app
  COPY deps.txt .
  RUN sleep 5 && cp deps.txt /deps-installed
  COPY app.sh .
  CMD ["sh", "app.sh"]
```

```task
id: arg-late
title: A build number that reruns one step
goal: |
  The button below writes `~/lab/m04/argpos/Dockerfile`. It declares `ARG BUILD_NO` right after `FROM`, runs a slow `RUN sleep 3 && echo deps > /deps`, and then records the number with `RUN echo "build $BUILD_NO" > /build`. Every new build number reruns the slow step. Move the `ARG` so that a new `BUILD_NO` reruns only the last step, and build the image as `argpos`.
hints:
  - "Every `RUN` after an `ARG` gets the variable in its environment, whether it reads it or not."
  - "Put `ARG BUILD_NO` between the two `RUN` lines."
setup: |
  rm -rf /home/learner/lab/m04/argpos && mkdir -p /home/learner/lab/m04/argpos && cd /home/learner/lab/m04/argpos
  printf 'FROM alpine:3.22\nARG BUILD_NO\nRUN sleep 3 && echo deps > /deps\nRUN echo "build $BUILD_NO" > /build\n' > Dockerfile
checks:
  - name: The image records the build number
    run: cd /home/learner/lab/m04/argpos && docker build -q --build-arg BUILD_NO=7 -t argpos . >/dev/null && docker run --rm argpos cat /build
    expect: build 7
  - name: A new build number keeps the slow step cached
    run: cd /home/learner/lab/m04/argpos && docker build --progress=plain --build-arg BUILD_NO=8 -t argpos . 2>&1 | awk '/RUN sleep 3/{id=$1} id!="" && $1==id && /CACHED/{print "cached"; exit}'
    expect: cached
solution: |
  cd /home/learner/lab/m04/argpos
  printf 'FROM alpine:3.22\nRUN sleep 3 && echo deps > /deps\nARG BUILD_NO\nRUN echo "build $BUILD_NO" > /build\n' > Dockerfile
  docker build --build-arg BUILD_NO=1 -t argpos .
  cd ~
```

```task
id: layer-waste
title: Measure a wasted layer
goal: |
  In `~/lab/m04/waste`, build two images from `alpine:3.22` that both end up **without** `/big.bin`:

  - `layer-waste`: one `RUN` creates a 20 MB file with `dd if=/dev/urandom of=/big.bin bs=1M count=20`, a second `RUN` deletes it.
  - `layer-clean`: a single `RUN` creates and deletes it.

  Compare their sizes with `docker image ls`.
hints:
  - Use `-f Dockerfile.waste` and `-f Dockerfile.clean` to keep both files in one folder.
checks:
  - name: Neither image contains /big.bin
    run: docker run --rm layer-waste sh -c 'test ! -e /big.bin' && docker run --rm layer-clean sh -c 'test ! -e /big.bin' && echo gone
    expect: gone
  - name: layer-waste is at least 15 MB larger
    run: echo $(( $(docker image inspect -f '{{.Size}}' layer-waste) - $(docker image inspect -f '{{.Size}}' layer-clean) > 15000000 ))
    expect: "1"
solution: |
  mkdir -p /home/learner/lab/m04/waste && cd /home/learner/lab/m04/waste
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big.bin bs=1M count=20\nRUN rm /big.bin\n' > Dockerfile.waste
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big.bin bs=1M count=20 && rm /big.bin\n' > Dockerfile.clean
  docker build -f Dockerfile.waste -t layer-waste .
  docker build -f Dockerfile.clean -t layer-clean .
  docker image ls --format '{{.Repository}} {{.Size}}' | grep layer-
  cd ~
```
