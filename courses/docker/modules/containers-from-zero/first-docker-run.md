---
id: first-docker-run
title: Your first docker run
summary: One command, six steps. Find out exactly what `docker run` does, why a container that exits right away is often a success, and how to do the same thing in two steps.
minutes: 13
objectives:
  - Explain the pull, create and start steps behind `docker run`
  - Read the shape of the command and put options in the right place
  - Create a container first and start it later
  - Tell Docker's own errors apart from your command's exit code
sources:
  - title: Docker overview
    url: https://docs.docker.com/get-started/docker-overview/
  - title: Running containers
    url: https://docs.docker.com/engine/containers/run/
  - title: docker container run
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: docker container create
    url: https://docs.docker.com/reference/cli/docker/container/create/
resources:
  - title: "How Containers Work! (zine)"
    url: https://wizardzines.com/zines/containers/
    kind: book
    note: "Julia Evans' illustrated zine on what happens when a container starts."
  - title: "Docker Engine API"
    url: https://docs.docker.com/reference/api/engine/
    kind: reference
    note: "The REST API the docker CLI calls for every command, including the create and start behind docker run."
  - title: "containerd"
    url: https://containerd.io/
    kind: docs
    note: "The runtime dockerd hands containers to. Useful to know what sits between Docker and the kernel."
  - title: "runc"
    url: https://github.com/opencontainers/runc
    kind: tool
    note: "The low-level tool that actually creates the namespaces and starts your process."
---

## The shape of the command

```console
$ docker run [OPTIONS] IMAGE[:TAG|@DIGEST] [COMMAND] [ARG...]
```

Options go **before** the image name. Anything after the image name is the command, and its arguments, to run inside the container. Keep this rule in your head; it explains a whole family of confusing errors.

## What docker run does

Following the Docker overview, `docker run` performs six steps:

```diagram docker-run-steps
```

1. **Pull if missing.** If the image is not in the local image store, Docker pulls it, as if you had typed `docker pull`. This is the default pull policy, `--pull missing`. `--pull always` pulls every time, and `--pull never` fails when the image is absent.
2. **Create.** Docker creates a new container, as if you had typed `docker container create`.
3. **Add a writable layer** on top of the image's read-only layers.
4. **Connect networking.** With no network options, the container joins the default network and gets an IP address. It can make outgoing connections.
5. **Start.** Docker runs the container's command: the image's default, or the one you passed.
6. **Stop, but keep.** When the main process exits, the container stops. It is **not** removed. You can start it again or delete it.

## Hello, world

The `hello-world` image holds a tiny program that prints a message and exits. The first time you run it, you can watch step 1 happen:

```console
$ docker run hello-world
Unable to find image 'hello-world:latest' locally
latest: Pulling from library/hello-world
17eec7bbc9d7: Pull complete
Digest: sha256:a0dfb02aac212703bfcb339d77d47ec32c8706ff250850ecc0e19c8737b18567
Status: Downloaded newer image for hello-world:latest

Hello from Docker!
This message shows that your installation appears to be working correctly.
...
```

Run it a second time and the pull lines are gone, because the image is local now.

```sh
docker run hello-world
```

The container ran for a moment and ended. `docker ps -a` lists all containers, including stopped ones, and shows it as `Exited (0)`. Exit code 0 means success, not a crash:

```console
$ docker ps -a
CONTAINER ID   IMAGE         COMMAND    CREATED          STATUS                      PORTS     NAMES
9c1e4a7b2d30   hello-world   "/hello"   40 seconds ago   Exited (0) 39 seconds ago             eager_hopper
```

Notice the name `eager_hopper`. You did not choose one, so Docker made one up. Lesson 5 covers naming.

## Choosing the command

Anything after the image name replaces the image's default command:

```sh
docker run alpine echo "hello from alpine"
```

```quiz
id: run-pulls
question: You run `docker run nginx:alpine` and the image is not on your machine. What happens first?
options:
  - text: Docker fails with "No such image"
    why: That only happens with `--pull never`.
  - text: Docker pulls the image from the configured registry, then creates and starts the container
    correct: true
  - text: Docker builds the image from a Dockerfile
    why: "`docker run` never builds images. That is `docker build`, in [[writing-dockerfiles]]."
  - Docker asks you to run `docker pull` first
explain: The default pull policy is `missing`, so `docker run` pulls whatever is not already local.
```

```quiz
id: after-hello
question: After `docker run hello-world` finishes, what state is the container in?
options:
  - Running
  - Removed
  - text: Exited
    correct: true
  - Paused
explain: A container stops when its main process ends, and Docker keeps it unless you asked for automatic removal.
```

## The same thing in two steps

`docker create` does steps 1 to 4 and leaves the container in the `created` state. `docker start` runs it; with `-a` (attach) it also streams the output to your terminal and waits for it to finish.

```console
$ docker create --name two-step alpine echo "created then started"
176f8515cdae4ab6dd2dfd762c9f1bf25a4e9e76b2b4468b009867e6cebb4bbb
$ docker inspect -f '{{.State.Status}}' two-step
created
$ docker start -a two-step
created then started
$ docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' two-step
exited 0
```

`docker inspect` prints everything Docker knows about a container as JSON, and `-f` picks out single fields with a Go template. You will lean on it for the rest of the course.

Starting the same container again re-runs its original command, with any filesystem changes from earlier runs still in place. `docker run` is different: every `docker run` creates a brand new container.

```quiz
id: create-start-pair
question: Which pair of commands does the same as a single `docker run` without extra flags?
options:
  - text: "`docker pull` then `docker exec`"
  - text: "`docker create` then `docker start -a`"
    correct: true
  - text: "`docker build` then `docker start`"
  - text: "`docker create` then `docker attach`"
    why: attach connects to a container that is already running; it does not start it.
explain: "`docker run` creates the container and starts it attached to your terminal. `create` plus `start -a` does the same in two steps."
```

## When it fails: exit codes

When `docker run` fails, its exit code tells you who failed:

| Exit code | Meaning |
| --- | --- |
| `125` | The error is in Docker itself: a bad flag, a name conflict, a missing image with `--pull never` |
| `126` | The command exists but cannot be run, for example it is a directory |
| `127` | The command cannot be found |
| anything else | The exit code of your own command |

A typo in the command gives 127:

```console
$ docker run alpine sleepp 1; echo "exit code: $?"
docker: Error response from daemon: failed to create task for container: ... exec: "sleepp": executable file not found in $PATH
exit code: 127
```

```quiz
id: pull-never-code
question: "`docker run --pull never busybox:1.36 true` prints `No such image`. Which exit code does the CLI return?"
options:
  - "1"
  - text: "125"
    correct: true
  - "126"
  - "127"
explain: The failure happened in Docker (the image is missing and pulling was forbidden), which is reported as 125.
```

```mistakes
- **Expecting `hello-world` to keep running.** It prints and exits by design. `Exited (0)` means it worked.
- **Putting options after the image name**, as in `docker run alpine --name box`. Docker treats `--name` as the command to run inside the container and fails with exit code 127.
- **Running `docker run` again to restart a container.** That creates a second container. Use `docker start` to run an existing one again.
- **Leaving dozens of exited containers behind.** Check `docker ps -a` from time to time. The next lessons show how to clean up.
```

## Practice

```task
id: hello-world
title: Hello, world
goal: Run the `hello-world` image and read what it prints.
hints:
  - "`docker run IMAGE` is all it takes."
checks:
  - name: A hello-world container ran and exited successfully
    run: docker ps -a --filter ancestor=hello-world --format '{{.Status}}' | head -1
    match: 'Exited \(0\) .*'
solution: docker run hello-world
```

```task
id: two-step
title: Create, then start
goal: |
  Create, without starting, a container named `two-step` from `alpine` whose command is `echo "created then started"`. Confirm with `docker inspect` that its status is `created`, then start it attached so you see the output.
hints:
  - "`docker create` takes the same arguments as `docker run`."
  - "`docker start -a NAME` starts it and shows the output."
checks:
  - name: two-step ran to completion with exit code 0
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' two-step
    expect: exited 0
  - name: It printed the message
    run: docker logs two-step
    expect: created then started
solution: |
  docker create --name two-step alpine echo "created then started"
  docker inspect -f '{{.State.Status}}' two-step
  docker start -a two-step
```

```exercise
id: exit-codes-script
title: Record three exit codes
prompt: |
  Write a short shell script that runs three containers and records the exit code of each `docker run` in `/root/lab/m01/codes.txt`, one per line, in this order:

  1. `alpine` running `true`
  2. `alpine` running `false`
  3. `alpine` running a command that does not exist, `nope`

  Use `--rm` on each run (you will meet it properly in lesson 5; it removes the container when it exits). `$?` holds the exit code of the last command.
file: /root/lab/m01/codes.sh
lang: shell
starter: |
  #!/bin/sh
  mkdir -p /root/lab/m01
  : > /root/lab/m01/codes.txt

  docker run --rm alpine true
  echo $? >> /root/lab/m01/codes.txt

  # add the other two runs here
lint:
  - name: Runs alpine false
    match: 'alpine\s+false'
  - name: Runs the missing command nope
    match: 'alpine\s+nope'
checks:
  - name: The script runs
    run: sh /root/lab/m01/codes.sh >/dev/null 2>&1; test -s /root/lab/m01/codes.txt && echo ok
    expect: ok
  - name: codes.txt holds 0, 1 and 127
    run: cat /root/lab/m01/codes.txt
    match: '0\n1\n127'
solution: |
  #!/bin/sh
  mkdir -p /root/lab/m01
  : > /root/lab/m01/codes.txt

  docker run --rm alpine true
  echo $? >> /root/lab/m01/codes.txt

  docker run --rm alpine false
  echo $? >> /root/lab/m01/codes.txt

  docker run --rm alpine nope
  echo $? >> /root/lab/m01/codes.txt
```
