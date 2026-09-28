---
id: container-lifecycle
title: Listing, stopping, starting, and removing
summary: Containers move through a small set of states. Learn to see all of them, stop containers gracefully, start them again, and clean up without deleting the wrong thing.
minutes: 15
objectives:
  - List running containers and all containers, and filter the list
  - Stop a container gracefully and explain why some take 10 seconds
  - Start, restart and kill containers
  - Remove one container, a running one, or every stopped one
sources:
  - title: docker container ls
    url: https://docs.docker.com/reference/cli/docker/container/ls/
  - title: docker container stop
    url: https://docs.docker.com/reference/cli/docker/container/stop/
  - title: docker container rm
    url: https://docs.docker.com/reference/cli/docker/container/rm/
  - title: docker container kill
    url: https://docs.docker.com/reference/cli/docker/container/kill/
resources:
  - title: "Why Your Dockerized Application Isn't Receiving Signals"
    url: https://hynek.me/articles/docker-signals/
    kind: article
    note: "Hynek Schlawack on why docker stop sometimes waits the full 10 seconds, and how to fix it."
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "What SIGTERM, SIGKILL and friends mean, and which ones a process can catch."
  - title: "Format command and log output"
    url: https://docs.docker.com/engine/cli/formatting/
    kind: docs
    note: "Go templates for --format, so docker ps and inspect print exactly the fields you want."
  - title: "docker container prune"
    url: https://docs.docker.com/reference/cli/docker/container/prune/
    kind: reference
    note: "Remove stopped containers in bulk, with filters such as until= and label=."
---

## States

A container is always in one of these states: `created`, `running`, `paused`, `restarting`, `exited`, `removing` or `dead`. Day to day you see three of them: `created`, `running` (shown as `Up …` in listings) and `exited` (shown as `Exited (code) … ago`).

```diagram container-lifecycle
The commands that move a container between states.
```

## Listing containers

- `docker ps`, short for `docker container ls`, shows **running containers only**.
- `docker ps -a` shows **all** containers, including created and exited ones.

A few flags you will use often:

| Flag | What it does |
| --- | --- |
| `-q` | print only IDs, handy for scripts |
| `-l` | only the most recently created container |
| `-n 3` | the last three created |
| `--no-trunc` | do not shorten IDs and commands |
| `--filter` | narrow the list: `status=exited`, `ancestor=nginx:alpine`, `name=web` |

```console
$ docker run -d --name web nginx:alpine
3f2a1c9d8b7e6f5a4b3c2d1e0f9a8b7c6d5e4f3a2b1c0d9e8f7a6b5c4d3e2f1a
$ docker ps
CONTAINER ID   IMAGE          COMMAND                  CREATED         STATUS         PORTS     NAMES
3f2a1c9d8b7e   nginx:alpine   "/docker-entrypoint.…"   5 seconds ago   Up 4 seconds   80/tcp    web
```

The `-d` flag runs the container in the background; lesson 6 covers it in detail.

## Pointing at a container

Every container command takes a container in one of three forms: the full 64-character ID, the 12-character short ID, or the name. You can also type just enough of the ID to be unique, like `docker stop 3f2`. An image name is **not** a container: `docker stop nginx:alpine` does not work.

```quiz
id: ps-all
question: Which command lists stopped containers as well as running ones?
options:
  - "`docker ps`"
  - text: "`docker ps -a`"
    correct: true
  - "`docker images -a`"
  - "`docker ps -q`"
explain: Plain `docker ps` shows running containers only. `-a`, or `--all`, adds every other state.
```

## Stopping gracefully

`docker stop` asks nicely first. It sends the container's main process `SIGTERM` (or the signal the image sets with `STOPSIGNAL`), waits for a grace period, and only then sends `SIGKILL`. The grace period is **10 seconds** for Linux containers. `-t` (or `--timeout`) changes it for one call.

```console
$ docker stop web
web
$ docker ps
CONTAINER ID   IMAGE     COMMAND   CREATED   STATUS    PORTS     NAMES
$ docker ps -a
CONTAINER ID   IMAGE          COMMAND                  CREATED          STATUS                     PORTS     NAMES
3f2a1c9d8b7e   nginx:alpine   "/docker-entrypoint.…"   30 seconds ago   Exited (0) 3 seconds ago             web
```

### Why some containers take exactly 10 seconds

Linux treats PID 1 specially: it ignores any signal it has no handler for. `sleep` has no handler for `SIGTERM`, so when `sleep` is a container's main process, `SIGTERM` does nothing. Docker waits the full grace period, then kills it:

```console
$ docker run -d --name sleeper alpine sleep 300
$ time docker stop sleeper
sleeper

real    0m10.3s
$ docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' sleeper
exited 137
```

Exit code `137` is 128 plus 9, the number of `SIGKILL`. Programs that handle `SIGTERM`, such as nginx, stop almost immediately. [[production]] shows how to make your own containers shut down quickly.

```quiz
id: stop-default
question: What does `docker stop` do by default on Linux?
options:
  - Sends SIGKILL immediately
  - text: Sends SIGTERM, waits up to 10 seconds, then sends SIGKILL
    correct: true
  - Sends SIGINT and waits forever
  - text: Pauses the container
    why: That is `docker pause`.
explain: The first signal is SIGTERM unless the image sets STOPSIGNAL, and the default grace period for Linux containers is 10 seconds.
```

```quiz
id: why-137
question: A container running `sleep 300` takes 10 seconds to stop and ends with exit code 137. Why?
options:
  - The image is corrupted
  - text: "`sleep` as PID 1 ignored SIGTERM, so Docker sent SIGKILL after the grace period"
    correct: true
  - The container ran out of memory
  - "`docker stop` always takes 10 seconds"
explain: PID 1 ignores signals it has no handler for. 137 is 128 plus signal 9, SIGKILL.
```

## Starting, restarting, killing

- `docker start NAME` runs a stopped container again, with the same command and with all its earlier filesystem changes still there.
- `docker restart NAME` is a stop followed by a start.
- `docker kill NAME` sends `SIGKILL` right away, no grace period. Use it when a container will not stop. `-s` sends a different signal.

## Removing containers

- `docker rm NAME` removes a container that is not running. On a running container it refuses.
- `docker rm -f NAME` force-removes a running container: `SIGKILL`, then delete. No grace period.
- `docker container prune` removes **every** stopped container after asking for confirmation. `-f` skips the question.

```console
$ docker rm web
Error response from daemon: cannot remove container "web": container is running: stop the container before removing or force remove
$ docker rm -f web
web
```

An image cannot be removed while any container, running or stopped, still uses it:

```console
$ docker rmi hello-world
Error response from daemon: conflict: unable to delete hello-world:latest (must be forced) - container 9c1e4a7b2d30 is using its referenced image a0dfb02aac21
```

Remove the container first, then the image.

```quiz
id: rm-running
question: "`docker rm web` fails because `web` is running. Which command removes it in one step?"
options:
  - text: "`docker rmi web`"
    why: rmi removes images.
  - text: "`docker rm -f web`"
    correct: true
  - "`docker kill -a web`"
  - "`docker prune web`"
explain: "`-f`, or `--force`, kills the running container with SIGKILL and then removes it."
```

```command
id: stop-timeout
question: Stop the container `db`, waiting at most 3 seconds before it is killed.
accept:
  - docker stop -t 3 db
  - docker stop --timeout 3 db
  - docker stop --timeout=3 db
  - docker container stop -t 3 db
  - docker container stop --timeout 3 db
pattern: '^docker (container )?stop (-t|--timeout)[ =]3 db$'
explain: "`-t` sets the grace period, in seconds, for this one stop."
```

```mistakes
- **Seeing nothing in `docker ps` and thinking the container is gone.** Stopped containers only show with `docker ps -a`.
- **Expecting `docker stop` to delete the container.** Stopping keeps it. `docker rm` deletes it.
- **Using `docker rm -f` by habit.** It skips the graceful shutdown, which can lose work in databases or queues.
- **Running `docker container prune -f` without looking first.** It removes containers you may still want to inspect.
```

## Practice

```task
id: sleeper
title: Feel the grace period
goal: Run `alpine` with the command `sleep 300` in the background, named `sleeper`. Then stop it with `time docker stop sleeper` and watch how long it takes.
hints:
  - "`docker run -d --name sleeper alpine sleep 300`"
checks:
  - name: sleeper was stopped by SIGKILL after the grace period
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' sleeper
    expect: exited 137
solution: |
  docker run -d --name sleeper alpine sleep 300
  time docker stop sleeper
```

```task
id: doomed
title: Remove a running container
goal: Run `nginx:alpine` in the background as `doomed`. Try `docker rm doomed` and read the error. Then remove it anyway, in one command.
hints:
  - Force removal has a short flag.
checks:
  - name: doomed existed and was destroyed
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=doomed --filter event=destroy --format '{{.Action}}' | head -1
    expect: destroy
  - name: It is gone
    run: docker container inspect doomed >/dev/null 2>&1 || echo removed
    expect: removed
solution: |
  docker run -d --name doomed nginx:alpine
  docker rm doomed
  docker rm -f doomed
```

```exercise
id: cleanup-script
title: Clean up by image
prompt: |
  After a morning of experiments you have many containers made from `alpine`, some running and some stopped, plus a few from other images you want to keep.

  Write a script that removes **every container created from `alpine`**, running or not, and leaves all other containers alone. Use `docker ps` with `-a`, `-q` and `--filter ancestor=alpine` to find them.

  Press **Save to sandbox and check**: the checker first creates a running `alpine` container, a stopped one and a `busybox` one called `keep-me`, then runs your script and looks at what is left.
file: /root/lab/m01/cleanup.sh
lang: shell
starter: |
  #!/bin/sh
  # remove every container created from the alpine image
lint:
  - name: Uses docker ps with a filter
    match: 'docker (ps|container ls).*--filter'
  - name: Force-removes
    match: 'docker (rm|container rm) (-f|--force)'
before: |
  docker rm -f keep-me alp-run alp-stop >/dev/null 2>&1
  docker run -d --name keep-me busybox sleep 600 >/dev/null
  docker run -d --name alp-run alpine sleep 600 >/dev/null
  docker create --name alp-stop alpine true >/dev/null
checks:
  - name: Your script runs
    run: sh /root/lab/m01/cleanup.sh >/dev/null 2>&1; echo done
    expect: done
  - name: No alpine containers are left
    run: docker ps -aq --filter ancestor=alpine | wc -l
    expect: "0"
  - name: The busybox container was left alone
    run: docker inspect -f '{{.State.Running}}' keep-me
    expect: "true"
solution: |
  #!/bin/sh
  # remove every container created from the alpine image
  ids=$(docker ps -aq --filter ancestor=alpine)
  [ -n "$ids" ] && docker rm -f $ids
  true
```
