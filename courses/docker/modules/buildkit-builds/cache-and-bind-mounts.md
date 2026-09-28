---
id: cache-and-bind-mounts
title: RUN cache mounts and bind mounts
summary: "Two `RUN --mount` types make builds faster and images smaller: cache mounts keep a package manager's downloads between builds, and bind mounts let a step read files without copying them into a layer. Learn both, and their rules."
minutes: 14
objectives:
  - Keep package manager caches between builds with `RUN --mount=type=cache`
  - Choose a `sharing` mode, and know when the cache is empty
  - Read context files or another stage's files in one step with `RUN --mount=type=bind`
  - Explain what each mount leaves in the image, which is nothing
sources:
  - title: Optimize cache usage in builds
    url: https://docs.docker.com/build/cache/optimize/
  - title: "Dockerfile reference: RUN --mount=type=cache"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypecache
  - title: "Dockerfile reference: RUN --mount=type=bind"
    url: https://docs.docker.com/reference/dockerfile/#run---mounttypebind
resources:
  - title: "Build cache invalidation"
    url: https://docs.docker.com/build/cache/invalidation/
    kind: docs
    note: "Why a bind-mounted file still invalidates the step's cache when it changes, like a COPY would."
  - title: "Cache storage backends"
    url: https://docs.docker.com/build/cache/backends/
    kind: docs
    note: "Layer cache can be shared through registries and CI. Cache mounts cannot, which is worth knowing when CI feels slow."
  - title: "docker builder prune"
    url: https://docs.docker.com/reference/cli/docker/builder/prune/
    kind: reference
    note: "Clears cache mounts along with the rest of the build cache."
---

## The problem with reinstalling

The build cache from [[writing-dockerfiles]] is all or nothing per step. Change one line of `requirements.txt` and `RUN pip install -r requirements.txt` runs again from zero, downloading every package, even the 49 of 50 that did not change. The package manager would reuse its download cache, but that cache lived in the previous layer, which was thrown away.

## Cache mounts

A **cache mount** gives a `RUN` step a folder that survives between builds but never becomes part of the image:

```dockerfile
FROM python:3.12-alpine
WORKDIR /app
COPY requirements.txt .
RUN --mount=type=cache,target=/root/.cache/pip \
    pip install -r requirements.txt
```

When the step runs again, pip finds its earlier downloads in `/root/.cache/pip` and only fetches what changed. The same idea works for every package manager:

| Tool | Cache target |
| --- | --- |
| pip | `/root/.cache/pip` |
| npm | `/root/.npm` |
| Go modules and build cache | `/go/pkg/mod`, `/root/.cache/go-build` |
| apt | `/var/cache/apt` and `/var/lib/apt` (with `sharing=locked`) |
| Cargo | `/usr/local/cargo/registry` |

```diagram build-mounts
```

Rules worth knowing:

- The cache is keyed by its `id`, which defaults to the `target` path. Steps in different Dockerfiles on the same builder share it.
- It is **not guaranteed**: pruning, a new builder or a CI runner starts with an empty cache. The step must still work without it.
- `sharing=shared` (default) lets parallel builds use it at once, `sharing=locked` makes them wait for each other (apt needs this), and `sharing=private` gives each its own copy.
- Nothing in the mount ends up in the image, so `pip`'s cache no longer needs cleaning up.

You can watch it persist with a counter that appends to a file in the mount:

```console
$ cat Dockerfile
FROM alpine:3.22
ARG BUST
RUN --mount=type=cache,target=/cache echo "$BUST" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
$ docker build -q --build-arg BUST=1 -t cachemount . && docker build -q --build-arg BUST=2 -t cachemount .
$ docker run --rm cachemount cat /runs-count
2
```

The changed `BUST` value forced the step to run again, and the log in the cache still held the first run's line.

```quiz
id: cache-mount-image
question: A step uses `RUN --mount=type=cache,target=/root/.npm npm ci`. Where do the files in `/root/.npm` end up?
options:
  - In a layer of the image
  - text: In the builder's cache only, available to the next build
    correct: true
  - In the build context
  - They are deleted after each build
explain: Cache mounts persist on the builder and never become part of the image.
```

## Bind mounts

A **bind mount** makes files available to one `RUN` step without a `COPY`, so they never become a layer:

```dockerfile
FROM python:3.12-alpine
RUN --mount=type=bind,source=requirements.txt,target=/tmp/requirements.txt \
    pip install -r /tmp/requirements.txt
```

- `source` is a path in the build context, or in another stage with `from=STAGE`.
- The mount is **read-only**. Add `rw` to allow writes, which are thrown away after the step.
- Changes to bind-mounted files still invalidate the step, exactly like `COPY`.

Bind mounts shine for large inputs a step only reads: a lockfile, a big data file to index, the output of an earlier stage.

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

```command
id: cache-mount-cmd
question: Write the RUN instruction that runs `pip install -r requirements.txt` with a cache mount at `/root/.cache/pip`.
accept:
  - RUN --mount=type=cache,target=/root/.cache/pip pip install -r requirements.txt
  - RUN --mount=type=cache,target=/root/.cache/pip,sharing=locked pip install -r requirements.txt
pattern: '^RUN --mount=type=cache,target=/root/\.cache/pip(,[a-z]+=[a-z]+)* pip install -r requirements\.txt$'
```

```mistakes
- **Relying on the cache mount being full.** It can be empty at any time. It only makes things faster.
- **Writing results into a bind mount.** They vanish after the step. Write to the image's filesystem instead.
- **Using the default `sharing` for apt.** Parallel builds corrupt its lock files. Use `sharing=locked`.
- **Expecting CI to reuse cache mounts.** Each new runner starts empty unless you persist the builder.
```

## Practice

```task
id: cachemount
title: A cache that survives builds
goal: |
  In `/root/lab/m05/cachemount`, write the counter Dockerfile shown above (a `BUST` build argument and a cache mount at `/cache`). Build it as `cachemount` **twice**, with two different `BUST` values, and check that the second image counts at least 2 runs.
checks:
  - name: The second build saw the first build's line in the cache
    run: docker run --rm cachemount cat /runs-count | tr -d ' '
    match: '[2-9]|[1-9]\d+'
  - name: The cache itself is not in the image
    run: docker run --rm cachemount sh -c 'test ! -e /cache/runs.log && echo not-in-image'
    expect: not-in-image
solution: |
  mkdir -p /root/lab/m05/cachemount && cd /root/lab/m05/cachemount
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22
  ARG BUST
  RUN --mount=type=cache,target=/cache echo "$BUST" >> /cache/runs.log && wc -l < /cache/runs.log > /runs-count
  EOF
  docker build --build-arg BUST=1 -t cachemount .
  docker build --build-arg BUST=2 -t cachemount .
  cd /root
```

```task
id: bindmount
title: Read a big file without keeping it
goal: |
  In `/root/lab/m05/bindmount`, create a 1 MiB file `big.txt` (for example with `head -c 1048576 /dev/zero > big.txt`). Write a Dockerfile based on `alpine:3.22` that bind-mounts `big.txt` at `/tmp/big.txt` in one `RUN` step and writes its size in bytes to `/size`. Build it as `bindmount`.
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
  mkdir -p /root/lab/m05/bindmount && cd /root/lab/m05/bindmount
  head -c 1048576 /dev/zero > big.txt
  printf 'FROM alpine:3.22\nRUN --mount=type=bind,source=big.txt,target=/tmp/big.txt wc -c < /tmp/big.txt > /size\n' > Dockerfile
  docker build -t bindmount .
  cd /root
```
