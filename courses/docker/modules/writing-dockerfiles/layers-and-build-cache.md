---
id: layers-and-build-cache
title: Layers and the build cache
summary: A rebuild after a one-line code change should take a second, not five minutes. Learn which instructions create layers, exactly when the build cache is reused and when it is thrown away, and how to order a Dockerfile so that slow steps almost never run again.
minutes: 15
objectives:
  - Say which instructions create layers, and why deleting files in a later step does not shrink an image
  - Apply the cache rules for `COPY`, `ADD` and `RUN`, and explain why one miss invalidates everything after it
  - Order a Dockerfile from rarely changing to often changing steps
  - Read `CACHED` in build output, and use `--no-cache` and `docker builder prune`
sources:
  - title: Docker build cache
    url: https://docs.docker.com/build/cache/
  - title: Build cache invalidation
    url: https://docs.docker.com/build/cache/invalidation/
  - title: Using the build cache
    url: https://docs.docker.com/get-started/docker-concepts/building-images/using-the-build-cache/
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
---

## Which steps make layers

Instructions that change the filesystem, `RUN`, `COPY` and `ADD`, each produce a **layer**. Instructions that only change configuration, like `ENV`, `CMD`, `EXPOSE`, `LABEL` and `WORKDIR` (beyond creating the folder), produce none. That is the 0B rows you read in `docker image history` in [[images-and-registries]].

Because layers are stacked and immutable, **a file deleted in a later layer still weighs what it weighed in the earlier one**. The later layer only hides it:

```dockerfile
# 21 MB wasted
RUN dd if=/dev/urandom of=/big.bin bs=1M count=20
RUN rm /big.bin

# nothing wasted
RUN dd if=/dev/urandom of=/big.bin bs=1M count=20 && rm /big.bin
```

```console
$ docker image history --format '{{.Size}}\t{{.CreatedBy}}' layer-waste | head -2
4.1kB   RUN /bin/sh -c rm /big.bin # buildkit
21MB    RUN /bin/sh -c dd if=/dev/urandom of=/big.bin bs=1M count=20
```

Temporary files, package caches and build tools must be removed **in the same `RUN`** that created them, or kept out of the final image entirely with a multi-stage build ([[buildkit-builds]]).

## How the cache decides

On every build, BuildKit walks the Dockerfile from the top and asks, step by step, whether it already has a layer for exactly this step on top of exactly this parent:

- **`COPY` and `ADD`**: the step is reused if the **contents and metadata** of the copied files are unchanged. Modification times are ignored, so touching a file does not break the cache, but editing one does.
- **`RUN`**: only the **command text** is compared. BuildKit does not look at what the command would download. `RUN apk add curl` a month later reuses the old layer with the old curl.
- **Everything else**: the instruction text.
- **Once one step misses, every step after it runs again**, because its parent changed.

```diagram build-cache
```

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

## Order for the cache

The rule that follows: put steps that **rarely change** first, and steps that **change often** last. For almost every language that means:

1. the base image and system packages,
2. the dependency manifest only (`package.json`, `requirements.txt`, `go.mod`…),
3. the slow dependency install,
4. the application source, which changes on every commit,
5. metadata such as `CMD`.

```dockerfile
FROM python:3.12-alpine
WORKDIR /app
COPY requirements.txt .
RUN pip install -r requirements.txt
COPY . .
CMD ["python", "app.py"]
```

Edit `app.py` and only the last `COPY` runs again. Had you written `COPY . .` before `pip install`, every code change would reinstall every dependency.

## Seeing and controlling the cache

With `--progress=plain`, reused steps say `CACHED`:

```console
$ docker build --progress=plain -t cache-demo .
#6 [2/5] WORKDIR /app
#6 CACHED
#7 [3/5] COPY deps.txt .
#7 CACHED
#8 [4/5] RUN sleep 5 && cp deps.txt /deps-installed
#8 CACHED
#9 [5/5] COPY app.sh .
#9 DONE 0.0s
```

When you want fresh results:

| Command | Effect |
| --- | --- |
| `docker build --no-cache .` | ignore the cache for every step |
| `docker build --no-cache-filter NAME .` | ignore it for one build stage ([[buildkit-builds]]) |
| `docker builder prune` | delete unused build cache to free disk space |
| `docker buildx du` | show how much space the build cache uses |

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

```command
id: no-cache
question: Rebuild the current folder as `app:1` without using any cached steps.
accept:
  - docker build --no-cache -t app:1 .
  - docker build -t app:1 --no-cache .
  - docker buildx build --no-cache -t app:1 .
pattern: '^docker (buildx )?build (--no-cache (-t|--tag)[ =]app:1|(-t|--tag)[ =]app:1 --no-cache) \.$'
```

```mistakes
- **`COPY . .` before installing dependencies.** Every code change reinstalls everything.
- **Cleaning up in a separate `RUN`.** The space is not recovered.
- **Expecting the cache to notice new upstream packages.** It compares command text only.
- **Running `docker builder prune` to fix a wrong result.** Usually the Dockerfile order or a missing file is the problem. Read the build output first.
```

## Practice

```exercise
id: reorder-cache
title: Reorder for the cache
prompt: |
  `/root/lab/m04/cache` contains `deps.txt`, `app.sh`, and a Dockerfile that copies everything first, so every change to `app.sh` reruns the slow step. Reorder it so that changing `app.sh` reuses the cached `RUN sleep 5 …` step. The image must still work: the slow step copies `deps.txt` to `/deps-installed`, and the container runs `app.sh`.

  The checker builds it, appends a line to `app.sh`, rebuilds, and looks for `CACHED` on the slow step.
file: /root/lab/m04/cache/Dockerfile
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
  mkdir -p /root/lab/m04/cache && cd /root/lab/m04/cache
  echo "requests==2.32" > deps.txt
  echo 'echo "app v1"' > app.sh
checks:
  - name: A change to app.sh reuses the slow step
    run: cd /root/lab/m04/cache && docker build -q -t cache-demo . >/dev/null && echo "# $(date +%s%N)" >> app.sh && docker build --progress=plain -t cache-demo . 2>&1 | awk '/RUN sleep 5/{id=$1} id!="" && $1==id && /CACHED/{print "cached"; exit}'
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
id: layer-waste
title: Measure a wasted layer
goal: |
  In `/root/lab/m04/waste`, build two images from `alpine:3.22` that both end up **without** `/big.bin`:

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
  mkdir -p /root/lab/m04/waste && cd /root/lab/m04/waste
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big.bin bs=1M count=20\nRUN rm /big.bin\n' > Dockerfile.waste
  printf 'FROM alpine:3.22\nRUN dd if=/dev/urandom of=/big.bin bs=1M count=20 && rm /big.bin\n' > Dockerfile.clean
  docker build -f Dockerfile.waste -t layer-waste .
  docker build -f Dockerfile.clean -t layer-clean .
  docker image ls --format '{{.Repository}} {{.Size}}' | grep layer-
  cd /root
```
