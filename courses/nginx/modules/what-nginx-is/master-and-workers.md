---
id: master-and-workers
title: The master and its workers
summary: "nginx is a family of processes: a master that runs as root, reads the configuration, opens the ports and the logs and serves nothing; workers that run as nginx and serve everything; and, once a cache is configured, a cache manager and a cache loader. Read each one with ps and /proc, see the listening socket they all share with ss, kill a worker and watch the master replace it, and start the cache processes."
minutes: 40
objectives:
  - Name nginx's processes (master, workers, cache manager, cache loader) and what each one does
  - Read the process tree, the users and the privileges with `ps` and `/proc/PID/status`
  - Show with `ss` that the master opens the listening socket and every worker holds it
  - Kill a worker and read in the error log how the master replaced it
  - Start the cache manager and loader with `proxy_cache_path`, and say what each one does with its parameters
sources:
  - title: "nginx: Beginner's Guide"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: Core functionality (user, pid, worker_processes)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: proxy_cache_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_path
  - title: "The Architecture of Open Source Applications: nginx process roles"
    url: https://aosabook.org/en/v2/nginx.html
  - title: "nginx source: ngx_process_cycle.c"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process_cycle.c
  - title: "nginx source: ngx_process.c"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process.c
resources:
  - title: "Inside NGINX: How We Designed for Performance & Scale"
    url: https://blog.nginx.org/blog/inside-nginx-how-we-designed-for-performance-scale
    kind: article
    note: "\"The worker processes do all of the work!\": the same process roles, with diagrams."
  - title: "proc_pid_status(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_status.5.html
    kind: reference
    note: "Every field of /proc/PID/status, Uid and CapEff included."
---

## The process tree

The [Beginner's Guide](https://nginx.org/en/docs/beginners_guide.html) puts it in four sentences: "nginx has one master process and several worker processes. The main purpose of the master process is to read and evaluate configuration, and maintain worker processes. Worker processes do actual processing of requests." The number of workers "may be fixed for a given configuration or automatically adjusted to the number of available CPU cores".

```console runnable
$ ps -o pid,ppid,user,group,stat,rss,args --forest -C nginx
    PID    PPID USER     GROUP    STAT   RSS COMMAND
   1200       1 root     root     Ss    2356 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
   1201    1200 nginx    nginx    S     3480  \_ nginx: worker process
   1202    1200 nginx    nginx    S     3480  \_ nginx: worker process

$ cat /run/nginx.pid; grep -E '^(user|worker_processes|pid)' /etc/nginx/nginx.conf
1200
user  nginx;
worker_processes  auto;
pid        /run/nginx.pid;
```
<!-- capture: the master's command line (how the lab's start hook ran it), its PPID, the number of workers, and that the three nginx.conf lines are spelled as shown -->

- **`-C nginx`** selects the processes whose command name is `nginx`, and **`--forest`** draws each child under its parent with `\_`.
- **PID** and **PPID**: the workers' parent is the master. The master's parent is `1`: nginx forks itself into the background when it starts (`daemon on`, the default) and the process that started it exits, so the master is adopted by the node's first process.
- **USER** and **GROUP**: the master runs as `root`, the workers as **`nginx`**, the account the `user nginx;` line names. With no group given, `user` takes "a group whose name equals that of user" ([user](https://nginx.org/en/docs/ngx_core_module.html#user)).
- **STAT**: `S` is asleep, waiting for something to happen, which is where a server spends its life; the `s` on the master marks it as the leader of its own session, which a daemon makes itself.
- **RSS**: the memory in RAM, in KiB; a few MiB each.
- **COMMAND**: nginx rewrites each process's title to say what it is. The master's keeps the command line it was started with; `-c` names the configuration file.
- **`/run/nginx.pid`**, set by the `pid` directive, holds the master's PID. `nginx -s` and any script that signals nginx read it there.
- **`worker_processes auto`** starts one worker per CPU; this node has two, so two workers.

## Who has root

```console runnable
$ m=$(cat /run/nginx.pid); w=$(pgrep -n -P "$m" -f 'worker process'); grep -E '^(Uid|Gid|CapEff)' /proc/$m/status /proc/$w/status; id nginx
/proc/1200/status:Uid:	0	0	0	0
/proc/1200/status:Gid:	0	0	0	0
/proc/1200/status:CapEff:	00000000a80425fb
/proc/1202/status:Uid:	101	101	101	101
/proc/1202/status:Gid:	101	101	101	101
/proc/1202/status:CapEff:	0000000000000000
uid=101(nginx) gid=101(nginx) groups=101(nginx)
```
<!-- capture: the nginx uid and gid; the master's CapEff (the container's capability set, or 000001ffffffffff on a privileged node); the worker's CapEff all zeros -->

- **`pgrep -n -P "$m" -f 'worker process'`**: the newest (`-n`) child of the master (`-P`) whose command line has `worker process`.
- **`Uid`** and **`Gid`** are four numbers: the real, effective, saved and filesystem IDs. The master's are all `0`, root. The worker's are all the `nginx` account's, so it cannot become root again.
- **`CapEff`** is the set of capabilities the process may use now, as a bit mask in hex: the master has root's, the worker has **none**. A bug in a worker, the code that parses what strangers send, runs as an account that can read the web root and write the logs and little else.

## What the master does

From the [AOSA chapter](https://aosabook.org/en/v2/nginx.html), the master:

- reads and validates the configuration;
- creates, binds and closes sockets;
- starts, terminates and maintains the configured number of workers;
- reconfigures "without service interruption", the next lesson's reload;
- controls "non-stop binary upgrades (starting new binary and rolling back if necessary)", which [[reloads-and-upgrades]] does;
- re-opens the log files.

It serves no request: it spends its time asleep, waiting for a signal. The workers handle the client connections, the proxying, the filtering and nearly everything else. "The worker processes do all of the work!", as nginx's own blog put it ([Inside NGINX](https://blog.nginx.org/blog/inside-nginx-how-we-designed-for-performance-scale)).

### The master opens the port

Port 80 is below 1024, and only root (or a process with `CAP_NET_BIND_SERVICE`) may bind it. The master binds it before it starts the workers, and each worker gets the socket by inheritance when it is forked:

```console runnable
$ sudo ss -ltnp 'sport = :80'
State  Recv-Q Send-Q Local Address:Port Peer Address:PortProcess
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*    users:(("nginx",pid=1202,fd=6),("nginx",pid=1201,fd=6),("nginx",pid=1200,fd=6))
```
<!-- capture: one LISTEN socket on 0.0.0.0:80, Send-Q 511, held by the master and every worker under the same fd number -->

- **`-l`** lists listening sockets, **`-t`** TCP, **`-n`** numbers, **`-p`** the processes that hold them; `'sport = :80'` keeps port 80.
- **State `LISTEN`**: a socket that accepts connections. **Recv-Q**, for a listening socket, is the number of connections the kernel has completed and that wait for a worker to accept them: 0. **Send-Q** is the most that may wait, the backlog: **511**, nginx's default on Linux ("By default, `backlog` is set to ... 511 on other platforms", [listen](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen)).
- **`0.0.0.0:80`**: every IPv4 address of the node, from `listen 80;` in `conf.d/default.conf`. **`0.0.0.0:*`**: any client.
- **`users:`** lists **one socket held by three processes**, each under the same file descriptor, `fd=6`: the master, which opened it, and the workers, which inherited it. Every worker accepts on the same socket, and the kernel gives each new connection to one of them.

So a worker serving port 80 needs no privilege at all, and the master keeps the socket open across reloads: no connection is refused while workers change.

## The master keeps the workers alive

A worker that dies, from a bug, an out-of-memory kill or a signal, is replaced by the master at once. Kill one with `SIGKILL`, which it cannot catch:

```console runnable
$ m=$(cat /run/nginx.pid); n=$(ps --ppid "$m" -o args= | grep -cx 'nginx: worker process'); w=$(pgrep -n -P "$m" -f 'worker process'); echo "$n workers; killing $w"; sudo kill -9 "$w"
2 workers; killing 1202

$ i=0; until [ "$(ps --ppid "$m" -o args= | grep -cx 'nginx: worker process')" -eq "$n" ] && [ ! -d "/proc/$w" ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,etimes,args --ppid "$m"; tail -n 4 /var/log/nginx/error.log
    PID    PPID ELAPSED COMMAND
   1201    1200     412 nginx: worker process
   1250    1200       0 nginx: worker process
2026/11/16 10:20:01 [notice] 1200#1200: signal 17 (SIGCHLD) received from 1202
2026/11/16 10:20:01 [alert] 1200#1200: worker process 1202 exited on signal 9
2026/11/16 10:20:01 [notice] 1200#1200: start worker process 1250
2026/11/16 10:20:01 [notice] 1200#1200: signal 29 (SIGIO) received
```
<!-- capture: the four lines and their order; the ELAPSED of the new worker is 0 or 1 -->

- **`ps -o args= --ppid "$m"`** prints only the command lines of the master's children, with no header (`args=`), and **`grep -cx`** counts the lines that are exactly `nginx: worker process`.
- **`[ ! -d "/proc/$w" ]`** is true once the killed process is gone: every process has a directory under `/proc`. The loop waits, five seconds at most, until there are as many workers as before and the killed one has gone.
- **ELAPSED** (`etimes`) is how long each process has run, in seconds: the old worker for minutes, the new one for none.

The error log, at the `notice` level the stock `error_log /var/log/nginx/error.log notice;` line sets, tells the story. Each line is the time, the level in brackets, the PID and thread of the process that wrote it (`1200#1200`, the master), and the message:

| Line | What happened |
| --- | --- |
| `signal 17 (SIGCHLD) received from 1202` | The kernel told the master a child had ended; `from` names it |
| `[alert] ... worker process 1202 exited on signal 9` | The master read how it ended: killed by signal 9, `SIGKILL`. A worker that ends on a signal is logged at `alert`, two levels above `error` (`crit` is between) |
| `start worker process 1250` | The master forked a replacement with the same configuration |
| `signal 29 (SIGIO) received` | The master and each worker talk over a pair of sockets, a **channel**, set to signal the master when there is something to read: here, the dead worker's end closing |

Connections that the killed worker held were cut; every other connection, and every new one, carried on.

## Two more processes for the cache

When the configuration has a disk cache, the master starts two more processes. The AOSA chapter: the **cache loader** is "responsible for checking the on-disk cache items and populating nginx's in-memory database with cache metadata", and "exits when everything is clean and ready for use"; the **cache manager** is "mostly responsible for cache expiration and invalidation", "stays in memory during normal nginx operation" and is restarted by the master if it fails.

A cache is declared with [`proxy_cache_path`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_cache_path) in the `http` block, and the files in `conf.d` are read inside it. Nothing has to use the cache for the processes to start:

```console runnable
$ sudo tee /etc/nginx/conf.d/cache.conf > /dev/null <<'EOF'
> proxy_cache_path /var/cache/nginx/lab levels=1:2 keys_zone=lab:10m
>                  max_size=100m inactive=10m;
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until ps -C nginx -o args= | grep -q 'cache loader' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,user,args --forest -C nginx; sudo ls -ld /var/cache/nginx/lab
    PID    PPID USER     COMMAND
   1200       1 root     nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
   1301    1200 nginx     \_ nginx: worker process
   1302    1200 nginx     \_ nginx: worker process
   1303    1200 nginx     \_ nginx: cache manager process
   1304    1200 nginx     \_ nginx: cache loader process
drwx------ 2 nginx root 4096 Nov 16 10:30 /var/cache/nginx/lab
```
<!-- capture: the cache manager and loader are children of the master and run as nginx; old workers may still show as "worker process is shutting down" for a moment; the owner and mode of the directory -->

- **`sudo tee FILE > /dev/null <<'EOF'`** writes the lines up to `EOF` into a file only root may write; `> /dev/null` keeps `tee` from echoing them, and the quotes around `'EOF'` stop the shell from expanding anything inside. A directive may run over several lines: it ends at its `;`.
- **`sudo nginx -t && sudo nginx -s reload`**: test the whole configuration, and only if it passes, tell the master to load it. The next lesson reads a reload line by line.
- **`/var/cache/nginx/lab`** is where the cached responses will live. The master created it, `drwx------`, and gave it to `nginx`, so the processes that run as `nginx` can use it and nobody else can read it.
- **`levels=1:2`**: two levels of subdirectories under it, named after the end of each key's MD5 hash, so no directory holds too many files.
- **`keys_zone=lab:10m`**: a shared memory zone named `lab`, 10 MiB, for the keys and what is known about each cached item. "One megabyte zone can store about 8 thousand keys." Every worker sees the same zone.
- **`max_size=100m`**: the most the cache may take on disk; **`inactive=10m`**: an item nobody asked for in 10 minutes is removed "regardless of their freshness" (the default is also 10 minutes).

What the two processes do with that:

| Process | When it runs | What it does | Its parameters (defaults) |
| --- | --- | --- | --- |
| **cache loader** | Started with the workers; "a minute after the start" it begins, and exits when done | Reads the items already on disk into the `keys_zone`, so a restart does not forget the cache; it works in iterations so as not to load the disk | `loader_files` (100 items an iteration), `loader_threshold` (200 ms an iteration), `loader_sleep` (50 ms between) |
| **cache manager** | All the time | Removes the least recently used data when the cache is over `max_size` or the disk has less than `min_free` (1.19.1) free, and items left `inactive` | `manager_files` (100), `manager_threshold` (200 ms), `manager_sleep` (50 ms), since 1.11.5 |

In nginx's source the loader's start is a 60-second timer, so a minute after each start or reload it does its work and goes:

```console runnable
$ i=0; while ps -C nginx -o args= | grep -q 'cache loader' && [ $i -lt 90 ]; do i=$((i+1)); sleep 1; done; ps -o pid,ppid,args --ppid "$(cat /run/nginx.pid)"; grep -E 'cache (manager|loader) process|http file cache' /var/log/nginx/error.log | tail -n 4
    PID    PPID COMMAND
   1301    1200 nginx: worker process
   1302    1200 nginx: worker process
   1303    1200 nginx: cache manager process
2026/11/16 10:30:00 [notice] 1200#1200: start cache manager process 1303
2026/11/16 10:30:00 [notice] 1200#1200: start cache loader process 1304
2026/11/16 10:31:00 [notice] 1304#1304: http file cache: /var/cache/nginx/lab 0.000M, bsize: 4096
2026/11/16 10:31:00 [notice] 1200#1200: cache loader process 1304 exited with code 0
```
<!-- capture: the loader is gone after about 60 s; the "http file cache" line and its numbers; the four lines in this order -->

The wait takes about a minute. The loader logged what it found, an empty cache of `0.000M` in blocks of 4096 bytes, and exited with code 0; the master logs a normal end at `notice`, not `alert`. The manager stays. [[proxy-caching]] fills this cache, and [[caching-in-depth]] comes back to both processes.

Those are all the processes nginx runs. A binary upgrade briefly adds a second master and its workers, and every `nginx -s` command is a short process of its own that reads the configuration, signals the master and exits.

```mistakes
- **Looking for requests in the master.** It serves none; its log lines are about signals, workers and configuration.
- **Giving the workers root to fix a permission.** Change the files' owner or group instead; the workers run as `nginx` on purpose.
- **Killing the master to restart one stuck worker.** Kill the worker; the master starts another with the same configuration.
- **Waiting for the cache loader right after a reload.** It starts its work a minute later, and is meant to end.
```

## Practice

```quiz
id: mw-port
question: How can a worker running as nginx accept connections on port 80?
options:
  - It is given CAP_NET_BIND_SERVICE
  - text: The master, running as root, opened the socket before forking the workers, and they inherited it
    correct: true
  - Each worker binds port 80 with SO_REUSEPORT
  - The master accepts and passes each connection to a worker
explain: "`ss -ltnp` shows the one listening socket held by the master and every worker under the same fd."
```

```quiz
id: mw-alert
question: 'The error log says "[alert] 1200#1200: worker process 1305 exited on signal 11". What happened?'
options:
  - The master crashed
  - text: A worker crashed with a segmentation fault, and the master, PID 1200, logged it
    correct: true
    why: Signal 11 is SIGSEGV; the next line should be the master starting a replacement.
  - The configuration was reloaded
  - A client was disconnected
explain: The PID after the level is the process that wrote the line, here the master.
```

```quiz
id: mw-loader
question: Which process reads what is already in a disk cache into memory after a restart, then exits?
options:
  - The cache manager
  - text: The cache loader
    correct: true
  - The master
  - Each worker, on the first request
explain: The cache manager stays and keeps the cache within max_size and inactive.
```

```task
id: mw-respawn
title: Replace a worker
goal: |
  Kill one nginx worker with `SIGKILL` and let the master replace it. When you are done, nginx has as many workers as before, and its error log says why one ended.
setup: |
  mkdir -p /home/learner/lab
  ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -cx 'nginx: worker process' > /home/learner/lab/.workers-before
hints:
  - "`pgrep -n -P \"$(cat /run/nginx.pid)\" -f 'worker process'` gives the newest worker's PID."
  - "`sudo kill -9 PID`: only root may signal a process of the nginx account."
checks:
  - name: The master logged a worker killed by signal 9
    run: |
      m=$(cat /run/nginx.pid)
      grep -qE "\[alert\] $m#$m: worker process [0-9]+ exited on signal 9" /var/log/nginx/error.log && echo logged || echo "no worker killed by signal 9 in the error log"
    expect: logged
  - name: nginx has as many workers as before
    run: |
      n=$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -cx 'nginx: worker process')
      b=$(cat /home/learner/lab/.workers-before 2>/dev/null)
      [ "$n" = "$b" ] && echo "as many as before" || echo "$n workers now, ${b:-unknown} before"
    expect: as many as before
    within: 20
solution: |
  sudo kill -9 "$(pgrep -n -P "$(cat /run/nginx.pid)" -f 'worker process')"
```

```task
id: mw-cache-processes
title: Start the cache processes
goal: |
  Declare a disk cache named `shop` in `/var/cache/nginx/shop`, with two directory levels (`1:2`), a 5 MiB keys zone, a 50 MiB limit and items dropped after 30 minutes unused, in `/etc/nginx/conf.d/shop-cache.conf`. Test and reload, so that nginx runs a cache manager.
hints:
  - "`proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:5m max_size=50m inactive=30m;`"
  - "`sudo nginx -t && sudo nginx -s reload`"
checks:
  - name: A cache manager runs as nginx, started after the file was written
    run: |
      m=$(cat /run/nginx.pid); c=$(pgrep -n -P "$m" -f '[c]ache manager')
      f=$(stat -c %Y /etc/nginx/conf.d/shop-cache.conf 2>/dev/null || echo 0)
      if [ -z "$c" ]; then echo "no cache manager runs"; exit 0; fi
      s=$(( $(date +%s) - $(ps -o etimes= -p "$c") ))
      u=$(ps -o user= -p "$c" | tr -d ' ')
      [ "$f" -gt 0 ] && [ "$s" -ge "$f" ] && echo "$u, after the file" || echo "$u, but the cache manager is older than shop-cache.conf: reload nginx"
    expect: nginx, after the file
    within: 20
  - name: The cache directory belongs to nginx, mode 700
    run: sudo stat -c '%U %a' /var/cache/nginx/shop 2>&1
    expect: nginx 700
    within: 20
  - name: The configuration declares the cache
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*proxy_cache_path' | grep -o 'keys_zone=shop:5m'
    expect: keys_zone=shop:5m
solution: |
  sudo tee /etc/nginx/conf.d/shop-cache.conf > /dev/null <<'EOF'
  proxy_cache_path /var/cache/nginx/shop levels=1:2 keys_zone=shop:5m max_size=50m inactive=30m;
  EOF
  sudo nginx -t && sudo nginx -s reload
```
