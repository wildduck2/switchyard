---
id: command-and-entrypoint-overrides
title: Override the command and entrypoint
summary: Every image ships with a default command. Learn where it lives, how Docker turns ENTRYPOINT and CMD into the process it starts, how to replace either one at run time, and how to read the exit code when something goes wrong.
minutes: 15
objectives:
  - Read an image's default `Entrypoint` and `Cmd` with `docker image inspect`
  - Replace the default command by adding arguments after the image name
  - Replace or remove the entrypoint with `--entrypoint`, and know that it clears `CMD`
  - Tell exit codes 125, 126 and 127 apart from the exit code of your own process
sources:
  - title: "Running containers: default command and options"
    url: https://docs.docker.com/engine/containers/run/#default-command-and-options
  - title: "Running containers: default entrypoint"
    url: https://docs.docker.com/engine/containers/run/#default-entrypoint
  - title: "Running containers: exit status"
    url: https://docs.docker.com/engine/containers/run/#exit-status
  - title: Overriding container defaults
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/overriding-container-defaults/
resources:
  - title: "Understand how CMD and ENTRYPOINT interact"
    url: https://docs.docker.com/reference/dockerfile/#understand-how-cmd-and-entrypoint-interact
    kind: reference
    note: "The full table of shell form and exec form combinations. [[writing-dockerfiles]] writes these instructions yourself."
  - title: "execve(2)"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
    kind: reference
    note: "The system call that finally starts your container's process with the argument list Docker assembled."
  - title: "Exit Status (Bash manual)"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
    kind: reference
    note: "Where the 126 and 127 conventions come from, and why a signal shows up as 128 plus its number."
  - title: "Why Your Dockerized Application Isn't Receiving Signals"
    url: https://hynek.me/articles/docker-signals/
    kind: article
    note: "Entrypoint scripts that forget exec keep your app from ever seeing SIGTERM. This article shows the fix."
---

## Every image has a default command

When you ran `docker run nginx:alpine` in [[containers-from-zero]], you never told it to start nginx. The image did. Whoever built it stored two defaults in the image's configuration:

- **`Entrypoint`**: the program that always runs.
- **`Cmd`**: the default arguments, or the whole command when there is no entrypoint.

Read them with `docker image inspect`:

```sh
docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' nginx:alpine
docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' alpine
```

```console
$ docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' nginx:alpine
["/docker-entrypoint.sh"] ["nginx","-g","daemon off;"]
$ docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' alpine
null ["/bin/sh"]
```

Docker joins the two into one argument list and starts it as the container's main process, PID 1. For nginx that is `/docker-entrypoint.sh nginx -g 'daemon off;'`: a small setup script that runs first and then hands over to nginx. Alpine has no entrypoint, so its command is simply `/bin/sh`.

```diagram entrypoint-and-cmd
What you type decides which part of the argument list you replace.
```

## Replace the command

Anything you write **after the image name** replaces `Cmd`. The entrypoint stays.

```sh
docker run --rm alpine cat /etc/alpine-release
docker run --rm nginx:alpine nginx -v
```

In the second command, `/docker-entrypoint.sh` still runs, but with `nginx -v` as its arguments. Most entrypoint scripts end with `exec "$@"`, which replaces the script with whatever arguments it was given. That is why `docker run -it --rm nginx:alpine sh` drops you into a shell instead of starting the web server.

```tip Options go before the image
The rule from [[containers-from-zero]] still holds: `docker run [OPTIONS] IMAGE [COMMAND] [ARG...]`. Everything after the image name belongs to the container. `docker run alpine --rm echo hi` tries to run a program called `--rm` inside the container.
```

```quiz
id: args-replace
question: "`nginx:alpine` has `Entrypoint` `[\"/docker-entrypoint.sh\"]` and `Cmd` `[\"nginx\",\"-g\",\"daemon off;\"]`. What does `docker run nginx:alpine nginx -T` start?"
options:
  - "`nginx -T`, skipping the entrypoint"
  - text: "`/docker-entrypoint.sh nginx -T`"
    correct: true
  - "`/docker-entrypoint.sh nginx -g 'daemon off;' nginx -T`"
  - "`nginx -g 'daemon off;' -T`"
explain: Arguments after the image name replace `Cmd` completely and are passed to the entrypoint.
```

## Replace the entrypoint

To run a different program altogether, use `--entrypoint`. It takes **one executable**, and the arguments still go after the image name:

```sh
docker run --rm --entrypoint redis-cli redis:alpine --version
```

```console
$ docker run --rm --entrypoint redis-cli redis:alpine --version
redis-cli 8.2.1
```

Two details trip people up:

- **`--entrypoint` clears the image's `Cmd`.** `docker run --entrypoint ls nginx:alpine` runs a bare `ls`, not `ls nginx -g 'daemon off;'`. Only the arguments you type follow the new entrypoint.
- **It is one program name, not a command line.** `--entrypoint "sh -c"` looks for an executable literally called `sh -c` and fails with exit code 127. Write `--entrypoint sh nginx:alpine -c 'echo hi'` instead.

An empty entrypoint removes it completely, so your arguments become the whole command:

```console
$ docker run --rm --entrypoint "" nginx:alpine id
uid=0(root) gid=0(root) groups=0(root),...
$ docker run --rm --entrypoint "" nginx:alpine
docker: Error response from daemon: no command specified
```

With neither an entrypoint nor a command left, there is nothing to start.

```quiz
id: ep-clears-cmd
question: What does `docker run --entrypoint cat nginx:alpine` run?
options:
  - "`cat nginx -g 'daemon off;'`"
  - text: "`cat` with no arguments"
    correct: true
  - "`/docker-entrypoint.sh cat`"
  - Nothing, it is an error
explain: Passing `--entrypoint` clears the image's default `Cmd`, so only arguments after the image name are added. `cat` with no arguments reads standard input, gets nothing, and exits.
```

```quiz
id: ep-one-word
question: Which command runs `echo hi` through a shell in `nginx:alpine`, without the image's entrypoint script?
options:
  - "`docker run --rm --entrypoint \"sh -c\" nginx:alpine 'echo hi'`"
  - text: "`docker run --rm --entrypoint sh nginx:alpine -c 'echo hi'`"
    correct: true
  - "`docker run --rm nginx:alpine --entrypoint sh -c 'echo hi'`"
  - "`docker run --rm --entrypoint=sh -c 'echo hi' nginx:alpine`"
explain: "`--entrypoint` names a single executable. Its arguments, `-c 'echo hi'`, go after the image name."
```

You can confirm what a container was actually started with, because `docker inspect` on a **container** shows the final values:

```console
$ docker run --name ep-demo --entrypoint ls nginx:alpine /docker-entrypoint.d
$ docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' ep-demo
["ls"] ["/docker-entrypoint.d"]
```

## Reading exit codes

`docker run` in the foreground exits with a code you can read from `$?`. Most of the time it is simply the exit code of your container's main process. Three values are special, because they mean your process never ran:

| Code | Meaning | Example |
| --- | --- | --- |
| **125** | Docker itself failed: a bad flag, a name conflict, a daemon error | `docker run --foo busybox` |
| **126** | The command exists but cannot be run | `docker run busybox /etc` (a directory) |
| **127** | The command was not found in the container | `docker run busybox sleepp 1` (a typo) |
| anything else | Your process's own exit code | `docker run busybox sh -c 'exit 3'` gives 3 |

```console
$ docker run busybox sleepp 1; echo $?
docker: Error response from daemon: failed to create task for container: ... exec: "sleepp": executable file not found in $PATH
127
$ docker run busybox sh -c 'exit 3'; echo $?
3
```

With 126 and 127 the container was created but never started, so it stays behind in the `Created` state with the code recorded. `docker inspect -f '{{.State.ExitCode}}' NAME` reads it back later, even for detached containers.

You met two more in [[containers-from-zero]]: **137** is 128 + 9, a process killed by SIGKILL (for example after `docker stop` timed out, or the out-of-memory killer, in Lesson 5), and **143** is 128 + 15, a process that ended on SIGTERM.

```quiz
id: code-127
question: "`docker run -d --name api myapp:1.0 server.py` fails and `docker ps -a` shows `api` as `Created`. Its exit code is 127. What is the most likely cause?"
options:
  - The daemon is not running
  - text: "`server.py` is not an executable on the container's `PATH`"
    correct: true
  - The container ran out of memory
  - Port 80 is already in use
explain: 127 means the command could not be found. Here the arguments replaced the image's command, so Docker tried to execute `server.py` directly. It probably needed `python server.py`, or a path such as `./server.py`.
```

```command
id: shell-instead
question: Start an interactive shell in `nginx:alpine` instead of the web server, and remove the container when you exit. Keep the image's entrypoint.
accept:
  - docker run -it --rm nginx:alpine sh
  - docker run --rm -it nginx:alpine sh
  - docker run -ti --rm nginx:alpine sh
  - docker run --rm -ti nginx:alpine sh
  - docker container run -it --rm nginx:alpine sh
pattern: '^docker (container )?run(?=.* (-it|-ti|-i -t|-t -i)( |$))(?=.* --rm( |$))( --rm| -it| -ti| -i| -t)+ nginx:alpine (sh|/bin/sh)$'
explain: The entrypoint script runs `exec "$@"`, so it replaces itself with `sh`.
```

```mistakes
- **Putting arguments into `--entrypoint`.** It takes one executable. Arguments go after the image name.
- **Forgetting that `--entrypoint` drops the image's `Cmd`.** Add the arguments you still need yourself.
- **Reading 127 as a crash.** Nothing ran. Check the spelling, the `PATH`, and whether you meant to replace the command at all.
- **Losing the setup an entrypoint script does.** Replacing `Cmd` keeps the script; replacing the entrypoint skips it. Prefer the first when you only want different arguments.
```

## Practice

```task
id: ep-override
title: Borrow a tool from an image
goal: The `redis:alpine` image also contains `redis-cli`. Run a container named `ep-override` from `redis:alpine` whose entrypoint is `redis-cli`, with `--version` as its only argument. Leave the container in place when it exits.
hints:
  - "`--entrypoint` takes the program name. Arguments go after the image."
  - Do not use `--rm`, so the container is still there to inspect.
checks:
  - name: The container ran redis-cli with --version
    run: docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' ep-override
    expect: '["redis-cli"] ["--version"]'
  - name: It printed the redis-cli version
    run: docker logs ep-override 2>&1 | head -1
    match: 'redis-cli \d+\.\d+\.\d+.*'
solution: docker run --name ep-override --entrypoint redis-cli redis:alpine --version
```

```task
id: exit-lab
title: Make each exit code happen
goal: |
  Create three containers from `busybox`, without `--rm`, so that each one records a different exit code:

  1. `code-3` exits with **3**, from its own shell command.
  2. `code-126` tries to run `/etc`, which is a directory.
  3. `code-127` tries to run a command that does not exist.

  Then look at them with `docker ps -a` and notice which ones never started.
hints:
  - "`sh -c 'exit 3'` makes a shell exit with code 3."
  - The failing runs print an error and leave the container in the `Created` state. That is what you want here.
checks:
  - name: code-3 exited with 3
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' code-3
    expect: exited 3
  - name: code-126 could not invoke its command
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' code-126
    expect: created 126
  - name: code-127 could not find its command
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' code-127
    expect: created 127
solution: |
  docker run --name code-3 busybox sh -c 'exit 3'
  docker run --name code-126 busybox /etc
  docker run --name code-127 busybox nosuchcommand
  docker ps -a --filter name=code-
```

```exercise
id: peek-script
title: A script that shows an image's defaults
prompt: |
  Write a shell script that takes an image name as its first argument and prints **one line** in this exact format:

  `ENTRYPOINT=<json> CMD=<json>`

  For example, `sh /root/lab/m02/peek.sh alpine` must print `ENTRYPOINT=null CMD=["/bin/sh"]`. The image is already pulled, so inspect it locally.
file: /root/lab/m02/peek.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: peek.sh IMAGE
  image="$1"
lint:
  - name: Uses docker image inspect
    match: 'docker (image )?inspect'
  - name: Reads the first argument
    match: '\$(1|\{1\})'
before: docker pull -q nginx:alpine >/dev/null 2>&1; docker pull -q alpine >/dev/null 2>&1; true
checks:
  - name: "alpine: ENTRYPOINT=null CMD=[\"/bin/sh\"]"
    run: sh /root/lab/m02/peek.sh alpine
    expect: 'ENTRYPOINT=null CMD=["/bin/sh"]'
  - name: "nginx:alpine shows its entrypoint script and nginx command"
    run: sh /root/lab/m02/peek.sh nginx:alpine
    expect: 'ENTRYPOINT=["/docker-entrypoint.sh"] CMD=["nginx","-g","daemon off;"]'
solution: |
  #!/bin/sh
  # usage: peek.sh IMAGE
  image="$1"
  docker image inspect -f 'ENTRYPOINT={{json .Config.Entrypoint}} CMD={{json .Config.Cmd}}' "$image"
```
