---
id: commit-a-container
title: Creating an image from a container
summary: A container's changes live in its writable layer. `docker diff` shows them, and `docker commit` can freeze them into a new image. Learn both, and learn why a commit is a useful snapshot but a poor way to build the images you ship.
minutes: 12
objectives:
  - List a container's changes with `docker diff` and read its `A`, `C` and `D` markers
  - Turn a container into an image with `docker commit`, setting its command and metadata with `-c`, `-m` and `-a`
  - Explain what a committed image does not record, and why Dockerfiles replace commits
sources:
  - title: docker container commit
    url: https://docs.docker.com/reference/cli/docker/container/commit/
  - title: docker container diff
    url: https://docs.docker.com/reference/cli/docker/container/diff/
  - title: What is an image?
    url: https://docs.docker.com/get-started/docker-concepts/the-basics/what-is-an-image/
resources:
  - title: "Writing a Dockerfile"
    url: https://docs.docker.com/get-started/docker-concepts/building-images/writing-a-dockerfile/
    kind: docs
    note: "The repeatable way to produce the same image as a commit. It is where [[writing-dockerfiles]] starts."
  - title: "Storage drivers"
    url: https://docs.docker.com/engine/storage/drivers/
    kind: docs
    note: "Copy-on-write and whiteout files: the mechanics behind docker diff."
  - title: "dive"
    url: https://github.com/wagoodman/dive
    kind: tool
    note: "Open a committed image and see exactly which files its new layer carries, including the junk."
---

## What changed in this container?

Everything a container writes goes to its own writable layer on top of the image. `docker diff` lists those changes, one path per line, with a marker:

| Marker | Meaning |
| --- | --- |
| `A` | added |
| `C` | changed, including a directory whose contents changed |
| `D` | deleted, hidden from this container only |

```sh
docker run --name changes-demo alpine:3.22 sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'
docker diff changes-demo
```

```console
$ docker diff changes-demo
C /etc
D /etc/motd
A /opt
A /opt/app
A /opt/app/config.txt
```

`docker diff` works on running and stopped containers alike. It is a quick way to answer "what did this program actually write?", and to find files that should have gone to a volume instead ([[storage]]).

```quiz
id: diff-c
question: "Why does `docker diff` show `C /etc` after you deleted `/etc/motd`?"
options:
  - The container edited every file in `/etc`
  - text: Removing an entry changes the directory that contained it
    correct: true
  - "`C` means copied"
  - Docker renamed the directory
explain: A directory's listing is part of its content. Adding or removing entries marks it changed.
```

## Freezing the changes: docker commit

`docker commit CONTAINER [REPOSITORY[:TAG]]` takes the container's writable layer and saves it as a new layer on top of the container's image. The result is an ordinary image you can run, tag and push.

```diagram commit-snapshot
```

The image inherits the configuration of the original image and of the container. Change it with `-c` (`--change`), which accepts these Dockerfile instructions: `CMD`, `ENTRYPOINT`, `ENV`, `EXPOSE`, `HEALTHCHECK`, `LABEL`, `ONBUILD`, `STOPSIGNAL`, `USER`, `VOLUME` and `WORKDIR`. `-m` adds a message and `-a` an author:

```console
$ docker commit -c 'ENV APP_ENV=prod' -c 'WORKDIR /opt/app' -c 'CMD ["cat", "config.txt"]' \
    -a 'Learner <learner@example.com>' -m 'config snapshot' changes-demo learn/config:1
sha256:b5ac6b0d2d83a5ca59ebb3662abe1fedb732f481746e9249a78bbdc9fa136619
$ docker run --rm learn/config:1
v1
$ docker image inspect -f '{{.Author}} | {{.Comment}} | {{.Config.WorkingDir}}' learn/config:1
Learner <learner@example.com> | config snapshot | /opt/app
```

`-c 'RUN …'` is rejected with `RUN is not a valid change command`: a commit records files that already exist, it does not run anything. By default Docker pauses a running container while it commits, so the snapshot is consistent.

```command
id: commit-cmd
question: Commit the container `web-debug` as the image `learn/web-debug:1`, setting its default command to `["nginx", "-g", "daemon off;"]`.
accept:
  - docker commit -c 'CMD ["nginx", "-g", "daemon off;"]' web-debug learn/web-debug:1
  - docker commit --change 'CMD ["nginx", "-g", "daemon off;"]' web-debug learn/web-debug:1
  - docker container commit -c 'CMD ["nginx", "-g", "daemon off;"]' web-debug learn/web-debug:1
  - docker commit -c 'CMD ["nginx","-g","daemon off;"]' web-debug learn/web-debug:1
pattern: '^docker (container )?commit (-c|--change)[ =]''CMD \["nginx", ?"-g", ?"daemon off;"\]'' web-debug learn/web-debug:1$'
```

## Why you should rarely ship a commit

A committed image works, but it is a black box:

- **No recipe.** The history only shows the container's original command, not the edits you made with `docker exec` or in an interactive shell. Nobody, including you in six months, can tell how the files got there.
- **Not repeatable.** To update the base image or apply a security fix, you would have to repeat every manual step by hand.
- **Junk comes along.** Shell history, caches, temp files and logs from your session all end up in the layer.
- **No build cache and no review.** A Dockerfile is plain text in version control, reviewed like code and rebuilt in seconds thanks to the cache.

Commits are still useful as **snapshots**: capture a misbehaving container so you can investigate it later without keeping it running, or save the state of an experiment before trying something risky.

```quiz
id: commit-why-not
question: Which is the strongest reason not to ship images made with `docker commit`?
options:
  - They are always larger than built images
  - They cannot be pushed to a registry
  - text: Nothing records how they were made, so they cannot be rebuilt or reviewed
    correct: true
  - They run slower
explain: A Dockerfile is a repeatable, reviewable recipe. A commit is a one-off snapshot of whatever happened in a container.
```

```mistakes
- **Committing a container that holds secrets.** Keys or tokens typed into the container become part of the image.
- **Expecting a commit to include volume data.** Only the writable layer is saved. Volumes, [[storage]], stay outside.
- **Using `-c 'RUN …'`.** Commits cannot run commands.
- **Building your release process on commits.** Write a Dockerfile, as [[writing-dockerfiles]] shows.
```

## Practice

```task
id: snapshot
title: Commit a snapshot
goal: |
  Run a container named `snap-src` from `alpine:3.22` that writes the text `committed layer` into `/snapshot.txt`. Then commit it as the image `learn/snapshot:1.0`, whose default command is `cat /snapshot.txt`.
hints:
  - "`docker run --name snap-src alpine:3.22 sh -c 'echo \"committed layer\" > /snapshot.txt'`"
  - "Set the command with `-c 'CMD [\"cat\", \"/snapshot.txt\"]'`."
checks:
  - name: The image's command is cat /snapshot.txt
    run: docker image inspect -f '{{json .Config.Cmd}}' learn/snapshot:1.0
    expect: '["cat","/snapshot.txt"]'
  - name: Running it prints committed layer
    run: docker run --rm learn/snapshot:1.0
    expect: committed layer
solution: |
  docker run --name snap-src alpine:3.22 sh -c 'echo "committed layer" > /snapshot.txt'
  docker commit -c 'CMD ["cat", "/snapshot.txt"]' snap-src learn/snapshot:1.0
```

```task
id: read-diff
title: Make docker diff tell a story
goal: |
  Run a container named `changes` from `alpine:3.22` whose command creates `/opt/app/config.txt` containing `v1` and deletes `/etc/motd`. Then look at `docker diff changes`.
hints:
  - "`sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'`"
checks:
  - name: docker diff shows the added file
    run: docker diff changes | grep -x 'A /opt/app/config.txt'
    expect: A /opt/app/config.txt
  - name: docker diff shows the deleted file
    run: docker diff changes | grep -x 'D /etc/motd'
    expect: D /etc/motd
solution: |
  docker run --name changes alpine:3.22 sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'
  docker diff changes
```

```task
id: commit-meta
title: Commit with configuration
goal: |
  Commit the container `changes` from the previous task as `learn/config:1`, with:

  - environment variable `APP_ENV=prod`
  - working directory `/opt/app`
  - default command `cat config.txt`
  - the commit message `config snapshot`

  Running `learn/config:1` must print `v1`.
hints:
  - Repeat `-c` once per instruction.
setup: docker rm -f changes >/dev/null 2>&1; docker run --name changes alpine:3.22 sh -c 'mkdir -p /opt/app && echo v1 > /opt/app/config.txt && rm /etc/motd'
checks:
  - name: The image prints v1
    run: docker run --rm learn/config:1
    expect: v1
  - name: Env, working directory and message are set
    run: docker image inspect -f '{{range .Config.Env}}{{if eq . "APP_ENV=prod"}}env-ok {{end}}{{end}}{{.Config.WorkingDir}} {{.Comment}}' learn/config:1
    expect: env-ok /opt/app config snapshot
solution: docker commit -c 'ENV APP_ENV=prod' -c 'WORKDIR /opt/app' -c 'CMD ["cat", "config.txt"]' -m 'config snapshot' changes learn/config:1
```
