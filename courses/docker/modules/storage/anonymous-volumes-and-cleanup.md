---
id: anonymous-volumes-and-cleanup
title: Anonymous volumes and cleanup
summary: Not every volume has a name you chose. Images that declare `VOLUME` and `-v /path` create anonymous volumes with random names, and they pile up quietly. Learn where they come from, which commands remove them, and how to prune volumes without deleting data you still need.
minutes: 13
objectives:
  - Recognize anonymous volumes, and the image `VOLUME` instruction that creates them
  - Know which removals take anonymous volumes with them, and which never touch named ones
  - Use `docker volume prune`, with and without `-a` and filters, safely
  - Find unused volumes and check their disk use before deleting
sources:
  - title: "Volumes: named and anonymous volumes"
    url: https://docs.docker.com/engine/storage/volumes/#named-and-anonymous-volumes
  - title: docker volume prune
    url: https://docs.docker.com/reference/cli/docker/volume/prune/
  - title: "Prune unused Docker objects: volumes"
    url: https://docs.docker.com/engine/manage-resources/pruning/#prune-volumes
resources:
  - title: "Dockerfile reference: VOLUME"
    url: https://docs.docker.com/reference/dockerfile/#volume
    kind: reference
    note: "What declaring a volume in an image does, and the notes on host-independent mount points."
  - title: "docker system df"
    url: https://docs.docker.com/reference/cli/docker/system/df/
    kind: reference
    note: "With -v it lists every volume, how many containers link to it, and its size."
  - title: "docker volume rm"
    url: https://docs.docker.com/reference/cli/docker/volume/rm/
    kind: reference
    note: "Remove specific volumes, and what -f does and does not force."
  - title: "Object labels"
    url: https://docs.docker.com/engine/manage-resources/labels/
    kind: docs
    note: "Label volumes by project or owner so that filters can find and prune exactly them."
---

## Volumes without a name you chose

A volume gets a random 64-character name when nobody names it. Two things create such **anonymous volumes**:

- `-v /path` or `--mount type=volume,dst=/path`, with no source name.
- An image that declares `VOLUME /path` in its Dockerfile. Every container from it gets a fresh anonymous volume at that path, unless you mount something there yourself.

```console
$ docker image inspect -f '{{json .Config.Volumes}}' registry:3
{"/var/lib/registry":{}}
$ docker run -d --name reg-anon registry:3
$ docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' reg-anon
volume 7ae6cdcea9e270b93f110e661493baec04e6749f3f6a731ecf963de928cffe2e /var/lib/registry
```

Docker labels them `com.docker.volume.anonymous`, and they are not reused: the next `docker run registry:3` gets another new volume. Run an image like this a few dozen times while experimenting and you have a few dozen orphaned volumes.

Which images declare a `VOLUME` changes over time (recent `redis:alpine` images no longer do), so check `.Config.Volumes` rather than assume. To keep the data across containers, give it a **named** volume at the declared path: `-v registry-data:/var/lib/registry`.

## What removes a volume, and what does not

| Command | Anonymous volumes of the container | Named volumes |
| --- | --- | --- |
| `docker rm CONTAINER` | kept | kept |
| `docker rm -v CONTAINER` | removed | kept |
| container started with `--rm`, when it exits | removed | kept |
| `docker volume prune` | removed if unused | kept |
| `docker volume prune -a` | removed if unused | **removed if unused** |
| `docker volume rm NAME` | removed | removed |

Named volumes are never removed as a side effect. Only an explicit `docker volume rm`, or `prune -a`, deletes them. **Unused** means no container, running or stopped, refers to the volume.

```quiz
id: rm-v
question: A container was started with `-v /cache -v shared:/shared`. What does `docker rm -v` on it remove?
options:
  - Both volumes
  - text: The anonymous `/cache` volume only
    correct: true
  - The `shared` volume only
  - Neither
explain: Named volumes are never removed with a container.
```

## Pruning

`docker volume prune` removes every **unused anonymous** volume after asking for confirmation (`-f` skips the question). Since Docker Engine 23 it leaves named volumes alone unless you add `-a`:

```sh
docker volume prune -f                          # unused anonymous volumes
docker volume prune -af                         # every unused volume, named ones too
docker volume prune -af --filter label=lab=m06  # every unused volume with that label
```

Filters make pruning precise. Labels you set at creation time are the safest handle:

```sh
docker volume create --label lab=m06 scratch-vol
docker volume ls --filter label=lab=m06
docker volume ls --filter dangling=true        # volumes no container uses
```

Before deleting anything big, look at what is there:

```console
$ docker system df -v
...
Local Volumes space usage:

VOLUME NAME       LINKS     SIZE
nginx-html        0         119B
appdata           0         13B
```

`LINKS` counts the containers using a volume. `0` means unused: `docker volume prune` removes it if it is anonymous, `docker volume prune -a` even if it is named.

```quiz
id: prune-a
question: "`appdata` is a named volume that no container uses. Which command deletes it?"
options:
  - "`docker volume prune -f`"
  - text: "`docker volume prune -af`"
    correct: true
  - "`docker container prune -f`"
  - "`docker system prune -f`"
explain: Without `-a`, volume prune only removes anonymous volumes.
```

```command
id: prune-label-cmd
question: Without a confirmation prompt, remove every unused volume, named or anonymous, that has the label `env=test`.
accept:
  - docker volume prune -af --filter label=env=test
  - docker volume prune -a -f --filter label=env=test
  - docker volume prune --all --force --filter label=env=test
  - docker volume prune -af --filter "label=env=test"
pattern: '^docker volume prune ((-af|-fa|-a -f|-f -a|--all --force|--force --all|--all -f|-a --force) --filter[ =]"?label=env=test"?|--filter[ =]"?label=env=test"? (-af|-fa|-a -f|-f -a|--all --force|--force --all))$'
```

```mistakes
- **Running a database without naming its volume.** Its data sits in an anonymous volume nobody will find again.
- **`docker volume prune -af` on a machine with data you care about.** Stopped containers do not protect a volume once they are removed.
- **Thinking `docker rm` frees disk space for volumes.** Without `-v` or `--rm`, anonymous volumes stay.
- **Deleting by listing and grepping names.** Label volumes and filter by label instead.
```

## Practice

```task
id: anon-volume
title: Remove a container with its anonymous volume
goal: |
  Run `registry:3` in the background as `reg-anon`. Save the name of its anonymous volume into `/root/lab/m06/anon.txt`, then remove the container **together with** that volume in one command.
hints:
  - "`docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' reg-anon > /root/lab/m06/anon.txt`"
  - "`docker rm -fv reg-anon`"
setup: mkdir -p /root/lab/m06
checks:
  - name: anon.txt holds a volume name
    run: grep -cxE '[0-9a-f]{64}' /root/lab/m06/anon.txt
    expect: "1"
  - name: That volume is gone, and so is the container
    run: '! docker volume inspect "$(cat /root/lab/m06/anon.txt)" >/dev/null 2>&1 && ! docker inspect reg-anon >/dev/null 2>&1 && echo removed'
    expect: removed
solution: |
  mkdir -p /root/lab/m06
  docker run -d --name reg-anon registry:3
  docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' reg-anon > /root/lab/m06/anon.txt
  docker rm -fv reg-anon
```

```task
id: prune-labeled
title: Prune by label
goal: |
  The button below creates the unused volumes `appdata` (no label), `scratch-vol` and `scratch-vol2` (both labeled `lab=m06`). With **one** prune command, remove every unused volume labeled `lab=m06`, and nothing else.
hints:
  - A plain `docker volume prune` ignores named volumes.
setup: |
  docker volume create appdata >/dev/null
  docker volume create --label lab=m06 scratch-vol >/dev/null
  docker volume create --label lab=m06 scratch-vol2 >/dev/null
checks:
  - name: No volume labeled lab=m06 is left
    run: docker volume ls -q --filter label=lab=m06 | wc -l
    expect: "0"
  - name: appdata is still there
    run: docker volume inspect -f '{{.Name}}' appdata
    expect: appdata
solution: |
  docker volume prune -af --filter label=lab=m06
```

```exercise
id: volume-cleanup
title: A careful cleanup script
prompt: |
  Write a script for a shared machine that removes

  - every unused **anonymous** volume, and
  - every unused volume labeled `project=demo`, named or not,

  and nothing else. It must not ask for confirmation. The checker creates an unused anonymous volume, an unused and a **used** `project=demo` volume, and an unused unlabeled volume `keep-data`, then runs your script.
file: /root/lab/m06/cleanup-volumes.sh
lang: shell
starter: |
  #!/bin/sh
  # remove unused anonymous volumes, and unused volumes labeled project=demo
lint:
  - name: Uses docker volume prune
    match: 'docker volume prune'
before: |
  docker rm -f demo-user >/dev/null 2>&1
  docker volume rm -f keep-data demo-old demo-live >/dev/null 2>&1
  docker volume prune -f >/dev/null 2>&1
  docker volume create keep-data >/dev/null
  docker volume create --label project=demo demo-old >/dev/null
  docker volume create --label project=demo demo-live >/dev/null
  docker run -d --name demo-user -v demo-live:/d alpine:3.22 sleep 1d >/dev/null
  docker create --name anon-maker -v /tmpdata alpine:3.22 >/dev/null
  docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' anon-maker > /tmp/anon-name
  docker rm anon-maker >/dev/null
checks:
  - name: Your script runs
    run: sh /root/lab/m06/cleanup-volumes.sh >/dev/null 2>&1; echo done
    expect: done
  - name: The unused anonymous volume is gone
    run: docker volume inspect "$(cat /tmp/anon-name)" >/dev/null 2>&1 && echo still-there || echo gone
    expect: gone
  - name: demo-old is gone, demo-live and keep-data remain
    run: docker volume ls -q | grep -xE 'demo-old|demo-live|keep-data' | sort | tr '\n' ' '
    expect: demo-live keep-data
solution: |
  #!/bin/sh
  # remove unused anonymous volumes, and unused volumes labeled project=demo
  docker volume prune -f
  docker volume prune -af --filter label=project=demo
```
