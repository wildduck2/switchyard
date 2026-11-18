---
id: rolling-back-an-upgrade
title: "Rolling back an upgrade"
summary: "Between USR2 and the QUIT of the old master, an upgrade can still be undone. On a private nginx of your own, upgrade to the debug build, then go back twice: gracefully, with HUP to the old master and QUIT to the new one, and fast, with TERM to the new master. Then the ways an upgrade fails or is ignored: a master started without a full path cannot run the new program, a second USR2 is refused while two masters run, and a master that is not a daemon ignores both USR2 and WINCH."
minutes: 35
objectives:
  - "Run a private nginx that can be upgraded, and upgrade it to another build"
  - "Roll back gracefully: HUP the old master to start its workers without re-reading the files, then QUIT the new master"
  - "Roll back fast with TERM to the new master, and say what its clients lose"
  - "Read the pid files through a rollback: which master deletes which file, and when nginx.pid.oldbin goes back to nginx.pid"
  - "Recognise the failed and ignored upgrades: execve() failed for a master started without a path, a second USR2, and a master that is not a daemon"
sources:
  - title: "nginx: Controlling nginx, Upgrading Executable on the Fly"
    url: https://nginx.org/en/docs/control.html#upgrade
  - title: "nginx source: src/os/unix/ngx_process_cycle.c (HUP with a new binary running, and the reaping of the new binary)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process_cycle.c
  - title: "nginx source: src/os/unix/ngx_process.c (when USR2 and WINCH are ignored, execve() failed)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process.c
  - title: "nginx source: src/core/nginx.c (ngx_exec_new_binary)"
    url: https://github.com/nginx/nginx/blob/master/src/core/nginx.c
  - title: "Linux man-pages: execve(2)"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
resources:
  - title: "nginx: quic_bpf (the BPF maps a new binary inherits)"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_bpf
    kind: docs
    note: "\"The directive cannot be disabled during the live upgrade if QUIC BPF maps are inherited from the previous nginx instance.\""
---

## The window for going back

After the previous lesson's USR2 and WINCH, the old master had no workers, but it was still there with its listening sockets and its configuration in memory. Until it gets `QUIT`, the upgrade can be undone without a refused connection. Reasons to undo it are the ones you find in those minutes: the new program crashes (`worker process ... exited on signal 11` in the log), answers wrong, or is slower.

This lesson works on a private nginx of your own, as [[installing-and-running]] did, so you can send every signal without `sudo` and break nothing shared. One difference: it is started with its **full path**, which an upgrade needs (the last section shows why).

```sh runnable
mkdir -p ~/lab/up/sbin ~/lab/up/logs ~/lab/up/temp ~/lab/up/html/slow
echo up > ~/lab/up/html/index.html
head -c 2000000 /dev/zero | tr '\0' x > ~/lab/up/html/slow/big.txt
cp /usr/sbin/nginx ~/lab/up/sbin/nginx
cp /usr/sbin/nginx ~/lab/up/sbin/nginx.stock
tee ~/lab/up/nginx.conf > /dev/null <<'EOF'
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
        listen  127.0.0.1:8092;
        root    html;
        location /slow/ {
            limit_rate  100k;
        }
    }
}
EOF
```

- **`sbin/nginx`** is the program this nginx runs, a copy of the stock one; **`sbin/nginx.stock`** is a second copy, to go back to.
- **The configuration** is [[installing-and-running]]'s private one: one worker, everything under the prefix, port 8092, and a `/slow/` location at 100 KB/s for a 20-second download.

```console runnable
$ ~/lab/up/sbin/nginx -p ~/lab/up -c nginx.conf -e logs/error.log; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,args -p "$(cat ~/lab/up/logs/nginx.pid)"
    PID COMMAND
   2400 nginx: master process /home/learner/lab/up/sbin/nginx -p /home/learner/lab/up -c nginx.conf -e logs/error.log
```
<!-- capture: the master's command line with the full path -->

The shell expanded `~` before nginx saw it, so the master's command line starts with `/home/learner/lab/up/sbin/nginx`: that is the file a USR2 will run.

## Upgrade, as before

Put the debug build in place, test with it, start a download, then USR2 and WINCH, exactly as the previous lesson did on the system nginx:

```console runnable
$ cp /usr/sbin/nginx-debug ~/lab/up/sbin/nginx.new && mv -f ~/lab/up/sbin/nginx.new ~/lab/up/sbin/nginx; ~/lab/up/sbin/nginx -t -p ~/lab/up -c nginx.conf -e logs/error.log
nginx: the configuration file /home/learner/lab/up/nginx.conf syntax is ok
nginx: configuration file /home/learner/lab/up/nginx.conf test is successful

$ curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://127.0.0.1:8092/slow/big.txt > ~/lab/dl.txt 2>&1 &
[1] 2420

$ i=0; until ss -Htn state established '( dport = :8092 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; kill -USR2 "$(cat ~/lab/up/logs/nginx.pid)"; i=0; until [ -e ~/lab/up/logs/nginx.pid.oldbin ] && [ -s ~/lab/up/logs/nginx.pid ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; kill -WINCH "$(cat ~/lab/up/logs/nginx.pid.oldbin)"; i=0; while ps --ppid "$(cat ~/lab/up/logs/nginx.pid.oldbin)" -o args= | grep -qx 'nginx: worker process' && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,args --forest -u learner | grep '[n]ginx:'
   2400       1 nginx: master process /home/learner/lab/up/sbin/nginx -p /home/learner/lab/up -c nginx.conf -e logs/error.log
   2401    2400  \_ nginx: worker process is shutting down
   2430    2400  \_ nginx: master process /home/learner/lab/up/sbin/nginx -p /home/learner/lab/up -c nginx.conf -e logs/error.log
   2431    2430      \_ nginx: worker process
```
<!-- capture: the old master with its worker finishing the download, the new master with one worker; the old master's PPID depends on the node -->

`ps -u learner --forest` draws the learner's processes as a tree, and **`grep '[n]ginx:'`** keeps the nginx lines. The brackets are a regular expression trick: the pattern matches `nginx:` but the grep's own command line, which reads `[n]ginx:`, does not.

Before going back, try to go further: a second USR2, to either master, is refused while both run.

```console runnable
$ kill -USR2 "$(cat ~/lab/up/logs/nginx.pid.oldbin)"; kill -USR2 "$(cat ~/lab/up/logs/nginx.pid)"; i=0; until [ "$(grep -c 'changing binary signal is ignored' ~/lab/up/logs/error.log)" -ge 2 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep -A1 'SIGUSR2.*ignoring' ~/lab/up/logs/error.log
2026/11/17 11:01:10 [notice] 2400#2400: signal 12 (SIGUSR2) received from 2425, ignoring
2026/11/17 11:01:10 [crit] 2400#2400: the changing binary signal is ignored: you should shutdown or terminate before either old or new binary's process
2026/11/17 11:01:10 [notice] 2430#2430: signal 12 (SIGUSR2) received from 2426, ignoring
2026/11/17 11:01:10 [crit] 2430#2430: the changing binary signal is ignored: you should shutdown or terminate before either old or new binary's process
```

The old master ignores it because it already has a new binary. The new master ignores it because its parent is still the master that started it: `ngx_signal_handler()` compares the parent's PID with the one it had at start, and only once the old master has exited (and the new one was adopted) does a USR2 to the new master work. One upgrade at a time.

## Going back gracefully: HUP the old, QUIT the new

The page: "Send the HUP signal to the old master process. The old master process will start new worker processes without re-reading the configuration. After that, all new processes can be shut down gracefully, by sending the QUIT signal to the new master process."

```console runnable
$ n=$(wc -c < ~/lab/up/logs/error.log); kill -HUP "$(cat ~/lab/up/logs/nginx.pid.oldbin)"; i=0; until ps --ppid "$(cat ~/lab/up/logs/nginx.pid.oldbin)" -o args= | grep -qx 'nginx: worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) ~/lab/up/logs/error.log
2026/11/17 11:02:00 [notice] 2400#2400: signal 1 (SIGHUP) received from 2440, reconfiguring
2026/11/17 11:02:00 [notice] 2400#2400: start worker processes
2026/11/17 11:02:00 [notice] 2400#2400: start worker process 2441
```

The signal line says `reconfiguring`, as for every HUP, but no `reconfiguring` line follows: with a new binary running, the master's loop skips `ngx_init_cycle()` and only starts workers from the configuration it already holds. Both masters' workers accept again, the state right after USR2. Now end the new master:

```console runnable
$ n=$(wc -c < ~/lab/up/logs/error.log); kill -QUIT "$(cat ~/lab/up/logs/nginx.pid)"; i=0; while [ -e ~/lab/up/logs/nginx.pid.oldbin ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) ~/lab/up/logs/error.log; ls ~/lab/up/logs; cat ~/lab/up/logs/nginx.pid
2026/11/17 11:02:30 [notice] 2430#2430: signal 3 (SIGQUIT) received from 2450, shutting down
2026/11/17 11:02:30 [notice] 2431#2431: gracefully shutting down
2026/11/17 11:02:30 [notice] 2431#2431: exiting
2026/11/17 11:02:30 [notice] 2431#2431: exit
2026/11/17 11:02:30 [notice] 2430#2430: signal 17 (SIGCHLD) received from 2431
2026/11/17 11:02:30 [notice] 2430#2430: worker process 2431 exited with code 0
2026/11/17 11:02:30 [notice] 2430#2430: exit
2026/11/17 11:02:30 [notice] 2400#2400: signal 17 (SIGCHLD) received from 2430
2026/11/17 11:02:30 [notice] 2400#2400: new binary process 2430 exited with code 0
access.log  error.log  nginx.pid
2400
```
<!-- capture: the new master's graceful exit and the old master reaping it; the order of the worker's lines may vary -->

- The new master's worker had no long connection, so it left at once, then the new master (**`exit`**). On its way out it deleted `logs/nginx.pid`, which named it.
- The old master got `SIGCHLD` for its child, logged **`new binary process 2430 exited with code 0`**, and renamed `nginx.pid.oldbin` back to `nginx.pid`. "If the new master process exits then the old master process discards the .oldbin suffix from the file name with the process ID."
- `logs/nginx.pid` holds 2400 again, the master that was there before the upgrade.

The program file still holds the debug build, which the next USR2 or the next start would run. Put the stock one back, the same way it was replaced, and let the download finish:

```console runnable
$ cp ~/lab/up/sbin/nginx.stock ~/lab/up/sbin/nginx.new && mv -f ~/lab/up/sbin/nginx.new ~/lab/up/sbin/nginx; cmp /proc/"$(cat ~/lab/up/logs/nginx.pid)"/exe ~/lab/up/sbin/nginx && echo "the master runs what sbin/nginx holds"; wait; cat ~/lab/dl.txt
the master runs what sbin/nginx holds
[1]+  Done                    curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://127.0.0.1:8092/slow/big.txt > ~/lab/dl.txt 2>&1
200 2000000
```

The download was on the old master's worker all along and never noticed. No `sudo` for `/proc/PID/exe` here: the process is yours.

## Going back fast: TERM the new master

The graceful way lets the new workers finish their clients. When the new program is broken enough that its clients are lost anyway, the page gives a faster way: "Send the TERM signal to the new master process. It will then send a message to its worker processes requesting them to exit immediately, and they will all exit almost immediately. (If new processes do not exit for some reason, the KILL signal should be sent to them to force them to exit.) When the new master process exits, the old master process will start new worker processes automatically."

```console runnable
$ cp /usr/sbin/nginx-debug ~/lab/up/sbin/nginx.new && mv -f ~/lab/up/sbin/nginx.new ~/lab/up/sbin/nginx; kill -USR2 "$(cat ~/lab/up/logs/nginx.pid)"; i=0; until [ -e ~/lab/up/logs/nginx.pid.oldbin ] && [ -s ~/lab/up/logs/nginx.pid ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; kill -WINCH "$(cat ~/lab/up/logs/nginx.pid.oldbin)"; echo "old $(cat ~/lab/up/logs/nginx.pid.oldbin), new $(cat ~/lab/up/logs/nginx.pid)"
old 2400, new 2460

$ n=$(wc -c < ~/lab/up/logs/error.log); kill -TERM "$(cat ~/lab/up/logs/nginx.pid)"; i=0; until tail -c +$((n + 1)) ~/lab/up/logs/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) ~/lab/up/logs/error.log | grep -E 'SIGTERM|new binary|start worker'; cat ~/lab/up/logs/nginx.pid
2026/11/17 11:04:00 [notice] 2460#2460: signal 15 (SIGTERM) received from 2470, exiting
2026/11/17 11:04:00 [notice] 2400#2400: new binary process 2460 exited with code 0
2026/11/17 11:04:00 [notice] 2400#2400: start worker processes
2026/11/17 11:04:00 [notice] 2400#2400: start worker process 2472
2400
```
<!-- capture: TERM to the new master, the old master reaping it and starting workers on its own -->

No HUP this time: the old master had stopped accepting with WINCH, so when its new binary exits it starts workers by itself, from the configuration it holds. Whatever the new workers were serving was cut. Put the program back again:

```console runnable
$ cp ~/lab/up/sbin/nginx.stock ~/lab/up/sbin/nginx.new && mv -f ~/lab/up/sbin/nginx.new ~/lab/up/sbin/nginx; curl -sS -m 10 http://127.0.0.1:8092/
up
```

### Where you are, and how to go back

| State | Back to the old program | On to the new |
| --- | --- | --- |
| After USR2: both masters' workers accept | QUIT the new master (or TERM, faster) | WINCH, then QUIT the old master |
| After WINCH: only new workers accept | HUP the old master, then QUIT the new; or TERM the new | QUIT the old master |
| After the old master's QUIT | Too late: another upgrade, to the old program | Done |

In every case, also put the program file back, or the next start runs the build you withdrew.

## Upgrades that fail or are ignored

### A master started without a path

[[installing-and-running]] started its private nginx as plain `nginx -p ...`: the shell found `/usr/sbin/nginx` on `PATH`, but the master's command line, which it keeps to run again at USR2, reads `nginx`. Stop the private nginx and start it that way:

```console runnable
$ kill -QUIT "$(cat ~/lab/up/logs/nginx.pid)"; i=0; while [ -e ~/lab/up/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; cd; nginx -p ~/lab/up -c nginx.conf -e logs/error.log; i=0; until [ -s ~/lab/up/logs/nginx.pid ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ps -o args= -p "$(cat ~/lab/up/logs/nginx.pid)"
nginx: master process nginx -p /home/learner/lab/up -c nginx.conf -e logs/error.log

$ n=$(wc -c < ~/lab/up/logs/error.log); kill -USR2 "$(cat ~/lab/up/logs/nginx.pid)"; i=0; until tail -c +$((n + 1)) ~/lab/up/logs/error.log | grep -q 'new binary process .* exited' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) ~/lab/up/logs/error.log; ls ~/lab/up/logs
2026/11/17 11:10:00 [notice] 2500#2500: signal 12 (SIGUSR2) received from 2510, changing binary
2026/11/17 11:10:00 [notice] 2500#2500: changing binary
2026/11/17 11:10:00 [alert] 2511#2511: execve() failed while executing new binary process "nginx" (2: No such file or directory)
2026/11/17 11:10:00 [notice] 2500#2500: signal 17 (SIGCHLD) received from 2511
2026/11/17 11:10:00 [notice] 2500#2500: new binary process 2511 exited with code 1
access.log  error.log  nginx.pid
```
<!-- capture: the failed exec under the child's PID, and the pid file back in place -->

- **`cd`** goes to the home folder first, which has no file named `nginx`; that matters below.
- The master forked its child, process 2511, which called **`execve()`** with the path `nginx`. `execve(2)` does not search `PATH`, as a shell does: a name without a slash is a file in the current folder. There is none, so: **`(2: No such file or directory)`**, logged at `alert` by the child under its own PID.
- The child exited with code 1, and the master renamed `nginx.pid.oldbin` back. The old master serves on, and the only trace is in the error log: the `kill` printed nothing.

A master like this can never be upgraded; only a restart with a full path fixes it. Check every server before an upgrade with `ps -o args= -p "$(cat /run/nginx.pid)"`. End this one:

```console runnable
$ kill -QUIT "$(cat ~/lab/up/logs/nginx.pid)"; i=0; while [ -e ~/lab/up/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ls ~/lab/up/logs
access.log  error.log
```

### When the signals are ignored

| Situation | USR2 | WINCH |
| --- | --- | --- |
| A new binary already runs, sent to either master | Ignored, `the changing binary signal is ignored` at `crit` | Works on the master it is sent to |
| The master is not a daemon (`daemon off`, run in the foreground by a supervisor or a container) | Ignored the same way: its parent never changes | Ignored: the signal line has no action |
| The master was started without a full path | Fails: `execve() failed` at `alert` | Works |

The middle row is why containers are upgraded by replacing the container rather than with signals; [[nginx-in-containers]] covers that.

### What else the new master inherits

Listening sockets are not all. Since 1.31.5, the control API's socket (the next lesson) is passed in another environment variable, `NGINX_CTRL`, so the API keeps its address through an upgrade. With `quic_bpf` on, the BPF maps that steer QUIC packets go over in `NGINX_BPF_MAPS`, which is how established QUIC connections survive an upgrade since 1.31.7; and "The directive cannot be disabled during the live upgrade if QUIC BPF maps are inherited from the previous nginx instance": a new configuration with `quic_bpf off` makes the new master fail with `"quic_bpf" cannot be disabled during binary upgrade`, and the old one serves on.

```mistakes
- **QUIT to the old master before you are sure.** It is the point of no return.
- **Rolling back the processes and not the file.** The program file still holds the new build, and the next start or USR2 runs it.
- **TERM to the new master when its clients matter.** It cuts them; HUP the old master and QUIT the new one instead.
- **Starting nginx as plain `nginx`.** The master cannot be upgraded; the failure is one `alert` line in the error log.
- **A second USR2 while two masters run.** Both ignore it; finish or undo the first upgrade.
```

## Practice

```quiz
id: rb-hup
question: "After USR2 and WINCH, you send HUP to the old master. What does it do?"
options:
  - "Re-reads nginx.conf and starts workers with the new configuration"
  - text: "Starts workers from the configuration it already holds, without reading the files"
    correct: true
  - "Ignores the signal while a new binary runs"
  - "Kills the new master"
explain: "With a new binary running, the master's loop skips ngx_init_cycle() and only starts workers."
```

```quiz
id: rb-pidfile
question: "During an upgrade you QUIT the new master. What happens to the pid files?"
options:
  - "Both are left for you to clean up"
  - text: "The new master deletes nginx.pid as it exits, and the old master renames nginx.pid.oldbin back to nginx.pid"
    correct: true
  - "nginx.pid.oldbin is deleted and nginx.pid stays with the new master's PID"
  - "The old master writes a new nginx.pid.oldbin"
explain: "A master deletes the name that holds its own PID; the old master gets its name back when it reaps the new binary."
```

```quiz
id: rb-execve
question: "A master's command line is `nginx: master process nginx -c /etc/nginx/nginx.conf`. You send USR2. What happens?"
options:
  - "The new program at /usr/sbin/nginx starts, since nginx is on PATH"
  - text: "The child's execve() of the path `nginx` fails with No such file or directory, logged at alert, and the old master serves on"
    correct: true
  - "The master exits"
  - "The kill command prints an error"
explain: "execve() does not search PATH; the master runs exactly the name it was started with."
```

```quiz
id: rb-term
question: "Which way back from an upgrade cuts the connections the new workers are serving?"
options:
  - "HUP to the old master, then QUIT to the new"
  - text: "TERM to the new master"
    correct: true
  - "QUIT to the new master before WINCH"
  - "None; connections always move back to the old workers"
explain: "TERM makes the new workers exit immediately. Connections never move between processes."
```

```task
id: rb-rollback
title: Withdraw a new build
goal: |
  A private nginx in `~/lab/up`, on `127.0.0.1:8092`, is halfway through an upgrade: the new master runs the debug build, and the old master got WINCH, so only the new workers accept. The debug build is withdrawn. Go back to the old master **without a restart**: the old master keeps its PID and serves `up` again with a worker of its own, the new master is gone, `logs/nginx.pid` names the old master and no `logs/nginx.pid.oldbin` is left, and `sbin/nginx` holds the stock program again (a copy is in `sbin/nginx.stock`). This nginx is yours: no `sudo`.
setup: |
  u=/home/learner/lab/up
  mkdir -p $u/sbin $u/logs $u/temp $u/html/slow
  echo up > $u/html/index.html
  cat > $u/nginx.conf <<'EOF'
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
          listen  127.0.0.1:8092;
          root    html;
          location /slow/ {
              limit_rate  100k;
          }
      }
  }
  EOF
  pkill -TERM -u learner -x nginx || true
  i=0; while pgrep -u learner -x nginx > /dev/null && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
  rm -f $u/logs/nginx.pid $u/logs/nginx.pid.oldbin
  cp /usr/sbin/nginx $u/sbin/nginx.stock
  cp $u/sbin/nginx.stock $u/sbin/nginx
  cd /home/learner && $u/sbin/nginx -p $u -c nginx.conf -e logs/error.log
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  cat $u/logs/nginx.pid > /home/learner/lab/.up-old
  cp /usr/sbin/nginx-debug $u/sbin/nginx.new && mv -f $u/sbin/nginx.new $u/sbin/nginx
  kill -USR2 "$(cat /home/learner/lab/.up-old)"
  i=0; until [ -e $u/logs/nginx.pid.oldbin ] && [ -s $u/logs/nginx.pid ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  cat $u/logs/nginx.pid > /home/learner/lab/.up-new
  kill -WINCH "$(cat /home/learner/lab/.up-old)"
  i=0; while ps --ppid "$(cat /home/learner/lab/.up-old)" -o args= | grep -qx 'nginx: worker process' && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
hints:
  - "`~/lab/up/logs/nginx.pid.oldbin` names the old master, `~/lab/up/logs/nginx.pid` the new one."
  - "HUP the old master so it starts workers, then QUIT the new master; then copy `sbin/nginx.stock` to `sbin/nginx.new` and `mv -f` it over `sbin/nginx`."
checks:
  - name: logs/nginx.pid names the old master
    run: |
      o=$(cat /home/learner/lab/.up-old); p=$(cat /home/learner/lab/up/logs/nginx.pid 2>/dev/null)
      if [ "$p" = "$o" ]; then echo "old master"; else echo "logs/nginx.pid holds ${p:-nothing}, the old master is $o"; fi
    expect: old master
    within: 30
  - name: The new master is gone and no nginx.pid.oldbin is left
    run: |
      n=$(cat /home/learner/lab/.up-new)
      if [ -e /home/learner/lab/up/logs/nginx.pid.oldbin ]; then echo "logs/nginx.pid.oldbin is still there"
      elif [ "$(cat /proc/$n/comm 2>/dev/null)" = nginx ]; then echo "the new master $n is still running"
      else echo gone; fi
    expect: gone
    within: 30
  - name: The old master has a worker that accepts
    run: |
      ps --ppid "$(cat /home/learner/lab/.up-old)" -o args= | grep -cx 'nginx: worker process'
    expect: "1"
    within: 30
  - name: 127.0.0.1:8092 answers up
    run: curl -sS -m 5 http://127.0.0.1:8092/ 2>&1
    expect: up
  - name: sbin/nginx is the stock program
    run: cmp -s /home/learner/lab/up/sbin/nginx /home/learner/lab/up/sbin/nginx.stock && echo stock || echo "sbin/nginx is not the stock program"
    expect: stock
solution: |
  kill -HUP "$(cat ~/lab/up/logs/nginx.pid.oldbin)"
  kill -QUIT "$(cat ~/lab/up/logs/nginx.pid)"
  i=0; while [ -e ~/lab/up/logs/nginx.pid.oldbin ] && [ $i -lt 80 ]; do i=$((i+1)); sleep 0.25; done
  cp ~/lab/up/sbin/nginx.stock ~/lab/up/sbin/nginx.new && mv -f ~/lab/up/sbin/nginx.new ~/lab/up/sbin/nginx
```
