---
id: running-without-systemd
title: Running without systemd
summary: "This node has no systemd, so nothing but nginx itself and a small start-up script keep it running. See how the lab starts it, what becoming a daemon does to the master (a fork, a new session, no terminal, PID 1 as its parent), what the package's systemd unit and init script would do and how Ubuntu's differ, then run nginx in the foreground with daemon off as a supervisor or a container needs, and as one process with master_process off, and map the rest of the core module's directives."
minutes: 35
objectives:
  - Show that the node has no systemd, and read how the lab starts nginx and checks its pid file
  - Say what nginx does when it becomes a daemon, and read it in `ps` and `/proc`
  - Read the package's systemd unit and init script, and say how Ubuntu's unit differs
  - Run nginx in the foreground with `daemon off` under a shell, as a supervisor or a container would
  - Run nginx as a single process with `master_process off`, and say why it is for developers only
  - Place each directive of the core module in the module of this course that teaches it
sources:
  - title: "nginx: Core functionality (daemon, master_process, the directive list)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: master_process"
    url: https://nginx.org/en/docs/ngx_core_module.html#master_process
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "pkg-oss: the systemd unit (debian/nginx.service)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.service
  - title: "pkg-oss: the init script (debian/nginx.init.in)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.init.in
  - title: "Debian's nginx unit, which Ubuntu ships (nginx-common.nginx.service)"
    url: https://salsa.debian.org/nginx-team/nginx/-/blob/debian/latest/debian/nginx-common.nginx.service
  - title: "The official nginx image's Dockerfile"
    url: https://github.com/nginx/docker-nginx/blob/master/mainline/debian/Dockerfile
  - title: "nginx source: src/os/unix/ngx_daemon.c"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_daemon.c
resources:
  - title: "systemd.service(5): Type=forking and PIDFile="
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html
    kind: reference
    note: "What a forking service is to systemd, and how it finds the main process."
  - title: "runit"
    url: https://smarden.org/runit/
    kind: tool
    note: "A small supervisor of the kind that runs nginx in the foreground and restarts it when it exits."
---

## No systemd here

On most Linux servers, systemd is PID 1 and starts nginx from the unit file the package installed. Not on this node:

```console runnable
$ ps -o pid,args -p 1; ls -d /run/systemd/system
    PID COMMAND
      1 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
ls: cannot access '/run/systemd/system': No such file or directory
```
<!-- capture: what PID 1 is on the node -->

PID 1 is the container's own small init, and `/run/systemd/system`, the directory every program checks to see whether systemd booted the machine, does not exist. `systemctl start nginx` would fail with "System has not been booted with systemd as init system (PID 1). Can't operate." So the course never uses `systemctl`: nginx is started as nginx itself was designed to be, by running the binary, and controlled with its own signals. That is also how it runs in most containers.

## How the lab starts nginx

A start-up script, `/usr/local/lib/sandbox/start.d/nlab-web`, runs when the node starts and after every reset between lessons. Before it runs, the nginx add-on's reset has stopped nginx through its pid file, checking first that the PID is an nginx: `TERM`, up to ten seconds' wait, then `KILL` by name for whatever is left, and the pid file removed. The script checks again for itself, because it also runs when a node starts, and a pid file left by a master killed some other way can name any process:

```console runnable
$ sed -n '/^running()/,$p' /usr/local/lib/sandbox/start.d/nlab-web
running() {
  p=$(cat /run/nginx.pid 2>/dev/null) || return 1
  case "$p" in '' | *[!0-9]*) return 1 ;; esac
  case "$(cat "/proc/$p/comm" 2>/dev/null)" in nginx | nginx-debug) return 0 ;; esac
  return 1
}
if ! running; then
  rm -f /run/nginx.pid
  /usr/sbin/nginx || echo "nlab-web: nginx did not start; see /var/log/nginx/error.log" >&2
fi
# the next lesson's first command should find it answering
i=0
until curl -s -m 2 -o /dev/null http://127.0.0.1/ || [ $i -ge 50 ]; do i=$((i + 1)); sleep 0.2; done
```
<!-- capture: this part of the hook's text, which the nginx add-on owns -->

- **`running()`** answers "is the PID in the pid file a live nginx master?": the file must be readable, its content must be a number (the `case` rejects an empty one or one with anything but digits), and `/proc/PID/comm`, the process's name, must be `nginx` or `nginx-debug`. A PID left by a killed master may since belong to anything else.
- **If not**, it removes the stale file and runs **`/usr/sbin/nginx`** with no switch at all: the compiled-in `/etc/nginx/nginx.conf`, as root. That returns as soon as nginx has become a daemon.
- **The loop** waits, ten seconds at most, until nginx answers on port 80, so the lesson's first command does not race it.
- The script is not called `nginx`: a script of that name would show up in `pgrep -x nginx` and in `ps -C nginx` as if it were nginx.

## What becoming a daemon does

With `daemon on`, the default, nginx detaches itself from whatever started it ([ngx_daemon.c](https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_daemon.c)): it forks, and the parent exits, which is why the command returns at once; the child calls `setsid()`, starting a new session with no terminal; and it points its standard input and output at `/dev/null`. Once running, it points standard error at the error log.

```console runnable
$ ps -o pid,ppid,pgid,sid,tty,user,args -C nginx
    PID    PPID    PGID     SID TT       USER     COMMAND
   1200       1    1200    1200 ?        root     nginx: master process /usr/sbin/nginx
   1201    1200    1200    1200 ?        nginx    nginx: worker process
   1202    1200    1200    1200 ?        nginx    nginx: worker process

$ m=$(cat /run/nginx.pid); sudo readlink /proc/$m/fd/0 /proc/$m/fd/1 /proc/$m/fd/2
/dev/null
/dev/null
/var/log/nginx/error.log
```
<!-- capture: the session and group ids equal the master's PID, no terminal, PPID 1, and the master's first three descriptors -->

- **`PPID 1`**: the process that started it exited, so PID 1 adopted the master.
- **`SID` and `PGID` equal the master's PID**: `setsid()` made it the leader of a new session and process group, which the workers share.
- **`TT ?`**: no controlling terminal, so closing the terminal that started it, or pressing Ctrl-C there, cannot touch it.
- **Descriptors 0, 1 and 2**: input and output to `/dev/null`, errors to the error log.

[`daemon`](https://nginx.org/en/docs/ngx_core_module.html#daemon) controls it:

| Syntax | Default | Context |
| --- | --- | --- |
| `daemon on \| off;` | `daemon on;` | `main` |

"Determines whether nginx should become a daemon. Mainly used during development." In practice `daemon off` is how nginx runs under every supervisor and in every container, below.

## What a service manager would do

The package ships a systemd unit for the machines that have systemd. Reading it shows what systemd does with nginx, and what the lab's script does instead:

```console runnable
$ cat /usr/lib/systemd/system/nginx.service
[Unit]
Description=nginx - high performance web server
Documentation=https://nginx.org/en/docs/
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=forking
PIDFile=/run/nginx.pid
Environment="CONFFILE=/etc/nginx/nginx.conf"
Environment="cmdopts="
EnvironmentFile=-/etc/default/nginx
ExecStart=/usr/sbin/nginx -c ${CONFFILE} $cmdopts
ExecReload=/bin/sh -c "/bin/kill -s HUP $(/bin/cat /run/nginx.pid)"
ExecStop=/bin/sh -c "/bin/kill -s TERM $(/bin/cat /run/nginx.pid)"

[Install]
WantedBy=multi-user.target
```
<!-- capture: the unit's path and text in the 1.31.8 package -->

- **`Description=`** and **`Documentation=`** are what `systemctl status` would show; **`WantedBy=multi-user.target`** under `[Install]` is what `systemctl enable` would hook it into, the normal boot.
- **`After=` and `Wants=network-online.target`**: start once the network is up, so `listen` on a specific address can bind.
- **`Type=forking`**: the program started will fork and its parent exit, the daemon behaviour above; systemd counts the start as done when the parent exits.
- **`PIDFile=/run/nginx.pid`**: how systemd learns which process is the main one, the master, after the fork. It must match the `pid` directive.
- **`Environment=` and `EnvironmentFile=-/etc/default/nginx`**: the configuration file and extra options, which `/etc/default/nginx` may change; the `-` means the file may be missing.
- **`ExecStart`**: `nginx -c /etc/nginx/nginx.conf`, the same start the lab's script makes.
- **`ExecReload`** and **`ExecStop`**: `kill -s HUP` and `kill -s TERM` to the PID in the pid file. `systemctl stop nginx` with this unit is a **fast** shutdown.

Ubuntu's own unit, from [Debian's packaging](https://salsa.debian.org/nginx-team/nginx/-/blob/debian/latest/debian/nginx-common.nginx.service), does the same job differently:

```ini
ExecStartPre=/usr/sbin/nginx -t -q -g 'daemon on; master_process on;'
ExecStart=/usr/sbin/nginx -g 'daemon on; master_process on;'
ExecReload=/usr/sbin/nginx -g 'daemon on; master_process on;' -s reload
ExecStop=-/sbin/start-stop-daemon --quiet --stop --retry QUIT/5 --pidfile /run/nginx.pid
TimeoutStopSec=5
KillMode=mixed
```

It tests the configuration before every start (`ExecStartPre`, `-t -q`), forces daemon mode with `-g` because `Type=forking` depends on it, reloads with `nginx -s reload`, which refuses a configuration that does not parse, and stops **gracefully**: `QUIT`, then, after five seconds, systemd's `TERM` to the master and finally `KILL` to whatever is left (`KillMode=mixed`), as the unit's own comment explains.

The package also ships an init script for machines with neither, which drives `start-stop-daemon` with the same pid file:

```console runnable
$ grep -n 'start-stop-daemon' /etc/init.d/nginx
50:    start-stop-daemon --start --quiet --pidfile $PIDFILE --exec $DAEMON -- $DAEMON_ARGS
63:    start-stop-daemon --stop --quiet --oknodo --retry=TERM/30/KILL/5 --pidfile $PIDFILE
75:    start-stop-daemon --stop --signal HUP --quiet --pidfile $PIDFILE
```
<!-- capture: whether /etc/init.d/nginx exists in the 1.31.8 package and its start-stop-daemon lines -->

Start, stop with `TERM` and, 30 seconds later, `KILL`, reload with `HUP`. Its `upgrade` action runs the binary upgrade with `USR2` and `QUIT` ([[reloads-and-upgrades]]).

## In the foreground: daemon off

A **supervisor**, such as runit, s6, supervisord or a container runtime, works the other way from systemd's `Type=forking`. It starts the program as its own child and watches it: when the child exits, the supervisor knows at once, logs it and starts it again. A program that forks away and lets its parent exit looks to a supervisor as if it had died at once. For those, nginx stays in the foreground:

```console runnable
$ mkdir -p ~/lab/site/logs ~/lab/site/temp ~/lab/site/html; echo site > ~/lab/site/html/index.html

$ tee ~/lab/site/nginx.conf > /dev/null <<'EOF'
> worker_processes  1;
> pid        logs/nginx.pid;
> error_log  logs/error.log notice;
> events {
>     worker_connections  64;
> }
> http {
>     include       /etc/nginx/mime.types;
>     default_type  application/octet-stream;
>     access_log    logs/access.log;
>     client_body_temp_path  temp/client_body;
>     proxy_temp_path        temp/proxy;
>     fastcgi_temp_path      temp/fastcgi;
>     uwsgi_temp_path        temp/uwsgi;
>     scgi_temp_path         temp/scgi;
>     server {
>         listen  127.0.0.1:8092;
>         root    html;
>     }
> }
> EOF
```

The private nginx of the earlier lessons, on 8092. Started with `daemon off`, sent to the background of this shell with `&` so the terminal stays free:

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -g 'daemon off;' &
[1] 2601

$ i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; echo "this shell: $$"; ps -o pid,ppid,sid,tty,args -u learner | grep '[n]ginx'
this shell: 2590
   2601    2590    2590 pts/0    nginx: master process nginx -p /home/learner/lab/site -c nginx.conf -e logs/error.log -g daemon off;
   2602    2601    2590 pts/0    nginx: worker process

$ jobs
[1]+  Running                 nginx -p ~/lab/site -c nginx.conf -e logs/error.log -g 'daemon off;' &
```
<!-- capture: the master's PPID is the shell's $$, it shares the shell's session and terminal -->

- **`-g 'daemon off;'`** adds the directive from the command line; the private configuration does not set `daemon`, so it is no duplicate.
- **The master's parent is this shell**, `$$`, and it shares the shell's session and terminal (`pts/0`): it did not fork away. It still started its worker and wrote its pid file.
- **`jobs`** lists it as the shell's job 1. A supervisor holds nginx the same way, as a child it can wait for.

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s quit; wait; echo "nginx exited with $?"
[1]+  Done                    nginx -p ~/lab/site -c nginx.conf -e logs/error.log -g 'daemon off;'
nginx exited with 0
```

**`wait`** blocks until the job ends and returns its exit status, as a supervisor's wait does: 0, a clean exit after `QUIT`. Had nginx been in the foreground of the terminal instead, Ctrl-C would have sent it `INT`, a fast shutdown.

The official Docker image is built on exactly this: its [Dockerfile](https://github.com/nginx/docker-nginx/blob/master/mainline/debian/Dockerfile) ends with `CMD ["nginx", "-g", "daemon off;"]` and `STOPSIGNAL SIGQUIT`, so `docker stop` asks for a graceful shutdown and kills only after its timeout, and links `/var/log/nginx/access.log` to `/dev/stdout` and `error.log` to `/dev/stderr`, so the runtime collects the logs. [[nginx-in-containers]] takes it apart.

## One process: master_process off

[`master_process`](https://nginx.org/en/docs/ngx_core_module.html#master_process) "Determines whether worker processes are started. This directive is intended for nginx developers."

| Syntax | Default | Context |
| --- | --- | --- |
| `master_process on \| off;` | `master_process on;` | `main` |

With `off`, there is no master and no worker: one process reads the configuration, opens the ports and serves the requests itself.

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -g 'master_process off;'; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,args -u learner | grep '[n]ginx'; cat ~/lab/site/logs/nginx.pid
   2621       1 nginx -p /home/learner/lab/site -c nginx.conf -e logs/error.log -g master_process off;
2621

$ curl -sS -m 10 http://127.0.0.1:8092/; ps --ppid "$(cat ~/lab/site/logs/nginx.pid)" -o pid= | wc -l
site
0

$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s quit; i=0; until [ ! -e ~/lab/site/logs/nginx.pid ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo stopped
stopped
```
<!-- capture: the single process's title (it keeps its command line; no "master process"), its PPID 1 (it still became a daemon), no children, and that it serves -->

- One process, still a daemon (PPID 1), its title the command line as typed: there is no "master process" to name.
- **No children**: `ps --ppid` finds none, and it answered `site` itself.
- It still writes the pid file and takes the signals; `quit` stopped it.

Why it is for developers only: when that one process crashes, nothing starts another; it uses one CPU; anything that blocks it blocks every connection; and nothing drops root's privileges, because the switch to `user` happens when a worker starts, and there is none. Its use is debugging: `daemon off` and `master_process off` together give one process in the foreground, which a debugger, `strace` or valgrind can follow from its first instruction ([[troubleshooting]]).

## The core module at a glance

`daemon`, `master_process` and `pid` belong to [ngx_core_module](https://nginx.org/en/docs/ngx_core_module.html), the directives of the `main` and `events` contexts that run the processes rather than serve requests. The rest of its 31 directives, and where the course teaches each:

| Directives | Taught in |
| --- | --- |
| `pid`, `master_process`, `daemon` (the last also in [[nginx-in-containers]]) | This module |
| `events`, `include` | [[the-configuration-language]] |
| `error_log` | [[logging]] |
| `load_module` | [[modules-and-building-from-source]] |
| `user` | [[hardening-nginx]] |
| `env` | [[nginx-in-containers]] |
| `ssl_engine` | [[tls-in-nginx]] |
| `worker_processes`, `worker_connections`, `use`, `thread_pool` (introduced in [[what-nginx-is]]), `worker_cpu_affinity`, `worker_priority`, `worker_rlimit_nofile`, `worker_aio_requests`, `multi_accept`, `accept_mutex`, `accept_mutex_delay`, `lock_file`, `pcre_jit`, `timer_resolution` | [[performance-tuning]] |
| `worker_shutdown_timeout`, `ssl_object_cache_inheritable` (1.27.4) | [[reloads-and-upgrades]] |
| `debug_connection`, `debug_points`, `worker_rlimit_core`, `working_directory` | [[troubleshooting]] |

Two entries on the page are NGINX Plus only. `stall_threshold` (1.29.0) reports an event-loop iteration slower than a threshold, 1000 ms by default; open-source nginx has no equivalent of its own, and [[troubleshooting]] finds a blocked worker with the error log, the request timing variables and `strace`. The `json` parameter of `error_log` (1.29.8) writes the error log as JSON; in open source, the access log can be JSON with `log_format ... escape=json` ([[logging]]), the error log cannot.

```mistakes
- **Running `systemctl` on a node or container without systemd.** It refuses; start nginx by running it, and control it with signals.
- **Giving a supervisor a daemonizing nginx.** It sees the parent exit and thinks nginx died; run it with `daemon off`.
- **Setting `daemon off;` in the file and then `-g 'daemon off;'`.** That is a duplicate, and nginx refuses to start.
- **Expecting `systemctl stop` with nginx.org's unit to be graceful.** It sends `TERM`, a fast shutdown; use `-s quit` first, or Ubuntu's `QUIT` approach.
- **Running `master_process off` in production.** No restart after a crash, one CPU, and root's privileges never dropped.
- **Naming a start-up script `nginx`.** `pgrep -x nginx` and `ps -C nginx` then match the script as well.
```

## Practice

```quiz
id: rs-forking
question: "Why does a systemd unit for nginx with daemon mode on say `Type=forking` and `PIDFile=/run/nginx.pid`?"
options:
  - text: "nginx forks and its parent exits, so systemd needs the pid file to know which process is the master"
    correct: true
  - text: "systemd forks nginx itself"
    why: "nginx does the forking; systemd waits for the parent to exit."
  - text: "So that systemd can send reloads through the pid file"
    why: "The reload line uses the pid file too, but Type=forking is about how nginx starts."
  - text: "Because nginx cannot run without a pid file"
explain: "With daemon off, a unit would use Type=exec or simple and no PIDFile."
```

```quiz
id: rs-daemon-off
question: "A supervisor starts `nginx` (daemon mode on) and restarts it whenever its child exits. What happens?"
options:
  - text: "The child exits at once as nginx daemonizes, so the supervisor restarts it again and again, and the new ones cannot bind"
    correct: true
  - text: "It works: the supervisor follows the fork"
  - text: "nginx refuses to start under a supervisor"
  - text: "The workers become the supervisor's children"
explain: "Under a supervisor, run nginx with -g 'daemon off;' or daemon off; in the file."
```

```quiz
id: rs-master-off
question: "What is true of `master_process off`?"
options:
  - text: "One process serves everything, and nothing restarts it if it crashes"
    correct: true
  - text: "The master runs without workers and refuses connections"
    why: "There is no master: the one process serves."
  - text: "It is the recommended setting for containers"
    why: "Containers use daemon off with the master and workers; master_process off is for developers."
  - text: "It disables the pid file"
explain: "The docs: \"This directive is intended for nginx developers.\""
```

```quiz
id: rs-ubuntu-stop
question: "How do nginx.org's unit and Ubuntu's unit stop nginx?"
options:
  - text: "nginx.org's sends TERM, a fast shutdown; Ubuntu's sends QUIT and waits five seconds before TERM and KILL"
    correct: true
  - text: "Both send QUIT"
  - text: "Both send TERM"
  - text: "nginx.org's sends KILL"
explain: "Ubuntu's also tests the configuration before every start."
```

```task
id: rs-foreground
title: Under a shell, in the foreground
goal: |
  The private nginx's files are ready in `~/lab/site` (port 8092), and it is not running. Start it the way a supervisor would, with daemon mode off, as a background job of your terminal's shell so the terminal stays free, and leave it running. Do not edit `nginx.conf`.
setup: |
  @include shared/site-stopped.sh
hints:
  - "`-g 'daemon off;'` turns daemon mode off from the command line."
  - "A trailing `&` runs it as a job of the shell."
checks:
  - name: It answers on 127.0.0.1:8092
    run: curl -sS -m 5 http://127.0.0.1:8092/
    expect: site
    within: 20
  - name: The master runs with daemon off
    run: |
      p=$(cat /home/learner/lab/site/logs/nginx.pid 2>/dev/null)
      ps -o args= -p "${p:-0}" || echo "no process for the pid file: ${p:-no pid file}"
    match: 'nginx: master process .*daemon off;.*'
  - name: Its parent is a shell, not PID 1
    run: |
      p=$(cat /home/learner/lab/site/logs/nginx.pid 2>/dev/null)
      pp=$(ps -o ppid= -p "${p:-0}" | tr -d ' ')
      if [ "${pp:-1}" = 1 ]; then echo "parent is ${pp:-missing}"; else ps -o comm= -p "$pp"; fi
    match: '(bash|zsh|sh|dash)'
  - name: nginx.conf does not set daemon
    run: grep -c 'daemon' /home/learner/lab/site/nginx.conf
    expect: "0"
solution: |
  nginx -p ~/lab/site -c nginx.conf -e logs/error.log -g 'daemon off;' &
```

```task
id: rs-single
title: One process
goal: |
  The private nginx's files are ready in `~/lab/site` (port 8092), and it is not running. Start it as a single process, with no master and no workers, from the command line and without editing `nginx.conf`, and leave it running.
setup: |
  @include shared/site-stopped.sh
hints:
  - "`master_process off;` is the directive; `-g` adds it."
checks:
  - name: It answers on 127.0.0.1:8092
    run: curl -sS -m 5 http://127.0.0.1:8092/
    expect: site
    within: 20
  - name: The process in the pid file has no children
    run: |
      p=$(cat /home/learner/lab/site/logs/nginx.pid 2>/dev/null)
      if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then ps --ppid "$p" -o pid= | wc -l; else echo "no process for the pid file: ${p:-no pid file}"; fi
    expect: "0"
  - name: It was started with master_process off
    run: |
      p=$(cat /home/learner/lab/site/logs/nginx.pid 2>/dev/null)
      ps -o args= -p "${p:-0}" || echo "no process for the pid file"
    match: '.*master_process off;.*'
solution: |
  nginx -p ~/lab/site -c nginx.conf -e logs/error.log -g 'master_process off;'
```
