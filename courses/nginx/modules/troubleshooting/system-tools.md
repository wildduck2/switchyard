---
id: system-tools
title: "Below nginx: sockets, processes and system calls"
summary: "Some failures are invisible to nginx's own logs: a port another program holds, a file the worker cannot reach, a limit set before nginx started, a worker stuck in the kernel. Read listeners and connections with ss, a worker's files, limits and state in /proc, and what strace, lsof and the journal show on a full server. Make nginx -t pass while the reload fails, and find the program in the way. Prepare the workers to leave a core file, and meet SELinux, AppArmor, perf, bpftrace and DTrace briefly."
minutes: 45
objectives:
  - "List who listens on a port, and the connections to a back end, with `ss`"
  - "Read a worker's open files, limits, kernel wait channel and working directory in `/proc`, and find a deleted log still held open"
  - "Read `strace` and `lsof` output for an accept, a refused connect and a forbidden open, and know where `journalctl` fits"
  - "Explain why `nginx -t` passes while a reload or a start fails to bind, and find the program holding the port"
  - "Prepare the workers to write a core file with `worker_rlimit_core` and `working_directory`, and say what `debug_points` and `stall_threshold` do"
  - "Recognise an SELinux or AppArmor denial, and name what perf, bpftrace and DTrace add"
sources:
  - title: "nginx: worker_rlimit_core"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_rlimit_core
  - title: "nginx: working_directory"
    url: https://nginx.org/en/docs/ngx_core_module.html#working_directory
  - title: "nginx: debug_points"
    url: https://nginx.org/en/docs/ngx_core_module.html#debug_points
  - title: "nginx: stall_threshold"
    url: https://nginx.org/en/docs/ngx_core_module.html#stall_threshold
  - title: "nginx: Debugging nginx with DTrace pid provider"
    url: https://nginx.org/en/docs/nginx_dtrace_pid_provider.html
  - title: "nginx: Controlling nginx (reopening log files)"
    url: https://nginx.org/en/docs/control.html
  - title: "ss(8)"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "proc_pid_limits(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_limits.5.html
resources:
  - title: "strace(1)"
    url: https://man7.org/linux/man-pages/man1/strace.1.html
    kind: reference
    note: "The -p, -f, -e trace=, -T and -o options used here."
  - title: "lsof(8)"
    url: https://man7.org/linux/man-pages/man8/lsof.8.html
    kind: reference
  - title: "core(5)"
    url: https://man7.org/linux/man-pages/man5/core.5.html
    kind: reference
    note: "core_pattern, piping cores to a program, and why a process may not dump."
  - title: "bpftrace one-liner tutorial"
    url: https://github.com/bpftrace/bpftrace/blob/master/docs/tutorial_one_liners.md
    kind: guide
  - title: "Red Hat: Using SELinux, troubleshooting problems"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/using_selinux/troubleshooting-problems-related-to-selinux_using-selinux
    kind: docs
---

## What nginx cannot see

nginx logs what it tried and what the kernel answered: `bind() ... (98: Address already in use)`, `open() ... (13: Permission denied)`, `accept4() ... (24: Too many open files)`. It cannot say which program holds the port, which directory refused, or who set the limit. That is the fifth step of the method, and its tools are the kernel's: `ss` for sockets, `/proc` for processes, `strace` for system calls.

A site to look at, and a log file of its own:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/tools.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  example.test;
    access_log   /var/log/nginx/tools.access.log;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/ 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

## Who listens: ss -ltnp

```console runnable
$ sudo ss -ltnp '( sport = :80 or sport = :8081 )'
State  Recv-Q Send-Q Local Address:Port  Peer Address:Port Process
LISTEN 0      511          0.0.0.0:80         0.0.0.0:*     users:(("nginx",pid=1203,fd=6),("nginx",pid=1202,fd=6),("nginx",pid=1200,fd=6))
LISTEN 0      5          127.0.0.1:8081       0.0.0.0:*     users:(("labapp",pid=1100,fd=3))
```
<!-- capture: nginx on 80 with backlog 511 and one entry per process (the worker count varies); labapp's process name and backlog -->

- **`-l -t -n`**: listening TCP sockets, numbers only; **`-p`**: the processes, which needs `sudo` for sockets of other users.
- **`Send-Q`** of a listener is its backlog, the longest accept queue the kernel keeps: 511 is nginx's default `backlog` on Linux. **`Recv-Q`** is how many connections are waiting in that queue right now. A `Recv-Q` that stays above 0 means the workers do not accept fast enough ([[performance-tuning]]).
- **`users:((...))`**: every process that has the socket open, with its PID and descriptor number. The master opened it and the workers inherited it, so all of them are listed.

When a port is in question, the first command is always this one, and the answer is a program name and a PID.

## Connections to a back end

`ss` also shows connections in a given state. Three slow requests in flight, and the connections they hold:

```console runnable
$ for n in 1 2 3; do (curl -sS -m 10 -o /dev/null 'http://example.test/slow?s=3' &); done; i=0; until [ "$(ss -Htn state established '( dport = :8081 )' | wc -l)" -ge 3 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; ss -Htn state established '( dport = :8081 )'
0      0          127.0.0.1:40512     127.0.0.1:8081
0      0          127.0.0.1:40516     127.0.0.1:8081
0      0          127.0.0.1:40526     127.0.0.1:8081
```
<!-- capture: three established connections to 8081; the local ports vary -->

- **`state established`** keeps only open connections; the column of states disappears, because there is one.
- **`'( dport = :8081 )'`**: the peer's port is 8081, so these are nginx's connections **to** the back end.

During an incident this is the count of requests waiting on one back end right now. A number that keeps growing is a back end that has stopped answering; `state syn-sent` instead lists connections still waiting for the back end to accept, which is what a firewall that drops packets looks like before the 504. When the three requests are done:

```console runnable
$ i=0; while [ "$(ss -Htn state established '( dport = :8081 )' | wc -l)" -gt 0 ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Htn state time-wait '( dport = :8081 or sport = :8081 )' | wc -l
3
```
<!-- capture: a count of TIME-WAIT sockets, about one per request; it depends on which side closed first -->

Each request used a new connection, and each closed connection waits in `TIME-WAIT` for a minute on the side that closed first. A bare address in `proxy_pass` is an implicit upstream, which keeps no idle connections, so a busy site proxying that way can collect tens of thousands of them and run short of local ports ([[upstreams-and-load-balancing]] adds `keepalive` through an `upstream {}` group).

## A worker from the inside: /proc

The workers are the master's children. Take one:

```console runnable
$ w=$(pgrep -P "$(cat /run/nginx.pid)" | head -n 1); ps -o user=,pid=,ppid=,stat=,cmd= -p "$w"; sudo ls -l /proc/"$w"/fd | grep -E 'log|socket' | head -n 5
nginx       1202    1200 S    nginx: worker process
l-wx------ 1 nginx nginx 64 Nov 17 10:40 2 -> /var/log/nginx/error.log
l-wx------ 1 nginx nginx 64 Nov 17 10:40 4 -> /var/log/nginx/access.log
lrwx------ 1 nginx nginx 64 Nov 17 10:40 6 -> socket:[52114]
l-wx------ 1 nginx nginx 64 Nov 17 10:40 7 -> /var/log/nginx/error.log
l-wx------ 1 nginx nginx 64 Nov 17 10:40 8 -> /var/log/nginx/tools.access.log
```
<!-- capture: the worker runs as nginx; its descriptor numbers and the order of the files vary -->

- **`pgrep -P PID`** lists the children of the master, whose PID is in `/run/nginx.pid`. Never assume how many there are; `head -n 1` takes one.
- **`/proc/PID/fd`** has one link per open descriptor: the log files, the listening sockets, and, while requests run, the client and back-end connections. It is what `lsof` reads.

### A deleted log, still open

A classic: the disk is full, `du` finds nothing large, because someone deleted a log file that nginx still writes to. The space stays used until the last descriptor is closed:

```console runnable
$ w=$(pgrep -P "$(cat /run/nginx.pid)" | head -n 1); sudo rm /var/log/nginx/tools.access.log; curl -sS -m 10 -o /dev/null http://example.test/; sudo ls -l /proc/"$w"/fd | grep deleted
l-wx------ 1 nginx nginx 64 Nov 17 10:41 8 -> /var/log/nginx/tools.access.log (deleted)
```
<!-- capture: the deleted log held open -->

The request was logged, into a file no longer in any directory. **`(deleted)`** marks it. `sudo find /proc/[0-9]*/fd -lname '*(deleted)'` finds every such file on a machine, and `lsof +L1` does the same. The fix is not to restart, but to tell nginx to open its log files again, which the master does by name, creating them if needed ([Controlling nginx](https://nginx.org/en/docs/control.html)):

```console runnable
$ sudo nginx -s reopen; w=$(pgrep -P "$(cat /run/nginx.pid)" | head -n 1); i=0; while sudo ls -l /proc/"$w"/fd | grep -q deleted && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ls -l /var/log/nginx/tools.access.log; sudo ls -l /proc/"$w"/fd | grep tools
-rw-r--r-- 1 nginx root 0 Nov 17 10:42 /var/log/nginx/tools.access.log
l-wx------ 1 nginx nginx 64 Nov 17 10:41 8 -> /var/log/nginx/tools.access.log
```
<!-- capture: a new, empty file owned by nginx; the worker's descriptor now points at it, without "(deleted)" -->

The master created a new, empty file, made the workers' user its owner, and told the workers to switch to it; the old one's space is free as soon as the last process closes it.

`-s reopen` sends `USR1`, which is what log rotation does after it renames the files ([[logging]]).

### Limits, state and working directory

```console runnable
$ w=$(pgrep -P "$(cat /run/nginx.pid)" | head -n 1); grep -E 'Max open files|Max core file size' /proc/"$w"/limits; sudo cat /proc/"$w"/wchan; echo; grep -E '^(State|Threads)' /proc/"$w"/status; sudo readlink /proc/"$w"/cwd
Max core file size        0                    unlimited            bytes
Max open files            1048576              1048576              files
ep_poll
State:	S (sleeping)
Threads:	1
/
```
<!-- capture: the limits come from how the node was started and vary; wchan may read 0 in a container; the cwd -->

- **[`/proc/PID/limits`](https://man7.org/linux/man-pages/man5/proc_pid_limits.5.html)**: the limits the process really has, soft then hard. `Max open files` bounds the connections a worker can hold; when it is lower than `worker_connections` needs, the error log says `accept4() failed (24: Too many open files)` at `crit`, and the fix is `worker_rlimit_nofile` ([[performance-tuning]]). The limits come from whoever started nginx: a systemd unit's `LimitNOFILE=`, a container's settings, a shell's `ulimit`. That is why they belong to step 5: no nginx configuration file shows them, unless it sets them.
- **`wchan`**: the kernel function the process sleeps in. **`ep_poll`** is a worker waiting in `epoll_wait` for the next event, which is normal. A worker that shows something else every time you look, with `State: D (disk sleep)`, is stuck in the kernel, on a slow disk or a network file system, and every connection it holds waits with it. That is the worker whose `$pid` the access log shows on all the slow requests.
- **`cwd`**: the working directory, where a core file goes when the kernel writes it as a plain file. Here it is `/`, which the workers' user cannot write. The section on core files below changes it.

## strace: the system calls

`strace` attaches to a running process and prints each system call it makes, with its arguments and result. It is not installed on this node (it comes with the Linux course's `linux-system` add-on), so here is what it shows. On a server running this module's earlier sites, attach to one worker, follow its threads, and keep to the network and file calls; then ask for the cart of the first lesson and the secret file of the last one:

```text
$ sudo strace -f -p "$w" -e trace=network,file -T
strace: Process 1202 attached
accept4(6, {sa_family=AF_INET, sin_port=htons(51744), sin_addr=inet_addr("127.0.0.1")}, [112 => 16], SOCK_NONBLOCK) = 3 <0.000021>
recvfrom(3, "GET /cart/ HTTP/1.1\r\nHost: shop.e"..., 1024, 0, NULL, NULL) = 83 <0.000012>
socket(AF_INET, SOCK_STREAM, IPPROTO_IP) = 12 <0.000015>
connect(12, {sa_family=AF_INET, sin_port=htons(8083), sin_addr=inet_addr("127.0.0.1")}, 16) = -1 EINPROGRESS (Operation now in progress) <0.000041>
getsockopt(12, SOL_SOCKET, SO_ERROR, [ECONNREFUSED], [4]) = 0 <0.000008>
openat(AT_FDCWD, "/home/learner/lab/site/secret.html", O_RDONLY|O_NONBLOCK) = -1 EACCES (Permission denied) <0.000014>
```

- **`-p PID`** attaches to a running process; **`-f`** follows its threads too (thread pools, [[performance-tuning]]); **`-e trace=network,file`** keeps the socket calls and the calls that take a file name; **`-T`** adds the time spent in each call. `-tt` adds the clock time, `-s 200` prints longer strings, `-o FILE` writes to a file.
- **`accept4(6, ...) = 3`**: a new client on listening socket 6, now descriptor 3. **`recvfrom(3, "GET /cart/ ...")`**: the request as it arrived.
- **`connect(...) = -1 EINPROGRESS`**, then **`getsockopt(..., SO_ERROR, [ECONNREFUSED])`**: the non-blocking connect to a back end, and its result read later, which is the `111: Connection refused` of the error log.
- **`openat(...) = -1 EACCES`**: the exact file the kernel refused, which is the `13: Permission denied` of the error log.

The error log already has most of this. `strace` earns its place when the log has nothing: a worker that is busy and logs nothing (it shows the call that does not return, and `-T` its duration), a configuration file nginx reads that you did not expect (`strace -e trace=file nginx -t`), or a master that refuses a reload (attach to the master, and see the `bind` fail). It slows the traced process down several times over, so attach briefly. Containers often forbid it: attaching needs the `CAP_SYS_PTRACE` capability, which [[nginx-in-containers]] discusses.

## lsof

`lsof` lists open files, sockets included, from `/proc`. Also not on this node; on a server:

```text
$ sudo lsof -nP -iTCP:80 -sTCP:LISTEN
COMMAND  PID  USER   FD   TYPE DEVICE SIZE/OFF NODE NAME
nginx   1200  root    6u  IPv4  52114      0t0  TCP *:80 (LISTEN)
nginx   1202 nginx    6u  IPv4  52114      0t0  TCP *:80 (LISTEN)
$ sudo lsof -nP +L1
COMMAND  PID  USER   FD   TYPE DEVICE SIZE/OFF NLINK  NODE NAME
nginx   1202 nginx    8w   REG  259,1 81920000     0 41923 /var/log/nginx/tools.access.log (deleted)
```

**`-nP`** skips name and port lookups; **`-iTCP:80 -sTCP:LISTEN`** is "who listens on 80", the same answer as `sudo ss -ltnp`; **`+L1`** lists files with fewer than one link, the deleted ones still open. On this node, `ss -p` and `/proc/PID/fd` give the same answers, as above.

## nginx -t passes, the reload fails

A configuration can be valid and still impossible to run. Start a program on a port, then give nginx a server on the same port:

```console runnable
$ (setsid python3 -m http.server 8088 --bind 127.0.0.1 --directory /tmp > /dev/null 2>&1 &); i=0; until ss -Hltn '( sport = :8088 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8088 )'
LISTEN 0      5          127.0.0.1:8088      0.0.0.0:*
```

```sh runnable
sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen  127.0.0.1:8088;
    return  200 "status ok\n";
}
EOF
```

```console runnable
$ n=$(grep -c 'still could not bind' /var/log/nginx/error.log); sudo nginx -t && sudo nginx -s reload; echo "reload exit status: $?"; i=0; until [ "$(grep -c 'still could not bind' /var/log/nginx/error.log)" -gt "$n" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep -E 'reconfiguring|bind' /var/log/nginx/error.log | tail -n 13; curl -sS -m 10 -D - -o /dev/null http://127.0.0.1:8088/ | tr -d '\r' | grep -E '^(HTTP|Server)'
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
reload exit status: 0
2026/11/17 10:45:00 [notice] 1200#1200: signal 1 (SIGHUP) received from 1650, reconfiguring
2026/11/17 10:45:00 [notice] 1200#1200: reconfiguring
2026/11/17 10:45:00 [emerg] 1200#1200: bind() to 127.0.0.1:8088 failed (98: Address already in use)
2026/11/17 10:45:00 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:45:00 [emerg] 1200#1200: bind() to 127.0.0.1:8088 failed (98: Address already in use)
2026/11/17 10:45:00 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:45:01 [emerg] 1200#1200: bind() to 127.0.0.1:8088 failed (98: Address already in use)
2026/11/17 10:45:01 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:45:01 [emerg] 1200#1200: bind() to 127.0.0.1:8088 failed (98: Address already in use)
2026/11/17 10:45:01 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:45:02 [emerg] 1200#1200: bind() to 127.0.0.1:8088 failed (98: Address already in use)
2026/11/17 10:45:02 [notice] 1200#1200: try again to bind() after 500ms
2026/11/17 10:45:02 [emerg] 1200#1200: still could not bind()
HTTP/1.0 200 OK
Server: SimpleHTTP/0.6 Python/3.13.7
```
<!-- capture: the test passes, the reload exits 0, five bind failures then "still could not bind()"; Python's version in the Server header -->

- **`nginx -t` passed.** It does bind each address to test it, but it ignores "address in use": it has to, because the running nginx holds its own ports, and every test would fail otherwise.
- **`nginx -s reload` exited 0.** All it does is send `SIGHUP` to the master. Whether the master could apply the new configuration is written only in the error log.
- **The master tried five times, half a second apart**, then gave up with **`still could not bind()`** and kept the old configuration. The old workers went on serving without interruption, which is the point of a reload.
- **The wrong program answers on 8088**: `Server: SimpleHTTP/0.6 Python/...`, Python's server.

On a fresh start (`sudo nginx`, or `systemctl start nginx`) the same failure is fatal: the five `bind()` lines go to the terminal or the journal, and nginx exits with status 1. Who holds the port is one command away:

```console runnable
$ sudo ss -Hltnp '( sport = :8088 )'; p=$(sudo ss -Hltnp '( sport = :8088 )' | grep -o 'pid=[0-9]*' | head -n 1 | cut -d= -f2); ps -o user=,pid=,cmd= -p "$p"
LISTEN 0      5          127.0.0.1:8088      0.0.0.0:*    users:(("python3",pid=1640,fd=3))
learner     1640 python3 -m http.server 8088 --bind 127.0.0.1 --directory /tmp
```
<!-- capture: python3 holds 8088 -->

The usual culprits on a real server: a second web server (Apache's package started at boot, a development server), an old nginx master that did not stop (a pid file that does not match the running master), or another nginx instance with its own configuration. Stop the program, or move one of them to another port; then reload, and confirm:

```console runnable
$ p=$(sudo ss -Hltnp '( sport = :8088 )' | grep -o 'pid=[0-9]*' | head -n 1 | cut -d= -f2); kill "$p"; i=0; while ss -Hltn '( sport = :8088 )' | grep -q . && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx -s reload; i=0; until curl -sS -m 10 http://127.0.0.1:8088/ 2>/dev/null | grep -qx 'status ok' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8088/; sudo ss -Hltnp '( sport = :8088 )' | grep -o 'users:(("[^"]*"'
status ok
users:(("nginx"
```
<!-- capture: nginx's answer, and nginx now holds the port -->

Two other `bind()` errors fail `nginx -t` as well as the start, because they are not "in use": `(99: Cannot assign requested address)`, a `listen` on an address the machine does not have (a typo, or an address that appears only later, with a VPN or a failover IP), and `(13: Permission denied)`, a port below 1024 for a master that does not run as root, or a port SELinux does not allow.

## The journal, on a server with systemd

On a server where systemd starts nginx, what nginx prints before its error log is open (a failed start, a configuration error at boot) goes to the journal with the unit's own messages. This node has no systemd; on a server:

```text
$ journalctl -u nginx --since "10 min ago" --no-pager
Nov 17 10:50:01 web1 systemd[1]: Starting nginx.service - nginx - high performance web server...
Nov 17 10:50:01 web1 nginx[2210]: nginx: [emerg] bind() to 0.0.0.0:80 failed (98: Address already in use)
Nov 17 10:50:03 web1 nginx[2210]: nginx: [emerg] still could not bind()
Nov 17 10:50:03 web1 systemd[1]: nginx.service: Control process exited, code=exited, status=1/FAILURE
Nov 17 10:50:03 web1 systemd[1]: nginx.service: Failed with result 'exit-code'.
Nov 17 10:50:03 web1 systemd[1]: Failed to start nginx.service - nginx - high performance web server.
```

**`-u nginx`** keeps one unit; **`--since`** and **`-n 50`** bound it; **`-f`** follows it live. `systemctl status nginx` shows the unit's state and its last journal lines. Two limits: the journal has nothing about requests, which go to nginx's own logs; and `systemctl reload nginx` reports success when the signal is sent, exactly like `nginx -s reload`, so a refused reload is again only in the error log.

## SELinux and AppArmor

A mandatory access control system refuses what the file modes allow, and nginx sees only the kernel's `13: Permission denied`. Neither runs on this node; the signs on a server:

- **SELinux** (Red Hat, Fedora, Rocky, Alma), when `getenforce` says `Enforcing`. nginx runs in the `httpd_t` domain and may only use what the policy allows. Three classic denials: `connect() to 127.0.0.1:8081 failed (13: Permission denied) while connecting to upstream`, a 502, because by default a web server may connect only to a short list of web ports, fixed with `setsebool -P httpd_can_network_connect 1`; `open() "/srv/site/index.html" failed (13: Permission denied)` with every mode correct, because the files lack the `httpd_sys_content_t` label, fixed with `semanage fcontext -a -t httpd_sys_content_t "/srv/site(/.*)?"` and `restorecon -Rv /srv/site`; and `bind() to 0.0.0.0:8443 failed (13: Permission denied)`, fixed with `semanage port -a -t http_port_t -p tcp 8443`. The denial itself is in the audit log: `ausearch -m avc -ts recent` shows an `avc: denied { name_connect }` line naming `comm="nginx"` and the two labels.
- **AppArmor** (Ubuntu, Debian, SUSE) confines programs that have a profile; `sudo aa-status` lists them. nginx's packages install no profile, so nginx usually runs unconfined; when a profile does confine it, a denial is a kernel log line with `apparmor="DENIED"`, the `operation`, the `profile`, the `name` of the file and `comm="nginx"`, read with `journalctl -k` or `dmesg`.

The rule for both: when nginx says `13: Permission denied` and `namei -l` shows nothing wrong, read the audit or kernel log before changing a single mode. Never turn the whole system off to make it work.

## When a worker crashes: core files

A worker that dies leaves one line in the error log, at `alert`:

```text
2026/11/17 11:00:00 [alert] 1200#1200: worker process 1202 exited on signal 11 (core dumped)
```

Signal 11 is a segmentation fault: a bug, most often in a third-party module. The master starts a new worker, so the site keeps working, with every connection of the dead worker lost. **`(core dumped)`** appears only when the kernel wrote a core file, and by default it will not: the workers' core size limit is often 0, and their working directory, `/`, is not theirs to write. Two directives of the core module change that:

- **[`worker_rlimit_core`](https://nginx.org/en/docs/ngx_core_module.html#worker_rlimit_core)** `size;` sets the workers' core size limit (`RLIMIT_CORE`), "used to increase the limit without restarting the main process": the master runs as root and can raise it for the workers it starts.
- **[`working_directory`](https://nginx.org/en/docs/ngx_core_module.html#working_directory)** `directory;` is where workers run, "primarily used when writing a core-file, in which case a worker process should have write permission for the specified directory". A directory that does not exist, or that the workers cannot enter, is fatal: they log `chdir("...") failed` and exit with code 2, and the master logs that they "cannot be respawned".

Both go in the main context, next to `pid`. Linux removes a process's right to dump core when it changes user, and nginx gives it back to its workers after the switch, so nothing else is needed in nginx. One more setting is the kernel's, not nginx's: **`/proc/sys/kernel/core_pattern`**:

```console runnable
$ cat /proc/sys/kernel/core_pattern
core
```
<!-- capture: this node's core_pattern comes from the host kernel; it may be a pipe to a program, such as |/usr/lib/systemd/systemd-coredump or apport -->

A plain name such as `core` means "a file of that name in the process's working directory", where `working_directory` matters. A value starting with `|` sends the core to a program instead: on systemd servers `systemd-coredump`, read with `coredumpctl list nginx` and `coredumpctl gdb`; on Ubuntu desktops `apport`. Then the working directory does not matter, and [core(5)](https://man7.org/linux/man-pages/man5/core.5.html) notes that the core size limit is ignored too. In a container, the pattern is the host's, and so is the program it names. The task below prepares this node's workers.

With a core file, `gdb /usr/sbin/nginx core.1202` and its `bt` command print where the worker died; nginx.org's `nginx-dbg` package provides the symbols that make the names readable. That backtrace, `nginx -V`, and the configuration are what a bug report needs.

### debug_points

[`debug_points`](https://nginx.org/en/docs/ngx_core_module.html#debug_points) `abort | stop;` acts when nginx detects an internal error, "e.g. the leak of sockets on restart of working processes". Such a leak is reported at a worker's exit as `open socket #N left in connection M`, followed by `aborting`. With `debug_points abort`, the worker then calls `abort()`, which leaves a core file of the moment; with `stop`, it stops itself with `SIGSTOP`, so `gdb -p` can attach to it as it is. It is a developer's setting, for chasing a leak in a module, not for a server in service.

### stall_threshold, a commercial feature

A worker blocked inside one operation (a slow disk read, a long regular expression, a blocking call in a module) delays every other connection it holds. NGINX Plus, the commercial edition, reports a stall when one pass of a worker's event loop takes longer than 1000 ms, and [`stall_threshold`](https://nginx.org/en/docs/ngx_core_module.html#stall_threshold) (since 1.29.0, in the `events` block) changes that time; "if the `timer_resolution` directive is enabled, the time threshold will be ignored". It is part of the commercial subscription, not of the open-source nginx used here. Without it, the same problem shows as many slow requests at once in the access log, all with the same `$pid`; that worker's `wchan` and `State` in `/proc`, as above; and `strace -T -p` on it, which shows the call that takes the time.

## perf, bpftrace and DTrace, at a glance

These answer "where does the CPU go" and "what happens inside a running process" without changing it. None is installed on this node, and each needs privileges a container rarely has, so here is only what each is for:

- **perf**, Linux's profiler. `sudo perf top -p "$w"` shows live which functions a worker spends its CPU in; `sudo perf record -g -p "$w" -- sleep 10`, then `sudo perf report --stdio`, records ten seconds with call stacks. It is how you find that a worker spends half its time in a regular expression, in TLS handshakes or in `gzip`. Names need symbols: nginx.org's `nginx-dbg` package for nginx, the distribution's packages for libraries.
- **bpftrace**, small programs attached to kernel events and function entries, run in the kernel. One-liners:

  ```text
  # every file an nginx process opens, live
  sudo bpftrace -e 'tracepoint:syscalls:sys_enter_openat /comm == "nginx"/ { printf("%d %s\n", pid, str(args->filename)); }'
  # results of nginx's connect() calls, counted: 0 and -115 (EINPROGRESS) are normal, -111 is refused
  sudo bpftrace -e 'tracepoint:syscalls:sys_exit_connect /comm == "nginx"/ { @[args->ret] = count(); }'
  ```

  Unlike `strace`, it does not stop the process at each call, so it is safe to run for longer on a busy server.
- **DTrace**, the same idea on Solaris, macOS and FreeBSD. [Debugging nginx with DTrace pid provider](https://nginx.org/en/docs/nginx_dtrace_pid_provider.html) traces nginx's own functions from outside, since "it doesn't require any code changes": its example attaches to `ngx_http_process_request` and reads nginx's request structure to print each request line as it is handled. On Linux, `bpftrace` does the same with `uprobe:/usr/sbin/nginx:FUNCTION` probes, given the symbols.

The order stays the same as the rest of this module: the logs first, `ss` and `/proc` next, and these tools only for the questions the others cannot answer.

```mistakes
- **Trusting `nginx -t` to prove a reload will work.** It ignores ports already in use; read the error log after every reload.
- **Trusting the exit status of a reload.** `nginx -s reload` and `systemctl reload nginx` only send a signal.
- **Killing nginx to free a port.** Find the program that holds it with `sudo ss -ltnp` first; it is often not nginx.
- **Deleting a large log to free space.** The space stays used while nginx holds the file; truncate it or rotate it and `nginx -s reopen`.
- **Expecting a core file by default.** The workers need a core size limit, a writable `working_directory`, and a `core_pattern` that writes files.
- **Changing modes when SELinux refused.** Read the audit log first: the labels, not the modes, are wrong.
- **Leaving `strace` attached to a busy worker.** It slows every system call; attach for seconds, or use `bpftrace`.
```

## Practice

```quiz
id: st-t-passes
question: "`nginx -t` reports success, `nginx -s reload` exits 0, and the new server on port 8443 does not answer. Where is the reason?"
options:
  - text: "In the main error log: the master could not bind the port, logged `[emerg] ... still could not bind()` and kept the old configuration"
    correct: true
  - text: "Nowhere: a successful test means the reload worked"
    why: "The test ignores ports in use."
  - text: "In the access log"
  - text: "In the output of `nginx -s reload`"
    why: "It only sends the signal and returns."
explain: "Run `sudo ss -ltnp` for the port to find the program that holds it."
```

```quiz
id: st-deleted
question: "The disk is full; `du -sh /var/log/nginx` shows 20 MB, and `df` shows 30 GB used there. What is the likely cause, and the fix?"
options:
  - text: "A deleted log file that nginx still holds open; `nginx -s reopen` lets the space go"
    correct: true
  - text: "The error log is buffered in memory"
  - text: "`du` cannot read nginx's files"
    why: "It reads the directory; a deleted file is in no directory."
  - text: "The access log is compressed"
explain: "`/proc/PID/fd` or `lsof +L1` shows files marked `(deleted)`."
```

```quiz
id: st-wchan
question: "Many unrelated requests are slow at the same moment, all with the same `$pid`, and that worker shows `State: D (disk sleep)` each time you look. What is going on?"
options:
  - text: "The worker is blocked in the kernel, probably on a slow disk or network file system, and every connection it holds waits"
    correct: true
  - text: "The worker is idle, waiting for events"
    why: "That is `S` and `ep_poll`."
  - text: "The back end is slow"
    why: "A slow back end does not block a worker; it waits in the event loop."
  - text: "The client is slow"
explain: "One blocked worker delays all of its connections; `strace -T` or `perf` shows where."
```

```quiz
id: st-core
question: "Which settings are needed for a crashing worker to leave a core file as a plain file?"
options:
  - text: "A core size limit for the workers (`worker_rlimit_core`)"
    correct: true
  - text: "A `working_directory` the workers' user can write"
    correct: true
  - text: "A `core_pattern` that names a file, not a pipe"
    correct: true
  - text: "`debug_points abort`"
    why: "That aborts on internal errors nginx detects; it is not needed for a crash to dump."
explain: "nginx makes the workers dumpable again after it changes user; the rest is limits, a directory and the kernel's pattern."
```

```quiz
id: st-selinux
question: "On a Rocky Linux server, a new `proxy_pass` to port 8081 gives 502 with `connect() to 127.0.0.1:8081 failed (13: Permission denied)`. The back end works with `curl`. What do you check first?"
options:
  - text: "The audit log, for an SELinux `avc: denied { name_connect }` from nginx; `httpd_can_network_connect` allows it"
    correct: true
  - text: "The back end's file modes"
    why: "Connecting to a port involves no file."
  - text: "`proxy_read_timeout`"
  - text: "Whether nginx runs as root"
explain: "A refusal by the kernel, with no firewall involved and the back end up, is the policy's."
```

```task
id: st-bind-culprit
title: Find who holds the port, and give it to nginx
goal: |
  The setup starts a program on `127.0.0.1:8095` and writes `/etc/nginx/conf.d/status.conf`, a server on that port that should answer `status ok`. The reload "succeeded", and the port answers with something else.

  - Write the name of the program that holds the port, as `ss` shows it in its `users:` field, to `/home/learner/lab/culprit.txt`.
  - Stop that program, and make nginx serve the port.
setup: |
  ss -Hltn '( sport = :8095 )' | grep -q . || (setsid python3 -m http.server 8095 --bind 127.0.0.1 --directory /tmp > /dev/null 2>&1 &)
  i=0; until ss -Hltn '( sport = :8095 )' | grep -q . || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
  rm -f /home/learner/lab/culprit.txt
  sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
  server {
      listen  127.0.0.1:8095;
      return  200 "status ok\n";
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`grep -E 'bind|still' /var/log/nginx/error.log | tail -n 3` shows why the reload did not take the port."
  - "`sudo ss -Hltnp '( sport = :8095 )'` names the program and its PID."
  - "After `kill PID`, wait until the port is free, then `sudo nginx -s reload`."
checks:
  - name: culprit.txt names the program
    run: cat /home/learner/lab/culprit.txt 2>&1
    match: "^python"
  - name: nginx holds 127.0.0.1:8095
    run: sudo ss -Hltnp '( sport = :8095 )' | grep -o 'users:(("[^"]*"' || echo "nothing listens on 8095"
    expect: 'users:(("nginx"'
    within: 15
  - name: The port answers status ok
    run: curl -sS -m 5 http://127.0.0.1:8095/ 2>&1
    expect: status ok
    within: 15
solution: |
  sudo ss -Hltnp '( sport = :8095 )' | grep -o 'users:(("[^"]*"' | cut -d '"' -f 2 > ~/lab/culprit.txt
  cat ~/lab/culprit.txt
  p=$(sudo ss -Hltnp '( sport = :8095 )' | grep -o 'pid=[0-9]*' | head -n 1 | cut -d= -f2)
  kill "$p"
  i=0; while ss -Hltn '( sport = :8095 )' | grep -q . && [ $i -lt 40 ]; do i=$((i + 1)); sleep 0.25; done
  sudo nginx -t && sudo nginx -s reload
```

```task
id: st-core-ready
title: Get the workers ready to leave a core file
goal: |
  Prepare the system nginx so that a crashing worker could write a core file of up to 500 MB as a plain file:

  - Create `/var/tmp/nginx-cores`, writable by the `nginx` user and not writable by others.
  - In `/etc/nginx/nginx.conf`, main context, set the workers' core size limit to `500m` and their working directory to `/var/tmp/nginx-cores`.
  - Reload, so that every worker runs with both.

  The checks read each worker's `/proc/PID/limits` and `/proc/PID/cwd`.
setup: |
  sudo sed -i '/^worker_rlimit_core/d; /^working_directory/d' /etc/nginx/nginx.conf
  sudo rm -rf /var/tmp/nginx-cores
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`sudo install -d -o nginx -g nginx -m 700 /var/tmp/nginx-cores` creates the directory with its owner and mode in one step."
  - "Both directives go in the main context, for example right after the `pid` line: `worker_rlimit_core 500m;` and `working_directory /var/tmp/nginx-cores;`."
  - "After the reload, the old workers may take a moment to leave; `pgrep -P \"$(cat /run/nginx.pid)\"` lists the current children."
checks:
  - name: The directory is writable by nginx and not by others
    run: |
      d=/var/tmp/nginx-cores
      if [ ! -d $d ]; then echo "no $d"; else
        sudo -u nginx test -w $d && echo "nginx can write" || echo "nginx cannot write"
        find $d -maxdepth 0 -perm -o+w | grep -q . && echo "others can write" || echo "others cannot write"
      fi
    expect: |
      nginx can write
      others cannot write
  - name: Every worker's core size limit is 500 MB
    run: for p in $(pgrep -P "$(cat /run/nginx.pid)"); do sudo grep 'Max core file size' /proc/$p/limits | awk '{print $5}'; done | sort -u
    expect: "524288000"
    within: 20
  - name: Every worker runs in /var/tmp/nginx-cores
    run: for p in $(pgrep -P "$(cat /run/nginx.pid)"); do sudo readlink /proc/$p/cwd; done | sort -u
    expect: /var/tmp/nginx-cores
    within: 20
solution: |
  sudo install -d -o nginx -g nginx -m 700 /var/tmp/nginx-cores
  sudo sed -i 's|^pid .*|&\nworker_rlimit_core  500m;\nworking_directory  /var/tmp/nginx-cores;|' /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
```
