---
id: pid-1-and-signals
title: "PID 1 and signals"
summary: "A container lives as long as its first process, and that process gets every signal the runtime sends. This lesson keeps nginx in the foreground as PID 1 with daemon off, stops it gracefully with the image's SIGQUIT while a slow download is running, watches SIGTERM cut the download and docker stop's ten seconds end in SIGKILL, fixes a wrapper script that keeps the signals from nginx, bounds a shutdown from both sides, and puts docker-init in front with --init."
minutes: 35
objectives:
  - "Explain why nginx in a container runs with daemon off, and what the nginx FAQ says about it"
  - "Map docker stop, docker kill and the image's STOPSIGNAL onto nginx's graceful and fast shutdowns"
  - "Read a container's exit code: 0, 137 and 1"
  - "Fix a wrapper script that runs nginx as a child, with exec"
  - "Bound a shutdown with docker stop's timeout, --stop-timeout and worker_shutdown_timeout"
  - "Say what --init and docker-init add, and when they are worth it"
sources:
  - title: "nginx: the daemon directive"
    url: https://nginx.org/en/docs/ngx_core_module.html#daemon
  - title: "nginx FAQ: Can I run nginx with daemon off or master_process off in production?"
    url: https://nginx.org/en/docs/faq/daemon_master_process_off.html
  - title: "nginx: worker_shutdown_timeout"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout
  - title: "Docker docs: docker container stop"
    url: https://docs.docker.com/reference/cli/docker/container/stop/
  - title: "Docker docs: Dockerfile reference (STOPSIGNAL, ENTRYPOINT shell and exec forms)"
    url: https://docs.docker.com/reference/dockerfile/
  - title: "Docker docs: docker container run (--init, --stop-signal, --stop-timeout)"
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: "pid_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
resources:
  - title: "tini"
    url: https://github.com/krallin/tini
    kind: tool
    note: "The small init that Docker ships as docker-init: what it forwards, what it reaps, and its -g option for a process group."
---

## daemon off

On the node, nginx starts as a daemon: the program you run forks, the copy runs on in the background, and the original exits so the shell gets its prompt back ([[installing-and-running]] read that start-up). A container has no background to go to. Docker starts one process, PID 1 of the container, and the container lives exactly as long as that process. [`daemon`](https://nginx.org/en/docs/ngx_core_module.html#daemon), in ngx_core_module:

| Syntax | Default | Context |
| --- | --- | --- |
| `daemon on \| off;` | `daemon on;` | `main` |

"Determines whether nginx should become a daemon. Mainly used during development." The official image turns it off from the command line, `CMD ["nginx", "-g", "daemon off;"]`, and its `nginx.conf` does not set it: a `daemon` line in the file as well would stop nginx with `"daemon" directive is duplicate`. What happens without it:

```console runnable
$ docker network inspect lab > /dev/null 2>&1 || docker network create --subnet 192.0.2.0/24 lab > /dev/null; docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8

$ docker run -d --name d1 --network lab nginx:1.31.8 nginx > /dev/null; i=0; until [ "$(docker inspect -f '{{.State.Status}}' d1)" = exited ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' d1
exited 0
```
<!-- capture: the container exits on its own, with code 0 -->

- **The command `nginx`**, without `-g 'daemon off;'`, still goes through the entrypoint's scripts (it starts with `nginx`), and then nginx does what it does on the node: it forks a master and the first process exits, successfully.
- **`exited 0`**: PID 1 ended, so Docker considers the container finished. The forked master did not survive it: when a PID namespace's first process ends, the kernel kills every other process in it.

The nginx FAQ, [Can I run nginx with "daemon off" or "master_process off" settings in a production environment?](https://nginx.org/en/docs/faq/daemon_master_process_off.html), answers the question the directive's "mainly used during development" raises:

- "First of all, both "daemon on|off" and "master_process on|off" directives were intended to be used primarily for nginx code development."
- "While many people use "daemon off" in production it wasn't really meant for that. Since version 1.0.9 it is now quite safe to run nginx in production with "daemon off", though. Bear in mind that non-stop upgrade is not an option with "daemon off"."
- On `master_process off`, where nginx runs without workers and stops on Ctrl-C: "However you should NEVER run nginx in production with "master_process off"."

So every nginx container runs a master and workers in the foreground, and upgrades by replacing the container, as the last lesson did.

```console runnable
$ docker rm d1 > /dev/null
```

## A server with slow downloads

To see what each way of stopping does to a request in progress, a server whose downloads take a few seconds. Its own `nginx.conf`, with a fixed worker count so the process lists below read the same everywhere:

```sh runnable
mkdir -p ~/lab/sig/html/files
tee ~/lab/sig/nginx.conf > /dev/null <<'EOF'
worker_processes 2;
error_log /var/log/nginx/error.log notice;

events {
    worker_connections 1024;
}

http {
    access_log /var/log/nginx/access.log;

    server {
        listen 80;
        root /sig/html;

        location /files/ {
            limit_rate 100k;
        }
    }
}
EOF
head -c 409600 /dev/zero > ~/lab/sig/html/files/400k.bin
head -c 2097152 /dev/zero > ~/lab/sig/html/files/2m.bin
```

- **`limit_rate 100k;`** sends each response at 100 KB a second, so `400k.bin` (409,600 bytes) takes about four seconds and `2m.bin` (2,097,152 bytes) about twenty.
- **`worker_processes 2;`** instead of `auto`, which would count the node's CPUs.
- **No `user` or `pid` line**: nginx.org's build has `nginx` and `/run/nginx.pid` as its defaults.

Two helpers start a download in the background and report how it ended:

```sh runnable
tee ~/lab/sig/fetch.sh > /dev/null <<'EOF'
#!/bin/sh
# fetch.sh FILE: start downloading /files/FILE in the background, return once
# the first bytes are in, and write how the download ended to result.txt
cd ~/lab/sig || exit 1
rm -f got.bin result.txt curl.err
setsid -f sh -c 'curl -sS -m 60 -o got.bin "http://127.0.0.1:8092/files/$1" 2> curl.err; echo "curl exit $?, $(wc -c < got.bin) bytes" > result.txt' sh "$1"
i=0; until [ -s got.bin ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
EOF
tee ~/lab/sig/result.sh > /dev/null <<'EOF'
#!/bin/sh
# result.sh: wait for the download fetch.sh started to end, and say how it ended
cd ~/lab/sig || exit 1
i=0; until [ -s result.txt ] || [ $i -ge 130 ]; do i=$((i+1)); sleep 0.5; done
cat result.txt curl.err
EOF
chmod +x ~/lab/sig/fetch.sh ~/lab/sig/result.sh
```

- **`setsid -f sh -c '...'`** runs the download in a new session, detached from the terminal, so the shell prints no job lines and does not wait for it.
- **`until [ -s got.bin ]`** waits, with a bound, until curl has written its first bytes: the request is then in progress inside nginx.
- **`result.txt`** gets curl's exit code and the bytes it received; `curl.err` its error message, if any.

Start the server. It mounts the folder at `/sig` and names the configuration with `-c`:

```console runnable
$ docker run -d --name web --network lab -p 127.0.0.1:8092:80 -v ~/lab/sig:/sig:ro nginx:1.31.8 nginx -c /sig/nginx.conf -g 'daemon off;' > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker exec web cat /proc/1/comm; docker top web -o pid,args | awk 'NR > 1 {$1 = ""; print substr($0, 2)}'
nginx
nginx: master process nginx -c /sig/nginx.conf -g daemon off;
nginx: worker process
nginx: worker process
```
<!-- capture: nginx as PID 1's name, then the master and two workers -->

- **The command** after the image name replaces the image's `CMD`: `nginx -c /sig/nginx.conf -g 'daemon off;'`. It starts with `nginx`, so the entrypoint's scripts still run first, and then `exec` makes nginx PID 1.
- **`/proc/1/comm`** is the name of the container's PID 1: `nginx`, the master.
- **`docker top web -o pid,args`** lists the container's processes as the node's `ps` sees them, with their command lines, which nginx rewrites into `master process ...` and `worker process`. `docker top` needs the `pid` column to find the container's processes; `awk` drops it, and the header line, because the numbers differ on every run.

## docker stop: the image's SIGQUIT

`docker stop` sends the container's stop signal to PID 1, waits, and sends `SIGKILL` when the wait runs out. Docker's own default signal is `SIGTERM`; the image sets `STOPSIGNAL SIGQUIT`, and the wait is 10 seconds unless you say otherwise. nginx's master reads the two signals differently ([[reloads-and-upgrades]]): `QUIT` is a graceful shutdown, which lets every request in progress finish, and `TERM` is a fast one, which closes them. With a download running:

```console runnable
$ ~/lab/sig/fetch.sh 400k.bin; SECONDS=0; docker stop web > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' web)"; ~/lab/sig/result.sh
stop took 4 s, exit 0
curl exit 0, 409600 bytes
```
<!-- capture: about four seconds, exit 0, and the whole file -->

- **`SECONDS`** is bash's count of seconds since it was last set: the time `docker stop` took, to the second.
- **4 s**: the master got `SIGQUIT`, the workers stopped accepting, finished the download, and exited; then the master exited, and `docker stop` returned.
- **`exit 0`** is nginx's own exit code: a graceful shutdown is a success.
- **The whole file**: the user never noticed.

What the master logged:

```console runnable
$ docker logs web 2>&1 | grep -E 'signal 3|exiting|exit$' | head -n 5
2026/11/18 10:22:41 [notice] 1#1: signal 3 (SIGQUIT) received, shutting down
2026/11/18 10:22:41 [notice] 30#30: gracefully shutting down
2026/11/18 10:22:41 [notice] 29#29: gracefully shutting down
2026/11/18 10:22:41 [notice] 29#29: exiting
2026/11/18 10:22:45 [notice] 30#30: exiting
```
<!-- capture: SIGQUIT with no "from", both workers shutting down, the idle one exiting at once and the busy one four seconds later; PIDs vary -->

**`signal 3 (SIGQUIT) received, shutting down`**, with no `from`: the signal came from outside the container's PID namespace, where the sender has no number. The idle worker exits at once; the one serving the download exits when it is done.

## SIGTERM cuts requests

The same download, stopped with Docker's default signal instead. `docker stop --signal` overrides the image's choice for one stop; `docker start` starts the same container again:

```console runnable
$ docker start web > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done

$ ~/lab/sig/fetch.sh 400k.bin; SECONDS=0; docker stop --signal TERM web > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' web)"; ~/lab/sig/result.sh
stop took 0 s, exit 0
curl exit 18, 102400 bytes
curl: (18) end of response with 307200 bytes missing
```
<!-- capture: an immediate stop with exit 0, curl's error 18 and its message; the byte counts vary with timing -->

- **0 s and `exit 0`**: a fast shutdown is quick and, to Docker, just as successful.
- **`curl exit 18`** is curl's "partial file": the connection closed before the `Content-Length` it was promised. The client got a fraction of the file and an error.

That is why the image sets `SIGQUIT`, and why anything that stops nginx containers should keep it. A runtime that sends `TERM` regardless (some orchestrators did, and `docker run --stop-signal TERM` or Compose's `stop_signal: SIGTERM` would) turns every stop into dropped requests. [[reloads-and-upgrades]] ended on the same point for load balancers in front of nginx.

## The timeout ends in SIGKILL

A download longer than `docker stop`'s ten seconds:

```console runnable
$ docker start web > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done

$ ~/lab/sig/fetch.sh 2m.bin; SECONDS=0; docker stop web > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' web)"; ~/lab/sig/result.sh
stop took 10 s, exit 137
curl exit 18, 1126400 bytes
curl: (18) end of response with 970752 bytes missing
```
<!-- capture: ten seconds, exit 137, and a cut download; the byte counts vary -->

- **10 s**: the graceful shutdown was still waiting for the download when Docker's patience ran out.
- **`exit 137`** is 128 + 9: the process was killed by signal 9, `SIGKILL`, which cannot be caught. nginx never logged anything about it. The same code appears when the kernel's OOM killer ends a container (`docker inspect` then shows `OOMKilled` true).
- **The download** was cut anyway, ten seconds later than `TERM` would have cut it.

Two ways to bound it, from either side:

- **Give Docker more patience**: `docker stop -t 30 web` (`--timeout`) for one stop, or `docker run --stop-timeout 30` for every stop of that container; Compose's `stop_grace_period: 30s`, whose default is also 10 seconds.
- **Give nginx less**: [`worker_shutdown_timeout`](https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout) (`worker_shutdown_timeout time;`, no default, `main`, since 1.11.11) "Configures a timeout for a graceful shutdown of worker processes. When the time expires, nginx will try to close all the connections currently open to facilitate shutdown." Set below Docker's timeout, it makes nginx end the stragglers itself and exit cleanly, rather than be killed.

```console runnable
$ docker rm web > /dev/null; docker run -d --name web --network lab -p 127.0.0.1:8092:80 -v ~/lab/sig:/sig:ro nginx:1.31.8 nginx -c /sig/nginx.conf -g 'daemon off; worker_shutdown_timeout 5s;' > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done

$ ~/lab/sig/fetch.sh 2m.bin; SECONDS=0; docker stop web > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' web)"; ~/lab/sig/result.sh
stop took 5 s, exit 0
curl exit 18, 614400 bytes
curl: (18) end of response with 1482752 bytes missing
```
<!-- capture: five seconds, exit 0, and a cut download; the byte counts vary -->

**`-g 'daemon off; worker_shutdown_timeout 5s;'`**: `-g` takes any number of main-context directives, separated by `;`. Five seconds, a clean exit, and the download still cut, but on nginx's terms and on time. Which side to set depends on what you serve: long downloads and WebSockets want a long Docker timeout, and a bound from nginx keeps one stuck client from holding a deploy.

```console runnable
$ docker rm web > /dev/null
```

## A wrapper script that keeps the signals

Images often start with a script of their own that prepares something and then runs the server. Here is one with the classic mistake:

```sh runnable
mkdir -p ~/lab/wrap
tee ~/lab/wrap/start.sh > /dev/null <<'EOF'
#!/bin/sh
# prepare, then start nginx
echo "start.sh: preparing"
date -u +%FT%TZ > /tmp/started
nginx -c /sig/nginx.conf -g 'daemon off;'
EOF
chmod +x ~/lab/wrap/start.sh
```

```console runnable
$ docker run -d --name wrap --network lab -p 127.0.0.1:8093:80 -v ~/lab/wrap:/wrap:ro -v ~/lab/sig:/sig:ro --entrypoint /wrap/start.sh nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker exec wrap cat /proc/1/comm; docker top wrap -o pid,args | awk 'NR > 1 {$1 = ""; print substr($0, 2)}'
start.sh
/bin/sh /wrap/start.sh
nginx: master process nginx -c /sig/nginx.conf -g daemon off;
nginx: worker process
nginx: worker process

$ SECONDS=0; docker stop wrap > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' wrap)"
stop took 10 s, exit 137
```
<!-- capture: start.sh as PID 1, nginx as its child, and a stop that takes ten seconds and ends in 137 -->

- **`--entrypoint /wrap/start.sh`** replaces the image's entrypoint, so `/docker-entrypoint.sh` and its scripts do not run at all; the image's `CMD` is dropped with it.
- **PID 1 is `start.sh`**, the shell running the script (a script's process is named after the script), and nginx's master is its child.
- **10 s and 137**: `docker stop` sent `SIGQUIT` to the shell, not to nginx. And PID 1 is special: [pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html) says that a process in the parent namespace, permissions allowing, can "send signals to the "init" process of the child PID namespace only if the "init" process has established a handler for that signal." The shell has no handler for `SIGQUIT` or `SIGTERM`, so the signal is dropped, where for an ordinary process it would kill it. Nothing happens until `SIGKILL`, which is "forcibly delivered", and then the kernel kills nginx with the rest of the namespace.

nginx installs handlers for all its signals, which is why it is a good PID 1 on its own. The fix is one word, **`exec`**, so that nginx replaces the shell instead of running beside it, the way the image's own entrypoint ends with `exec "$@"`:

```sh runnable
sed -i "s|^nginx -c|exec nginx -c|" ~/lab/wrap/start.sh
tail -n 1 ~/lab/wrap/start.sh
```

```console runnable
$ docker start wrap > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker exec wrap cat /proc/1/comm; SECONDS=0; docker stop wrap > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' wrap)"
nginx
stop took 0 s, exit 0
```
<!-- capture: nginx as PID 1 after exec, and an immediate clean stop -->

- **`sed -i`** on a file inside a mounted folder is fine: the container sees the folder, so the new file arrives (the trap of the last lesson is for a file mounted alone).
- **`docker start`** runs the entrypoint again, now the fixed script; `exec` hands PID 1 to nginx.

Two more forms of the same mistake. A Dockerfile's shell form, `ENTRYPOINT nginx -g "daemon off;"` or `CMD nginx ...` without the brackets, runs the command as `/bin/sh -c "..."`; the Dockerfile reference warns that the shell form "does not pass signals" and the program "will not be the container's PID 1". And a script that wants to keep the image's start-up should end with `exec /docker-entrypoint.sh nginx -g 'daemon off;'`, so the templates and the IPv6 script still run.

```console runnable
$ docker rm wrap > /dev/null
```

## --init and docker-init

`docker run --init` puts a small init program in front of the container's command: `docker-init`, Docker's copy of [tini](https://github.com/krallin/tini). It becomes PID 1, starts the command as its child, forwards the signals it receives to that child, and reaps orphaned processes that would otherwise linger as zombies:

```console runnable
$ docker run -d --name inited --init --network lab -p 127.0.0.1:8094:80 -v ~/lab/sig:/sig:ro nginx:1.31.8 nginx -c /sig/nginx.conf -g 'daemon off;' > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8094/files/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker exec inited cat /proc/1/comm; docker top inited -o pid,args | awk 'NR > 1 {$1 = ""; print substr($0, 2)}'
docker-init
/sbin/docker-init -- /docker-entrypoint.sh nginx -c /sig/nginx.conf -g daemon off;
nginx: master process nginx -c /sig/nginx.conf -g daemon off;
nginx: worker process
nginx: worker process

$ SECONDS=0; docker stop inited > /dev/null; echo "stop took $SECONDS s, exit $(docker inspect -f '{{.State.ExitCode}}' inited)"; docker rm inited > /dev/null
stop took 0 s, exit 0
```
<!-- capture: docker-init as PID 1 with the entrypoint as its argument, then the master; a clean stop -->

- **`/sbin/docker-init -- /docker-entrypoint.sh ...`**: Docker mounts its init into the container and gives it the entrypoint and command as arguments. The entrypoint still `exec`s nginx, which now replaces the entrypoint as docker-init's child.
- **A clean stop**: docker-init received `SIGQUIT` (it handles every signal it can) and passed it on to nginx's master.

For nginx alone, `--init` adds little: the master already handles its signals and reaps its own workers. It earns its place in front of programs that have no signal handlers or that leave orphans behind, and it is a safety net for the wrapper above: with `--init`, the shell is no longer PID 1, so `SIGQUIT` reaches it and kills it at once, but docker-init sends signals only to its direct child, so nginx still dies by `SIGKILL` with the rest of the namespace. `exec` is the fix; `--init` is not a substitute for it.

## Stopping, in one table

| You run | PID 1 gets | nginx does | Exit code |
| --- | --- | --- | --- |
| `docker stop web` | `SIGQUIT` (the image's `STOPSIGNAL`), then `SIGKILL` after 10 s | Graceful shutdown | 0, or 137 if the 10 s ran out |
| `docker stop --signal TERM web` | `SIGTERM` | Fast shutdown: requests are cut | 0 |
| `docker kill web` | `SIGKILL` | Nothing; it is gone | 137 |
| `docker kill -s HUP web` | `SIGHUP` | Reload | Still running |
| `docker kill -s QUIT web` | `SIGQUIT`, with no timeout behind it | Graceful shutdown | 0 |
| Ctrl-C on `docker run` in the foreground | `SIGINT`, relayed by the CLI | Fast shutdown, like `TERM` | 0 |
| `docker restart web` | A `docker stop`, then a start | Graceful shutdown, then a fresh start | |

A container that exits with **1** at start never got as far as signals: the configuration failed (`docker logs` shows the `[emerg]`), or the entrypoint's `set -e` stopped on a failing script. In Compose, the same settings are `stop_signal`, `stop_grace_period` and `init: true`; [[nginx-and-kubernetes]] meets them again as a pod's grace period.

```mistakes
- **Starting nginx without `daemon off` in a container.** The first process exits and takes the container with it.
- **A wrapper script that runs nginx as a child.** PID 1 is the shell, which drops `SIGQUIT`; every stop takes the whole timeout and ends in `SIGKILL`. End the script with `exec`.
- **The shell form of `ENTRYPOINT` or `CMD`.** Same problem: `/bin/sh -c` is PID 1.
- **Overriding the stop signal with `SIGTERM`.** Every stop then cuts the requests in progress.
- **A stop timeout shorter than the longest request you serve.** The graceful shutdown ends in `SIGKILL` and exit 137; raise the timeout or set `worker_shutdown_timeout` below it.
- **Reaching for `--init` to fix a wrapper.** It forwards signals to its child, the shell, not to nginx; use `exec`.
```

## Practice

```quiz
id: ps-daemon
question: "A container started with the command `nginx` alone stops a second after it starts, with exit code 0. Why?"
options:
  - "nginx found an error in its configuration"
  - text: "nginx became a daemon: the first process exited, and the container ends when its PID 1 does"
    correct: true
  - "The entrypoint skipped nginx"
  - "Docker killed it for having no published port"
explain: "The image's command is `nginx -g 'daemon off;'` for this reason."
```

```quiz
id: ps-faq
question: "What does the nginx FAQ say about `daemon off` in production?"
options:
  - "It must never be used in production"
  - text: "It was meant for development, has been quite safe in production since 1.0.9, and rules out a non-stop binary upgrade"
    correct: true
  - "It is the recommended way to run nginx everywhere"
  - "It disables the worker processes"
explain: "`master_process off` is the one never to use in production."
```

```quiz
id: ps-137
question: "`docker stop web` takes ten seconds and the container's exit code is 137. What happened?"
options:
  - text: "The stop signal did not finish the shutdown within Docker's 10-second timeout, and Docker sent SIGKILL (128 + 9)"
    correct: true
  - "nginx found an error while stopping"
  - "nginx received SIGTERM and did a fast shutdown"
  - "The container ran out of memory while stopping"
explain: "Either a request outlasted the timeout, or PID 1 was a shell that dropped the signal."
```

```quiz
id: ps-quit
question: "Why does the official image set `STOPSIGNAL SIGQUIT`?"
options:
  - "nginx ignores SIGTERM"
  - text: "SIGQUIT is nginx's graceful shutdown, which lets requests in progress finish; Docker's default SIGTERM is its fast shutdown"
    correct: true
  - "SIGQUIT cannot be blocked by PID 1"
  - "So that docker stop never needs SIGKILL"
explain: "The graceful shutdown still ends in SIGKILL if it outlasts the timeout."
```

```quiz
id: ps-pid1
question: "A wrapper script starts nginx without `exec`. Why does `docker stop` not reach nginx?"
options:
  - text: "The signal goes to PID 1, the shell; the kernel drops signals PID 1 has no handler for, and the shell passes nothing on"
    correct: true
  - "The shell converts SIGQUIT into SIGKILL"
  - "nginx ignores signals when its parent is a shell"
  - "Docker sends signals only to processes named nginx"
explain: "`exec nginx ...` makes nginx PID 1."
```

```quiz
id: ps-bound
question: "Downloads can take a minute, and a deploy must not wait longer than 20 seconds per container. Which setting lets nginx end the stragglers itself and exit 0?"
options:
  - "`docker stop -t 60`"
  - text: "`worker_shutdown_timeout 15s;`"
    correct: true
  - "`--init`"
  - "`STOPSIGNAL SIGTERM`"
explain: "With 20 seconds from Docker and 15 from nginx, nginx closes the connections at 15 and exits before the SIGKILL."
```

```command
id: ps-cmd-stop
question: "Write the command that stops the container `web` with Docker's default stop signal and gives it 30 seconds before SIGKILL, in the form `docker stop -t N NAME`."
accept:
  - "docker stop -t 30 web"
  - "docker stop --timeout 30 web"
pattern: '^docker stop (-t|--timeout) 30 web$'
placeholder: "docker stop ..."
```

```task
id: ps-wrapped
title: Fix the wrapper
goal: |
  The container `wrapped` serves on `127.0.0.1:8096` through a wrapper script, `~/lab/wrapped/start.sh`, mounted at `/wrapped` and set as its entrypoint. Every `docker stop wrapped` takes ten seconds and ends in exit code 137. Fix the script so that nginx is the container's PID 1 and a stop is graceful and quick, then start `wrapped` again. Keep the script as the entrypoint, and do not use `--init`.
setup: |
  @include shared/nginx-image.sh
  @include shared/network.sh
  docker rm -f wrapped > /dev/null 2>&1
  mkdir -p /home/learner/lab/wrapped
  tee /home/learner/lab/wrapped/start.sh > /dev/null <<'EOF'
  #!/bin/sh
  # prepare, then start nginx
  echo "start.sh: preparing"
  date -u +%FT%TZ > /usr/share/nginx/html/started.txt
  nginx -g 'daemon off;'
  EOF
  chmod 755 /home/learner/lab/wrapped/start.sh
  docker run -d --name wrapped --network lab -p 127.0.0.1:8096:80 -v /home/learner/lab/wrapped:/wrapped:ro --entrypoint /wrapped/start.sh nginx:1.31.8 > /dev/null
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8096/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
hints:
  - "`docker exec wrapped cat /proc/1/comm` names PID 1. It should be nginx."
  - "The last line of the script needs `exec` in front of `nginx`. The folder is mounted, so `sed -i` on the node reaches the container."
  - "The script runs only when the container starts: `docker restart wrapped` after the change (that restart itself still takes ten seconds)."
checks:
  - name: wrapped answers on 127.0.0.1:8096
    run: curl -sS -m 5 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8096/started.txt 2>&1
    expect: "200"
    within: 30
  - name: The entrypoint is still the wrapper script
    run: docker inspect -f '{{index .Config.Entrypoint 0}}' wrapped 2>&1
    expect: /wrapped/start.sh
  - name: nginx is PID 1
    run: docker exec wrapped cat /proc/1/comm 2>&1
    expect: nginx
  - name: A stop is graceful and quick (the check starts wrapped again)
    run: |
      s=$(date +%s); docker stop wrapped > /dev/null 2>&1; e=$(date +%s)
      code=$(docker inspect -f '{{.State.ExitCode}}' wrapped 2>&1)
      docker start wrapped > /dev/null 2>&1
      i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8096/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      echo "exit $code after $((e - s)) s"
    match: 'exit 0 after [0-5] s'
solution: |
  sed -i "s|^nginx -g|exec nginx -g|" ~/lab/wrapped/start.sh
  docker restart wrapped
```
