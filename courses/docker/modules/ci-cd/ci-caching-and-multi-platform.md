---
id: ci-caching-and-multi-platform
title: Caching and multi-platform builds in CI
summary: "A CI job starts on a fresh machine with an empty builder, so without help it rebuilds every layer on every run. Learn where a workflow can keep BuildKit's cache between runs, the GitHub Actions cache and a registry, and what each costs; why pull requests from forks cannot write cache; and three ways to build for several platforms in Actions, emulation, cross-compilation and one native runner per platform, including Docker's reusable workflow that does the last for you."
minutes: 30
objectives:
  - Keep build cache between CI runs with the gha and registry backends, and choose mode, scope and when to export
  - Know what cache mounts and the gha backend's limits mean for CI
  - Build a multi-platform image in Actions with emulation, cross-compilation or a native runner per platform
  - Merge per-runner builds pushed by digest, or let Docker's github-builder workflow do it
sources:
  - title: "GitHub Actions: cache management"
    url: https://docs.docker.com/build/ci/github-actions/cache/
  - title: "GitHub Actions: multi-platform image"
    url: https://docs.docker.com/build/ci/github-actions/multi-platform/
  - title: GitHub Actions cache backend
    url: https://docs.docker.com/build/cache/backends/gha/
  - title: Registry cache backend
    url: https://docs.docker.com/build/cache/backends/registry/
resources:
  - title: "docker/github-builder"
    url: https://github.com/docker/github-builder
    kind: tool
    note: "Docker's reusable build and Bake workflows: one runner per platform, signed provenance and signed cache."
  - title: "Dependency caching reference"
    url: https://docs.github.com/en/actions/reference/workflows-and-actions/dependency-caching
    kind: reference
    note: "The GitHub Actions cache: size limits, eviction, and which branches can restore which entries."
  - title: "buildkit-cache-dance"
    url: https://github.com/reproducible-containers/buildkit-cache-dance
    kind: tool
    note: "Saves RUN --mount=type=cache directories in the Actions cache and puts them back, which cache exporters do not do."
---

## Every run starts cold

On your machine the builder keeps its cache between builds. A hosted CI runner is a new virtual machine for each job, and setup-buildx-action creates a new builder on it, so the cache is empty every time. A Dockerfile that installs dependencies before copying the code, which saves minutes at home, saves nothing in CI unless the cache is kept somewhere else.

The multi-platform module covered the cache backends. In a workflow, two of them fit:

| Backend | Where the cache lives | Good for |
| --- | --- | --- |
| `type=gha` | GitHub Actions' cache service, next to the runners | builds on GitHub; nothing to log in to |
| `type=registry` | an image in a registry, such as `acme/web:buildcache` | any CI system, runners in other networks, caches shared between repositories |

`type=inline` stores only the final stage's cache inside the image itself, so it cannot keep a multi-stage build's earlier stages. `type=local` with `actions/cache` works, but the directory grows until you swap it for a new one each run; the gha backend replaced it.

## The GitHub Actions cache

```yaml
      - uses: docker/build-push-action@v7
        with:
          context: .
          push: true
          tags: acme/web:latest
          cache-from: type=gha
          cache-to: type=gha,mode=max
```

- **`mode=max`** exports the layers of every stage, not only the ones in the final image, so a builder stage that installs a compiler is cached too.
- **`scope=`** names the cache. Two images built in one repository need `scope=web` and `scope=worker`, or each run overwrites the other's.
- **Storage** is 10 GB per repository by default. Past it, GitHub removes the entries used least recently, and entries not used for 7 days go too.
- **Branches.** A run can restore cache written on its own branch or on the default branch, never a sibling branch's. The first run of a pull request starts from `main`'s cache, which is usually what you want.
- **`ignore-error=true`** on `cache-to` keeps a failed export, such as a throttled cache service, from failing a build that worked.

The backend talks to the cache service with a token that only exists inside a job. build-push-action passes it to BuildKit. Outside GitHub Actions, `type=gha` does nothing.

## A registry cache

```yaml
          cache-from: type=registry,ref=acme/web:buildcache
          cache-to: ${{ github.event_name == 'push' && 'type=registry,ref=acme/web:buildcache,mode=max' || '' }}
```

The cache is an image manifest of its own, pushed beside the image, so it needs the same login as the push. A pull request from a fork has no secrets and cannot push, which is why `cache-to` above is empty for pull requests: they read the cache and write nothing. The same rule protects the gha backend's `main` cache from pull requests.

### What a cache ref actually is, and what mode=max adds

Both claims are visible in one repository. A two-stage build - a builder stage with two fat layers,
then a final image that copies a single file out of it - exported `mode=min` and `mode=max` to tags
beside the image:

```console
$ docker buildx imagetools inspect --raw localhost:5000/lab/cc:cache-min | jq -c '{mediaType, config: .config.mediaType, layers: (.layers | length)}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","config":"application/vnd.buildkit.cacheconfig.v0","layers":2}
$ docker buildx imagetools inspect --raw localhost:5000/lab/cc:cache-max | jq -c '{mediaType, config: .config.mediaType, layers: (.layers | length)}'
{"mediaType":"application/vnd.oci.image.manifest.v1+json","config":"application/vnd.buildkit.cacheconfig.v0","layers":4}
```

It is an ordinary image manifest, with a config of its own media type -
`application/vnd.buildkit.cacheconfig.v0` - which is how a registry stores something that is not an
image without knowing anything about BuildKit. The image pushed beside it is a different kind of
document entirely:

```console
$ docker buildx imagetools inspect --raw localhost:5000/lab/cc:1 | jq -c '{mediaType}'
{"mediaType":"application/vnd.oci.image.index.v1+json"}
$ curl -s http://localhost:5000/v2/lab/cc/tags/list | jq -c '.tags | sort'
["1","cache-max","cache-min"]
```

Three tags, one repository - which is the concrete reason the cache needs the same login as the
push, and why a fork's pull request cannot write it.

The layer counts are `mode=max` in one number: **2 against 4**. The two extra are the builder
stage's, which never appear in the final image, so `mode=min` has no reason to keep them and
`mode=max` does.

Some registries reject the index BuildKit uses for cache by default; `image-manifest=true,oci-mediatypes=true` stores it as an ordinary OCI image manifest instead.

```quiz
id: fork-cache
question: "A workflow sets `cache-to: type=registry,ref=acme/web:buildcache,mode=max` for every event. A pull request from a fork fails at the end of its build. Why?"
options:
  - "`mode=max` is not allowed for pull requests"
  - text: "The fork's run has no registry credentials, so exporting the cache is refused"
    correct: true
  - "The cache tag already exists"
  - "Registry caches only work with `push: true`"
explain: "Exporting cache is a push. Export only for pushes to your own branches, and let pull requests import."
```

## Cache mounts are not cached

`RUN --mount=type=cache,target=/root/.cache/go-build` keeps a directory between builds on one builder. No cache backend exports it: `mode=max` exports layers, and a cache mount is not a layer. In CI the directory starts empty, so a Go or npm build that relies on it downloads and compiles everything, even when the layers before it were cached.

A `RUN` that counts the files in its cache mount makes the whole thing visible. On one builder the
mount persists, which is the behaviour people reasonably extrapolate from:

```console
$ # build A, then build B with only the ARG changed so the RUN must execute again
#5 0.058 BUST=A sees 0 file(s) in the cache mount
#5 0.047 BUST=B sees 1 file(s) in the cache mount
```

Now a **fresh** builder with the registry cache available, which is what a CI runner is. The layers
do come back - so the cache is working - and the mount is still empty:

```console
$ # repeat of build B, unchanged, on a new builder reading cache-max
CACHED steps: 1
$ # and with the ARG busted, so the RUN runs and reports what it sees
#6 0.047 BUST=C sees 0 file(s) in the cache mount
```

The layers were cached and the mount was not, in the same build. The files were never lost either -
back on the original builder, the mount still has everything it accumulated:

```console
#5 0.048 BUST=D sees 2 file(s) in the cache mount
```

So the directory is fine; it simply does not travel. That control matters, because "the cache mount
was empty" and "the cache did not work" look identical in a CI log, and the fix for one is nothing
like the fix for the other.

When that matters, the `buildkit-cache-dance` action copies such directories into the Actions cache after a build and back into the builder before the next one. Otherwise, arrange the Dockerfile so that dependencies are a layer of their own, which the backends do cache.

```quiz
id: ci-mount-vs-layers
question: "On a fresh builder reading `cache-max`, one build reports `CACHED steps: 1` and, in the same build, `sees 0 file(s) in the cache mount`. Which part failed?"
options:
  - text: "Neither: the layer cache worked and a cache mount is simply not part of it, since `mode=max` exports layers and a mount is not a layer"
    correct: true
  - text: "The cache backend partly failed - `mode=max` should have exported the mount and did not"
    why: "`mode=max` exports every stage's layers. A mount has no layer to export, so there is nothing for it to have missed."
  - text: "The mount was exported but its files were evicted by the registry's garbage collection"
    why: "The files were never anywhere else: back on the original builder the mount still had everything it accumulated."
  - text: "The fresh builder restored the mount but the `ARG` change invalidated it"
    why: "An `ARG` change re-runs the `RUN`; it does not empty a cache mount, as the original builder's run shows."
explain: "That is the practical sting: in a CI log, \"the cache mount was empty\" and \"the cache did not work\" look identical, and the fixes have nothing in common. For the mount, either use `buildkit-cache-dance` to carry the directory through the Actions cache, or restructure the Dockerfile so dependencies are a layer of their own - because layers *are* cached."
```

## Several platforms

The multi-platform module built for several platforms on one machine. In Actions, there are three ways to do it:

| Way | How | Cost |
| --- | --- | --- |
| Emulation | `docker/setup-qemu-action`, then `platforms: linux/amd64,linux/arm64` | slow: every `RUN` for arm64 runs under QEMU, often ten times slower |
| Cross-compilation | a build stage `FROM --platform=$BUILDPLATFORM`, compiling for `$TARGETOS` and `$TARGETARCH` | fast; needs a toolchain that cross-compiles, like Go's or Rust's |
| Native runners | one job per platform on a runner of that platform, merged at the end | fast for any language; more jobs to write |

With cross-compilation, the workflow is the one you have, with a `platforms` input:

```yaml
      - uses: docker/build-push-action@v7
        with:
          context: .
          platforms: linux/amd64,linux/arm64
          push: true
          tags: acme/web:latest
```

```quiz
id: ci-multiplatform-ways
question: "A Node.js project needs `linux/amd64` and `linux/arm64` images from GitHub Actions, and build time matters. Which of the three ways fits?"
options:
  - text: "Native runners, one job per platform merged at the end: it is the fast option for *any* language, at the price of more jobs to write"
    correct: true
  - text: "Cross-compilation from `FROM --platform=$BUILDPLATFORM`, the fast and simple choice"
    why: "It is fast, but it needs a toolchain that cross-compiles - Go's or Rust's. A Node install builds native modules for the target."
  - text: "Emulation with `setup-qemu-action` and both platforms in one `platforms` input, since it is one job"
    why: "It is the simplest to write and the slowest to run: every arm64 `RUN` goes through QEMU, often ten times slower."
  - text: "Emulation, because cross-compilation and native runners cannot produce a single multi-platform tag"
    why: "Both can; native runners merge per-platform digests into one index at the end."
explain: "The axis to notice is what each one costs. Emulation costs run time and nothing else. Cross-compilation costs nothing at run time but demands a language that can do it. Native runners cost workflow complexity - a job per platform plus a merge - and buy speed regardless of language."
```

## One runner per platform

GitHub has arm64 runners, `ubuntu-24.04-arm`, beside the amd64 ones. Each job builds its own platform and pushes it **by digest**, with no tag, so that no job's push replaces another's. It hands the digest on as an artifact, and a last job merges the digests under the tags:

```diagram imagetools-merge
Each runner pushes its platform by digest; the merge job creates the index that the tags point to.
```


```yaml
jobs:
  build:
    strategy:
      matrix:
        include:
          - { platform: linux/amd64, runner: ubuntu-24.04 }
          - { platform: linux/arm64, runner: ubuntu-24.04-arm }
    runs-on: ${{ matrix.runner }}
    steps:
      - uses: docker/login-action@v4
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
      - uses: docker/setup-buildx-action@v4
      - id: build
        uses: docker/build-push-action@v7
        with:
          platforms: ${{ matrix.platform }}
          outputs: type=image,name=acme/web,push-by-digest=true,name-canonical=true,push=true
      - run: |
          mkdir -p digests
          touch "digests/${DIGEST#sha256:}"
        env:
          DIGEST: ${{ steps.build.outputs.digest }}
      - uses: actions/upload-artifact@v5
        with:
          name: digest-${{ strategy.job-index }}
          path: digests/*

  merge:
    needs: build
    runs-on: ubuntu-latest
    steps:
      - uses: actions/download-artifact@v6
        with:
          pattern: digest-*
          merge-multiple: true
          path: digests
      - uses: docker/login-action@v4
        with:
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
      - uses: docker/setup-buildx-action@v4
      - working-directory: digests
        run: docker buildx imagetools create -t acme/web:latest $(printf 'acme/web@sha256:%s ' *)
```

The digests of the platform images do not change when they are merged; only the index is new.

## Docker's reusable workflow

`docker/github-builder` holds reusable workflows maintained by Docker that do all of that: they run metadata-action, give each platform its own runner, merge the results, and sign the provenance with the workflow's identity. A job calls one with `uses:` instead of listing steps:

```yaml
jobs:
  build:
    uses: docker/github-builder/.github/workflows/build.yml@v1
    permissions:
      contents: read
      id-token: write
    with:
      output: image
      push: ${{ github.event_name != 'pull_request' }}
      platforms: linux/amd64,linux/arm64
      meta-images: acme/web
      meta-tags: |
        type=ref,event=branch
        type=semver,pattern={{version}}
      cache: true
      cache-mode: max
    secrets:
      registry-auths: |
        - registry: docker.io
          username: ${{ vars.DOCKERHUB_USERNAME }}
          password: ${{ secrets.DOCKERHUB_TOKEN }}
```

| Input | Does |
| --- | --- |
| `output` | `image`, or `local` for files |
| `platforms` | the platforms; `distribute: true`, the default, builds each on its own runner, chosen by `runner` |
| `meta-images`, `meta-tags`, `meta-flavor` | metadata-action's `images`, `tags` and `flavor` |
| `cache`, `cache-mode` | the gha backend; the cache entries are signed and checked before use |
| `sbom`, `sign` | an SBOM attestation (off by default), and signing (`auto`: on when pushing) |

`id-token: write` lets the workflow sign with the job's GitHub identity. `bake.yml` does the same from a Bake file. Its `digest` output feeds a deploy job like any other. The [reusable build workflows](/courses/docker/ci-cd/github-builder) lesson runs both, job by job: how runners are chosen, what is built from where, what is signed and cached, and every input.

## Here, with act

act has no GitHub cache service, so the exercise keeps its cache in the registry. Each act run creates a fresh builder, as a hosted runner does, so a second run is fast only if the cache came back from the registry:

```console
$ act push > first.log 2>&1 && act push > second.log 2>&1
$ grep -c CACHED first.log second.log
first.log:0
second.log:6
```

```command
id: platforms-inspect
question: Show the platforms that `localhost:5000/lab/multi:1` holds, reading them from the registry without pulling the image.
accept:
  - docker buildx imagetools inspect localhost:5000/lab/multi:1
pattern: '^docker buildx imagetools inspect localhost:5000/lab/multi:1$'
```

```quiz
id: native-merge
question: "Two jobs build `linux/amd64` and `linux/arm64` on their own runners. Why does each push by digest instead of pushing `acme/web:latest`?"
options:
  - "Tags cannot be pushed from arm64 runners"
  - text: "Each push of the tag would replace the other job's image; by digest, both stay in the registry until the merge job puts them under one index"
    correct: true
  - "Pushing by digest skips provenance"
  - "The merge job needs the images without layers"
explain: "A tag points at one manifest. The merge job creates the index that lists both digests and tags that."
```

```mistakes
- **Expecting the builder's cache to survive between jobs.** Each job has a new builder. Export the cache.
- **Exporting cache from pull requests.** Forks cannot push, and a pull request should not write the cache `main` uses.
- **Sharing one gha scope between images.** Each run overwrites the other's cache. Give each image a `scope`.
- **Expecting cache mounts in CI.** They are not exported; make dependencies a layer, or use buildkit-cache-dance.
- **Emulating a compiler.** A QEMU build of a Go or Rust program can take ten times longer. Cross-compile, or use native runners.
- **Pushing a tag from each platform's job.** The last one wins. Push by digest and merge.
```

## Practice

```exercise
id: cache-and-platforms
title: Two platforms, and a cache that comes back
prompt: |
  The button below starts a registry on `localhost:5000` and creates `/root/lab/ci/multi`, a Git repository whose Dockerfile runs its build stage on the build platform and copies the result into an image for each target platform, so building for another platform needs no emulation.

  Write `.github/workflows/build.yml` with one job, `docker`, that runs for pushes to `main` and:

  - sets up Buildx with a builder that can reach the registry on `localhost`
  - builds the working directory for `linux/amd64` and `linux/arm64`, and pushes it as `localhost:5000/lab/multi:<commit SHA>`
  - imports and exports the cache of every stage at `localhost:5000/lab/multi:buildcache`

  The checker empties the registry and runs `act push` twice in the folder, which leaves the runs' output in `/tmp/act-1.log` and `/tmp/act-2.log`.
file: /root/lab/ci/multi/.github/workflows/build.yml
lang: yaml
starter: |
  name: build

  on:
    push:
      branches: [main]

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7
lint:
  - name: It builds for two platforms
    match: 'linux/amd64'
  - name: It exports a registry cache
    match: 'cache-to:'
setup: |
  @include shared/multi.sh
before: |
  docker rm -f -v registry >/dev/null 2>&1
  @include shared/multi.sh
  act push > /tmp/act-1.log 2>&1; echo $? > /tmp/act-1.exit
  act push > /tmp/act-2.log 2>&1; echo $? > /tmp/act-2.exit
checks:
  - name: actionlint finds nothing
    run: cd /root/lab/ci/multi && actionlint && echo clean
    expect: clean
  - name: Both runs succeed
    run: |
      echo "$(cat /tmp/act-1.exit) $(cat /tmp/act-2.exit)"
      for n in 1 2; do
        [ "$(cat /tmp/act-$n.exit)" = 0 ] ||
          { echo "--- act-$n"; grep -aE 'Job failed|::error|❌|Error: ' /tmp/act-$n.log | tail -4; }
      done
    expect: 0 0
  - name: The image holds linux/amd64 and linux/arm64
    run: docker buildx imagetools inspect "localhost:5000/lab/multi:$(git -C /root/lab/ci/multi rev-parse HEAD)" --raw | jq -r '[.manifests[].platform | select(.os != "unknown") | "\(.os)/\(.architecture)"] | sort | join(" ")'
    expect: linux/amd64 linux/arm64
  - name: The registry holds the cache at lab/multi:buildcache
    run: curl -s localhost:5000/v2/lab/multi/tags/list | jq -r '.tags // [] | index("buildcache") != null'
    expect: "true"
  - name: The second run takes both build stages from the cache
    run: grep -cE '^.*#[0-9]+ CACHED' /tmp/act-2.log
    match: '([2-9]|[1-9][0-9]+)'
solution: |
  name: build

  on:
    push:
      branches: [main]

  jobs:
    docker:
      runs-on: ubuntu-latest
      steps:
        - uses: actions/checkout@v7

        - name: Set up Docker Buildx
          uses: docker/setup-buildx-action@v4
          with:
            driver-opts: network=host

        - name: Build and push
          uses: docker/build-push-action@v7
          with:
            context: .
            platforms: linux/amd64,linux/arm64
            push: true
            tags: localhost:5000/lab/multi:${{ github.sha }}
            cache-from: type=registry,ref=localhost:5000/lab/multi:buildcache
            cache-to: type=registry,ref=localhost:5000/lab/multi:buildcache,mode=max
```
