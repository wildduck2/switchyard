---
id: cleanup-and-disk
title: Cleanup and disk management
summary: Docker hosts fill up quietly, with stopped containers, old images, forgotten volumes and build cache. Learn to measure first, know exactly what each prune command removes, target cleanups with filters and labels, and automate a cleanup that can never delete data you need.
minutes: 13
objectives:
  - Measure disk use per kind of object with `docker system df`
  - Know what each prune command removes by default, and what `-a` and `--volumes` add
  - Target cleanups with `--filter label=...` and `--filter until=...`
  - Write a cleanup routine that never touches named volumes or images still in use
sources:
  - title: Prune unused Docker objects
    url: https://docs.docker.com/engine/manage-resources/pruning/
  - title: docker system prune
    url: https://docs.docker.com/reference/cli/docker/system/prune/
  - title: docker system df
    url: https://docs.docker.com/reference/cli/docker/system/df/
resources:
  - title: "docker image prune"
    url: https://docs.docker.com/reference/cli/docker/image/prune/
    kind: reference
    note: "Dangling versus unused images, and the until and label filters."
  - title: "docker builder prune"
    url: https://docs.docker.com/reference/cli/docker/builder/prune/
    kind: reference
    note: "Build cache is often the biggest item on a CI machine."
  - title: "Build garbage collection"
    url: https://docs.docker.com/build/cache/garbage-collection/
    kind: docs
    note: "Let BuildKit keep its cache under a size limit automatically."
  - title: "Object labels"
    url: https://docs.docker.com/engine/manage-resources/labels/
    kind: docs
    note: "Label what you create so cleanups can target it precisely."
---

## Measure first

```console
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          13        6         218.5MB   177.5MB (81%)
Containers      13        6         2.671MB   32.77kB (1%)
Local Volumes   1         1         0B        0B
Build Cache     21        0         13.63MB   94.61kB
```

`-v` lists every image, container, volume and cache entry. Know what is big before deleting anything.

## What each prune removes

| Command | Removes by default | With `-a` / extra flag |
| --- | --- | --- |
| `docker container prune` | all **stopped** containers | |
| `docker image prune` | **dangling** images (no name) | `-a`: every image no container uses |
| `docker volume prune` | unused **anonymous** volumes | `-a`: unused named volumes too |
| `docker network prune` | networks no container uses | |
| `docker builder prune` | dangling build cache | `-a`: all build cache |
| `docker system prune` | stopped containers, unused networks, dangling images, unused build cache | `-a`: unused images; `--volumes`: unused anonymous volumes |

All of them ask for confirmation unless given `-f`. Named volumes are only ever removed by `docker volume rm` or `docker volume prune -a`.

**Dangling images** are images without any name. With Docker Engine 29's containerd image store, rebuilding a tag no longer leaves the old image behind as a dangling one; what remains are builds without `-t` and images whose tags were removed.

```quiz
id: system-prune
question: What does `docker system prune -f` NOT remove?
options:
  - Stopped containers
  - Dangling images
  - text: Named volumes, and tagged images that no container uses
    correct: true
  - Unused build cache
explain: -a adds unused images; named volumes need docker volume prune -a.
```

## Targeting with filters

```sh
docker container prune -f --filter label=lab=junk        # only labeled containers
docker image prune -af --filter until=168h               # unused images older than a week
docker builder prune -f --filter until=72h               # build cache not used for 3 days
```

Labels make cleanups safe: give temporary things a label when you create them (`--label lifecycle=temp`), and prune by that label. The `until` filter uses the object's creation time.

## Automating it

A weekly job on a build or development host might run:

```sh
docker container prune -f --filter label=lifecycle=temp
docker image prune -f
docker builder prune -f --filter until=72h
```

and never `docker system prune -a --volumes` unattended. On production hosts, clean up after deployments, not on a timer, and never prune volumes automatically.

```quiz
id: image-prune-a
question: What is the difference between `docker image prune -f` and `docker image prune -af`?
options:
  - None
  - text: The first removes dangling images only; the second every image no container uses, tagged or not
    correct: true
  - -a also removes images used by running containers
  - -a removes volumes too
explain: Images used by any container, running or stopped, are never pruned.
```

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

```mistakes
- **`docker system prune -a --volumes` in a cron job.** One day it deletes what someone needed.
- **Pruning without measuring**, then wondering where the space went: often build cache.
- **No labels on temporary objects**, so cleanups cannot tell them apart.
- **Forgetting `-f` in scripts**, which then wait for a confirmation forever.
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
  mkdir -p /root/lab/m11/dangling && cd /root/lab/m11/dangling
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
file: /root/lab/m11/cleanup.sh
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
    run: sh /root/lab/m11/cleanup.sh >/dev/null 2>&1; echo done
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
