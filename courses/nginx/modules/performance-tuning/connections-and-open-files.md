---
id: connections-and-open-files
title: "Connections and open files"
summary: "Every connection a worker holds is a slot in worker_connections and a file descriptor under the process's open-file limit, and a static file being sent is one more descriptor. Count what takes a slot, run a private nginx with eight slots until it logs worker_connections are not enough, give it sixteen descriptors until it logs Too many open files, see why nginx -t can stay silent about that, raise both with worker_connections and worker_rlimit_nofile and read the result in /proc, and place the limits that surround nginx: ulimit -n, PAM, systemd's LimitNOFILE, the container runtime and the kernel's own."
minutes: 40
objectives:
  - "Count what takes a slot in `worker_connections`: clients, back ends, listening sockets and the channel"
  - "Read a worker's open-file limit in `/proc/PID/limits` and in the start-up line `getrlimit(RLIMIT_NOFILE)`"
  - "Provoke and read `worker_connections are not enough` and `Too many open files`, and say what the client sees for each"
  - "Raise the workers' limit with `worker_rlimit_nofile`, and explain when `nginx -t` warns and when it cannot"
  - "Place `ulimit -n`, PAM's limits, systemd's `LimitNOFILE=`, the container runtime, `fs.file-max` and `fs.nr_open`"
  - "Size `worker_connections` and `worker_rlimit_nofile` for a proxy and for static files, and see the memory a large `worker_connections` takes"
sources:
  - title: "nginx: Core functionality (worker_connections, worker_rlimit_nofile)"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_connections
  - title: "nginx source: ngx_event.c (the open file limit warning, the listening sockets check)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event.c
  - title: "nginx source: ngx_connection.c (worker_connections are not enough)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_connection.c
  - title: "nginx source: ngx_event_accept.c (EMFILE handling)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_accept.c
  - title: "nginx source: ngx_process_cycle.c (setrlimit in a new worker)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process_cycle.c
  - title: "nginx source: ngx_posix_init.c (getrlimit at start-up)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_posix_init.c
  - title: "systemd.exec: LimitNOFILE="
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
  - title: "getrlimit(2)"
    url: https://man7.org/linux/man-pages/man2/getrlimit.2.html
  - title: "F5 NGINX blog: Tuning NGINX for Performance"
    url: https://www.f5.com/company/blog/nginx/tuning-nginx
resources:
  - title: "Linux kernel: /proc/sys/fs (file-max, file-nr, nr_open)"
    url: https://docs.kernel.org/admin-guide/sysctl/fs.html
    kind: reference
    note: "The kernel's own limits on open files, system-wide and per process."
---

## What takes a slot

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`worker_connections`](https://nginx.org/en/docs/ngx_core_module.html#worker_connections) | `worker_connections number;` | `worker_connections 512;` | `events` |
| [`worker_rlimit_nofile`](https://nginx.org/en/docs/ngx_core_module.html#worker_rlimit_nofile) | `worker_rlimit_nofile number;` | none | `main` |

`worker_connections` "sets the maximum number of simultaneous connections that can be opened by a worker process. It should be kept in mind that this number includes all connections (e.g. connections with proxied servers, among others), not only connections with clients. Another consideration is that the actual number of simultaneous connections cannot exceed the current limit on the maximum number of open files, which can be changed by `worker_rlimit_nofile`." The stock file sets 1024.

A worker's slots go to:

- **Each client connection**, active or idle in keep-alive.
- **Each connection to a back end**, including idle ones kept in an `upstream` group's cache ([[reverse-proxy-basics]]). A proxied request in progress takes two.
- **Each listening socket the worker watches**, one per `listen` address and port, and **one for the channel** to the master. nginx checks this when it reads the configuration: in `ngx_event_init_conf()`, "there should be at least one connection for each listening socket, plus an additional connection for channel", or it stops with `worker_connections are not enough for N listening sockets`.

A server's capacity is roughly the workers times `worker_connections`, and half of that as a proxy. Every slot is also a **file descriptor**, and so is every file being sent, every log file and every temporary file. The kernel limits how many descriptors a process may have: `RLIMIT_NOFILE`, the number `ulimit -n` shows. `worker_rlimit_nofile` "changes the limit on the maximum number of open files (`RLIMIT_NOFILE`) for worker processes. Used to increase the limit without restarting the main process."

Two limits, two failures. A private nginx shows both, small enough to fill by hand.

## A private nginx with eight slots

As in [[installing-and-running]], it runs as the learner on 127.0.0.1:8093 with its files under `~/lab/conn`, one worker, and a folder whose files go out at 16 KB a second:

```console runnable
$ mkdir -p ~/lab/conn/logs ~/lab/conn/temp ~/lab/conn/site/slow; head -c 65536 /dev/urandom > ~/lab/conn/site/slow/64k.bin; echo conn > ~/lab/conn/site/index.html; ls -l ~/lab/conn/site/slow
total 64
-rw-r--r-- 1 learner learner 65536 Nov 17 10:00 64k.bin
```

```sh runnable
tee ~/lab/conn/nginx.conf > /dev/null <<'EOF'
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log notice;

events {
    worker_connections  8;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
    access_log    logs/access.log;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen  127.0.0.1:8093;
        root    /home/learner/lab/conn/site;

        location /slow/ {
            limit_rate 16k;
        }
    }
}
EOF
```

- **`worker_connections 8`**: eight slots. One goes to the listening socket and one to the channel, which leaves six for clients.
- **`error_log logs/error.log notice`**: the stock level, which includes the start-up lines below.
- **`limit_rate 16k`** under `/slow/`: each 64 KB download takes about three seconds and holds its connection, and its file, for that long ([[rate-and-connection-limits]]).

```console runnable
$ nginx -p ~/lab/conn -c nginx.conf -e logs/error.log; i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8093/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep -E 'event method|getrlimit' ~/lab/conn/logs/error.log; w=$(pgrep -P "$(cat ~/lab/conn/logs/nginx.pid)"); grep 'open files' /proc/$w/limits; ls /proc/$w/fd | wc -l
2026/11/17 10:00:10 [notice] 2400#2400: using the "epoll" event method
2026/11/17 10:00:10 [notice] 2400#2400: getrlimit(RLIMIT_NOFILE): 1048576:1048576
Max open files            1048576              1048576              files
9
```
<!-- capture: the two notice lines, the worker's soft and hard limits (they depend on the container runtime) and its count of open descriptors -->

- **`getrlimit(RLIMIT_NOFILE): 1048576:1048576`**: nginx logs the **soft** and **hard** open-file limits it started with, at `notice`, from `ngx_os_status()`. The soft limit is the one enforced; the hard limit is how far a process without privileges may raise its soft limit.
- **`/proc/PID/limits`**: the kernel's view of a process's limits; **`Max open files`** with its soft limit, hard limit and unit. The worker inherited the learner's limits, since nothing changed them.
- **`ls /proc/$w/fd | wc -l`**: the descriptors the idle worker already holds, before any client: standard input and output, the logs, the listening socket, the channel, the epoll instance and its eventfds ([[what-nginx-is]] named each).

## worker_connections are not enough

Six slow downloads take the six free slots. A seventh request comes while they run:

```console runnable
$ (for i in $(seq 1 6); do curl -sS -m 20 -o /dev/null -w '%{http_code} ' http://127.0.0.1:8093/slow/64k.bin & done; i=0; until [ "$(ss -Htn state established '( sport = :8093 )' | wc -l)" -ge 6 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; curl -sS -m 10 -o /dev/null -w 'seventh: %{http_code}\n' http://127.0.0.1:8093/; wait; echo); grep 'not enough' ~/lab/conn/logs/error.log
curl: (56) Recv failure: Connection reset by peer
seventh: 000
200 200 200 200 200 200
2026/11/17 10:00:21 [alert] 2401#2401: 8 worker_connections are not enough
```
<!-- capture: the seventh request fails at once (curl error 56 or 52), the six downloads all end with 200, and one alert line -->

- The subshell starts six downloads in the background, waits until six connections to port 8093 are established (**`sport`** is the server's end), sends the seventh request, then `wait`s for the six.
- **`seventh: 000`** with **`curl: (56) Recv failure: Connection reset by peer`** (or `(52) Empty reply from server`): the kernel had completed the connection, the worker accepted it, found no free slot, and closed it at once. The client gets no HTTP answer at all, not even an error page; nginx has no connection to send one on.
- **`[alert] ... 8 worker_connections are not enough`**: from `ngx_get_connection()`, at `alert`, one of the most severe levels. Search the error log for it after any unexplained refused connections.

When a worker runs low and some of its connections are idle in keep-alive, nginx first closes those to make room, and logs `worker_connections are not enough, reusing connections` at `warn` (`ngx_drain_connections()`). Idle clients then see their connections closed early, which they handle by reconnecting; the `alert` comes only when nothing could be reclaimed.

## Too many open files

Now the other limit. Sixty-four slots, but only sixteen descriptors for the worker:

```console runnable
$ sed -i -e 's/worker_connections  8;/worker_connections  64;/' -e 's/^worker_processes  1;/&\nworker_rlimit_nofile 16;/' ~/lab/conn/nginx.conf; head -n 2 ~/lab/conn/nginx.conf; nginx -p ~/lab/conn -c nginx.conf -e logs/error.log -s reload; m=$(cat ~/lab/conn/logs/nginx.pid); i=0; until [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(pgrep -c -P $m)" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; w=$(pgrep -P $m); grep 'open files' /proc/$w/limits /proc/$m/limits
worker_processes  1;
worker_rlimit_nofile 16;
/proc/2455/limits:Max open files            16                   16                   files
/proc/2401/limits:Max open files            1048576              1048576              files
```
<!-- capture: the worker at 16 and 16, the master unchanged -->

- **`&`** in sed's replacement is the matched line, so the line is kept and the new one added after it.
- **`nginx ... -s reload`**: the private master reads the file again and starts a new worker. The loop waits until the old one is gone.
- The new worker's soft and hard limits are both **16**: nginx sets both, in `ngx_worker_process_init()`, before it drops privileges. The master keeps its own.

Six downloads again. Each needs two descriptors, the connection and the file:

```console runnable
$ (for i in $(seq 1 6); do curl -sS -m 20 -o /dev/null -w '%{http_code} %{time_total}\n' http://127.0.0.1:8093/slow/64k.bin & done; wait) | awk '{printf "%s after about %d s\n", $1, $2 + 0.5}' | sort | uniq -c; grep -o '\[crit\].*Too many open files)' ~/lab/conn/logs/error.log | sed 's/\*[0-9]* //' | sort -u
      3 200 after about 3 s
      2 200 after about 6 s
      1 500 after about 0 s
[crit] 2455#2455: accept4() failed (24: Too many open files)
[crit] 2455#2455: open() "/home/learner/lab/conn/site/slow/64k.bin" failed (24: Too many open files), client: 127.0.0.1, server: , request: "GET /slow/64k.bin HTTP/1.1", host: "127.0.0.1:8093"
```
<!-- capture: some downloads at about 3 s, some later, possibly a 500; at least one "Too many open files" line, accept4() or open() or both; the counts depend on how many descriptors the worker held -->

- **`awk '{printf ..., $2 + 0.5}'`** rounds each time to whole seconds, and `uniq -c` counts the lines that match.
- **`sed 's/\*[0-9]* //'`** removes the connection numbers so that `sort -u` can fold repeated lines into one.

Error 24 is `EMFILE`, the process's limit, and the worker hit it in two places:

- **`accept4() failed (24: Too many open files)`**: no descriptor for a new connection. nginx stops accepting for `accept_mutex_delay`, 500 ms, and tries again (`ngx_event_accept.c`); meanwhile the connection waits in the kernel's queue. Those clients were served late, **after about 6 s**: they waited for the first downloads to finish and give their descriptors back.
- **`open() "..." failed (24: Too many open files)`**: the connection was accepted, but there was no descriptor left for the file. That request got **500**.

Which of the two you see depends on how many descriptors the worker held before the downloads, so it can differ on your node; either way, the worker held fewer than its 64 slots. `nginx -t` said nothing about it:

```console runnable
$ nginx -p ~/lab/conn -c nginx.conf -e logs/error.log -t; (ulimit -Sn 32; nginx -p ~/lab/conn -c nginx.conf -e logs/error.log -t)
nginx: the configuration file /home/learner/lab/conn/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/conn/nginx.conf test is successful
nginx: the configuration file /home/learner/lab/conn/nginx.conf syntax is ok
nginx: [warn] 64 worker_connections exceed open file resource limit: 16
nginx: configuration file /home/learner/lab/conn/nginx.conf test is successful
```
<!-- capture: no warning with the learner's own limit, the warning under ulimit -Sn 32 -->

The test's check, in `ngx_event_module_init()`, warns only when `worker_connections` is above the **soft limit of the process running the test** and, if `worker_rlimit_nofile` is set, above that too. With the learner's limit, far above 64, the first half is false, and a worker limit of 16 goes unremarked. In the subshell, **`ulimit -Sn 32`** lowered the soft limit to 32 for that one command, and the warning appeared, quoting the worker limit, 16. The warning is a hint, not a guarantee: read a worker's `/proc/PID/limits`.

## Raising both

A reasonable pair for this small server, and the memory the slots cost:

```console runnable
$ ps -o rss= -p $(pgrep -P "$(cat ~/lab/conn/logs/nginx.pid)"); sed -i -e 's/worker_connections  64;/worker_connections  16384;/' -e 's/^worker_rlimit_nofile 16;/worker_rlimit_nofile 32768;/' ~/lab/conn/nginx.conf; nginx -p ~/lab/conn -c nginx.conf -e logs/error.log -s reload; m=$(cat ~/lab/conn/logs/nginx.pid); i=0; until [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(pgrep -c -P $m)" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; w=$(pgrep -P $m); grep 'open files' /proc/$w/limits; ps -o rss= -p $w
 3012
Max open files            32768                32768                files
10284
```
<!-- capture: the limit 32768 and an RSS several megabytes larger after the change; the RSS values vary -->

**`ps -o rss=`** is the worker's resident memory in kilobytes. nginx allocates and initialises an array of connection structures and two event structures each for `worker_connections` slots when a worker starts (`ngx_event_process_init()`), whether or not they are ever used, so the larger setting costs memory at once: several megabytes here, per worker. That is cheap, and it is why `worker_connections` should be sized for the load rather than set to millions.

```console runnable
$ (for i in $(seq 1 6); do curl -sS -m 20 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8093/slow/64k.bin & done; wait) | sort | uniq -c; nginx -p ~/lab/conn -c nginx.conf -e logs/error.log -s quit; i=0; while [ -e ~/lab/conn/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
      6 200
```
<!-- capture: six 200s -->

Six downloads, six 200s, and the private nginx stopped with `-s quit`.

## Sizing them

- **As a proxy**: two descriptors per client request in progress, plus the idle connections each `upstream` group keeps per worker (32 by default), plus temporary files for buffered responses ([[buffering-timeouts-and-errors]]).
- **For static files**: one more per response being sent, and one per entry the open file cache keeps open (the next lessons).
- **Always**: the logs, the listening sockets, the channel and the epoll instance, a dozen or so.

So `worker_rlimit_nofile` at least twice `worker_connections`, plus the open file cache's `max`, is a safe start; gixy's `worker_rlimit_nofile_vs_connections` check asks for the same ([[hardening-nginx]]). `worker_connections` itself follows from the load you measured: the clients at the busiest moment, divided by the workers, with room to spare.

## The limits around nginx

`worker_rlimit_nofile` changes the workers' limit from inside nginx. The master's limit, and the ceiling for everything, come from outside:

```console runnable
$ ulimit -Sn; ulimit -Hn; sudo grep 'open files' /proc/$(cat /run/nginx.pid)/limits; cat /proc/sys/fs/file-nr /proc/sys/fs/nr_open
1048576
1048576
Max open files            1048576              1048576              files
2304	0	9223372036854775807
1048576
```
<!-- capture: the shell's soft and hard limits, the system master's limits, the system-wide counters and nr_open; all depend on the machine and the runtime -->

- **`ulimit -Sn`** and **`ulimit -Hn`**: the shell's soft and hard limits, inherited by everything it starts.
- **The system nginx's master**: started by the lab at boot, it has whatever the container was given.
- **`/proc/sys/fs/file-nr`**: descriptors allocated in the whole system, unused ones (always 0 on current kernels), and the system-wide maximum, `fs.file-max`. **`/proc/sys/fs/nr_open`**: the highest value any process's limit may be set to.

Where those numbers come from depends on how a process was started:

| Started by | Its limit comes from |
| --- | --- |
| A login shell | PAM's `pam_limits`, from `nofile` lines in `/etc/security/limits.conf` |
| systemd | The unit's `LimitNOFILE=`, else `DefaultLimitNOFILE=` in `systemd-system.conf`. [systemd.exec](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): "the hard limit defaults to 524288"; "Typically applications should increase their soft limit to the hard limit on their own", and "Be careful when raising the soft limit above 1024, since select(2) cannot function with file descriptors above 1023". nginx uses epoll, not select |
| A container runtime | The runtime's default or `docker run --ulimit nofile=SOFT:HARD`; [[nginx-in-containers]] |
| nginx's master, for its workers | `worker_rlimit_nofile`, up to the master's hard limit |

A process may set its soft limit up to its hard limit, and lower its hard limit; raising the hard limit needs the `CAP_SYS_RESOURCE` capability ([getrlimit(2)](https://man7.org/linux/man-pages/man2/getrlimit.2.html)). nginx's master runs as root, which on an ordinary machine has it, so `worker_rlimit_nofile` can go above what systemd gave the master; in a container root usually lacks it, and a value above the hard limit fails in each new worker with `setrlimit(RLIMIT_NOFILE, N) failed` at `alert`. `/etc/security/limits.conf` does nothing for a service: it applies to PAM sessions, and nothing logs in to start nginx. nginx's [tuning post](https://www.f5.com/company/blog/nginx/tuning-nginx) names the same two places, the system-wide `fs.file-max` and the per-user `nofile`; on current kernels the system-wide default is far above anything one server needs.

```mistakes
- **Counting `worker_connections` as clients behind a proxy.** Each proxied request takes two, plus the back-end connections kept idle.
- **Raising `worker_connections` and not the open-file limit.** The worker hits `Too many open files` first; raise `worker_rlimit_nofile` with it.
- **Trusting `nginx -t` to catch a low limit.** It compares with the soft limit of the process running the test; read a worker's `/proc/PID/limits`.
- **Editing `/etc/security/limits.conf` for nginx.** It applies to login sessions; a service gets its limits from systemd, the runtime, or `worker_rlimit_nofile`.
- **Setting `worker_connections` to a million "to be safe".** Each slot costs memory in every worker at start-up; size it for the load.
- **Ignoring `[alert]` and `[crit]` lines.** `worker_connections are not enough` and `Too many open files` are the only trace; the clients just see resets, delays or 500s.
```

## Practice

```quiz
id: co-slots
question: A worker with `worker_connections 1024` proxies every request to an `upstream` group. About how many clients can it serve at once?
options:
  - text: About 500, since each request in progress also takes a connection to the back end
    correct: true
  - 1024
  - 2048
  - 1024 per CPU
explain: Every connection a worker opens counts, including those to back ends, and idle cached ones too.
```

```quiz
id: co-minimum
question: "nginx refuses to start with `2 worker_connections are not enough for 2 listening sockets`. What is the smallest value that starts?"
options:
  - text: 3, one per listening socket plus one for the channel
    correct: true
  - 2
  - 4, two per listening socket
  - 512, the default
explain: ngx_event_init_conf requires a slot for each listening socket and one more for the channel.
```

```quiz
id: co-emfile
question: "The error log shows `accept4() failed (24: Too many open files)`. What happened to the client's connection?"
options:
  - text: It waited in the kernel's queue until the worker had a free descriptor and tried again
    correct: true
  - It got a 500 error page
  - It got a 503 error page
  - It was closed with a reset at once
explain: nginx pauses accepting for accept_mutex_delay and retries; a missing descriptor for a file, by contrast, gives the request a 500.
```

```quiz
id: co-silent
question: "`worker_connections 4096; worker_rlimit_nofile 1024;` and the master's soft limit is 1048576. What does `nginx -t` say?"
options:
  - text: Nothing; it warns only when worker_connections exceeds the soft limit of the process running the test
    correct: true
  - A warning that 4096 worker_connections exceed the limit of 1024
  - An error, and nginx refuses to start
  - That worker_rlimit_nofile must be twice worker_connections
explain: Read a worker's /proc/PID/limits instead of trusting the test.
```

```quiz
id: co-limits-conf
question: Why does a nofile line in /etc/security/limits.conf usually not change nginx's limit?
options:
  - text: It is applied by PAM to login sessions, and nginx is started by systemd, a runtime or a script, not a login
    correct: true
  - nginx ignores all limits and sets its own
  - The file only applies to root
  - It needs a reboot
explain: Raise a service's limit with LimitNOFILE=, the runtime's --ulimit, or worker_rlimit_nofile.
```

```task
id: co-raise-limits
title: More connections, and the descriptors to match
goal: |
  Change `/etc/nginx/nginx.conf` so that each worker may hold 4096 connections and 8192 open files. `sudo nginx -t` must not warn. Reload, and leave everything else as it is.
hints:
  - "`worker_connections` is in the `events` block; `worker_rlimit_nofile` goes in the main context, for example right after `worker_processes`."
  - "`sudo sed -i -e 's/worker_connections  *[0-9]*;/worker_connections 4096;/' -e 's/^worker_processes .*/&\\nworker_rlimit_nofile 8192;/' /etc/nginx/nginx.conf`"
  - "Check a worker: `grep 'open files' /proc/$(pgrep -n -P $(cat /run/nginx.pid))/limits`"
setup: |
  sudo sed -i -e '/^worker_rlimit_nofile /d' -e 's/worker_connections  *[0-9]*;/worker_connections  1024;/' /etc/nginx/nginx.conf
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: The configuration has both values
    run: |
      sudo nginx -T 2>/dev/null | grep -E '^\s*(worker_connections|worker_rlimit_nofile)\s' | awk '{print $1, $2}' | sort | paste -sd ' '
    expect: "worker_connections 4096; worker_rlimit_nofile 8192;"
  - name: Every worker has 8192 open files, soft and hard
    run: |
      m=$(cat /run/nginx.pid)
      lim() { for w in $(ps --ppid $m -o pid=); do awk '/^Max open files/ {print $4 "/" $5}' /proc/$w/limits; done | sort -u | paste -sd ' '; }
      i=0; until { [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(lim)" = "8192/8192" ]; } || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      lim
    expect: "8192/8192"
    within: 40
  - name: nginx -t gives no warning
    run: |
      out=$(sudo nginx -t 2>&1)
      echo "$out" | grep -q 'warn' && echo "$out" | grep warn || echo "no warning"
    expect: "no warning"
  - name: nginx still serves
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' http://localhost/ 2>&1
    expect: "200"
solution: |
  sudo sed -i -e 's/worker_connections  *[0-9]*;/worker_connections 4096;/' -e 's/^worker_processes .*/&\nworker_rlimit_nofile 8192;/' /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
```
