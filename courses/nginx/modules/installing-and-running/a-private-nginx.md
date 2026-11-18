---
id: a-private-nginx
title: A private nginx
summary: "Build a second nginx in ~/lab/site, run by the learner on 127.0.0.1:8092 with no sudo, beside the system one. Learn how the prefix and the configuration file's directory resolve relative paths, which paths nginx.org's package compiled in as absolute ones that -p cannot move, and so why the configuration names its own pid file, error and access logs and temporary folders, and why it starts with -e. Then stop it with the same -p and -c, and see what happens without the -c."
minutes: 40
objectives:
  - Say how `-p` and `-c` set the prefix and the configuration file, and what relative paths resolve against
  - Name the paths the package compiled in, which `-p` does not move, and what each breaks for a user who is not root
  - Write a configuration that sets `pid`, `error_log`, `access_log` and the five temporary folders under the prefix
  - Start it with `-e`, and say what `-e` replaces
  - Read the private nginx's processes, socket, response and logs
  - Stop it with the same `-p` and `-c`, and say what `-s` does without `-c`
sources:
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx: Core functionality (pid, error_log, user)"
    url: https://nginx.org/en/docs/ngx_core_module.html
  - title: "nginx: client_body_temp_path"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_temp_path
  - title: "nginx: proxy_temp_path"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_path
  - title: "nginx: access_log"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html#access_log
  - title: "nginx source: src/core/nginx.c (ngx_process_options)"
    url: https://github.com/nginx/nginx/blob/master/src/core/nginx.c
  - title: "nginx-unprivileged images"
    url: https://github.com/nginx/docker-nginx-unprivileged
resources:
  - title: "nginx: fastcgi_temp_path, uwsgi_temp_path and scgi_temp_path"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_temp_path
    kind: reference
    note: "The three other temporary folders, with the same syntax as proxy_temp_path."
---

## Why a second nginx

The system nginx belongs to root: its master starts as root, its files are root's, and every change to it goes through `sudo` and a reload that every visitor gets. A second nginx, started by an ordinary user from a folder of their own, changes none of that. The lessons of this course use one whenever they need to stop, kill or restart an nginx without touching the one on ports 80 and 443, and the same setup runs nginx in a container as a user that is not root, as F5's [nginx-unprivileged](https://github.com/nginx/docker-nginx-unprivileged) images do, or in a test suite.

It takes two switches and a configuration written for it. This lesson builds one in `~/lab/site`, listening on `127.0.0.1:8092`.

## The prefix and the configuration file

`-p prefix` sets "nginx path prefix, i.e. a directory that will keep server files"; `-c file` names the configuration file. nginx resolves every relative path by one of two bases ([nginx.c](https://github.com/nginx/nginx/blob/master/src/core/nginx.c) sets both before it reads anything):

| Base | Set by | Used for |
| --- | --- | --- |
| The **prefix** | `-p`, or `--prefix=/etc/nginx` compiled in | `-c` itself when relative, and the paths nginx writes or serves from: `pid`, `error_log`, `access_log`, `root`, the temporary folders, `load_module` |
| The **configuration's directory** | The directory of the `-c` file | `include`, and the files it reads as configuration, such as certificates |

So `nginx -p ~/lab/site -c nginx.conf` reads `~/lab/site/nginx.conf`, and both bases are `~/lab/site/`: every relative path in that file means a path under it.

## What -p does not move

`-p` changes the base of relative paths, and nothing else. The paths nginx.org's package compiled in are absolute, so they stay where they are whatever `-p` says, as the previous lesson's `nginx -V` listed them:

| Compiled in | Default of | Why a learner's nginx cannot use it |
| --- | --- | --- |
| `--conf-path=/etc/nginx/nginx.conf` | the configuration file, without `-c` | It is the system nginx's |
| `--error-log-path=/var/log/nginx/error.log` | the log nginx opens before it reads the configuration, and `error_log` | Owner `nginx`, mode 640: the learner can read it, not write it |
| `--pid-path=/run/nginx.pid` | `pid` | `/run` is root's, and the file names the system master |
| `--http-log-path=/var/log/nginx/access.log` | `access_log` | As the error log |
| `--http-client-body-temp-path=/var/cache/nginx/client_temp`, and four more | `client_body_temp_path`, `proxy_temp_path`, `fastcgi_temp_path`, `uwsgi_temp_path`, `scgi_temp_path` | Mode 700, owner `nginx` |

The [docs](https://nginx.org/en/docs/ngx_core_module.html) give `pid`'s default as `pid logs/nginx.pid;` and `error_log`'s as `error_log logs/error.log error;`: those are a plain source build's, relative to its prefix, `/usr/local/nginx`. A package's build replaces them, and `nginx -V` shows with what. A private nginx therefore names every one of these itself, relative to its prefix, and passes `-c`.

## Build it

```console runnable
$ mkdir -p ~/lab/site/logs ~/lab/site/temp ~/lab/site/html; echo site > ~/lab/site/html/index.html

$ tee ~/lab/site/nginx.conf > /dev/null <<'EOF'
> # a private nginx: every relative path is under the prefix, ~/lab/site
> worker_processes  1;
> pid        logs/nginx.pid;
> error_log  logs/error.log notice;
>
> events {
>     worker_connections  64;
> }
>
> http {
>     include       /etc/nginx/mime.types;
>     default_type  application/octet-stream;
>     access_log    logs/access.log;
>
>     client_body_temp_path  temp/client_body;
>     proxy_temp_path        temp/proxy;
>     fastcgi_temp_path      temp/fastcgi;
>     uwsgi_temp_path        temp/uwsgi;
>     scgi_temp_path         temp/scgi;
>
>     server {
>         listen  127.0.0.1:8092;
>         root    html;
>     }
> }
> EOF
```

No `sudo` anywhere: the folder and the file are the learner's. The `logs` and `temp` folders must exist first, because nginx creates files and the last folder of a path, never the folders above it. What each line does:

- **`worker_processes 1;`**: one worker is plenty for a test; without the line the default is also 1.
- **[`pid`](https://nginx.org/en/docs/ngx_core_module.html#pid) `logs/nginx.pid;`**: `pid file;`, in the `main` context, "Defines a file that will store the process ID of the main process": here `~/lab/site/logs/nginx.pid`.
- **`error_log logs/error.log notice;`**: the running nginx's error log, at level `notice` and above, so its starts and signals are logged ([[logging]] covers the levels).
- **`events { worker_connections 64; }`**: the `events` block must exist, even empty; 64 connections per worker is plenty here.
- **`include /etc/nginx/mime.types;`** and **`default_type`**: the system's table of `Content-Type`s, readable by everyone, by its absolute path. A relative `include mime.types;` would look in `~/lab/site/`, the configuration's directory.
- **`access_log logs/access.log;`**: the access log, in the default `combined` format. Without this line nginx would open the compiled-in `/var/log/nginx/access.log`.
- **[`client_body_temp_path`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_temp_path) `temp/client_body;`**: `client_body_temp_path path [level1 [level2 [level3]]];`, in `http`, `server` or `location`, "Defines a directory for storing temporary files holding client request bodies", the bodies too big for memory. **[`proxy_temp_path`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_temp_path)**, "for storing temporary files with data received from proxied servers", and **`fastcgi_temp_path`**, **`uwsgi_temp_path`** and **`scgi_temp_path`**, the same for the other kinds of back end, take the same form. The levels split a busy folder into subfolders, and are not needed here. The master creates each folder when it starts.
- **`listen 127.0.0.1:8092;`** and **`root html;`**: one server, on the loopback address only, serving `~/lab/site/html`. The lab's ports 8092 to 8099 are free for private nginx instances.

No `user` line: a process that is not root cannot switch to another user, and nginx would only warn that the directive "makes sense only if the master process runs with super-user privileges, ignored".

## Test it, and the -e switch

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -t
nginx: [alert] could not open error log file: open() "/var/log/nginx/error.log" failed (13: Permission denied)
nginx: the configuration file /home/learner/lab/site/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/site/nginx.conf test is successful
```

The configuration is fine; the alert is not about it. Before nginx has read a line of the configuration, it opens the error log compiled into it, so it can report what goes wrong while reading; that is `/var/log/nginx/error.log`, and the learner may not write it. nginx falls back to the terminal and carries on. It does this on every start, test and signal, so `-e` (1.19.5) names "an alternative error log file to store the log instead of a default file", relative to the prefix like the rest, or `stderr` for the terminal:

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -t
nginx: the configuration file /home/learner/lab/site/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/site/nginx.conf test is successful

$ ls -l ~/lab/site/logs
total 0
-rw-r--r-- 1 learner learner 0 Nov 16 10:00 error.log
-rw-r--r-- 1 learner learner 0 Nov 16 10:00 nginx.pid
```
<!-- capture: that -t leaves an empty nginx.pid (it checks it can create the pid file) and an empty error.log -->

`-e` and `error_log` do two jobs: `-e` is the log of the moments before the configuration is read, and of commands such as `-t` and `-s`; `error_log` is the log of the running nginx. The test checked it could create the pid file, and left it there, empty. An empty pid file names no process; starting nginx fills it.

## Start it, and look at it

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log; echo "exit $?"
exit 0

$ ps -o pid,ppid,user,args -C nginx
    PID    PPID USER     COMMAND
   1200       1 root     nginx: master process /usr/sbin/nginx
   1201    1200 nginx    nginx: worker process
   1202    1200 nginx    nginx: worker process
   2401       1 learner  nginx: master process nginx -p /home/learner/lab/site -c nginx.conf -e logs/error.log
   2402    2401 learner  nginx: worker process
```
<!-- capture: the two nginx trees: the system one (root master, nginx workers) and the private one (learner master and worker, PPID 1 after it daemonized) -->

The command printed nothing and returned at once: nginx became a daemon (this module's last lesson shows how) and the shell got its prompt back. Two nginx families run now. The system one has a root master and `nginx` workers. The private one is the learner's from top to bottom, one master and the one worker it was told to start; its title repeats the command line, with `~` already expanded by the shell.

```console runnable
$ ss -ltnp 'sport = :8092'
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port Process
LISTEN 0      511        127.0.0.1:8092       0.0.0.0:*     users:(("nginx",pid=2402,fd=6),("nginx",pid=2401,fd=6))

$ curl -sS -m 10 -i http://127.0.0.1:8092/
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:00:05 GMT
Content-Type: text/html
Content-Length: 5
Last-Modified: Mon, 16 Nov 2026 10:00:00 GMT
Connection: keep-alive
ETag: "6738a8e0-5"
Accept-Ranges: bytes

site
```
<!-- capture: the socket's owners and fd, the response headers (Date, Last-Modified and ETag vary) -->

- **`ss -ltnp 'sport = :8092'`**: listening (`-l`) TCP (`-t`) sockets, numeric (`-n`), with their processes (`-p`, which shows the learner's own), on source port 8092. The master opened the socket and the worker holds it too, as with the system nginx in [[what-nginx-is]]. `Send-Q` on a listening socket is its backlog, 511, `listen`'s default.
- **The response**: `200 OK` from `Server: nginx/1.31.8`; `Date`, when it answered; `Content-Type: text/html` from `mime.types` for `.html`; `Content-Length: 5`, the four letters and the newline; `Last-Modified` and `ETag` from the file's time and size, for conditional requests ([[serving-static-content]]); `Connection: keep-alive`, the connection stays open for another request; `Accept-Ranges: bytes`, ranges allowed. The body is `site`.

```console runnable
$ ls ~/lab/site/logs ~/lab/site/temp; cat ~/lab/site/logs/nginx.pid
/home/learner/lab/site/logs:
access.log  error.log  nginx.pid

/home/learner/lab/site/temp:
client_body  fastcgi  proxy  scgi  uwsgi
2401

$ cat ~/lab/site/logs/access.log
127.0.0.1 - - [16/Nov/2026:10:00:05 +0000] "GET / HTTP/1.1" 200 5 "-" "curl/8.18.0"

$ cat ~/lab/site/logs/error.log
2026/11/16 10:00:04 [notice] 2401#2401: using the "epoll" event method
2026/11/16 10:00:04 [notice] 2401#2401: nginx/1.31.8
2026/11/16 10:00:04 [notice] 2401#2401: built by gcc 15.2.0 (Ubuntu 15.2.0-4ubuntu4)
2026/11/16 10:00:04 [notice] 2401#2401: OS: Linux 6.12.54-linuxkit
2026/11/16 10:00:04 [notice] 2401#2401: getrlimit(RLIMIT_NOFILE): 1048576:1048576
2026/11/16 10:00:04 [notice] 2401#2401: start worker processes
2026/11/16 10:00:04 [notice] 2401#2401: start worker process 2402
```
<!-- capture: the logs folder, the five temporary folders the master made, the pid, the access log line and the error log's start lines (the kernel version and the file limit vary) -->

- The master **made the five temporary folders** and **wrote its PID** into the pid file.
- **The access log** has the request in the `combined` format: the client, two empty fields (identity, user), the time, the request line, the status, the body's bytes, the referrer and the user agent.
- **The error log** has the start, at `notice`: the event method, the version, the compiler, the kernel, the open-file limit the master inherited, and the worker it started.

## What each line is for

Take the lines out one at a time, in a second folder, and test after each: the test stops at the first thing it cannot open.

```console runnable
$ mkdir -p ~/lab/bare/logs; printf 'events {}\n' > ~/lab/bare/nginx.conf; nginx -p ~/lab/bare -c nginx.conf -e stderr -t
nginx: the configuration file /home/learner/lab/bare/nginx.conf syntax is ok
2026/11/16 10:01:00 [emerg] 2420#2420: open() "/run/nginx.pid" failed (13: Permission denied)
nginx: configuration file /home/learner/lab/bare/nginx.conf test failed

$ printf 'pid logs/nginx.pid;\nevents {}\nhttp { server { listen 127.0.0.1:8093; } }\n' > ~/lab/bare/nginx.conf; nginx -p ~/lab/bare -c nginx.conf -e stderr -t
nginx: the configuration file /home/learner/lab/bare/nginx.conf syntax is ok
2026/11/16 10:01:05 [emerg] 2421#2421: open() "/var/log/nginx/access.log" failed (13: Permission denied)
nginx: configuration file /home/learner/lab/bare/nginx.conf test failed

$ printf 'pid logs/nginx.pid;\nevents {}\nhttp { access_log logs/access.log; server { listen 127.0.0.1:8093; } }\n' > ~/lab/bare/nginx.conf; nginx -p ~/lab/bare -c nginx.conf -e stderr -t
nginx: the configuration file /home/learner/lab/bare/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/bare/nginx.conf test is successful
```
<!-- capture: the two emerg lines in this order, and that the third test passes without the temporary folders. If /var/cache/nginx is not searchable by the learner (mode 700), the second test fails on mkdir() of /var/cache/nginx/client_temp before the access log, and the paragraph on the temporary folders must say so -->

- **`-e stderr`** sends the log to the terminal, so each failure shows at once, in the log's own format.
- **No `pid`**: the default is the compiled-in `/run/nginx.pid`, which only root may create.
- **No `access_log`** in an `http` block: the compiled-in `/var/log/nginx/access.log`.
- **No temporary folders, and the test passes.** The compiled-in `/var/cache/nginx/client_temp` and the others exist already, made by the system master, so nginx finds nothing to create. The failure would come later and only sometimes: the first request body too big for memory, which the worker writes to a file in a folder only `nginx` may enter, ends in a `500` and a `[crit]` line in the error log. That is why the private configuration sets all five.

## Stop it

`-s` sends a signal to the master it finds through the pid file, and it finds the pid file by reading the configuration. Give `-s` the same `-p` and `-c` the master was started with. Without the `-c`:

```console runnable
$ nginx -p ~/lab/site -e logs/error.log -s quit; echo "exit $?"
nginx: [warn] the "user" directive makes sense only if the master process runs with super-user privileges, ignored in /etc/nginx/nginx.conf:2
nginx: [alert] kill(1200, 3) failed (1: Operation not permitted)
exit 1
```
<!-- capture: the warn and the alert, and that 1200 is the system master's PID -->

With no `-c`, nginx read its compiled-in `/etc/nginx/nginx.conf`, found `pid /run/nginx.pid;`, and tried to send `SIGQUIT` (3) to PID 1200, **the system master**. The kernel refused, because the learner may not signal root's processes, and the private nginx is still running. With `sudo` in front, the same mistake would have shut down the system nginx. Now with the `-c`:

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s quit; echo "exit $?"
exit 0

$ i=0; until [ ! -e ~/lab/site/logs/nginx.pid ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ls ~/lab/site/logs; ps -o pid,user,args -u learner | grep '[n]ginx' || echo "no private nginx left"
access.log  error.log
no private nginx left
```

`-s quit` returned at once, before the master had finished; the loop waits, ten seconds at most, for the master to remove its pid file, which it does as it exits. `grep '[n]ginx'` matches the word nginx without matching its own command line. The next lesson takes the signals apart.

```mistakes
- **Starting a private nginx with `-p` alone.** The configuration file is still the compiled-in `/etc/nginx/nginx.conf`; give `-c`.
- **Leaving out `pid`, `access_log` or the temporary folders.** The compiled-in paths are root's and nginx's, absolute, and `-p` does not move them.
- **Forgetting `-e`.** Every start, test and signal prints an alert about `/var/log/nginx/error.log`.
- **Sending `-s` without the same `-p` and `-c`.** It reads another pid file and signals another nginx; with sudo, the system one.
- **Writing `include mime.types;` in a private configuration.** It resolves against the configuration's directory; name `/etc/nginx/mime.types`.
- **Putting `user` in it.** Only a root master can switch users; nginx warns and ignores it.
```

## Practice

```quiz
id: pn-p-only
question: "A private nginx was started with `nginx -p ~/lab/x -c nginx.conf -e logs/error.log`. Someone stops it with `sudo nginx -p ~/lab/x -s stop`. What happens?"
options:
  - text: "nginx reads /etc/nginx/nginx.conf, finds /run/nginx.pid and stops the system nginx"
    correct: true
  - text: "The private nginx stops"
    why: "Without -c, the configuration file is the compiled-in /etc/nginx/nginx.conf, whose pid file is the system master's."
  - text: "Both stop"
  - text: "nothing: -s needs -e"
explain: "Give -s the same -p and -c the master was started with."
```

```quiz
id: pn-e
question: "Why does every command of a learner's nginx print an alert about /var/log/nginx/error.log unless it has -e?"
options:
  - text: "nginx opens its compiled-in error log before it reads the configuration, and the learner cannot write that file"
    correct: true
  - text: "The configuration's error_log points there"
    why: "The private configuration sets error_log logs/error.log; the alert comes before it is read."
  - text: "The system nginx holds the file locked"
  - text: "The adm group may not write to logs"
    why: "True, but it is the reason the open fails, not the reason nginx tries it."
explain: "-e replaces that first log: a file under the prefix, or stderr."
```

```quiz
id: pn-relative
question: "With `nginx -p /srv/t -c conf/main.conf`, where do `root html;` and `include extra.conf;` point?"
options:
  - text: "/srv/t/html and /srv/t/conf/extra.conf"
    correct: true
  - text: "/srv/t/html and /srv/t/extra.conf"
    why: "include resolves against the configuration file's directory, /srv/t/conf."
  - text: "/srv/t/conf/html and /srv/t/conf/extra.conf"
    why: "root resolves against the prefix."
  - text: "./html and ./extra.conf in the shell's directory"
explain: "The prefix for what nginx serves and writes; the configuration's directory for what it reads as configuration."
```

```quiz
id: pn-temp
question: "A private configuration has no temporary-folder directives, and `nginx -t` passes. What can still go wrong?"
options:
  - text: "A request body too big for memory ends in a 500, because the worker cannot write into nginx's 700 folder"
    correct: true
  - text: "Nothing: the test passed"
    why: "The test only found that the compiled-in folders already exist."
  - text: "nginx refuses to start"
  - text: "Responses are not compressed"
explain: "Set client_body_temp_path and the other four under the prefix."
```

```task
id: pn-mine
title: Your own nginx
goal: |
  Build and start a private nginx, as the learner and without sudo, with its prefix in `~/lab/mine`:

  - it listens on `127.0.0.1:8094` and serves `~/lab/mine/html/index.html`, which says `mine`;
  - its pid file is `~/lab/mine/logs/nginx.pid`, its error and access logs are in `~/lab/mine/logs`;
  - its five temporary folders are `~/lab/mine/temp/client_body`, `proxy`, `fastcgi`, `uwsgi` and `scgi`;
  - it starts with `-e`, so no alert about the system's error log.

  Leave it running.
hints:
  - "Copy the lesson's `~/lab/site/nginx.conf`, with the port changed to 8094."
  - "Make `logs`, `temp` and `html` first: nginx does not create the folders above a file."
  - "`nginx -p ~/lab/mine -c nginx.conf -e logs/error.log`"
checks:
  - name: It answers on 127.0.0.1:8094 with mine
    run: curl -sS -m 5 http://127.0.0.1:8094/
    expect: mine
    within: 20
  - name: The pid file names a master process the learner runs
    run: |
      p=$(cat /home/learner/lab/mine/logs/nginx.pid 2>/dev/null)
      ps -o user=,args= -p "${p:-0}" || echo "no process for the pid file: ${p:-no pid file}"
    match: 'learner +nginx: master process .*'
  - name: The request is in its own access log
    run: |
      curl -sS -m 5 -o /dev/null http://127.0.0.1:8094/
      if grep -q '"GET / HTTP/1.1" 200' /home/learner/lab/mine/logs/access.log 2>/dev/null; then echo logged; else ls -l /home/learner/lab/mine/logs 2>&1; fi
    expect: logged
    within: 10
  - name: Its five temporary folders are under the prefix
    run: |
      for d in client_body proxy fastcgi uwsgi scgi; do [ -d /home/learner/lab/mine/temp/$d ] || echo "missing temp/$d"; done
      echo checked
    expect: checked
solution: |
  mkdir -p ~/lab/mine/logs ~/lab/mine/temp ~/lab/mine/html
  echo mine > ~/lab/mine/html/index.html
  tee ~/lab/mine/nginx.conf > /dev/null <<'EOF'
  worker_processes  1;
  pid        logs/nginx.pid;
  error_log  logs/error.log notice;
  events {
      worker_connections  64;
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
          listen  127.0.0.1:8094;
          root    html;
      }
  }
  EOF
  nginx -p ~/lab/mine -c nginx.conf -e logs/error.log
```
