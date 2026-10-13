---
id: cache-backends
title: Cache backends
summary: "The build cache lives inside a builder, so a new CI runner starts every build from nothing. Learn to export the cache with `--cache-to` and import it with `--cache-from`: in a registry, inline in the image, or in a local directory. See what `mode=max` adds for multi-stage builds, what happens when a cache is missing, and when the gha, s3 and azblob backends fit."
minutes: 32
objectives:
  - Explain why a new builder starts with an empty cache, and how exporting the cache helps
  - Export and import cache with the registry, inline and local backends
  - Choose between `mode=min` and `mode=max` for a multi-stage build
  - Know when the gha, s3 and azblob backends fit, and which drivers support them
sources:
  - title: Cache storage backends
    url: https://docs.docker.com/build/cache/backends/
  - title: Registry cache
    url: https://docs.docker.com/build/cache/backends/registry/
  - title: Inline cache
    url: https://docs.docker.com/build/cache/backends/inline/
  - title: Local cache
    url: https://docs.docker.com/build/cache/backends/local/
  - title: GitHub Actions cache
    url: https://docs.docker.com/build/cache/backends/gha/
resources:
  - title: "Cache management with GitHub Actions"
    url: https://docs.docker.com/build/ci/github-actions/cache/
    kind: guide
    note: "Workflows for the gha, registry and local backends, including the directory move that keeps a local cache from growing."
  - title: "Amazon S3 cache"
    url: https://docs.docker.com/build/cache/backends/s3/
    kind: docs
    note: "Bucket, region, credentials and naming options for the s3 backend."
  - title: "Optimize cache usage in builds"
    url: https://docs.docker.com/build/cache/optimize/
    kind: guide
    note: "Ordering, cache mounts, bind mounts and external cache, and how they work together."
---

## A cache that travels

[[writing-dockerfiles]] showed how the build cache skips steps whose inputs have not changed. That cache lives inside the builder. On your laptop it survives from one build to the next. A CI runner, a new `docker-container` builder or a teammate's machine starts with none, and every step runs again.

`--cache-to` exports the cache to somewhere others can reach, and `--cache-from` imports it into any later build:

```diagram cache-backends
```

| Backend | `--cache-to` | `--cache-from` | Stored as |
| --- | --- | --- | --- |
| registry | `type=registry,ref=REF` | `type=registry,ref=REF` | a cache image of its own |
| inline | `type=inline` | the image's name | inside the image you push |
| local | `type=local,dest=DIR` | `type=local,src=DIR` | a directory |
| gha | `type=gha` | `type=gha` | GitHub Actions' cache |
| s3, azblob | `type=s3,…` or `type=azblob,…` | the same | cloud storage |

The examples in this lesson build this Dockerfile. The slow `RUN` stands for installing dependencies, and the final stage copies only the result:

```dockerfile
FROM alpine:3.22 AS build
COPY deps.txt /
RUN sleep 8 && cp /deps.txt /deps.out
COPY app.txt /
RUN cat /deps.out /app.txt > /app.out

FROM alpine:3.22
COPY --from=build /app.out /app.out
CMD ["cat", "/app.out"]
```

## Registry cache

Export the cache as a separate image, next to the application:

```sh runnable
docker build -t learn/cached:1 \
  --cache-to type=registry,ref=localhost:5000/learn/cached:buildcache,mode=max .
```

```console
#12 exporting cache to registry
#12 preparing build cache for export 0.0s done
#12 sending cache export
#12 writing layer sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306 done
…
#12 writing config sha256:e6a24d6dbd0506239bae208d5a1694ede03cd7338e36a494e6b4d0aa93540e9c done
```

On another machine, or after `docker builder prune -af` here, import it. `app.txt` changed, so the last steps run again, but the slow one comes from the registry:

```console runnable
$ docker build --progress=plain -t learn/cached:1 \
    --cache-from type=registry,ref=localhost:5000/learn/cached:buildcache .
#4 importing cache manifest from localhost:5000/learn/cached:buildcache
#7 [build 2/5] COPY deps.txt /
#7 CACHED
#8 [build 3/5] RUN sleep 8 && cp /deps.txt /deps.out
#8 DONE 0.0s
#9 [build 4/5] COPY app.txt /
#9 DONE 0.0s
#10 [build 5/5] RUN cat /deps.out /app.txt > /app.out
#10 DONE 0.1s
```

`RUN sleep 8` finished in 0.0s: BuildKit fetched its layer instead of running it.

### The builder that has never built it

This is what a registry cache is for, and the three-way comparison is the whole argument. One builder exports; a second builder, created seconds earlier and holding nothing, imports; a third builds the same context with no cache at all:

```console runnable
$ docker buildx du --builder cb2 | tail -1
Total:		0B
```

| Builder | Cache | Time | `CACHED` steps |
| --- | --- | --- | --- |
| `cb1`, new, `--cache-to` | writes it | 12s | 0 |
| `cb2`, new, `--cache-from` | reads cb1's | **1s** | **5** |
| `cb3`, new, nothing | - | 11s | 0 |

`cb2` had an empty cache by every local measure and still skipped five steps, because the cache it used is in the registry. That is the answer to the previous lesson's finding that builders never share: they do not share a volume, and they do not need to. A CI runner that is destroyed after every job is `cb2` every time.

The import shows in the log as its own step, before anything is built:

```console
#4 importing cache manifest from localhost:5000/learn/cached:bc
#4 DONE 1.5s
```

1.5s to fetch the manifest, against the 8 seconds of the step it skipped. The trade is bandwidth for compute, and it is worth making only when the cached steps cost more than the download.

### What the cache ref is

The cache image is not an image you can run. Its config is a BuildKit cache description, with the layers of each step:

```console runnable
$ crane manifest localhost:5000/learn/cached:bc | jq -c '{mediaType, blobs: (.layers|length), config: .config.mediaType}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","blobs":6,"config":"application/vnd.buildkit.cacheconfig.v0"}
```

A registry serves it like any other manifest, and `docker buildx imagetools inspect` reads it:

```console runnable
$ docker buildx imagetools inspect localhost:5000/learn/cached:bc
Name:      localhost:5000/learn/cached:bc
MediaType: application/vnd.oci.image.manifest.v1+json
Digest:    sha256:077d114efdb44a9ed41b85d483303fd2f5a526ff2a890e705fadf0e416a7eadc
```

But the Engine cannot unpack it, because the config does not describe a root filesystem:

```console runnable
$ docker pull localhost:5000/learn/cached:bc
4b0403f1e6de: Download complete
failed to unpack image on snapshotter overlayfs: mismatched image rootfs and manifest layers
$ echo $?
1
```

The blobs download and then the unpack fails - so a `docker pull` of a cache ref costs you the bandwidth and gives you nothing. Keep cache refs in their own repository, or at least under a tag nobody will mistake for a release, because the error message does not say "this is a build cache".

Advice written for older BuildKit tells you to add `image-manifest=true,oci-mediatypes=true`, for registries that reject a manifest **list** where they expect an image. Check before adding it, because on BuildKit v0.33 a plain export already is an image manifest:

```console runnable
$ crane manifest localhost:5000/learn/cached:bc | jq -r .mediaType
application/vnd.oci.image.manifest.v1+json
$ crane manifest localhost:5000/learn/cached:im | jq -r .mediaType
application/vnd.oci.image.manifest.v1+json
```

`:bc` was exported with neither option and `:im` with both, and they agree. The options are harmless and still needed against older builders, but the thing to measure is your registry's answer, not the flag.

In CI, a build usually does both, reading the last run's cache and writing its own back to the same ref:

```sh runnable
docker build -t localhost:5000/learn/cached:1 --push \
  --cache-from type=registry,ref=localhost:5000/learn/cached:buildcache \
  --cache-to type=registry,ref=localhost:5000/learn/cached:buildcache,mode=max .
```

`--cache-from` can be given several times, for example the branch's cache and then `main`'s, and BuildKit uses whatever matches. A branch that has never been built is the normal case, and it costs nothing:

```console runnable
$ docker buildx build --progress=plain \
    --cache-from type=registry,ref=localhost:5000/learn/cached:absent-branch \
    --cache-from type=registry,ref=localhost:5000/learn/cached:main -t learn/cached:1 .
#4 importing cache manifest from localhost:5000/learn/cached:absent-branch
#4 ERROR: failed to configure registry cache importer: localhost:5000/learn/cached:absent-branch: not found
#5 importing cache manifest from localhost:5000/learn/cached:main
#8 CACHED
$ echo $?
0
```

The first import is logged as an error, the second supplies the cache, and the build is a success. Order matters only in that BuildKit prefers the earlier match, so put the branch's own cache first and the shared one after it.

### A cache that cannot be written does fail the build

Importing is best-effort. **Exporting is not.** Pointing `--cache-to` at a registry that is not there stops the build:

```console runnable
$ docker buildx build --cache-to type=registry,ref=localhost:5001/nope:bc,mode=max -t learn/cached:1 .
… connection refused
$ echo $?
1
```

The image was built and then thrown away over a cache write. `ignore-error=true` turns it back into a warning:

```console runnable
$ docker buildx build --cache-to type=registry,ref=localhost:5001/nope:bc,mode=max,ignore-error=true -t learn/cached:1 .
$ echo $?
0
```

Worth adding in CI, where the registry credentials for the cache ref are a separate thing that can expire on their own, and where failing a release because the *cache* could not be written is never what you want.

## min and max

The cache mode decides which steps are exported:

- **`mode=min`**, the default: only the layers of the final image.
- **`mode=max`**: every step of every stage.

In a multi-stage build the difference is large. The final stage above has no `RUN sleep`, so a `min` cache cannot skip it. Exporting the same build both ways, the two cache images differ in what they list:

```console runnable
$ curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/cached/manifests/bc-min | jq -c '{layers: (.layers | length), bytes: ([.layers[].size] | add)}'
{"layers":2,"bytes":4123195}
$ curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/cached/manifests/bc-max | jq -c '{layers: (.layers | length), bytes: ([.layers[].size] | add)}'
{"layers":6,"bytes":4123630}
```

Six descriptors against two, for 435 bytes more - almost all of the 4.1 MB either way is the `alpine` base layer they share. The storage argument for `min` is much weaker than it looks; the export time is the real cost.

Then `docker buildx prune -af`, change `app.txt`, and build from each:

| Cache exported with | Layers in the cache image | Rebuild, timed |
| --- | --- | --- |
| `mode=min` | 2 | **10.5s**, no CACHED steps: `RUN sleep 8` runs again |
| `mode=max` | 6 | **1.3s**, one CACHED step: the slow stage comes from the registry |

`max` costs more storage and a longer export, and pays off whenever the slow steps are in a stage the final image does not contain.

```quiz
id: min-max
question: A build stage installs dependencies and compiles, and a small final stage copies only the binary. CI exports a registry cache without a mode, and every run installs the dependencies again. Why?
options:
  - The registry cache expires after each run
  - text: The default `mode=min` exports only the final image's layers, and the install step is not one of them
    correct: true
  - "`--cache-from` only works with `--push`"
  - Multi-stage builds cannot use exported cache
explain: With `mode=max` every stage's steps are exported, including the install step of the build stage.
```

## Inline cache

`type=inline` writes the cache description into the image's own config, under `moby.buildkit.cache.v0`. Nothing else is stored, and the image itself is the cache source:

```sh runnable
docker build -t localhost:5000/learn/cached:inline --push --cache-to type=inline .
docker build -t learn/cached:1 --cache-from localhost:5000/learn/cached:inline .
```

```console runnable
$ m=$(docker buildx imagetools inspect localhost:5000/learn/cached:inline --raw | jq -r '.manifests[0].digest')
$ c=$(curl -s -H 'Accept: application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/cached/manifests/$m | jq -r .config.digest)
$ curl -s localhost:5000/v2/learn/cached/blobs/$c | jq -r 'keys | join(" ")'
architecture config created history moby.buildkit.cache.v0 os rootfs
```

`docker buildx imagetools inspect --format '{{json .Image}}'` does not show that key: it prints only the standard fields of a config.

Inline cache supports `mode=min` only, and asking for `mode=max` is accepted in silence - no warning, no error, exit 0:

```console runnable
$ docker buildx build --push -t localhost:5000/learn/cached:inline --cache-to type=inline,mode=max .
$ echo $?
0
$ docker buildx prune -af && echo app5 > app.txt
$ docker buildx build --progress=plain --cache-from localhost:5000/learn/cached:inline -t learn/cached:1 .
#8 [build 3/5] RUN sleep 8 && cp /deps.txt /deps.out
#8 DONE 8.1s
```

8.1 seconds: the slow step ran. Nothing tells you the mode was ignored except the clock, so an inline cache on a multi-stage build looks like it is working and is not. It suits single-stage builds, or ones whose slow steps are in the final stage.

## Local cache

`type=local` writes an OCI layout directory, for CI systems that save and restore directories between runs:

```sh runnable
docker build -t learn/cached:1 --cache-to type=local,dest=/home/learner/lab/mp/cache/.bk,mode=max .
docker build -t learn/cached:1 --cache-from type=local,src=/home/learner/lab/mp/cache/.bk .
```

```console runnable
$ ls /home/learner/lab/mp/cache/.bk
blobs  index.json  ingest  oci-layout
$ jq -c '{mediaType: .manifests[0].mediaType, annotations: (.manifests[0].annotations | keys)}' .bk/index.json
{"mediaType":"application/vnd.oci.image.manifest.v1+json","annotations":["org.opencontainers.image.ref.name"]}
```

The mode shows up here as a blob count, the same way it does in a registry: the same build exported `min` into one directory and `max` into another gave 4 blobs against 7.

Two things to know:

- **It only grows.** Each export adds its blobs and points `index.json` at the new ones, but never deletes the old: the measured directory went from 7 to 11 to 15 blobs over three builds. Export to a new directory and replace the old one after the build.
- The first `mode=max` export into an empty directory may end with `ERROR: (*service).Write failed: … locked …`, when two stages share a base layer. The build succeeds, and the cache imports correctly.

## A missing cache is not an error

The first build of a new branch has no cache yet. BuildKit logs the failed import and builds anyway:

```console runnable
$ docker build --progress=plain --cache-from type=registry,ref=localhost:5000/learn/cached:nope -t learn/cached:1 .
#4 importing cache manifest from localhost:5000/learn/cached:nope
#4 ERROR: failed to configure registry cache importer: localhost:5000/learn/cached:nope: not found
...
$ echo $?
0
```

That is convenient in CI, and it also means a mistyped ref never fails a build. It just makes every build slow.

```quiz
id: missing-cache
question: "A pipeline imports `--cache-from type=registry,ref=registry.example.com/app:cache-feature-x`, a tag that does not exist yet. What happens?"
options:
  - The build fails with `not found`
  - The build waits until the tag is pushed
  - text: BuildKit logs an error for the import and builds without it
    correct: true
  - BuildKit falls back to the `latest` tag
explain: A cache import that fails is logged and skipped, so the build succeeds, just without cache.
```

## gha, s3 and azblob

- **`gha`** stores cache in GitHub Actions' own cache service. In a workflow, with `docker/setup-buildx-action` and `docker/build-push-action`, it is `cache-from: type=gha` and `cache-to: type=gha,mode=max`. Buildx needs the runner's cache token and URL, which the actions provide. Outside Actions, `type=gha` is skipped without a word: no export step, no error. `scope=NAME` keeps the caches of several images apart. GitHub limits cache storage per repository and evicts old entries.
- **`s3`** and **`azblob`** store cache in an Amazon S3 bucket or Azure Blob Storage, with `bucket`, `region` and `name`, or `account_url` and `name`, plus the cloud's credentials. The `docker` driver has neither, and the error says so in a way worth learning to read. The same two `--cache-to` values, with no options, on each driver:

```console runnable
$ docker buildx build --builder cb1 --cache-to type=s3 -t app:x .
ERROR: failed to build: failed to solve: failed to configure s3 cache exporter: bucket ($AWS_BUCKET) not set for s3 cache
$ docker buildx build --builder cb1 --cache-to type=azblob -t app:x .
ERROR: failed to build: failed to solve: failed to configure azblob cache exporter: failed to create azblob config: either ${BUILDKIT_AZURE_STORAGE_ACCOUNT_URL} or account_url attribute is required for azblob cache
$ docker buildx build --cache-to type=s3 -t app:x .
ERROR: failed to build: failed to solve: unknown cache exporter: "s3"
$ docker buildx build --cache-to type=azblob -t app:x .
ERROR: failed to build: failed to solve: unknown cache exporter: "azblob"
```

**`unknown cache exporter` means the backend is not compiled into that BuildKit. "`bucket … not set`" means it is, and you have not configured it.** The first is a driver problem, the second a credentials problem, and reaching for the wrong fix wastes an afternoon. Note too that each error names the environment variable it would have read - `$AWS_BUCKET`, `${BUILDKIT_AZURE_STORAGE_ACCOUNT_URL}` - and those are read in the **builder's** environment, not the client's. A `docker-container` builder gets them with `--driver-opt env.AWS_BUCKET=…` at creation, which is also where its credentials go.

Build with a `docker-container` builder, as the previous lesson showed. The `docker` driver supports registry, local and gha cache only with the containerd image store, which Engine 29 uses by default.

```command
id: local-max
question: Build the current directory, exporting the cache of every stage to the directory `/tmp/cache`.
accept:
  - docker build --cache-to type=local,dest=/tmp/cache,mode=max .
  - docker buildx build --cache-to type=local,dest=/tmp/cache,mode=max .
  - docker build --cache-to type=local,mode=max,dest=/tmp/cache .
pattern: '^docker (buildx )?build --cache-to[ =]type=local,(dest=/tmp/cache,mode=max|mode=max,dest=/tmp/cache) \.$'
```

```mistakes
- **Assuming a cache failure is always harmless.** A failed *import* is logged and skipped; a failed *export* fails the build. Add `ignore-error=true` to `--cache-to` in CI.
- **`type=inline,mode=max` on a multi-stage build.** It is accepted silently and behaves as `min`, so the slow stage runs every time and nothing says why.
- **Exporting with the default `mode=min` from a multi-stage build**, and wondering why the build stage runs every time.
- **Expecting `mode=max` with inline cache.** Use a registry cache.
- **A typo in the `--cache-from` ref.** The build still succeeds, without cache. Read the `importing cache manifest` line.
- **Letting a local cache directory grow for ever.** Export to a new directory and swap it in.
- **Running `docker pull` on a cache image.** It is not an image: the pull fails with `mismatched image rootfs and manifest layers`.
- **Using `type=gha` outside GitHub Actions**, where it does nothing.
- **Believing a fresh CI runner cannot use cache.** An empty builder plus `--cache-from type=registry` skipped five steps in 1s where a cold build took 11s. The cache lives in the registry, not in the runner.
- **Keeping cache refs in the release repository.** A `docker pull` of one downloads the blobs and then fails to unpack, and nothing in the error says it was a build cache. Use a separate repository.
- **Reading `unknown cache exporter` as a credentials problem.** It means that BuildKit has no such backend; `bucket … not set` is the credentials one.
- **Adding `image-manifest=true` because a blog said so.** On BuildKit v0.33 the default export is already an OCI image manifest; check your registry's answer first.
```

## Practice

```task
id: registry-max
title: A cache for every stage
goal: |
  The button below creates the project in `~/lab/mp/cache` and starts `registry:3` on port 5000. Build it as `learn/cached:1`, and export the cache of **every stage** to `localhost:5000/learn/cached:buildcache`.

  The checker copies the project, changes `app.txt`, empties the build cache and builds with your cache imported. The 8-second step must not run.
hints:
  - "`--cache-to type=registry,ref=localhost:5000/learn/cached:buildcache,mode=max`"
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; docker start registry >/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
  mkdir -p /home/learner/lab/mp/cache && cd /home/learner/lab/mp/cache
  echo deps-1 > deps.txt; echo app-1 > app.txt
  printf 'FROM alpine:3.22 AS build\nCOPY deps.txt /\nRUN sleep 8 && cp /deps.txt /deps.out\nCOPY app.txt /\nRUN cat /deps.out /app.txt > /app.out\n\nFROM alpine:3.22\nCOPY --from=build /app.out /app.out\nCMD ["cat", "/app.out"]\n' > Dockerfile
checks:
  - name: localhost:5000/learn/cached:buildcache is a BuildKit cache
    run: curl -s -H 'Accept:application/vnd.oci.image.manifest.v1+json' localhost:5000/v2/learn/cached/manifests/buildcache | jq -r .config.mediaType
    expect: application/vnd.buildkit.cacheconfig.v0
  - name: With only that cache, a changed app.txt skips the 8-second step
    run: |
      rm -rf /tmp/cc && cp -r /home/learner/lab/mp/cache /tmp/cc && echo changed > /tmp/cc/app.txt
      docker builder prune -af >/dev/null
      s=$(date +%s); docker build -q --cache-from type=registry,ref=localhost:5000/learn/cached:buildcache /tmp/cc >/dev/null 2>&1; e=$(( $(date +%s) - s ))
      [ "$e" -lt 6 ] && echo "under 6s" || echo "took ${e}s"
    expect: under 6s
solution: |
  cd /home/learner/lab/mp/cache
  docker build -t learn/cached:1 --cache-to type=registry,ref=localhost:5000/learn/cached:buildcache,mode=max .
  cd ~
```

```task
id: inline
title: Cache inside the image
goal: |
  Build the same project as `localhost:5000/learn/cached:inline` with **inline** cache, and push it.
hints:
  - "`--cache-to type=inline` and `--push`."
setup: |
  docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null; docker start registry >/dev/null
  for i in 1 2 3 4 5 6 7 8 9 10; do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
  mkdir -p /home/learner/lab/mp/cache && cd /home/learner/lab/mp/cache
  [ -f Dockerfile ] || { echo deps-1 > deps.txt; echo app-1 > app.txt; printf 'FROM alpine:3.22 AS build\nCOPY deps.txt /\nRUN sleep 8 && cp /deps.txt /deps.out\nCOPY app.txt /\nRUN cat /deps.out /app.txt > /app.out\n\nFROM alpine:3.22\nCOPY --from=build /app.out /app.out\nCMD ["cat", "/app.out"]\n' > Dockerfile; }
checks:
  - name: The pushed image's config holds the cache description
    run: |
      r=localhost:5000/v2/learn/cached
      m=$(curl -s -H 'Accept:application/vnd.oci.image.index.v1+json,application/vnd.oci.image.manifest.v1+json' $r/manifests/inline)
      if echo "$m" | jq -e .manifests >/dev/null 2>&1; then
        d=$(echo "$m" | jq -r '[.manifests[] | select(.platform.os == "linux")][0].digest')
        m=$(curl -s -H 'Accept:application/vnd.oci.image.manifest.v1+json' $r/manifests/$d)
      fi
      c=$(echo "$m" | jq -r .config.digest)
      curl -s $r/blobs/$c | jq 'has("moby.buildkit.cache.v0")'
    expect: "true"
solution: |
  cd /home/learner/lab/mp/cache
  docker build -t localhost:5000/learn/cached:inline --push --cache-to type=inline .
  cd ~
```
