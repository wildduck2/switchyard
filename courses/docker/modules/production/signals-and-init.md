---
id: signals-and-init
title: PID 1, init, and graceful shutdown
summary: "`docker stop` asks politely first: it sends a signal, waits ten seconds, then kills. Whether your application gets the message depends on which process is PID 1 and whether it handles signals. Learn why so many containers take ten seconds to stop, and the three fixes: exec, a signal handler, and `--init`."
minutes: 15
objectives:
  - Explain what `docker stop` sends, how long it waits, and what the exit codes 0, 137 and 143 mean
  - Explain why PID 1 ignores signals it has no handler for
  - Make an entrypoint script hand PID 1 to the application with `exec`
  - Use `--init`, `STOPSIGNAL`, `--stop-timeout` and Compose `stop_grace_period`
sources:
  - title: "docker container run: --init"
    url: https://docs.docker.com/reference/cli/docker/container/run/#init
  - title: "Dockerfile reference: STOPSIGNAL"
    url: https://docs.docker.com/reference/dockerfile/#stopsignal
  - title: docker container stop
    url: https://docs.docker.com/reference/cli/docker/container/stop/
resources:
  - title: "tini"
    url: https://github.com/krallin/tini
    kind: tool
    note: "The tiny init behind --init: forwards signals and reaps zombie processes."
  - title: "Compose file reference: stop_grace_period"
    url: https://docs.docker.com/reference/compose-file/services/#stop_grace_period
    kind: reference
    note: "How long Compose waits before killing, per service. Also init: true."
  - title: "Run multiple processes in a container"
    url: https://docs.docker.com/engine/containers/multi-service_container/
    kind: docs
    note: "Why one process per container is the default, and what to do when you need more."
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "SIGTERM, SIGKILL, SIGQUIT and friends, with their numbers."
---

## What docker stop does

1. It sends the container's **stop signal** to PID 1: `SIGTERM` by default, or what the image sets with `STOPSIGNAL` (nginx uses `SIGQUIT`).
2. It waits, 10 seconds by default, or what `default-stop-timeout` in `daemon.json` sets for every container that has no timeout of its own.
3. If the container is still running, it sends `SIGKILL`, which cannot be caught.

The exit code tells you which ending happened: **0** or another code the app chose means it shut down itself, **143** (128 + 15) means it died from SIGTERM, **137** (128 + 9) means it was killed after the timeout.

## PID 1 is special

The kernel treats the first process in a PID namespace like `init`: **signals for which it has no handler are ignored**. A normal program that relies on the default action ("terminate on SIGTERM") therefore does not stop when it is PID 1:

```console
$ docker run -d --name no-init alpine:3.22 sleep 300
$ time docker stop no-init
real    0m10.199s
$ docker inspect -f '{{.State.ExitCode}}' no-init
137
```

Ten seconds wasted on every stop, deploy and restart, and no chance for the app to finish requests or flush data.

```diagram stop-signals
```

## Fix 1: --init

`--init` makes a tiny init (`docker-init`, based on tini) PID 1. It forwards signals to your program and reaps zombie processes:

```console
$ docker run -d --name with-init --init alpine:3.22 sleep 300
$ docker exec with-init ps -o pid,args
PID   COMMAND
    1 /sbin/docker-init -- sleep 300
    7 sleep 300
$ time docker stop with-init
real    0m0.163s
$ docker inspect -f '{{.State.ExitCode}}' with-init
143
```

In Compose: `init: true` on the service.

## Fix 2: exec, and handle the signal

An entrypoint script that starts the app as a child stays PID 1 itself, and the signal never reaches the app. End the script with **`exec`**, which replaces the shell with the program:

```sh
#!/bin/sh
echo "preparing config"
exec nginx -g 'daemon off;'
```

Also use the **exec form** for `CMD` and `ENTRYPOINT` (`["nginx", "-g", "daemon off;"]`), so no shell sits in between.

Then the program must handle the signal. Servers such as nginx, httpd and PostgreSQL do. A shell script can trap it:

```sh
#!/bin/sh
trap 'echo "got TERM, cleaning up"; exit 0' TERM
echo "started"
while true; do sleep 1 & wait $!; done
```

`sleep 1 & wait $!` matters: a shell does not run a trap while a foreground command is running, but `wait` is interrupted immediately.

```quiz
id: exit-143
question: A container stops with exit code 143 right after `docker stop`. What happened?
options:
  - It was killed after the timeout
  - text: The process died from SIGTERM, promptly
    correct: true
  - It ran out of memory
  - It exited normally with code 0
explain: 137 would mean the timeout ran out and SIGKILL was used.
```

## Tuning the stop

- `STOPSIGNAL SIGQUIT` in the Dockerfile, or `--stop-signal` at run time, when the app expects another signal.
- `--stop-timeout 30` at run time, `docker stop -t 30`, or Compose `stop_grace_period: 30s`, when a clean shutdown takes longer than 10 seconds, such as a database flushing to disk.

```quiz
id: script-pid1
question: An entrypoint script ends with `node server.js` (no exec). What receives `docker stop`'s SIGTERM?
options:
  - node
  - text: The shell running the script, which is PID 1; node never sees it
    correct: true
  - Both
  - docker-init
explain: Write `exec node server.js`, and make sure node handles SIGTERM, or use --init.
```

```command
id: init-cmd
question: Run `alpine:3.22` in the background as `worker` with Docker's init process as PID 1, running `sleep 1d`.
accept:
  - docker run -d --name worker --init alpine:3.22 sleep 1d
  - docker run -d --init --name worker alpine:3.22 sleep 1d
  - docker run --init -d --name worker alpine:3.22 sleep 1d
pattern: '^docker (container )?run (?=.*-d )(?=.*--init )(?=.*--name[ =]worker )(-d |--init |--name[ =]worker ){3}alpine:3\.22 sleep 1d$'
```

```mistakes
- **Entrypoint scripts without `exec`** before the final command.
- **Shell-form `CMD`** with several commands, keeping a shell as PID 1.
- **Programs that ignore SIGTERM as PID 1**, costing 10 seconds per stop. Use `--init` or a handler.
- **Raising the stop timeout** to hide a program that never handles the signal.
```

## Practice

```task
id: init-compare
title: With and without init
goal: |
  Run `alpine:3.22` twice in the background, running `sleep 300`: as `no-init`, and as `with-init` with Docker's init. Stop both, and compare how long each takes.
checks:
  - name: no-init was killed, with-init died from SIGTERM
    run: docker inspect -f '{{.State.ExitCode}}' no-init with-init
    expect: |-
      137
      143
solution: |
  docker run -d --name no-init alpine:3.22 sleep 300
  docker run -d --name with-init --init alpine:3.22 sleep 300
  time docker stop no-init
  time docker stop with-init
```

```task
id: graceful
title: A script that shuts down cleanly
goal: |
  In `/root/lab/m11/graceful`, write the trapping `entrypoint.sh` from this lesson and a Dockerfile `FROM alpine:3.22` that copies it as `/entrypoint.sh` (executable) and uses it as the exec-form entrypoint. Build `graceful:1.0`, run it in the background as `graceful-app`, and stop it.
checks:
  - name: It exited with 0 after cleaning up
    run: docker inspect -f '{{.State.ExitCode}}' graceful-app; docker logs graceful-app | tail -1
    expect: |-
      0
      got TERM, cleaning up
  - name: It stopped well before the 10 second timeout
    run: 'docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=graceful-app --format ''{{.Action}} {{.Time}}'' | awk ''$1 == "kill" {k = $2} $1 == "die" {d = $2} END {print (k != "" && d - k < 5) ? "quick" : "slow"}'''
    expect: quick
solution: |
  mkdir -p /root/lab/m11/graceful && cd /root/lab/m11/graceful
  cat > entrypoint.sh <<'EOF'
  #!/bin/sh
  trap 'echo "got TERM, cleaning up"; exit 0' TERM
  echo "started"
  while true; do sleep 1 & wait $!; done
  EOF
  printf 'FROM alpine:3.22\nCOPY --chmod=755 entrypoint.sh /entrypoint.sh\nENTRYPOINT ["/entrypoint.sh"]\n' > Dockerfile
  docker build -t graceful:1.0 .
  docker run -d --name graceful-app graceful:1.0
  sleep 1
  docker stop graceful-app
  cd /root
```

```exercise
id: exec-fix
title: Let the server receive the signal
prompt: |
  This entrypoint script prepares a page and then starts nginx, but `docker stop` takes 10 seconds and ends with exit code 137. Fix the script so nginx receives the stop signal directly and the container stops within a couple of seconds with exit code 0.

  The checker builds an image `FROM nginx:alpine` that runs your script, starts it with `SITE_NAME=demo`, checks the page, and stops it.
file: /root/lab/m11/wrapped/start.sh
lang: shell
starter: |
  #!/bin/sh
  echo "rendering config for $SITE_NAME"
  echo "<h1>$SITE_NAME</h1>" > /usr/share/nginx/html/index.html
  nginx -g 'daemon off;'
lint:
  - name: Replaces the shell with nginx
    match: '^exec nginx'
before: |
  mkdir -p /root/lab/m11/wrapped && cd /root/lab/m11/wrapped
  printf 'FROM nginx:alpine\nCOPY --chmod=755 start.sh /start.sh\nENTRYPOINT ["/start.sh"]\n' > Dockerfile
  docker rm -f wrapped-check >/dev/null 2>&1; true
checks:
  - name: The page shows the site name
    run: cd /root/lab/m11/wrapped && docker build -q -t wrapped:check . >/dev/null && docker run -d --name wrapped-check -p 8132:80 -e SITE_NAME=demo wrapped:check >/dev/null && sleep 2 && curl -s localhost:8132
    expect: <h1>demo</h1>
  - name: nginx is PID 1
    run: 'docker exec wrapped-check ps -o pid,args | awk ''$1 == 1'' | grep -c ''nginx: master process'''
    expect: "1"
  - name: docker stop is quick and clean
    run: s=$(date +%s); docker stop wrapped-check >/dev/null; e=$(date +%s); echo "$(docker inspect -f '{{.State.ExitCode}}' wrapped-check) $(( e - s < 5 ))"
    expect: 0 1
solution: |
  #!/bin/sh
  echo "rendering config for $SITE_NAME"
  echo "<h1>$SITE_NAME</h1>" > /usr/share/nginx/html/index.html
  exec nginx -g 'daemon off;'
```
