---
id: binary-upgrade
title: "Upgrading the binary in place"
summary: "A reload re-reads the files with the same program; a new nginx version, a new build or a new module compiled in needs a new process. nginx starts one without closing a socket: USR2 makes the master rename its pid file to nginx.pid.oldbin and run the program file again as its own child, handing it the listening sockets; WINCH sends the old workers away; QUIT ends the old master once its last client is done. Do it by hand on the lab's nginx, upgrading to the nginx-debug build while a download runs, then read how nginx.org's package does the same on apt upgrade."
minutes: 40
objectives:
  - "Say what a reload cannot change and why a new program needs a new master"
  - "Put a new program in place of a running one with a copy and a rename, and test the configuration with it"
  - "Upgrade by hand: USR2, the `nginx.pid.oldbin` file, WINCH, QUIT, reading each step in `ps` and the error log"
  - "Show a download started before the upgrade ending whole on an old worker"
  - "List what a binary upgrade starts over that a reload keeps"
  - "Read the package's upgrade path: the postinst calls the init script's `upgrade`, which tests, sends USR2 and quits the old master"
sources:
  - title: "nginx: Controlling nginx, Upgrading Executable on the Fly"
    url: https://nginx.org/en/docs/control.html#upgrade
  - title: "nginx source: src/core/nginx.c (ngx_exec_new_binary, inherited sockets)"
    url: https://github.com/nginx/nginx/blob/master/src/core/nginx.c
  - title: "nginx source: src/os/unix/ngx_process_cycle.c (USR2, WINCH and the reaping of the new binary)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process_cycle.c
  - title: "nginx source: src/os/unix/ngx_process.c (when USR2 and WINCH are ignored)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_process.c
  - title: "pkg-oss: the package's postinst (debian/nginx.postinst)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.postinst
  - title: "pkg-oss: the init script (debian/nginx.init.in)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.init.in
resources:
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
    kind: docs
    note: "-t and -s, which this lesson uses with the new program."
  - title: "pkg-oss: debian/rules (how the init script and unit are installed)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.rules.in
    kind: reference
    note: "dh_installinit with --no-stop-on-upgrade and --no-start, and dh_installsystemd for the unit."
---

## What a reload cannot change

A reload makes the running master read the files again. The master is still the program it was started as, and every worker it starts is a copy of it. So a reload cannot bring:

- a new nginx version, such as a security fix;
- a build with other `--with-...` options or another compiler ([[modules-and-building-from-source]]);
- `quic_bpf` on or off (the third lesson), or anything else that is set once when the master starts.

The plain way is to stop nginx and start the new program, which [[installing-and-running]] did to switch to `nginx-debug`. A stop cuts or waits out every connection, and between the stop and the start nothing listens, so clients get `Connection refused`. nginx has a way without that gap, in the [Controlling nginx](https://nginx.org/en/docs/control.html#upgrade) page under "Upgrading Executable on the Fly": the old master starts the new program as its own child and hands it the listening sockets; for a while both serve, and then you decide which one stays.

The lab has two programs of the same version, and the debug one stands in for "the new version" here:

```console runnable
$ /usr/sbin/nginx -V 2>&1 | grep -c -- '--with-debug'; /usr/sbin/nginx-debug -V 2>&1 | grep -o -- '--with-debug'
0
--with-debug
```

`nginx -V` prints the version and the build options, on stderr, hence `2>&1`. `grep -c` counts 0 lines with `--with-debug` in the plain program; the debug one has it, which lets its `error_log ... debug` print every step a worker takes ([[troubleshooting]]).

Two workers keep the listings short, and the slow download from the third lesson shows that nothing is cut:

```sh runnable
sudo sed -i 's/^worker_processes .*/worker_processes 2;/' /etc/nginx/nginx.conf
mkdir -p ~/lab/www
head -c 2000000 /dev/zero | tr '\0' x > ~/lab/www/big.txt
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/www;
    limit_rate 100k;
}
EOF
n=$(wc -c < /var/log/nginx/error.log)
sudo nginx -t -q && sudo nginx -s reload
i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
```

## Put the new program in place

The page: "the new executable file should be put in place of an old file first." The master runs the new program from the path it was itself started with, and the lab started it as `/usr/sbin/nginx`, so that is where the new program goes. How it goes there matters:

```console runnable
$ sudo cp /usr/sbin/nginx-debug /usr/sbin/nginx.new && sudo mv -f /usr/sbin/nginx.new /usr/sbin/nginx; ls -li /usr/sbin/nginx /usr/sbin/nginx-debug; sudo readlink /proc/"$(cat /run/nginx.pid)"/exe
1574003 -rwxr-xr-x 1 root root 1677440 Nov 17 10:50 /usr/sbin/nginx
1573990 -rwxr-xr-x 1 root root 1677440 Oct 21 15:00 /usr/sbin/nginx-debug
/usr/sbin/nginx (deleted)
```
<!-- capture: inode numbers, sizes and times vary; the master's exe link reads "(deleted)" -->

- **`cp` to `nginx.new`, then `mv -f` over `nginx`**: the copy is written to a new file, and the rename swaps which file the name `/usr/sbin/nginx` points to, in one step. dpkg does the same with its `.dpkg-new` files. A plain `cp` onto `/usr/sbin/nginx` would instead write into the file the running processes were started from: Linux usually refuses that with `Text file busy`, and where it does not, it changes the code under processes that are running it.
- **`ls -li`**: the first column is the inode, the file's number on disk. The name `nginx` now points to a new inode, the same size as `nginx-debug`.
- **`/proc/PID/exe`** is the program a process runs. The master's reads `/usr/sbin/nginx (deleted)`: its file no longer has a name, and it keeps running from it until it exits. Nothing has changed for the clients yet.

Test the configuration again, now that `nginx` is the new program:

```console runnable
$ sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

This is the test that matters before an upgrade: it runs the **new** program on the files the running one accepted. A new version may refuse a directive the old one took, a build may lack a module, and dynamic modules from `load_module` must match the program that loads them (the module packages ship `-debug.so` files for `nginx-debug` for that reason).

## USR2: a second master

Start a download, wait until its connection is up, and send `USR2` to the master:

```console runnable
$ curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl.txt 2>&1 &
[1] 2310

$ i=0; until ss -Htn state established '( dport = :80 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; n=$(wc -c < /var/log/nginx/error.log); sudo kill -USR2 "$(cat /run/nginx.pid)"; i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -c +$((n + 1)) /var/log/nginx/error.log
2026/11/17 10:51:02 [notice] 1200#1200: signal 12 (SIGUSR2) received from 2318, changing binary
2026/11/17 10:51:02 [notice] 1200#1200: changing binary
2026/11/17 10:51:02 [notice] 1420#1420: using inherited sockets from "6;7;"
2026/11/17 10:51:02 [notice] 1420#1420: using the "epoll" event method
2026/11/17 10:51:02 [notice] 1420#1420: nginx/1.31.8
2026/11/17 10:51:02 [notice] 1420#1420: built by gcc 15.2.0 (Ubuntu 15.2.0-4ubuntu4)
2026/11/17 10:51:02 [notice] 1420#1420: OS: Linux 6.12.54-linuxkit
2026/11/17 10:51:02 [notice] 1420#1420: getrlimit(RLIMIT_NOFILE): 1048576:1048576
2026/11/17 10:51:02 [notice] 1420#1420: start worker processes
2026/11/17 10:51:02 [notice] 1420#1420: start worker process 1421
2026/11/17 10:51:02 [notice] 1420#1420: start worker process 1422
```
<!-- capture: the fd numbers in "using inherited sockets", the compiler, OS and limit lines vary; the order of the lines may differ slightly -->

The master's part, from `ngx_exec_new_binary()` in `src/core/nginx.c`:

1. **`signal 12 (SIGUSR2) received from 2318, changing binary`**, then **`changing binary`**: the master renames `/run/nginx.pid` to **`/run/nginx.pid.oldbin`**, so that the new master can write its own.
2. It forks a child that runs `/usr/sbin/nginx` with the same arguments the master was started with, and an environment variable `NGINX` holding the numbers of its listening sockets, `6;7;`. The child inherits those open sockets, as every forked process does.

The new master's part, process 1420:

3. **`using inherited sockets from "6;7;"`**: it finds `NGINX`, and takes the sockets over instead of binding the ports again, which would fail since the old master holds them.
4. It reads `/etc/nginx/nginx.conf` like any nginx that starts, logs the start-up lines (version, compiler, kernel, open-file limit), writes its PID to `/run/nginx.pid`, and starts its own workers. It does not go into the background: it stays the old master's child.

```console runnable
$ cat /run/nginx.pid.oldbin /run/nginx.pid; ps -o pid,ppid,args --forest -C nginx
1200
1420
    PID    PPID COMMAND
   1200       1 nginx: master process /usr/sbin/nginx
   1350    1200  \_ nginx: worker process
   1351    1200  \_ nginx: worker process
   1420    1200  \_ nginx: master process /usr/sbin/nginx
   1421    1420      \_ nginx: worker process
   1422    1420      \_ nginx: worker process
```
<!-- capture: two masters, the new one a child of the old; the PPID of the old master depends on what started nginx -->

**`ps -C nginx --forest`** draws every process named `nginx` as a tree. Two masters, four workers, all accepting on the same sockets. The page: "After that all worker processes (old and new ones) continue to accept requests." Which program a new connection meets depends on which worker the kernel wakes. That is the state to check the new program in, with real traffic, while the old one still serves.

## WINCH: send the old workers away

```console runnable
$ sudo kill -WINCH "$(cat /run/nginx.pid.oldbin)"; i=0; while ps --ppid "$(cat /run/nginx.pid.oldbin)" -o args= | grep -qx 'nginx: worker process' && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ps -o pid,ppid,args --forest -C nginx
    PID    PPID COMMAND
   1200       1 nginx: master process /usr/sbin/nginx
   1350    1200  \_ nginx: worker process is shutting down
   1420    1200  \_ nginx: master process /usr/sbin/nginx
   1421    1420      \_ nginx: worker process
   1422    1420      \_ nginx: worker process
```
<!-- capture: one old worker shutting down with the download, the idle one gone -->

`WINCH` tells the old master to shut its workers down gracefully, as at a reload, without starting new ones. The loop waits until none of its workers still accepts. The old worker with the download goes on serving it; the idle one exited at once. From here, every new connection goes to the new program. The error log has `signal 28 (SIGWINCH) received from ..., stop accepting connections`.

The old master is still there, with its listening sockets open. The page: "the old master process does not close its listen sockets, and it can be managed to start its worker processes again if needed." That is the way back, which the next lesson takes. WINCH does nothing to a master that is not a daemon (`daemon off`, as in a container): its log line `signal 28 (SIGWINCH) received from ...` ends without an action, and every worker keeps accepting.

## QUIT the old master

The new program serves, so end the old one. `QUIT` lets its worker finish the download first:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://localhost/; sudo kill -QUIT "$(cat /run/nginx.pid.oldbin)"; wait; cat ~/lab/dl.txt; i=0; while [ -e /run/nginx.pid.oldbin ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ls /run/nginx.pid*
200
[1]+  Done                    curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl.txt 2>&1
200 2000000
/run/nginx.pid
```
<!-- capture: the download completes whole; only nginx.pid is left -->

- **`curl http://localhost/`**: the new workers answer.
- **`kill -QUIT` to the old master**: it closes its copies of the listening sockets (the new master's stay open), waits for its last worker, and exits, deleting `nginx.pid.oldbin` on the way out.
- **`wait`** returns when the download ends: **`200 2000000`**, every byte, served by a worker of a program that is no longer on disk.

```console runnable
$ ps -o pid,ppid,args --forest -C nginx; sudo cmp /proc/"$(cat /run/nginx.pid)"/exe /usr/sbin/nginx-debug && echo "the master runs nginx-debug"
    PID    PPID COMMAND
   1420       1 nginx: master process /usr/sbin/nginx
   1421    1420  \_ nginx: worker process
   1422    1420  \_ nginx: worker process
the master runs nginx-debug
```
<!-- capture: the new master's PPID once the old one is gone (1 here, or whatever reaps orphans on the node) -->

The new master lost its parent and was adopted, here by process 1, like any orphan. **`cmp`** compares two files byte by byte and prints nothing when they are equal; `/proc/PID/exe` opens the running program even when it has no name, so this is the way to prove which program runs. The upgrade is done: a new program, the same sockets, no refused connection and no cut download.

### The sequence

| Step | Command | State after it |
| --- | --- | --- |
| 1 | Copy the new program next to the old and rename it over; `nginx -t` | Old master and workers run the old program |
| 2 | `kill -USR2 $(cat /run/nginx.pid)` | Two masters, both sets of workers accept; `nginx.pid.oldbin` names the old master |
| 3 | `kill -WINCH $(cat /run/nginx.pid.oldbin)` | Only new workers accept; old ones finish their clients; the old master waits |
| 4 | `kill -QUIT $(cat /run/nginx.pid.oldbin)` | Only the new master and its workers |

Between 2 and 4 you can still go back, which the next lesson does.

## What an upgrade starts over

The new master is a new process that never had an old configuration, so it builds everything from nothing, including what a reload keeps (the second lesson):

| State | After a reload | After a binary upgrade |
| --- | --- | --- |
| Rate and connection limits (`limit_req_zone`, `limit_conn_zone`) | Kept | Empty: every client starts over |
| stub_status counters | Keep counting | Start from zero |
| TLS session cache and ticket keys in `ssl_session_cache shared:` | Kept | New: clients make full handshakes once |
| Cache index in a `keys_zone` | Kept | Rebuilt by the new master's cache loader from the files on disk, which stay |
| Per-worker state (round robin, keep-alive connections to back ends) | New | New |
| Listening sockets | Kept | Kept: handed over |

Plan an upgrade like a restart for limits and counters, and like a reload for connections.

## How the package does it

On a host with nginx.org's packages, `apt upgrade` of `nginx` does all this for you. dpkg first puts the new `/usr/sbin/nginx` in place by renaming, then runs the package's `postinst` script with `configure`:

```console runnable
$ sed -n '/^if \[ -x "\/etc\/init.d\/nginx" \]/,/^fi$/p' /var/lib/dpkg/info/nginx.postinst
if [ -x "/etc/init.d/nginx" ]; then
    if [ -f "/run/nginx.pid" ] && kill -0 `cat /run/nginx.pid` >/dev/null; then
        /etc/init.d/nginx upgrade || echo \
            "Binary upgrade failed, please check nginx's error.log"
    else
        if [ -x "`which invoke-rc.d 2>/dev/null`" ]; then
            invoke-rc.d nginx start || true
        else
            /etc/init.d/nginx start || true
        fi
    fi
fi
```
<!-- capture: the block as installed on the node -->

`sed -n '/START/,/END/p'` prints from the first line that matches `START` to the next that matches `END`: here, the part of the script that restarts nginx. If the pid file names a live process (`kill -0` sends no signal, it only checks), it runs the init script's `upgrade`; otherwise it starts nginx. Read `upgrade`, but do not run the init script on the lab, which has its own start-up:

```console runnable
$ sed -n '/^do_upgrade()/,/^}/p' /etc/init.d/nginx
do_upgrade() {
    OLDBINPIDFILE=$PIDFILE.oldbin

    do_configtest -q || return 6
    start-stop-daemon --stop --signal USR2 --quiet --pidfile $PIDFILE
    RETVAL="$?"

    for i in `/usr/bin/seq  $UPGRADEWAITLOOPS`; do
        sleep $SLEEPSEC
        if [ -f $OLDBINPIDFILE -a -f $PIDFILE ]; then
            start-stop-daemon --stop --signal QUIT --quiet --pidfile $OLDBINPIDFILE
            RETVAL="$?"
            return
        fi
    done

    echo $"Upgrade failed!"
    RETVAL=1
    return $RETVAL
}
```

- **`do_configtest -q`** runs `/usr/sbin/nginx -t -q -c /etc/nginx/nginx.conf`: the new program on your files, as above. If that fails, it stops there and the old master keeps running.
- **`start-stop-daemon --stop --signal USR2 --pidfile $PIDFILE`** sends `USR2` to the master in `/run/nginx.pid` (`--stop` here only means "send a signal").
- **The loop** checks once a second, five times (`UPGRADEWAITLOOPS=5`, `SLEEPSEC=1`), for both pid files, and as soon as both exist sends **`QUIT`** to the old master.

Compared with the steps above, the package skips `WINCH` and the moment to look at the new workers: two pid files are all it checks before the old master is told to go. If the new program starts and then fails, there is no old master to go back to. On a host with systemd, the `#DEBHELPER#` part of the `postinst` that follows may also act on the unit, depending on the debhelper version that built the package; compare the master's PID before and after an upgrade to know whether it was upgraded in place or restarted.

```warning Check how the master was started
The new program is run from the path in the master's own command line, without searching `PATH`. A master started as plain `nginx` (`sudo nginx` keeps that name) has no path to run, and USR2 fails with `execve() failed while executing new binary process "nginx" (2: No such file or directory)`. Check with `ps -o args= -p "$(cat /run/nginx.pid)"`: it must show a full path such as `/usr/sbin/nginx`. The next lesson shows the failure.
```

```mistakes
- **`cp` straight over the running program.** Usually refused with `Text file busy`; copy next to it and rename over.
- **Testing with the old program.** `nginx -t` must run the new program, after it is in place and before USR2.
- **QUIT to the old master before looking at the new workers.** Once it is gone there is nothing to go back to.
- **Sending USR2 to a master started without a full path.** The exec fails, and only the error log says so.
- **Expecting limits, counters and session tickets to survive.** An upgrade starts every shared memory zone over.
- **A second USR2 before the old master is gone.** Both masters ignore it with `the changing binary signal is ignored`.
```

## Practice

```quiz
id: bu-oldbin
question: "After `kill -USR2` to the master, what does `/run/nginx.pid.oldbin` hold?"
options:
  - "The PID of the new master"
  - text: "The PID of the old master, which renamed its pid file so the new master can write nginx.pid"
    correct: true
  - "A copy of the old program"
  - "Nothing; it marks the upgrade as done"
explain: "nginx.pid then holds the new master's PID. When one of the two masters exits, the survivor's file is named nginx.pid again."
```

```quiz
id: bu-sockets
question: "How does the new master get the listening sockets that the old master holds?"
options:
  - "It binds the ports again with SO_REUSEADDR"
  - text: "It is started as the old master's child, inherits the open sockets, and finds their numbers in the NGINX environment variable"
    correct: true
  - "The old master closes them and the new one binds them a moment later"
  - "Through the systemd socket activation protocol"
explain: "The log line `using inherited sockets from \"6;7;\"` shows the numbers."
```

```quiz
id: bu-winch
question: "Two masters run after USR2. What does `kill -WINCH` to the old master do?"
options:
  - "Stops the old master at once"
  - "Re-reads the configuration"
  - text: "Shuts its workers down gracefully without starting new ones; the old master stays, with its sockets, so you can go back"
    correct: true
  - "Hands the old workers' connections to the new workers"
explain: "Connections stay with the worker that accepted them; the old ones finish their clients and exit."
```

```quiz
id: bu-reset
question: "Which of these starts over after a binary upgrade but not after a reload?"
options:
  - text: "The state of a `limit_req_zone`"
    correct: true
  - text: "stub_status counters"
    correct: true
  - "The listening sockets"
  - "Files in a proxy cache folder"
explain: "The new master builds every shared memory zone from nothing. Sockets are handed over, and cache files stay on disk for the cache loader to index."
```

```task
id: bu-debug
title: Upgrade the lab's nginx to the debug build
goal: |
  Replace the running nginx with `/usr/sbin/nginx-debug` without a restart, while it keeps serving: put the program at `/usr/sbin/nginx`, start the new master with USR2, send the old workers away, and end the old master. When you are done, one master runs, it runs the debug build, it took its sockets over from the master that was running when this task started, `/run/nginx.pid.oldbin` is gone, and `http://localhost/` answers. If you already upgraded during the lesson, do it once more: the check wants a master started after this task began.
setup: |
  mkdir -p /home/learner/lab
  [ -s /home/learner/lab/.master ] || cat /run/nginx.pid > /home/learner/lab/.master
hints:
  - "Copy to `/usr/sbin/nginx.new`, then `mv -f` it over `/usr/sbin/nginx`; run `sudo nginx -t` with the new program."
  - "`sudo kill -USR2 \"$(cat /run/nginx.pid)\"`, wait until `/run/nginx.pid.oldbin` and a new `/run/nginx.pid` exist, then WINCH and QUIT the PID in `/run/nginx.pid.oldbin`."
checks:
  - name: The master was started by USR2 from the one running before
    run: |
      m=$(cat /run/nginx.pid); o=$(cat /home/learner/lab/.master)
      if [ "$m" = "$o" ]; then echo "the master is still $o: no upgrade yet"
      elif grep -qF "] $m#$m: using inherited sockets" /var/log/nginx/error.log; then echo upgraded
      else echo "master $m did not inherit its sockets: it was started, not upgraded to"; fi
    expect: upgraded
  - name: The master runs nginx-debug
    run: sudo cmp -s /proc/"$(cat /run/nginx.pid)"/exe /usr/sbin/nginx-debug && echo debug || echo "master $(cat /run/nginx.pid) runs another program"
    expect: debug
  - name: The old master is gone
    run: |
      if [ -e /run/nginx.pid.oldbin ]; then echo "the old master $(cat /run/nginx.pid.oldbin) is still running"; else echo gone; fi
    expect: gone
    within: 30
  - name: One master runs as root
    run: |
      ps -u root -o args= | grep -c '^nginx: master process'
    expect: "1"
    within: 30
  - name: nginx answers
    run: curl -sS -m 5 -o /dev/null -w '%{http_code}' http://localhost/ 2>&1
    expect: "200"
solution: |
  sudo cp /usr/sbin/nginx-debug /usr/sbin/nginx.new && sudo mv -f /usr/sbin/nginx.new /usr/sbin/nginx
  sudo nginx -t
  sudo kill -USR2 "$(cat /run/nginx.pid)"
  i=0; until [ -e /run/nginx.pid.oldbin ] && [ -s /run/nginx.pid ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  sudo kill -WINCH "$(cat /run/nginx.pid.oldbin)"
  sudo kill -QUIT "$(cat /run/nginx.pid.oldbin)"
  i=0; while [ -e /run/nginx.pid.oldbin ] && [ $i -lt 80 ]; do i=$((i+1)); sleep 0.25; done
```
