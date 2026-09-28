---
id: troubleshooting
title: Troubleshooting failing containers
summary: A container that will not start, exits at once, or restarts forever is the most common Docker problem there is. Learn a repeatable routine, from `docker ps -a` and the exit code, through `.State` and the logs, to getting a shell in an image whose command keeps failing, and the handful of causes behind most failures.
minutes: 16
objectives:
  - Follow a fixed routine from symptom to cause
  - Read exit codes 0, 1, 125, 126, 127, 137 and 143, and `.State.OOMKilled` and `.State.Error`
  - Recognize restart loops and containers stuck in Created
  - Get a shell in an image whose normal command fails, by overriding the entrypoint
sources:
  - title: "Running containers: exit status"
    url: https://docs.docker.com/engine/containers/run/#exit-status
  - title: docker container logs
    url: https://docs.docker.com/reference/cli/docker/container/logs/
  - title: Troubleshoot the Docker daemon
    url: https://docs.docker.com/engine/daemon/troubleshoot/
resources:
  - title: "Read the daemon logs"
    url: https://docs.docker.com/engine/daemon/logs/
    kind: docs
    note: "When the problem is Docker itself: where dockerd logs on each platform."
  - title: "docker container wait"
    url: https://docs.docker.com/reference/cli/docker/container/wait/
    kind: reference
    note: "Block until a container stops and print its exit code, handy in scripts."
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "Why 137 is 128 + 9 (SIGKILL) and 143 is 128 + 15 (SIGTERM)."
  - title: "Postgres image documentation"
    url: https://github.com/docker-library/docs/tree/master/postgres
    kind: docs
    note: "The environment variables this lesson's failing database needs, straight from the image's docs."
---

## A routine that works

1. **`docker ps -a`**: is it Up, Restarting, Exited, or Created? With which exit code?
2. **`docker logs NAME`**: the application usually says what is wrong. It works on exited containers.
3. **`docker inspect -f '{{json .State}}' NAME`**: exit code, `OOMKilled`, `Error`, restart count, health.
4. **Reproduce interactively**: run the image with a shell instead of its command and try the command by hand.
5. **Fix the cause** (configuration, image, command), then recreate the container. Never patch a running container and call it fixed.

## Exit codes

```diagram exit-triage
```

- **125**: Docker itself failed before the container ran: an unknown flag, a name already in use, a missing image. The error is printed by `docker run`.
- **126 / 127**: the command is not executable, or not found. These leave a container in the **Created** state, which still holds its name, so the next `docker run --name` fails with a name conflict until you remove it.
- **1, 2, ...**: the application ran and failed. The answer is in the logs.
- **137**: SIGKILL. Check `.State.OOMKilled`: if true, the memory limit was hit. Otherwise someone ran `docker kill`, or `docker stop` ran out of patience.
- **143**: SIGTERM, a normal `docker stop` of an app that exits on it.

```console
$ docker inspect -f 'status={{.State.Status}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}} error={{.State.Error}}' job
status=exited exit=137 oom=true error=
```

## Restart loops

A container with a restart policy that keeps failing shows `Restarting (1) 3 seconds ago` in `docker ps`, and Docker waits longer between attempts each time. Logs accumulate across restarts, so `docker logs -n 30` shows the last attempts, and `{{.RestartCount}}` counts them. To break the loop while you investigate: `docker update --restart no NAME`, or remove it.

```quiz
id: created-state
question: "`docker run --name api myimage` failed with exit code 127. You fix the command and rerun it with the same name. What happens?"
options:
  - It starts normally
  - text: It fails with a name conflict, because the failed run left a container named api in the Created state
    correct: true
  - Docker renames the old one
  - The old one restarts
explain: Remove it with `docker rm api`, or use `--rm` while experimenting.
```

## A shell in a failing image

When the image's command fails immediately, `docker exec` has nothing to attach to. Start a new container from the same image with the entrypoint replaced:

```sh
docker run --rm -it --entrypoint sh myimage
```

Inside, look at the files, the environment and the configuration, and run the real command by hand to watch it fail. For an image without a shell, use a debug sidecar from the previous lesson, or `docker cp` the files out.

## The usual suspects

| Symptom | Common cause |
| --- | --- |
| Exits at once with code 0 | the command finished: a server started in the background, or a shell with no command |
| Exits with 1 and "permission denied" | a non-root user cannot write a mounted folder |
| Database exits at once on first start | a required variable is missing, such as `POSTGRES_PASSWORD` |
| "address already in use" | the host port is taken, by another container or a host service |
| Works on your machine, not on the server | an image built for another CPU architecture, or a missing bind-mount path |

```console
$ docker run -d --name broken -e POSTGRES_USER=app postgres:16-alpine
$ docker logs broken
Error: Database is uninitialized and superuser password is not specified.
       You must specify POSTGRES_PASSWORD to a non-empty value for the
       superuser. For example, "-e POSTGRES_PASSWORD=password" on "docker run".
```

```quiz
id: exit-zero
question: A container runs `nginx` (without `-g 'daemon off;'`) and exits immediately with code 0. Why?
options:
  - nginx crashed
  - text: nginx went into the background, so the main process finished and the container stopped
    correct: true
  - The port was taken
  - The image is broken
explain: A container lives as long as its main process. Servers must stay in the foreground.
```

```command
id: entrypoint-shell-cmd
question: Get an interactive shell, removed on exit, in a new container from `myapp:1.4`, bypassing its entrypoint with `sh`.
accept:
  - docker run --rm -it --entrypoint sh myapp:1.4
  - docker run -it --rm --entrypoint sh myapp:1.4
  - docker run --rm -it --entrypoint=sh myapp:1.4
  - docker run --rm -ti --entrypoint sh myapp:1.4
pattern: '^docker (container )?run ((--rm (-it|-ti)|(-it|-ti) --rm) --entrypoint[ =]sh) myapp:1\.4$'
```

```mistakes
- **Guessing before reading `docker logs`.**
- **Reading 137 as "out of memory"** without checking `OOMKilled`.
- **Forgetting the Created leftovers** of failed runs, then fighting name conflicts.
- **Fixing inside a running container.** Fix the image or the configuration and recreate.
```

## Practice

```task
id: broken
title: Fix a database that will not start
goal: |
  The button below starts `broken`, a PostgreSQL container that exits at once. Read its logs, remove it, and start `broken` again, correctly this time, with `POSTGRES_USER=app` and a password of your choice, so that it stays up.
setup: |
  docker rm -f broken >/dev/null 2>&1
  docker run -d --name broken -e POSTGRES_USER=app postgres:16-alpine >/dev/null
  sleep 2
checks:
  - name: broken is running and accepts connections for app
    run: docker inspect -f '{{.State.Status}}' broken; docker exec broken pg_isready -h 127.0.0.1 -U app
    match: 'running\n.*accepting connections'
    within: 20
solution: |
  docker logs broken
  docker rm broken
  docker run -d --name broken -e POSTGRES_USER=app -e POSTGRES_PASSWORD=example postgres:16-alpine
  sleep 5
```

```task
id: oom-suspect
title: Which one ran out of memory?
goal: |
  The button below runs three containers that all end with exit code 137: `job-a`, `job-b` and `job-c`. Only one of them was killed for running out of memory. Write its name into `/root/lab/m09/oom.txt`.
hints:
  - "`docker inspect -f '{{.Name}} {{.State.ExitCode}} {{.State.OOMKilled}}' job-a job-b job-c`"
setup: |
  mkdir -p /root/lab/m09
  docker rm -f job-a job-b job-c >/dev/null 2>&1
  docker run -d --name job-a alpine:3.22 sleep 1d >/dev/null; docker kill job-a >/dev/null
  docker run --name job-b -m 32m --memory-swap 32m alpine:3.22 tail /dev/zero >/dev/null 2>&1
  docker run -d --name job-c alpine:3.22 sleep 1d >/dev/null; docker stop -t 1 job-c >/dev/null
  true
checks:
  - name: oom.txt names the container the OOM killer stopped
    run: cat /root/lab/m09/oom.txt
    expect: job-b
solution: |
  docker inspect -f '{{.Name}} {{.State.ExitCode}} {{.State.OOMKilled}}' job-a job-b job-c
  echo job-b > /root/lab/m09/oom.txt
```

```exercise
id: triage
title: A triage script
prompt: |
  Write `triage.sh NAME`, printing one line that classifies a stopped container by its exit code and state:

  - `NAME ok` for exit code 0
  - `NAME oom` when `OOMKilled` is true
  - `NAME killed` for 137 without OOM
  - `NAME not-found` for 127
  - `NAME app-error CODE` for any other code

  The checker prepares one container of each kind.
file: /root/lab/m09/triage.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: triage.sh NAME
before: |
  docker rm -f t-ok t-oom t-killed t-missing t-app >/dev/null 2>&1
  docker run --name t-ok alpine:3.22 true
  docker run --name t-oom -m 32m --memory-swap 32m alpine:3.22 tail /dev/zero >/dev/null 2>&1
  docker run -d --name t-killed alpine:3.22 sleep 1d >/dev/null; docker kill t-killed >/dev/null
  docker run --name t-missing alpine:3.22 nosuchcommand >/dev/null 2>&1
  docker run --name t-app alpine:3.22 sh -c 'exit 3'
  true
checks:
  - name: Every container is classified
    run: for n in t-ok t-oom t-killed t-missing t-app; do sh /root/lab/m09/triage.sh $n; done
    expect: |-
      t-ok ok
      t-oom oom
      t-killed killed
      t-missing not-found
      t-app app-error 3
solution: |
  #!/bin/sh
  # usage: triage.sh NAME
  set -- "$1" $(docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' "$1")
  name=$1 code=$2 oom=$3
  if [ "$oom" = true ]; then echo "$name oom"
  elif [ "$code" = 0 ]; then echo "$name ok"
  elif [ "$code" = 137 ]; then echo "$name killed"
  elif [ "$code" = 127 ]; then echo "$name not-found"
  else echo "$name app-error $code"
  fi
```
