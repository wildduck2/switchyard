---
id: signals-and-the-pid-file
title: Signals and the pid file
summary: "nginx is controlled with Unix signals sent to its master, whose PID the pid file holds. Read the pid directive and the signals the master and the workers take, see what nginx -s does and how it equals kill with the pid file, reopen logs the way logrotate does, watch a graceful shutdown let a download finish while a fast one cuts it, and follow the pid file from start to exit, through the errors a missing, empty or stale one gives."
minutes: 40
objectives:
  - Read the `pid` directive, the file it names and what reads that file
  - Name the master's signals (TERM, INT, QUIT, HUP, USR1, USR2, WINCH) and the workers', and the `-s` name of each
  - Say what `nginx -s` does step by step, and send the same signals with `kill`
  - Rotate a log with a rename and `reopen`, as logrotate does
  - Show a graceful shutdown finishing a download and a fast one cutting it
  - Read the errors a missing, empty or stale pid file gives, and clean up after a killed master
sources:
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: Beginner's Guide (starting, stopping, and reloading)"
    url: https://nginx.org/en/docs/beginners_guide.html
  - title: "nginx: pid"
    url: https://nginx.org/en/docs/ngx_core_module.html#pid
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "nginx: limit_rate"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate
  - title: "pkg-oss: the log rotation (debian/nginx.logrotate)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.logrotate
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
resources:
  - title: "nginx source: src/os/unix/ngx_process.c (the signal table)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process.c
    kind: reference
    note: "Which signal each -s name sends, and how the master handles each one."
---

## The pid file

[`pid`](https://nginx.org/en/docs/ngx_core_module.html#pid) names the file where the master writes its process ID:

| Syntax | Default | Context |
| --- | --- | --- |
| `pid file;` | `pid logs/nginx.pid;` | `main` |

"Defines a file that will store the process ID of the main process." The default is a source build's; nginx.org's package compiled in `/run/nginx.pid`, and its `nginx.conf` says so too:

```console runnable
$ grep -n '^pid' /etc/nginx/nginx.conf; cat /run/nginx.pid; ps -o pid,user,args -p "$(cat /run/nginx.pid)"
6:pid        /run/nginx.pid;
1200
    PID USER     COMMAND
   1200 root     nginx: master process /usr/sbin/nginx
```
<!-- capture: the line number of pid in the stock file, the master's PID and command line -->

One number, the master's. Everything that controls nginx from outside reads this file: `nginx -s`, logrotate's `postrotate`, a service manager's `PIDFile=`, the lab's own start-up script, a monitoring check. [Controlling nginx](https://nginx.org/en/docs/control.html) starts there: "nginx can be controlled with signals. The process ID of the master process is written to the file `/usr/local/nginx/logs/nginx.pid` by default. This name may be changed at configuration time, or in `nginx.conf` using the pid directive."

## The signals

"The master process supports the following signals":

| Signal | Number on Linux | What the master does | `-s` name |
| --- | --- | --- | --- |
| `TERM`, `INT` | 15, 2 | Fast shutdown | `stop` (sends `TERM`) |
| `QUIT` | 3 | Graceful shutdown | `quit` |
| `HUP` | 1 | "changing configuration, keeping up with a changed time zone (only for FreeBSD and Linux), starting new worker processes with a new configuration, graceful shutdown of old worker processes" | `reload` |
| `USR1` | 10 | Re-opening log files | `reopen` |
| `USR2` | 12 | Upgrading an executable file | none |
| `WINCH` | 28 | Graceful shutdown of worker processes | none |

The workers take `TERM` and `INT` (fast shutdown), `QUIT` (graceful), `USR1` (reopen logs) and `WINCH` ("abnormal termination for debugging", only with `debug_points` set). The page adds that individual workers "can be controlled with signals as well, though it is not required": you signal the master, and it passes the signal on. `USR2` and `WINCH` belong to the binary upgrade, which [[reloads-and-upgrades]] runs with them; `HUP` is the reload [[what-nginx-is]] followed through the error log. The numbers come from `kill -l`:

```console runnable
$ kill -l HUP INT QUIT USR1 USR2 TERM WINCH
1
2
3
10
12
15
28
```

## What nginx -s does

`nginx -s signal` is a small program of its own. It:

1. reads the configuration, `-c` or the compiled-in `/etc/nginx/nginx.conf`, and stops if the configuration is broken;
2. opens the file `pid` names and reads the PID in it;
3. sends that PID the signal, `TERM` for `stop`, `QUIT` for `quit`, `HUP` for `reload` or `USR1` for `reopen`, and exits.

It does not wait for the master to act on it. The [Beginner's Guide](https://nginx.org/en/docs/beginners_guide.html) adds: "This command should be executed under the same user that started nginx", which for the system nginx means root, and shows the other way: "A signal may also be sent to nginx processes with the help of Unix tools such as the `kill` utility. In this case a signal is sent directly to a process with a given process ID", as in `kill -s QUIT 1628`. These two do the same:

```sh
sudo nginx -s reopen
sudo kill -s USR1 "$(cat /run/nginx.pid)"
```

The difference is step 1. `nginx -s` refuses to send anything while the configuration does not parse, even `stop`; `kill` reads nothing and always sends. The previous lesson showed the other consequence: `-s` signals whatever master the configuration it read points at.

## Reopening the logs

```console runnable
$ sudo nginx -s reopen; i=0; until grep -q 'SIGUSR1' /var/log/nginx/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep -A3 'SIGUSR1' /var/log/nginx/error.log
2026/11/16 10:10:00 [notice] 1200#1200: signal 10 (SIGUSR1) received from 2501, reopening logs
2026/11/16 10:10:00 [notice] 1200#1200: reopening logs
2026/11/16 10:10:00 [notice] 1201#1201: reopening logs
2026/11/16 10:10:00 [notice] 1202#1202: reopening logs
```
<!-- capture: the four lines, master first, then each worker -->

The master logs the signal and the PID that sent it, reopens its files, and tells each worker, which does the same. Why this matters: a process writes to an open file, not to a name. Rename the file, and the process writes to the renamed file; only a reopen makes it open the name again. On the private nginx, as the learner:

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
>         location /slow/ {
>             limit_rate  100k;
>         }
>     }
> }
> EOF

$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; echo started
started
```

This is the previous lesson's configuration with one `location` more, which the next section uses. `curl` in the wait loop also made the first request, so the access log has a line.

```console runnable
$ mv ~/lab/site/logs/access.log ~/lab/site/logs/access.log.1; curl -sS -m 10 -o /dev/null http://127.0.0.1:8092/one; ls ~/lab/site/logs; w=$(pgrep -u learner -P "$(cat ~/lab/site/logs/nginx.pid)"); readlink /proc/$w/fd/* | grep access
access.log.1  error.log  nginx.pid
/home/learner/lab/site/logs/access.log.1

$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s reopen; i=0; until [ -e ~/lab/site/logs/access.log ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null http://127.0.0.1:8092/two; grep -c . ~/lab/site/logs/access.log.1 ~/lab/site/logs/access.log
/home/learner/lab/site/logs/access.log.1:2
/home/learner/lab/site/logs/access.log:1
```
<!-- capture: the worker's open access log after the rename, and the line counts: the first request and /one in access.log.1, /two in the new access.log -->

- After the `mv`, the request for `/one` still went to **`access.log.1`**: `readlink /proc/PID/fd/*` shows what each of the worker's open files is now called, and its access log is the renamed one. `pgrep -u learner -P MASTER` finds the master's child, the worker.
- After **`-s reopen`**, the master created `access.log` again and the workers opened it: `/two` went there. `grep -c .` counts the lines that are not empty in each file.
- Renamed and reopened, `access.log.1` is complete and nginx will never write to it again, so it can be compressed or shipped. This is what the package's logrotate file does every day, with `kill -USR1 \`cat /run/nginx.pid\`` in its `postrotate`. "After successful re-opening, the master process closes all open files and sends the message to worker process to ask them to re-open files. Worker processes also open new files and close old files right away." [[logging]] sets up the rotation itself.

## Graceful and fast

`quit` lets the work in progress finish; `stop` does not. A slow download shows the difference. [`limit_rate`](https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate) `100k` in the `/slow/` location sends at most 100 kilobytes a second on each connection ([[rate-and-connection-limits]]), so a 400,000-byte file takes about four seconds:

```console runnable
$ mkdir -p ~/lab/site/html/slow; head -c 400000 /dev/zero | tr '\0' x > ~/lab/site/html/slow/big.txt

$ curl -sS -m 30 -o /dev/null -w '%{http_code} %{size_download}\n' http://127.0.0.1:8092/slow/big.txt > ~/lab/quit.txt 2>&1 &
[1] 2530

$ i=0; until ss -Htn state established '( sport = :8092 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s quit; ps -o pid,args -u learner | grep '[n]ginx'; curl -sS -m 5 http://127.0.0.1:8092/
   2511 nginx: master process nginx -p /home/learner/lab/site -c nginx.conf -e logs/error.log
   2512 nginx: worker process is shutting down
curl: (7) Failed to connect to 127.0.0.1 port 8092 after 0 ms: Could not connect to server

$ wait; cat ~/lab/quit.txt
[1]+  Done                    curl -sS -m 30 -o /dev/null -w '%{http_code} %{size_download}\n' http://127.0.0.1:8092/slow/big.txt > ~/lab/quit.txt 2>&1
200 400000
```
<!-- capture: the worker's "is shutting down" title while the download runs, curl's exact connect error, and the full 400000 bytes -->

- The download runs in the background (`&`), with `-w` printing the status and the bytes received into `~/lab/quit.txt`. The loop waits, four seconds at most, until `ss` shows its connection established on port 8092 (`-H` drops the header).
- **`-s quit`** sent `QUIT`. The master closed the listening socket at once, so a new request is refused (curl's error 7), and asked the worker to shut down gracefully: its title became **`worker process is shutting down`**, and it went on sending.
- **`wait`** returns when the background download ends: **`200 400000`**, the whole file. Then the worker exited, and the master after it.

The same with `stop`:

```console runnable
$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done

$ curl -sS -m 30 -o /dev/null -w '%{http_code} %{size_download}\n' http://127.0.0.1:8092/slow/big.txt > ~/lab/stop.txt 2>&1 &
[1] 2545

$ i=0; until ss -Htn state established '( sport = :8092 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s stop; wait; cat ~/lab/stop.txt
[1]+  Exit 18                 curl -sS -m 30 -o /dev/null -w '%{http_code} %{size_download}\n' http://127.0.0.1:8092/slow/big.txt > ~/lab/stop.txt 2>&1
curl: (18) end of response with 385664 bytes missing
200 14336

$ grep -E 'signal (3|15) ' ~/lab/site/logs/error.log
2026/11/16 10:12:01 [notice] 2511#2511: signal 3 (SIGQUIT) received from 2533, shutting down
2026/11/16 10:12:20 [notice] 2541#2541: signal 15 (SIGTERM) received from 2548, exiting
```
<!-- capture: curl's error 18 and the bytes received before the cut (they vary); the two signal lines -->

**`-s stop`** sent `TERM`, and the worker closed its connections at once: curl got the headers (`200`) and a few kilobytes, and failed with error 18, a response that ended before the length it announced. The error log names each signal and who sent it: `shutting down` for `QUIT`, `exiting` for `TERM`.

Use `quit` to stop a server in service, and give it time: a worker serving a long download or a WebSocket waits as long as the client does, unless [`worker_shutdown_timeout`](https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout) caps it ([[reloads-and-upgrades]]). Use `stop` when the server must be gone now.

## The pid file's life

The master writes the pid file once it has started, keeps it through every reload (the master stays the same process), and removes it as it exits; a binary upgrade renames it to `nginx.pid.oldbin`. After the `stop` above, there is none:

```console runnable
$ ls ~/lab/site/logs; nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s reload; echo "exit $?"
access.log  access.log.1  error.log
nginx: [error] open() "/home/learner/lab/site/logs/nginx.pid" failed (2: No such file or directory)
exit 1

$ : > ~/lab/site/logs/nginx.pid; nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s reload; echo "exit $?"
nginx: [error] invalid PID number "" in "/home/learner/lab/site/logs/nginx.pid"
exit 1
```

- **`open() ... failed (2: No such file or directory)`**: no pid file, so nothing to signal: nginx is not running, or runs with another pid file. This is the error a reload gives on a server whose nginx has stopped.
- **`invalid PID number ""`**: the file exists and is empty, as `nginx -t` leaves it when it checks it can create the file, or `: >` here.

The dangerous case is a pid file that names the wrong process. A master killed with `SIGKILL` cannot remove its file, and its workers do not die with it:

```console runnable
$ rm ~/lab/site/logs/nginx.pid; nginx -p ~/lab/site -c nginx.conf -e logs/error.log; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done

$ kill -9 "$(cat ~/lab/site/logs/nginx.pid)"; cat ~/lab/site/logs/nginx.pid; ps -o pid,ppid,args -u learner | grep '[n]ginx'; curl -sS -m 10 http://127.0.0.1:8092/
2561
   2562       1 nginx: worker process
site

$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s quit; echo "exit $?"
nginx: [alert] kill(2561, 3) failed (3: No such process)
exit 1

$ nginx -p ~/lab/site -c nginx.conf -e logs/error.log; echo "exit $?"
nginx: [emerg] bind() to 127.0.0.1:8092 failed (98: Address already in use)
nginx: [emerg] bind() to 127.0.0.1:8092 failed (98: Address already in use)
nginx: [emerg] bind() to 127.0.0.1:8092 failed (98: Address already in use)
nginx: [emerg] bind() to 127.0.0.1:8092 failed (98: Address already in use)
nginx: [emerg] bind() to 127.0.0.1:8092 failed (98: Address already in use)
nginx: [emerg] still could not bind()
exit 1
```
<!-- capture: that the orphaned worker survives its master's SIGKILL, is adopted by PID 1 and still answers; the kill alert; the five bind attempts -->

- The master is gone, its **pid file stays**, and its **worker goes on**, adopted by PID 1, still holding the listening socket and still serving.
- **`kill(2561, 3) failed (3: No such process)`**: `-s` signalled a PID nobody has. Had the number been given since to another process of the learner's, `-s` would have signalled that one instead.
- A new start fails: the orphan holds the port. nginx tries the `bind()` five times, half a second apart, and gives up with **`still could not bind()`**.

Clean up by name, and only the learner's own:

```console runnable
$ pkill -QUIT -u learner -x nginx; i=0; while pgrep -u learner -x nginx > /dev/null && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; rm -f ~/lab/site/logs/nginx.pid; pgrep -u learner -x nginx || echo "none left"
none left
```

`pkill -QUIT -u learner -x nginx` sends a graceful `QUIT` to every process of the learner's whose name is exactly `nginx`; the loop waits until none is left, ten seconds at most. Never use `kill -9` on an nginx master to stop it: send `quit`, then `stop` if it must go sooner, and `KILL` only for what is still left after that. Service managers do the same in order: the package's init script stops with `--retry=TERM/30/KILL/5`, `TERM` and then, 30 seconds later, `KILL`; Ubuntu's unit sends `QUIT` first. A script that reads a pid file should check that the PID is alive and is an nginx before signalling it, as the lab's start-up script does in the next lesson.

```mistakes
- **Checking the result the moment `-s` returns.** It only sent a signal; wait for the pid file to go, the workers to change or the log line to appear.
- **Using `stop` on a server in service.** Every download and WebSocket is cut; `quit` lets them finish.
- **Rotating a log with `mv` and no reopen.** nginx keeps writing into the renamed file; send `reopen` or `USR1`.
- **Killing the master with `-9`.** The workers keep the port and the pid file stays; the next start cannot bind.
- **Trusting a pid file blindly.** It may be empty, stale, or name another process; check `/proc/PID/comm` first.
- **Expecting `nginx -s stop` to work with a broken configuration.** It reads the configuration first; `kill -TERM "$(cat /run/nginx.pid)"` does not.
```

## Practice

```quiz
id: sp-usr1
question: "Which signal does `nginx -s reopen` send, and what does the master do with it?"
options:
  - text: "USR1: it reopens its log files and tells the workers to do the same"
    correct: true
  - text: "HUP: it reloads the configuration"
    why: "That is reload."
  - text: "USR2: it starts a new binary"
    why: "USR2 has no -s name; it is the binary upgrade."
  - text: "QUIT: it closes and reopens the listening sockets"
explain: "logrotate's postrotate sends the same signal with kill."
```

```quiz
id: sp-quit-stop
question: "A client is halfway through a large download when the master gets QUIT. What happens?"
options:
  - text: "New connections are refused, the download finishes, then the worker and the master exit"
    correct: true
  - text: "The download is cut at once"
    why: "That is TERM, -s stop."
  - text: "nginx reloads"
  - text: "The worker exits and the master stays"
    why: "That is close to WINCH, which shuts down the workers and keeps the master."
explain: "Graceful shutdown: QUIT, -s quit."
```

```quiz
id: sp-steps
question: "What does `nginx -s reload` do before it sends anything?"
options:
  - text: "It reads the configuration, to find the pid file, and stops if the configuration does not parse"
    correct: true
  - text: "Nothing: it sends HUP to every nginx process"
    why: "It sends one signal, to the PID in the pid file."
  - text: "It waits for the new workers"
    why: "It returns as soon as the signal is sent."
  - text: "It connects to the master on a control socket"
explain: "So it needs the same -p and -c the master was started with."
```

```quiz
id: sp-sigkill
question: "An nginx master was killed with `kill -9`. What is left?"
options:
  - text: "Its workers, still serving and holding the port, and a pid file naming a dead PID"
    correct: true
    why: "Workers do not die with their master, and only a master that exits normally removes the pid file."
  - text: "Nothing: the workers die with it"
  - text: "A clean state: the kernel removes the pid file"
  - text: "The master restarts itself"
explain: "The next start fails to bind until the orphaned workers are gone."
```

```task
id: sp-graceful
title: Stop it gracefully
goal: |
  The private nginx in `~/lab/site` is running on `127.0.0.1:8092`. Shut it down gracefully, letting what it is doing finish, with nginx's own `-s`, and make sure it is gone.
setup: |
  @include shared/site-start.sh
hints:
  - "Graceful is `quit`; fast is `stop`."
  - "Give `-s` the same `-p`, `-c` and `-e` the master was started with: `nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s ...`."
checks:
  - name: No nginx of the learner's is left
    run: ps -u learner -o comm= | grep -cx nginx
    expect: "0"
    within: 15
  - name: The master was asked to shut down gracefully
    run: grep -o 'signal 3 (SIGQUIT) received' /home/learner/lab/site/logs/error.log | head -1
    expect: signal 3 (SIGQUIT) received
  - name: It removed its pid file
    run: |
      if [ -e /home/learner/lab/site/logs/nginx.pid ]; then echo "still there: $(cat /home/learner/lab/site/logs/nginx.pid)"; else echo gone; fi
    expect: gone
solution: |
  nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s quit
```

```task
id: sp-rotate
title: Rotate the access log
goal: |
  The private nginx in `~/lab/site` is running, and its access log `~/lab/site/logs/access.log` has requests in it. Rotate it as logrotate would: rename it to `access.log.1`, then make nginx open a new `access.log`, so that the old requests stay in `access.log.1` and new ones go to the new file. Leave nginx running.
setup: |
  @include shared/site-start.sh
  curl -s -m 5 -o /dev/null http://127.0.0.1:8092/before
hints:
  - "`mv` renames the file; nginx keeps writing into it until it reopens."
  - "`nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s reopen`"
checks:
  - name: The old requests are in access.log.1
    run: |
      if grep -q 'GET /before' /home/learner/lab/site/logs/access.log.1 2>/dev/null; then echo kept; else ls -l /home/learner/lab/site/logs 2>&1; fi
    expect: kept
  - name: A new request goes to a new access.log
    run: |
      curl -sS -m 5 -o /dev/null http://127.0.0.1:8092/after-rotation
      if grep -q 'GET /after-rotation' /home/learner/lab/site/logs/access.log 2>/dev/null; then echo new; else ls -l /home/learner/lab/site/logs 2>&1; fi
    expect: new
    within: 15
  - name: nginx reopened its logs
    run: |
      if grep -q 'signal 10 (SIGUSR1) received' /home/learner/lab/site/logs/error.log; then echo reopened; else tail -n 3 /home/learner/lab/site/logs/error.log; fi
    expect: reopened
solution: |
  mv ~/lab/site/logs/access.log ~/lab/site/logs/access.log.1
  nginx -p ~/lab/site -c nginx.conf -e logs/error.log -s reopen
```
