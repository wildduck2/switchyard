---
id: first-docker-run
title: Your first docker run
summary: "One command, six steps, each one watched on a real engine: the pull, the create, the writable layer, the network, the start and the stop, seen in docker events. Then create and start, a container started three times, and every exit code docker run returns, with what each failure leaves behind."
minutes: 28
objectives:
  - Explain the pull, create and start steps behind `docker run`
  - Read the shape of the command and put options in the right place
  - Create a container first and start it later
  - Tell Docker's own errors (125, 126, 127) apart from your command's exit code, and know which leave a container behind
  - Follow the steps of docker run in docker events, and show that each container has its own writable layer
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

```console runnable
$ docker run --help | head -4
Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Create and run a new container from an image
```

`docker run --help` starts with the command's shape and one sentence on what it does:

- **`[OPTIONS]`**: flags for Docker, such as `--name` or `-d`. They go **before** the image.
- **`IMAGE`**: the only part you must give: which image to create the container from.
- **`[COMMAND] [ARG...]`**: everything after the image is the command to run inside the container, and its arguments. Without it, the image's default command runs.

The reference writes the image as `IMAGE[:TAG|@DIGEST]` (from the docs, *Running containers*): a name, with an optional tag or digest ([[images-and-registries]] covers both). Keep the order in your head; it explains a whole family of confusing errors further down.

## What docker run does

"When you run this command, the following happens (assuming you are using the default registry configuration)" (from the docs, *Docker overview*):

```diagram docker-run-steps
```

1. "If you don't have the `ubuntu` image locally, Docker pulls it from your configured registry, as though you had run `docker pull ubuntu` manually."
2. "Docker creates a new container, as though you had run a `docker container create` command manually."
3. "Docker allocates a read-write filesystem to the container, as its final layer. This allows a running container to create or modify files and directories in its local filesystem."
4. "Docker creates a network interface to connect the container to the default network, since you didn't specify any networking options. This includes assigning an IP address to the container."
5. "Docker starts the container and executes" the command.
6. When the command ends, "the container stops but isn't removed. You can start it again or remove it."

The rest of this lesson watches each step happen.

## Hello, world

The `hello-world` image holds one small program that prints a message and exits.

```console runnable
$ docker run hello-world
Unable to find image 'hello-world:latest' locally
latest: Pulling from library/hello-world
58dee6a49ef1: Pulling fs layer
58dee6a49ef1: Download complete
58dee6a49ef1: Pull complete
c3bdf82c34d1: Download complete
Digest: sha256:5e23090353324d887c48ad5e5c56d294eab81588df9605b07d1afe895f9cc8f8
Status: Downloaded newer image for hello-world:latest

Hello from Docker!
This message shows that your installation appears to be working correctly.

To generate this message, Docker took the following steps:
 1. The Docker client contacted the Docker daemon.
 2. The Docker daemon pulled the "hello-world" image from the Docker Hub.
    (arm64v8)
 3. The Docker daemon created a new container from that image which runs the
    executable that produces the output you are currently reading.
 4. The Docker daemon streamed that output to the Docker client, which sent it
    to your terminal.

To try something more ambitious, you can run an Ubuntu container with:
 $ docker run -it ubuntu bash

Share images, automate workflows, and more with a free Docker ID:
 https://hub.docker.com/

For more examples and ideas, visit:
 https://docs.docker.com/get-started/
```

Read it top to bottom:

- **`Unable to find image 'hello-world:latest' locally`**: step 1. You wrote `hello-world`; Docker added the default tag `latest` and looked in its local image store first.
- **`latest: Pulling from library/hello-world`**: it isn't there, so Docker pulls it. `library/` is the namespace of Docker Official Images on Docker Hub.
- **`58dee6a49ef1: Pulling fs layer`** … **`Pull complete`**: progress lines, one per piece of the image (layers, and other pieces of content), each named by the start of its digest.
- **`Digest: sha256:5e2309…`**: the exact image that was pulled. **`Status: Downloaded newer image for hello-world:latest`**: the pull is done.
- **`Hello from Docker!`** onward: the program in the container, writing to your terminal. It lists, itself, the steps Docker took. `(arm64v8)` is printed by the arm64 build of the program: Docker pulled the variant made for this machine (*Pull policies and platforms* in [[images-and-registries]]).

Run it again:

```console runnable
$ docker run hello-world | head -3

Hello from Docker!
This message shows that your installation appears to be working correctly.
```

`head -3` keeps the first three lines: a blank line, then the message. No `Unable to find image`, no pull: the image is local now.

### What is left behind

```console runnable
$ docker ps -a
CONTAINER ID   IMAGE         COMMAND    CREATED                  STATUS                              PORTS     NAMES
2d69100670b2   hello-world   "/hello"   Less than a second ago   Exited (0) Less than a second ago             pedantic_fermi
c996a9c804a5   hello-world   "/hello"   Less than a second ago   Exited (0) Less than a second ago             practical_leavitt
```

`docker ps` lists running containers, and `-a` adds stopped ones. Two runs left two containers:

- **`CONTAINER ID`**: the first 12 characters of the container's ID.
- **`IMAGE`**: the image it was created from.
- **`COMMAND`**: what it runs, `"/hello"`, the image's default command.
- **`CREATED`**: when it was created.
- **`STATUS`**: `Exited (0)` and when it exited. `0` is the program's exit code: success. A container that ends is not a crash; `hello-world` is done.
- **`PORTS`**: published ports, none here (lesson 7, *Publishing a port*).
- **`NAMES`**: `pedantic_fermi` and `practical_leavitt`. You didn't choose names, so Docker made them up (lesson 5, *Names, interactive shells, and --rm*).

```console runnable
$ docker inspect -f 'name={{.Name}} path={{.Path}} args={{.Args}} status={{.State.Status}} exit={{.State.ExitCode}} image={{.Config.Image}}' $(docker ps -aq | tail -1)
name=/practical_leavitt path=/hello args=[] status=exited exit=0 image=hello-world
```

`docker inspect` prints everything Docker knows about a container, and `-f` picks fields with a Go template. `docker ps -aq | tail -1` is the oldest container's ID (`-q` prints only IDs, newest first). Its `Path` is `/hello` with no `Args`, its status `exited`, its exit code `0`, its image `hello-world`. The name is stored with a leading `/`.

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

## Watching the steps

`docker events` reports what the daemon does, as it does it (*The events stream* in [[debugging]] covers it in depth). `--since` and `--until` ask for a past window:

```console runnable
$ T=$(date +%s); docker run --name steps alpine:3.21 echo hi; docker events --since $T --until $(($(date +%s) + 1)) --format '{{.Type}} {{.Action}} {{.Actor.Attributes.name}}'
Unable to find image 'alpine:3.21' locally
3.21: Pulling from library/alpine
248d4d6535e8: Pulling fs layer
f10df2c2a973: Download complete
d3447e7e9a4a: Download complete
248d4d6535e8: Download complete
248d4d6535e8: Pull complete
Digest: sha256:ce64758a109eb420d874a118f87920e625e12d3634e03b4a5573fd9f6e5d3507
Status: Downloaded newer image for alpine:3.21
hi
image pull alpine
container create steps
container attach steps
network connect bridge
container start steps
network disconnect bridge
container die steps
```

The client's own output first: `alpine:3.21` isn't local, so it is pulled, and the container prints `hi`. Then the events, in order:

- **`image pull alpine`**: step 1.
- **`container create steps`**: step 2. The writable layer (step 3) is part of creating the container.
- **`container attach steps`**: the client connects to the container's output **before** starting it, so it doesn't miss the first line.
- **`network connect bridge`**: step 4, the container joins the default network, `bridge`.
- **`container start steps`**: step 5.
- **`network disconnect bridge`** and **`container die steps`**: `echo` finished, the network is released, and the container is stopped. There is no `destroy`: step 6, it isn't removed.

```console runnable
$ docker ps -a --filter name=steps --format '{{.Names}} {{.Status}}'
steps Exited (0) Less than a second ago
```

### Step 3: a writable layer of its own

```console runnable
$ docker run --name writer alpine sh -c 'echo hello > /hello.txt'; docker diff writer; docker run --rm alpine cat /hello.txt; echo "exit $?"
A /hello.txt
cat: can't open '/hello.txt': No such file or directory
exit 1
```

The `writer` container writes `/hello.txt`. `docker diff` lists the changes in a container's writable layer, and `A` means added. A new container from the same image can't find the file: `cat` fails, exit 1. Every container gets its own writable layer on top of the same read-only image (lesson 3, *Images, containers, and registries*).

### Step 4: a network interface

```console runnable
$ docker run --rm alpine sh -c 'ip -4 -o addr show eth0; ip route'
11: eth0    inet 172.17.0.2/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
default via 172.17.0.1 dev eth0
172.17.0.0/16 dev eth0 scope link  src 172.17.0.2
```

`ip -4 -o addr` shows the container's `eth0` with the address `172.17.0.2/16`; `-o` prints one line per address, and the `\` marks where a line was joined. The default route goes through `172.17.0.1`, the bridge on the host: "By default, containers can connect to external networks using the host machine's network connection" (from the docs). `--rm` removed these two containers when they exited (lesson 5).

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
id: attach-before-start
question: In `docker events`, why does `container attach` come before `container start` for a plain `docker run`?
options:
  - text: The client connects to the container's output before the command starts, so no output is lost
    correct: true
  - Docker attaches a volume first
  - The container restarts once
  - "`attach` is the pull of the image"
explain: Without `-d`, `docker run` streams the container's output. Attaching first means even the first line reaches your terminal.
```

## Choosing the command

Anything after the image name replaces the image's default command:

```console runnable
$ docker run alpine echo "hello from alpine"
hello from alpine
```

With nothing after the image, the image's default runs:

```console runnable
$ docker image inspect -f '{{.Config.Cmd}}' alpine; docker run alpine; echo "exit $?"; docker ps -a -l --format '{{.Command}} {{.Status}}'
[/bin/sh]
exit 0
"/bin/sh" Exited (0) Less than a second ago
```

`docker image inspect -f '{{.Config.Cmd}}' alpine` shows the default: `[/bin/sh]`. `docker run alpine` runs a shell, which reads commands from its input. Without `-i` the container has no input, so the shell reads end-of-file at once and exits with code 0. It ran, and ended. `-l` (`--latest`) shows the most recently created container: `"/bin/sh"`, `Exited (0)`. Lesson 5 keeps that shell open with `-it`.

### An option after the image

```console runnable
$ docker run alpine --name box; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "--name": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

`--name box` came after `alpine`, so it isn't an option: it is the **command**. The container was created, then the runtime tried to execute a program called `--name`: `exec: "--name": executable file not found in $PATH`, exit code 127. Put it before the image: `docker run --name box alpine`.

```quiz
id: option-after-image
question: "What does `docker run alpine -d sleep 60` do?"
options:
  - Runs `sleep 60` in the background
  - text: Tries to run a program called `-d` inside the container, and fails
    correct: true
  - Fails because `-d` is not a valid option
  - Runs `sleep 60` in the foreground and ignores `-d`
explain: Everything after the image is the command and its arguments. `-d` is only an option before the image.
```

## The same thing in two steps

"The `docker container create` (or shorthand: `docker create`) command creates a new container from the specified image, without starting it. When creating a container, the Docker daemon creates a writeable container layer over the specified image and prepares it for running the specified command. The container ID is then printed to `STDOUT`" (from the docs).

```console runnable
$ docker create --name two-step alpine echo "created then started"
30f5960918227e856f5e4acd1d3d44a587582345638d1f36c3dc69642cb216c4
```

The 64-hex-digit container ID. Nothing ran yet:

```console runnable
$ docker inspect -f '{{.State.Status}}' two-step; docker start -a two-step; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' two-step
created
created then started
exited 0
```

`created` is the state between create and start. `docker start` runs it; `-a` (`--attach`) streams its output to your terminal and waits for it to end, as `docker run` does. After, `exited 0`.

### Starting it again

```console runnable
$ docker start -a two-step; docker logs two-step
created then started
created then started
created then started
```

`docker start` runs the **same** container again, with its original command: one more `created then started`. `docker logs` prints everything the container has written over all its runs: twice. A container is not a single run; it is a thing that can run many times.

```console runnable
$ docker create --name counter alpine sh -c 'echo x >> /count; wc -l < /count' >/dev/null; docker start -a counter; docker start -a counter; docker start -a counter
1
2
3
```

`counter` appends a line to `/count` and counts the lines, and each start prints a bigger number: 1, 2, 3. The writable layer survives a stop and a start. It goes away only when the container is removed.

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

```quiz
id: start-keeps-files
question: "A container's command appends a line to `/runs`. You `docker start` it three times. How many lines does `/runs` hold?"
options:
  - "1"
  - text: "3"
    correct: true
  - "0"
  - It depends on the image
explain: Starting a container again keeps its writable layer. Only a new container (`docker run`) starts from a clean copy of the image.
```

## When it fails: exit codes

"The exit code from `docker run` gives information about why the container failed to run or why it exited" (from the docs, *Running containers*).

### 125: Docker itself failed

"Exit code `125` indicates that the error is with Docker daemon itself" (from the docs).

```console runnable
$ docker run --foo alpine; echo "exit $?"
unknown flag: --foo

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
exit 125
```

An unknown flag: the CLI refuses it before anything is sent, prints the usage and returns 125. (The docs' example shows an older message, `flag provided but not defined: --foo`.)

```console runnable
$ docker run --name counter alpine true; echo "exit $?"
docker: Error response from daemon: Conflict. The container name "/counter" is already in use by container "a4cce9125b2e9e336587cb0ae6c8b7e36af1f9ce4869648be13e7ab2827bcdf3". You have to remove (or rename) that container to be able to reuse that name.

Run 'docker run --help' for more information
exit 125
```

A name that is taken: `counter` exists. The daemon answers `Conflict. The container name "/counter" is already in use by container "a4cc…". You have to remove (or rename) that container to be able to reuse that name.`, 125.

```console runnable
$ docker run --pull never busybox:1.36 true; echo "exit $?"
docker: Error response from daemon: No such image: busybox:1.36

Run 'docker run --help' for more information
exit 125
```

`--pull never` and an image that isn't local: `No such image: busybox:1.36`, 125. `--pull` takes three values (from the docs):

| Value | What it does |
| --- | --- |
| `missing` (default) | Pull the image if it was not found in the image cache, or use the cached image otherwise. |
| `never` | Do not pull the image, even if it's missing, and produce an error if the image does not exist in the image cache. |
| `always` | Always perform a pull before creating the container. |

### 126: the command can't be invoked

"Exit code `126` indicates that the specified contained command can't be invoked" (from the docs).

```console runnable
$ docker run alpine /etc; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/etc": is a directory: permission denied

Run 'docker run --help' for more information
exit 126
```

`/etc` exists, but it is a directory: `exec: "/etc": is a directory: permission denied`, 126. The message comes from the chain under the daemon (`failed to create shim task: OCI runtime create failed: runc create failed`): runc tried to execute the command and the kernel refused. (The docs show an older message, `Container command '/etc' could not be invoked.`)

### 127: the command can't be found

"Exit code `127` indicates that the contained command can't be found" (from the docs).

```console runnable
$ docker run alpine sleepp 1; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sleepp": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

A typo: `sleepp` is not in any directory on the container's `PATH`, so `executable file not found in $PATH`, 127. The same as `--name box` earlier.

### Anything else: your command's own code

```console runnable
$ docker run alpine sh -c 'exit 3'; echo "exit $?"; docker run alpine false; echo "exit $?"
exit 3
exit 1
```

`sh -c 'exit 3'` exits with 3, and `docker run` returns 3. `false` exits with 1, and `docker run` returns 1. When the container ran, its exit code is yours.

### What each failure leaves

```console runnable
$ docker ps -a --format '{{.Names}}\t{{.Status}}'
amazing_maxwell	Exited (1) Less than a second ago
silly_blackburn	Exited (3) Less than a second ago
mystifying_khayyam	Created
quizzical_einstein	Created
counter	Exited (0) Less than a second ago
two-step	Exited (0) Less than a second ago
festive_engelbart	Created
boring_nash	Exited (0) 1 second ago
practical_villani	Exited (0) 1 second ago
writer	Exited (0) 1 second ago
steps	Exited (0) 2 seconds ago
pedantic_fermi	Exited (0) 6 seconds ago
practical_leavitt	Exited (0) 6 seconds ago
```

Read the list from the bottom:

- **`Exited (…)`**: the containers that ran: `hello-world` twice, `steps`, `writer`, the two plain `alpine` runs, `two-step`, `counter`, and the two with codes 3 and 1.
- **`Created`**: the three that failed with 126 or 127 (`--name box`, `/etc`, `sleepp`). The container was created, then could not start: it stays in `created`, and needs removing.
- **Missing**: the 125 failures (`--foo`, the name conflict, `--pull never`) created no container at all, and the two `--rm` containers removed themselves.

| Exit code | Meaning | Container left |
| --- | --- | --- |
| `125` | Docker failed: a bad flag, a name conflict, a missing image with `--pull never` | none |
| `126` | The command exists but cannot be run, for example a directory | one, `Created` |
| `127` | The command cannot be found | one, `Created` |
| anything else | The exit code of your own command | one, `Exited (code)` |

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

```quiz
id: created-after-127
question: "`docker run alpine nope` fails with exit code 127. What does `docker ps -a` show for it?"
options:
  - Nothing, no container was made
  - text: A container in the `Created` state
    correct: true
  - A running container
  - "`Exited (127)`"
explain: The container was created, and then the runtime could not find `nope`, so it never started. Only the 125 errors stop before a container exists.
```

```mistakes
- **Expecting `hello-world` to keep running.** It prints and exits by design. `Exited (0)` means it worked.
- **Putting options after the image name**, as in `docker run alpine --name box`. Docker treats `--name` as the command to run inside the container and fails with exit code 127.
- **Running `docker run` again to restart a container.** That creates a second container. Use `docker start` to run an existing one again.
- **Expecting a file written in one container to appear in another.** Each container has its own writable layer.
- **Leaving dozens of exited and created containers behind.** Check `docker ps -a` from time to time. Lesson 4 shows how to clean up.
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

```task
id: three-runs
title: One container, three runs
goal: |
  Create a container named `keeper` from `alpine` whose command is `sh -c 'date >> /runs; wc -l < /runs'`. Start it three times, attached, and watch the count grow.
hints:
  - "Quote the whole `sh -c` script so it reaches the container as one argument."
  - "`docker start -a keeper`, three times. `docker run` would make a new container each time."
checks:
  - name: /runs in keeper holds three lines
    run: docker cp keeper:/runs - 2>/dev/null | tar -xO 2>/dev/null | wc -l
    expect: "3"
  - name: keeper exited cleanly
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' keeper
    expect: exited 0
solution: |
  docker create --name keeper alpine sh -c 'date >> /runs; wc -l < /runs'
  docker start -a keeper
  docker start -a keeper
  docker start -a keeper
```

```task
id: fix-order
title: Put the option in its place
goal: |
  The command `docker run alpine --name placed echo placed` has its option in the wrong place, and fails with exit code 127.

  Run it the right way, so a container named `placed` prints `placed` and exits with code 0. Then remove the `Created` container the wrong command left behind, if you ran it.
hints:
  - "Options go between `run` and the image."
  - "`docker ps -a --filter status=created` lists containers that never started; `docker rm` removes them."
checks:
  - name: placed ran echo placed and exited 0
    run: docker inspect -f '{{.State.ExitCode}} {{join .Config.Cmd " "}}' placed
    expect: 0 echo placed
  - name: It printed placed
    run: docker logs placed
    expect: placed
  - name: No container is stuck in Created with --name as its command
    run: docker ps -a --filter status=created --format '{{.Command}}' | grep -c -- '--name'
    expect: "0"
solution: |
  docker run --name placed alpine echo placed
  docker ps -a --filter status=created
  docker rm $(docker ps -aq --filter status=created)
```

```exercise
id: exit-codes-script
title: Record three exit codes
prompt: |
  Write a short shell script that runs three containers and records the exit code of each `docker run` in `~/lab/m01/codes.txt`, one per line, in this order:

  1. `alpine` running `true`
  2. `alpine` running `false`
  3. `alpine` running a command that does not exist, `nope`

  Use `--rm` on each run (you will meet it properly in lesson 5; it removes the container when it exits). `$?` holds the exit code of the last command.
file: /home/learner/lab/m01/codes.sh
lang: shell
starter: |
  #!/bin/sh
  mkdir -p /home/learner/lab/m01
  : > /home/learner/lab/m01/codes.txt

  docker run --rm alpine true
  echo $? >> /home/learner/lab/m01/codes.txt

  # add the other two runs here
lint:
  - name: Runs alpine false
    match: 'alpine\s+false'
  - name: Runs the missing command nope
    match: 'alpine\s+nope'
checks:
  - name: The script runs
    run: sh /home/learner/lab/m01/codes.sh >/dev/null 2>&1; test -s /home/learner/lab/m01/codes.txt && echo ok
    expect: ok
  - name: codes.txt holds 0, 1 and 127
    run: cat /home/learner/lab/m01/codes.txt
    match: '0\n1\n127'
solution: |
  #!/bin/sh
  mkdir -p /home/learner/lab/m01
  : > /home/learner/lab/m01/codes.txt

  docker run --rm alpine true
  echo $? >> /home/learner/lab/m01/codes.txt

  docker run --rm alpine false
  echo $? >> /home/learner/lab/m01/codes.txt

  docker run --rm alpine nope
  echo $? >> /home/learner/lab/m01/codes.txt
```
