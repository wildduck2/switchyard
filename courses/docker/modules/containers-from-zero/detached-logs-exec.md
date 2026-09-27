---
id: detached-logs-exec
title: Background containers, logs, and exec
summary: Real services run in the background. Learn to start them detached, read what they print, and step inside a running container to look around.
minutes: 14
objectives:
  - Run containers in the background and know what keeps them alive
  - Read, follow and trim container logs
  - Run extra commands inside a running container with `docker exec`
sources:
  - title: Foreground and background
    url: https://docs.docker.com/engine/containers/run/#foreground-and-background
  - title: docker container logs
    url: https://docs.docker.com/reference/cli/docker/container/logs/
  - title: Logging
    url: https://docs.docker.com/engine/logging/
  - title: docker container exec
    url: https://docs.docker.com/reference/cli/docker/container/exec/
resources:
  - title: "The Twelve-Factor App: Logs"
    url: https://12factor.net/logs
    kind: article
    note: "Why apps should write logs to stdout as an event stream, which is exactly what docker logs reads."
  - title: "JSON File logging driver"
    url: https://docs.docker.com/engine/logging/drivers/json-file/
    kind: docs
    note: "The default driver behind docker logs, and the options that cap log size."
  - title: "Configure logging drivers"
    url: https://docs.docker.com/engine/logging/configure/
    kind: docs
    note: "Pick a driver per container or for the whole daemon, and choose blocking or non-blocking delivery."
  - title: "nsenter(1)"
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
    kind: reference
    note: "Enter another process's namespaces. docker exec does the same thing for you."
---

## Foreground and background

By default a container runs in the **foreground**: it is attached to your terminal and you see its output until it ends. `-d` (`--detach`) starts it in the **background** instead. Docker prints the new container's full ID and gives your prompt back:

```console
$ docker run -d --name web nginx:alpine
7a91c5e0b3d24f86a1c9e7b5d3f1a8c6e4b2d0f9a7c5e3b1d9f7a5c3e1b9d7f5
```

`-d` does not keep anything alive. A detached container still stops the moment its main process exits. `docker run -d alpine` exits at once, because `sh` with no input has nothing to do. The same goes for starting a service with something like `service nginx start` in a container: that command returns immediately, and the container stops with it. The server itself has to be the main process, running in the foreground inside the container.

```quiz
id: detached-echo
question: You run `docker run -d busybox echo hi`. What is true afterwards?
options:
  - text: The container keeps running because of `-d`
    why: "-d only detaches your terminal."
  - text: The container printed `hi` into its logs and exited
    correct: true
  - Nothing was printed anywhere
  - text: The container was removed
    why: Only `--rm` removes containers on exit.
explain: The container exits when `echo` finishes. Its output is kept, and `docker logs` shows `hi`.
```

## Logs

`docker logs NAME` prints what the container's main process wrote to **standard output and standard error**.

```diagram logs-and-exec
```

- A **logging driver** captures that output, `json-file` by default, and keeps it as long as the container exists. You can read the logs of a stopped container. They are deleted with it.
- `-f` (`--follow`) keeps streaming new lines. `Ctrl-c` ends the `docker logs` command, not the container.
- `-n N` (`--tail N`) shows only the last N lines.
- `-t` (`--timestamps`) adds a timestamp to each line.
- `--since` and `--until` take a timestamp or a relative time such as `10m`.

Start a container that prints a line every second and try them:

```sh
docker run -d --name ticker busybox sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done'
```

```console
$ docker logs -n 2 ticker
tick 7
tick 8
$ docker logs -t -n 2 ticker
2026-09-27T10:16:40.727360266Z tick 9
2026-09-27T10:16:41.728967066Z tick 10
$ docker logs -f ticker
tick 1
...
tick 12
^C
$ docker ps --filter name=ticker --format '{{.Names}}: {{.Status}}'
ticker: Up 14 seconds
```

```note Apps that log to files
If an app writes to log files instead of standard output, `docker logs` shows nothing useful. Official images take care of this; the nginx image, for example, links its log files to `/dev/stdout` and `/dev/stderr`.
```

```quiz
id: logs-streams
question: Which streams does `docker logs` show by default?
options:
  - Only standard output
  - text: Standard output and standard error of the container's main process
    correct: true
  - Every file under `/var/log` in the container
  - The Docker daemon's own log
explain: The logging driver captures the main process's stdout and stderr, and `docker logs` reads them back.
```

```command
id: follow-logs
question: Follow the log output of the container `api`, showing new lines as they arrive.
accept:
  - docker logs -f api
  - docker logs --follow api
  - docker container logs -f api
  - docker container logs --follow api
pattern: '^docker (container )?logs (-f|--follow) api$'
```

## Exec: a second process in a running container

`docker exec CONTAINER COMMAND` starts an additional process inside a **running** container:

```console
$ docker exec web nginx -v
nginx version: nginx/1.29.1
```

With `-it` you get an interactive shell, the everyday way to look around inside:

```console
$ docker exec -it web sh
/ # ls /usr/share/nginx/html
50x.html    index.html
/ # exit
```

Leaving that shell ends only the exec process. The container keeps running, because its main process is still nginx.

Details worth knowing:

- The command must be a program, not a string of shell syntax. `docker exec web sh -c "echo a && echo b"` works; `docker exec web "echo a && echo b"` does not.
- It runs with the container's working directory, user and environment. `-w`, `-u` and `-e` change them for that one process.
- It only works on a running container. On a stopped one you get `container … is not running`.
- `exec` starts a **new** process. `docker attach` connects your terminal to the **existing** main process.

```console
$ docker stop web
web
$ docker exec web ls
Error response from daemon: container 7a91c5e0b3d2... is not running
```

```quiz
id: exec-stopped
question: "`docker exec db psql` fails with `container … is not running`. What must you do first?"
options:
  - text: Use `docker run` instead of `exec`
    why: That would create a new, separate container.
  - text: Start the container
    correct: true
  - Add `-it`
  - Pull the image again
explain: "`exec` only works in a running container."
```

```quiz
id: exec-shell-syntax
question: Which command correctly runs two shell commands inside `web`?
options:
  - "`docker exec web \"cd /tmp && ls\"`"
  - text: "`docker exec web sh -c \"cd /tmp && ls\"`"
    correct: true
  - "`docker exec \"web cd /tmp && ls\"`"
  - "`docker exec -c web \"cd /tmp && ls\"`"
explain: The command has to be a program. A shell, `sh -c`, reads the chained string.
```

```mistakes
- **Running `docker run -d alpine` and wondering why `docker ps` is empty.** The default command finished at once. `docker ps -a` shows it exited.
- **Passing an image to `exec`**, as in `docker exec nginx:alpine sh`. `exec` needs a container name or ID.
- **Forgetting `-it` when opening a shell with `exec`.** No prompt, and it exits immediately.
- **Pressing `Ctrl-c` in `docker logs -f` and thinking the container stopped.** Only the log stream stopped.
- **Looking for the logs of a `--rm` container after it exited.** They were removed with it.
```

## Practice

```task
id: ticker
title: A background container with logs
goal: |
  Run a container named `ticker` from `busybox` in the background, printing `tick 1`, `tick 2`, and so on, one line per second:

  `sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done'`

  Then read its last line with `docker logs`.
hints:
  - "The command goes after the image name, and `-d --name ticker` before it."
checks:
  - name: ticker is running
    run: docker inspect -f '{{.State.Running}}' ticker
    expect: "true"
  - name: Its latest log line is a tick
    run: docker logs -n 1 ticker
    match: 'tick \d+'
solution: |
  docker run -d --name ticker busybox sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done'
  docker logs -n 1 ticker
```

```task
id: exec-inside
title: Work inside a running container
goal: Use `docker exec` to write the word `inside` into the file `/tmp/exec.txt` inside `ticker`, without stopping it.
hints:
  - Redirection is shell syntax, so run a shell with `sh -c '…'`.
checks:
  - name: /tmp/exec.txt in ticker holds the word inside
    run: docker exec ticker cat /tmp/exec.txt
    expect: inside
  - name: ticker is still running
    run: docker inspect -f '{{.State.Running}}' ticker
    expect: "true"
solution: docker exec ticker sh -c 'echo inside > /tmp/exec.txt'
```
