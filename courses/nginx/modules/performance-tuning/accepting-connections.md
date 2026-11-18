---
id: accepting-connections
title: "Accepting connections"
summary: "Before a worker can serve a connection it has to accept it, and several workers waiting on one listening socket raise old questions: who wakes up, who wins, and what happens to the connections nobody takes. Meet the thundering herd and nginx's three answers to it (accept_mutex, EPOLLEXCLUSIVE and reuseport), count which worker took each of 400 connections with and without reuseport, stop one worker and watch reuseport strand the connections the kernel gave it, set multi_accept, fill a backlog of four on a private nginx and watch the kernel drop SYNs that come back a second or three later, and read the kernel's queue, port and TIME-WAIT settings without changing them."
minutes: 40
objectives:
  - "Explain the thundering herd, and how `accept_mutex`, EPOLLEXCLUSIVE and `reuseport` each answer it"
  - "Set `accept_mutex`, `accept_mutex_delay`, `lock_file` and `multi_accept`, and say when each matters"
  - "Count connections per worker with `$pid`, with and without `listen ... reuseport`, and see a stopped worker strand its share"
  - "Read a listening socket's accept queue and backlog in `ss`, and see a full queue drop SYNs in `nstat`"
  - "Read `net.core.somaxconn`, `net.ipv4.tcp_max_syn_backlog`, `net.ipv4.ip_local_port_range`, `net.ipv4.tcp_tw_reuse` and `net.ipv4.tcp_fastopen` without changing them"
  - "Say what the `listen` parameters `backlog=`, `deferred`, `fastopen=`, `rcvbuf=` and `sndbuf=` do"
sources:
  - title: "nginx: Core functionality (accept_mutex, accept_mutex_delay, lock_file, multi_accept)"
    url: https://nginx.org/en/docs/ngx_core_module.html#accept_mutex
  - title: "nginx: ngx_http_core_module, listen"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx source: ngx_event.c (EPOLLEXCLUSIVE, the accept mutex, reuseport sockets per worker)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event.c
  - title: "nginx source: ngx_event_accept.c (multi_accept, ngx_reorder_accept_events)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_accept.c
  - title: "F5 NGINX blog: Socket Sharding in NGINX Release 1.9.1"
    url: https://www.f5.com/company/blog/nginx/socket-sharding-nginx-release-1-9-1
  - title: "Cloudflare blog: Why does one NGINX worker take all the load?"
    url: https://blog.cloudflare.com/the-sad-state-of-linux-socket-balancing/
  - title: "listen(2)"
    url: https://man7.org/linux/man-pages/man2/listen.2.html
  - title: "Linux kernel: IP sysctl (tcp_max_syn_backlog, ip_local_port_range, tcp_tw_reuse, tcp_fastopen)"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "Linux kernel: /proc/sys/net (somaxconn)"
    url: https://docs.kernel.org/admin-guide/sysctl/net.html
---

## One socket, many workers

A worker accepts a connection from a listening socket. With one worker that is simple. With several, the stock configuration gives them all the same listening socket, inherited from the master, and every worker watches it in its own epoll instance. When a connection arrives, which of them should wake?

The naive answer, all of them, is the **thundering herd**: every idle worker wakes, every one calls `accept()`, one gets the connection and the rest get `EAGAIN` and go back to sleep, having spent a wake-up and a system call for nothing. With many workers and many short connections, that waste is real.

nginx has had three answers, and the newest two need no setting:

| Answer | Since | How it works |
| --- | --- | --- |
| `accept_mutex` | always; on by default until 1.11.3 | A lock in shared memory. Only the worker holding it watches the listening sockets; the others do not watch them at all. |
| EPOLLEXCLUSIVE | nginx 1.11.3, Linux 4.5 | Each worker adds the shared socket to its epoll with this flag, and the kernel wakes one waiting worker per event instead of all. |
| `listen ... reuseport` | nginx 1.9.1, Linux 3.9 | Each worker gets a listening socket of its own on the same address and port (`SO_REUSEPORT`), and the kernel picks one socket per new connection by a hash of the addresses and ports. |

In nginx's source, `ngx_event_process_init()` in `ngx_event.c` decides per listening socket: a `reuseport` socket belongs to one worker, and the others skip it; otherwise, with the accept mutex off, epoll and more than one worker, the socket is added with `EPOLLEXCLUSIVE`; with the mutex on, it is added only while the worker holds the mutex.

## accept_mutex and its two helpers

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`accept_mutex`](https://nginx.org/en/docs/ngx_core_module.html#accept_mutex) | `accept_mutex on \| off;` | `accept_mutex off;` | `events` |
| [`accept_mutex_delay`](https://nginx.org/en/docs/ngx_core_module.html#accept_mutex_delay) | `accept_mutex_delay time;` | `accept_mutex_delay 500ms;` | `events` |
| [`lock_file`](https://nginx.org/en/docs/ngx_core_module.html#lock_file) | `lock_file file;` | `lock_file logs/nginx.lock;` | `main` |

`accept_mutex`: "If accept_mutex is enabled, worker processes will accept new connections by turn. Otherwise, all worker processes will be notified about new connections, and if volume of new connections is low, some of the worker processes may just waste system resources." The page adds: "There is no need to enable accept_mutex on systems that support the EPOLLEXCLUSIVE flag (1.11.3) or when using reuseport", and "Prior to version 1.11.3, the default value was on." Old tuning advice that says to turn it off is describing that old default.

`accept_mutex_delay`: "If accept_mutex is enabled, specifies the maximum time during which a worker process will try to restart accepting new connections if another worker process is currently accepting new connections." The same delay is the pause before a worker retries `accept()` after running out of descriptors, which the last lesson saw.

`lock_file`: "nginx uses the locking mechanism to implement accept_mutex and serialize access to shared memory. On most systems the locks are implemented using atomic operations, and this directive is ignored. On other systems the 'lock file' mechanism is used." Linux is one of the most: on this node the directive changes nothing.

The mutex also does a little balancing: a worker whose free slots fall below one eighth of `worker_connections` stops competing for it for a while (`ngx_accept_disabled` in `ngx_event_accept.c`), so a nearly full worker leaves new connections to the others. Without the mutex, that check does nothing.

## Who took each connection

Two workers, so that the count does not depend on the host, and a log that records which worker served each request:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 2;/' /etc/nginx/nginx.conf; mkdir -p ~/lab/site; printf '%01023d\n' 0 > ~/lab/site/1k.txt; ls -l ~/lab/site
total 4
-rw-r--r-- 1 learner learner 1024 Nov 17 11:00 1k.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/accept.conf > /dev/null <<'EOF'
log_format byworker '$pid';

server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    access_log /var/log/nginx/accept.log byworker;
}
EOF
```

- **`log_format byworker '$pid'`**: a log line that holds only `$pid`, "PID of the worker process" that served the request.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ m=$(cat /run/nginx.pid); i=0; until { [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(ps --ppid $m -o args= | grep -cx 'nginx: worker process')" -eq 2 ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; pgrep -P $m; ss -Hltn '( sport = :80 )'
1702
1703
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
```
<!-- capture: two worker PIDs and one listening socket on port 80 -->

Two workers, one listening socket. Now 400 connections, one request each:

```console runnable
$ hey -n 400 -c 8 -disable-keepalive http://static.example.test/1k.txt | grep -E '^\s+\['; i=0; until [ "$(wc -l < /var/log/nginx/accept.log)" -ge 400 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sort /var/log/nginx/accept.log | uniq -c
  [200]	400 responses
    331 1702
     69 1703
```
<!-- capture: 400 responses; the split between the two PIDs is uneven, by an amount that changes from run to run -->

- **`hey -n 400 -c 8 -disable-keepalive`**: 400 requests from 8 workers at a time, each request on a new connection, so that each one is accepted.
- The loop waits until the log has all 400 lines, since nginx writes a line just after the response goes out.
- **`sort | uniq -c`**: requests per worker PID.

The split is uneven, and how uneven changes from run to run. With EPOLLEXCLUSIVE the kernel wakes one waiting worker, usually the one that added the socket to its epoll first, as long as it is waiting. nginx knows: a comment in `ngx_event_accept.c` says that "Linux with EPOLLEXCLUSIVE usually notifies only the process which was first to add the listening socket to the epoll instance", so that "most of the connections are handled by the first worker process", and `ngx_reorder_accept_events()` removes and re-adds the socket every 16 connections a worker accepts, to give the others a chance. On a lightly loaded node that softens the imbalance without removing it. Cloudflare measured the same effect on a busy server and explained it: the workers that are already busy are the ones most often waiting in `epoll_wait()` at the right moment ([Why does one NGINX worker take all the load?](https://blog.cloudflare.com/the-sad-state-of-linux-socket-balancing/)).

An uneven split is not in itself a problem: an idle worker taking no connections costs nothing. It becomes one when a busy worker's connections wait behind each other while another worker sleeps.

## reuseport

[`listen`](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen)'s `reuseport` (1.9.1) "instructs to create an individual listening socket for each worker process (using the `SO_REUSEPORT` socket option on Linux 3.9+ and DragonFly BSD, or `SO_REUSEPORT_LB` on FreeBSD 12+), allowing a kernel to distribute incoming connections between worker processes." Like `backlog=`, it is a parameter of the socket, so it is written once per address and port, in any of the servers that share it ([[servers-and-locations]]); here it changes port 80 for the default server too.

```console runnable
$ sudo sed -i 's/listen 80;/listen 80 reuseport;/' /etc/nginx/conf.d/accept.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(ss -Hltn '( sport = :80 )' | wc -l)" -eq 2 ] && [ "$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :80 )'
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
LISTEN 0      511          0.0.0.0:80        0.0.0.0:*
```
<!-- capture: two listening sockets on 0.0.0.0:80 -->

Two sockets on the same address and port, one per worker. The same 400 connections:

```console runnable
$ sudo truncate -s 0 /var/log/nginx/accept.log; hey -n 400 -c 8 -disable-keepalive http://static.example.test/1k.txt | grep -E '^\s+\['; i=0; until [ "$(wc -l < /var/log/nginx/accept.log)" -ge 400 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sort /var/log/nginx/accept.log | uniq -c
  [200]	400 responses
    207 1782
    193 1783
```
<!-- capture: 400 responses; two new PIDs (the reload replaced the workers) with close to 200 each -->

- **`sudo truncate -s 0`** empties the log; it belongs to root, so the learner cannot.

Close to half each. The kernel hashes each connection's addresses and ports to pick a socket, and every new connection from hey comes from a new port, so the counts come out statistically even. nginx's own measurements when it added the option (vendor numbers, on their hardware) showed two to three times the request rate of the shared socket, and a latency standard deviation of about 3 ms instead of 26 ([Socket Sharding in NGINX Release 1.9.1](https://www.f5.com/company/blog/nginx/socket-sharding-nginx-release-1-9-1)).

## What reuseport costs

With a shared socket, any waiting worker can take the next connection. With reuseport, the kernel decides at the handshake which worker's queue a connection goes into, and only that worker can take it. Stop one worker and see:

```console runnable
$ w=$(pgrep -P "$(cat /run/nginx.pid)" | head -n 1); sudo kill -STOP $w; (for i in $(seq 1 10); do curl -sS -m 3 -o /dev/null -w '%{http_code} ' http://static.example.test/1k.txt 2>/dev/null & done; wait; echo); sudo kill -CONT $w
200 000 000 200 200 000 200 200 000 200
```
<!-- capture: a mix of 200 and 000 after about 3 s; the number of 000 varies around half -->

- **`kill -STOP`** freezes one worker, as in the first lesson, and **`kill -CONT`** lets it go on.
- Ten requests at once, each on a new connection, each given 3 seconds (**`-m 3`**). **`000`** is curl's code for no response: it gave up.

The connections hashed to the stopped worker's socket waited in its queue; the other worker, idle, could not take them. Both nginx's announcement and Cloudflare's post name this: "The maximum latency will grow if any single queue gets stuck" (Cloudflare). A worker does not need to be stopped to cause it; one busy on a slow disk read or a long regular expression does the same to every connection that the kernel queued for it. That is why the next lesson's thread pools matter more with reuseport.

Back to a shared socket, and the same test:

```console runnable
$ sudo sed -i 's/listen 80 reuseport;/listen 80;/' /etc/nginx/conf.d/accept.conf; sudo nginx -t -q && sudo nginx -s reload; m=$(cat /run/nginx.pid); i=0; until [ "$(ss -Hltn '( sport = :80 )' | wc -l)" -eq 1 ] && [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; w=$(pgrep -P $m | head -n 1); sudo kill -STOP $w; (for i in $(seq 1 10); do curl -sS -m 3 -o /dev/null -w '%{http_code} ' http://static.example.test/1k.txt 2>/dev/null & done; wait; echo); sudo kill -CONT $w
200 200 200 200 200 200 200 200 200 200
```
<!-- capture: ten 200s at once -->

A stopped worker is not waiting in `epoll_wait()`, so the kernel's exclusive wake-up passes it by and wakes the other one, which accepts everything. The choice, then: reuseport for an even spread and lower latency when every worker stays responsive; a shared socket when a worker can block, so that the others cover for it.

## multi_accept

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`multi_accept`](https://nginx.org/en/docs/ngx_core_module.html#multi_accept) | `multi_accept on \| off;` | `multi_accept off;` | `events` |

"If multi_accept is disabled, a worker process will accept one new connection at a time. Otherwise, a worker process will accept all new connections at a time. The directive is ignored if kqueue connection processing method is used, because it reports the number of new connections waiting to be accepted."

In `ngx_event_accept()` it is one line: the accept loop runs once with `off`, and until `accept()` finds the queue empty with `on`. With `off`, a burst of fifty new connections costs fifty trips through the event loop, but between them the worker serves requests on its existing connections; with `on`, one trip takes all fifty, and the requests already in progress wait for it. With a shared socket it also makes the imbalance above worse, since whichever worker wakes empties the queue. Leave it off unless a measurement of connection bursts, many short connections without keep-alive, says otherwise.

## The accept queue

Between the handshake and `accept()`, a connection waits in the listening socket's **accept queue**, whose length is the `backlog` passed to `listen()`. nginx's `backlog=` parameter sets it, 511 by default on Linux; [[servers-and-locations]] read it in `ss`. What happens when it is full is easier to see with a small one, on a private nginx as in [[installing-and-running]]:

```sh runnable
mkdir -p ~/lab/acc/logs ~/lab/acc/temp ~/lab/acc/site; echo acc > ~/lab/acc/site/index.html
tee ~/lab/acc/nginx.conf > /dev/null <<'EOF'
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log notice;

events {
    worker_connections  64;
}

http {
    access_log    logs/access.log;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen  127.0.0.1:8094 backlog=4;
        root    /home/learner/lab/acc/site;
    }
}
EOF
```

- **`backlog=4`**: an accept queue of four.

```console runnable
$ nginx -p ~/lab/acc -c nginx.conf -e logs/error.log; i=0; until curl -sS -m 10 -o /dev/null http://127.0.0.1:8094/ 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8094 )'; nstat -az TcpExtListenOverflows TcpExtListenDrops
LISTEN 0      4          127.0.0.1:8094      0.0.0.0:*
#kernel
TcpExtListenOverflows           0                  0.0
TcpExtListenDrops               0                  0.0
```
<!-- capture: Send-Q 4; the two counters are this node's totals so far and may not be 0 -->

- In `ss` for a listening socket, **`Recv-Q`** is the number of connections waiting in the accept queue now, and **`Send-Q`** is the backlog.
- **`nstat -az`** prints the kernel's network counters, as absolute values (`-a`) including zeros (`-z`), here two of them: **`TcpExtListenOverflows`**, connections refused because an accept queue was full, and **`TcpExtListenDrops`**, all SYNs a listening socket dropped, for that reason or another. The second column is a rate, unused here. A container has its own network namespace, so these counters are the node's.

Now freeze the worker so that nothing accepts, and send ten clients. Each runs detached in its own subshell, `( ... &)`, and appends its times to a file:

```console runnable
$ w=$(pgrep -P "$(cat ~/lab/acc/logs/nginx.pid)"); kill -STOP $w; rm -f ~/lab/acc/times.txt; for i in $(seq 1 10); do (curl -sS -m 20 -o /dev/null -w '%{http_code} connect %{time_connect} total %{time_total}\n' http://127.0.0.1:8094/ >> ~/lab/acc/times.txt 2>&1 &); done; i=0; until [ "$(ss -Hltn '( sport = :8094 )' | awk '{print $2}')" -ge 5 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8094 )'; echo "SYN-SENT: $(ss -Htn state syn-sent '( dport = :8094 )' | wc -l)"; sleep 2; kill -CONT $w
LISTEN 5      4          127.0.0.1:8094      0.0.0.0:*
SYN-SENT: 5
```
<!-- capture: Recv-Q 5 against a backlog of 4, and about five clients still in SYN-SENT -->

- The worker belongs to the learner, so `kill` needs no `sudo`.
- **`Recv-Q 5`**: the queue holds one more than the backlog; the kernel calls it full only when it is above the limit.
- **`state syn-sent`** lists client sockets whose SYN has not been answered: the other five. Their SYNs reached a full queue, and the kernel dropped them without a word, so that the clients will try again.
- Two seconds later the worker continues.

```console runnable
$ i=0; until [ "$(wc -l < ~/lab/acc/times.txt)" -ge 10 ] || [ $i -ge 80 ]; do i=$((i+1)); sleep 0.25; done; awk '{printf "%s connect %.0f s, total %.0f s\n", $1, $3, $5}' ~/lab/acc/times.txt | sort | uniq -c; nstat -az TcpExtListenOverflows TcpExtListenDrops
      5 200 connect 0 s, total 2 s
      5 200 connect 3 s, total 3 s
#kernel
TcpExtListenOverflows           10                 0.0
TcpExtListenDrops               10                 0.0
```
<!-- capture: five connected at once and waited about 2 s for the frozen worker; five connected after about 3 s; both counters grew by about 10 (each dropped SYN counts) -->

- **`awk '{printf ..."%.0f"...}'`** rounds the times to whole seconds so that `uniq -c` can count them.
- Five clients **connected at once** (the kernel completed their handshakes and queued them) and waited for the worker; **total 2 s** is the freeze.
- Five **connected after 3 seconds**. A client whose SYN gets no answer sends it again after one second, then two seconds after that, then four. Their retry at one second found the queue still full and was dropped too; the one at three seconds got in. Every dropped SYN counted in both counters.

On a real server, a full accept queue means the workers are not accepting fast enough: they are blocked, out of slots, or out of descriptors. A larger backlog absorbs a short burst; it does not fix a worker that is stuck, and the clients' wait grows with it. nginx's [tuning post](https://www.f5.com/company/blog/nginx/tuning-nginx) gives the order: raise `net.core.somaxconn` when the kernel shows the queue overflowing, then raise `backlog=` on the `listen` line to match, since the kernel uses the smaller of the two.

```console runnable
$ nginx -p ~/lab/acc -c nginx.conf -e logs/error.log -s quit; i=0; while [ -e ~/lab/acc/logs/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; ss -Hltn '( sport = :8094 )' | wc -l
0
```

## The kernel's side, read only

Several kernel settings decide what the `listen` parameters can do. Read them; this course does not change kernel settings on the node, and in a container most of the network ones belong to the container's namespace anyway ([[nginx-in-containers]]):

```console runnable
$ sysctl net.core.somaxconn net.ipv4.tcp_max_syn_backlog net.ipv4.tcp_syncookies net.ipv4.ip_local_port_range net.ipv4.tcp_tw_reuse net.ipv4.tcp_fastopen
net.core.somaxconn = 4096
net.ipv4.tcp_max_syn_backlog = 1024
net.ipv4.tcp_syncookies = 1
net.ipv4.ip_local_port_range = 32768	60999
net.ipv4.tcp_tw_reuse = 2
net.ipv4.tcp_fastopen = 1
```
<!-- capture: the node's values; tcp_max_syn_backlog depends on memory, the others are the usual defaults -->

- **`net.core.somaxconn`**: the ceiling for any `listen()` backlog. [listen(2)](https://man7.org/linux/man-pages/man2/listen.2.html): "If the backlog argument is greater than the value in /proc/sys/net/core/somaxconn, then it is silently truncated to that value. Since Linux 5.4, the default in this file is 4096; in earlier kernels, the default value is 128." A `backlog=8192` here gets 4096, without a warning.
- **`net.ipv4.tcp_max_syn_backlog`**: the other queue, of handshakes not yet complete (SYN received, SYN-ACK sent). Its default scales with memory, with a minimum of 128.
- **`net.ipv4.tcp_syncookies`**: `1` means that when that SYN queue overflows, the kernel answers with SYN cookies instead of dropping, so a SYN flood does not lock out real clients. It does not help when the accept queue is full, as above.
- **`net.ipv4.ip_local_port_range`**: the ports the kernel picks from for outgoing connections, 32768 to 60999, so 28,232 of them per destination address and port. nginx uses them for every connection it opens to a back end, and the load generators for theirs: the last lesson of this module does the arithmetic.
- **`net.ipv4.tcp_tw_reuse`**: whether a new outgoing connection may reuse a port still in TIME-WAIT. `0` never, `1` always, `2`, the default, only for loopback traffic, which is why runs on this node rarely run out of ports.
- **`net.ipv4.tcp_fastopen`**: a bit mask; `1` enables TCP Fast Open for clients only. A server needs bit `2` before `fastopen=` on a `listen` line does anything.

## The other listen parameters

The rest of the socket parameters that [[servers-and-locations]] left here, from the [`listen`](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen) page:

| Parameter | What it does | When it helps |
| --- | --- | --- |
| `backlog=number` | the accept queue's length, 511 by default on Linux, capped by `somaxconn` | bursts of new connections that the workers absorb within a moment |
| `deferred` | "instructs to use a deferred `accept()` (the `TCP_DEFER_ACCEPT` socket option) on Linux": the connection is queued only when the client has sent data | many clients that connect and send their request later; nginx skips a wake-up per connection |
| `fastopen=number` | TCP Fast Open (1.5.8), with the length of the queue of connections that have not completed the handshake; "Do not enable this feature unless the server can handle receiving the same SYN packet with data more than once" | repeat clients on high-latency links; needs `net.ipv4.tcp_fastopen` bit 2 |
| `rcvbuf=size`, `sndbuf=size` | the `SO_RCVBUF` and `SO_SNDBUF` buffer sizes of the listening socket, which accepted connections inherit | rarely: Linux sizes TCP buffers per connection on its own, and a fixed size turns that off |
| `reuseport` | one listening socket per worker (above) | many short connections and workers that never block |

```mistakes
- **Turning `accept_mutex` on for old tuning advice.** It was the default before 1.11.3; with EPOLLEXCLUSIVE or `reuseport` it only adds a lock.
- **Reading an uneven split between workers as a fault.** Idle workers costing nothing is fine; measure latency, not counts.
- **`reuseport` with workers that block.** Connections the kernel queued for a busy worker wait for it, while the others sit idle.
- **Writing `reuseport` or `backlog=` in two servers on the same port.** Socket parameters go once per address and port, or `nginx -t` refuses with `duplicate listen options`.
- **A large `backlog=` above `somaxconn`.** The kernel silently cuts it to `somaxconn`.
- **Treating a full accept queue as a backlog problem.** The workers are not accepting; find out why before raising the queue.
- **`fastopen=` without the kernel bit.** `net.ipv4.tcp_fastopen` has to allow the server side.
```

## Practice

```quiz
id: ac-herd
question: What is the thundering herd in a server with several workers?
options:
  - text: Every idle worker waking for one new connection, of which only one can accept it
    correct: true
  - Clients reconnecting all at once after a reload
  - A SYN flood from many addresses
  - Workers restarting together after a crash
explain: The others get EAGAIN and go back to sleep; EPOLLEXCLUSIVE, the accept mutex and reuseport each avoid it.
```

```quiz
id: ac-mutex-default
question: "Why is `accept_mutex` off by default in nginx 1.31.8?"
options:
  - text: Since 1.11.3 nginx uses EPOLLEXCLUSIVE on Linux, so the kernel wakes one worker without a lock
    correct: true
  - It was removed and the directive is ignored
  - It only works with kqueue
  - It caused workers to crash under load
explain: The docs say there is no need for it with EPOLLEXCLUSIVE or reuseport.
```

```quiz
id: ac-stuck
question: "With `listen 80 reuseport;` and two workers, one worker is stuck for five seconds. What happens to new connections?"
options:
  - text: About half wait in the stuck worker's queue until it continues; the other worker cannot take them
    correct: true
  - All go to the other worker
  - All wait, since the two workers share one queue
  - The kernel refuses them with a reset
explain: The kernel picks a socket per connection by hash, and only that socket's worker accepts from it.
```

```quiz
id: ac-recvq
question: "`ss -Hltn` shows `LISTEN 5 4 127.0.0.1:8094`. What do 5 and 4 mean?"
options:
  - text: Five connections wait to be accepted; the backlog is four, so the queue is full
    correct: true
  - Five bytes are waiting to be read and four to be sent
  - Five workers and four listening sockets
  - Five SYNs dropped out of four
explain: For a listening socket, Recv-Q is the accept queue's current length and Send-Q its limit; it holds one more than the limit before it counts as full.
```

```quiz
id: ac-somaxconn
question: "`listen 80 backlog=65535;` on a kernel where net.core.somaxconn is 4096. What backlog does the socket get?"
options:
  - text: 4096, silently
    correct: true
  - 65535
  - "511, the default, and nginx -t warns"
  - nginx refuses to start
explain: listen(2) truncates the backlog to somaxconn without an error.
```

```quiz
id: ac-retry
question: A client's SYN arrives at a full accept queue. What does the client experience?
options:
  - text: Nothing at first; its SYN is dropped and it sends it again after about a second, then three, then seven
    correct: true
  - An immediate connection refused
  - A 503 from nginx
  - A reset after the backlog timeout
explain: The kernel drops the SYN silently (tcp_abort_on_overflow is off), and the client's retransmissions add whole seconds.
```

```task
id: ac-reuseport-workers
title: Two workers, a socket each, accepting in bursts
goal: |
  The setup created `/home/learner/lab/task-accept/site/index.html`. Make nginx run exactly two workers with `multi_accept` on, and add `/etc/nginx/conf.d/accept.conf` with a server for `static.example.test` on port 80 that serves `/home/learner/lab/task-accept/site` and gives each worker its own listening socket on port 80. Test and reload.
hints:
  - "`sudo sed -i 's/^worker_processes .*/worker_processes 2;/' /etc/nginx/nginx.conf`"
  - "`multi_accept` goes in the `events` block, for example right after `worker_connections`: `sudo sed -i 's/worker_connections  *[0-9]*;/&\\n    multi_accept on;/' /etc/nginx/nginx.conf`"
  - "`listen 80 reuseport;` in your server; write it in one server only."
  - "Check with `ss -Hltn '( sport = :80 )'`: one line per socket."
setup: |
  mkdir -p /home/learner/lab/task-accept/site
  echo accept > /home/learner/lab/task-accept/site/index.html
  sudo rm -f /etc/nginx/conf.d/accept.conf
  sudo sed -i -e '/^\s*multi_accept /d' -e 's/^worker_processes .*/worker_processes auto;/' /etc/nginx/nginx.conf
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: Two workers run
    run: |
      m=$(cat /run/nginx.pid)
      i=0; until { [ "$(ps --ppid $m -o args= | grep -c 'shutting down')" -eq 0 ] && [ "$(ps --ppid $m -o args= | grep -cx 'nginx: worker process')" -eq 2 ]; } || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      echo "$(ps --ppid $m -o args= | grep -cx 'nginx: worker process') workers"
    expect: "2 workers"
    within: 40
  - name: Port 80 has a listening socket per worker
    run: |
      n() { ss -Hltn '( sport = :80 )' | awk '$4 == "0.0.0.0:80"' | wc -l; }
      i=0; until [ "$(n)" -eq 2 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      echo "$(n) sockets on 0.0.0.0:80"
    expect: "2 sockets on 0.0.0.0:80"
    within: 40
  - name: multi_accept is on
    run: |
      sudo nginx -T 2>/dev/null | grep -E '^\s*multi_accept\s' | awk '{print $1, $2}'
    expect: "multi_accept on;"
  - name: The site answers
    run: |
      printf '%s %s' "$(curl -sS -m 10 http://static.example.test/ 2>&1)" "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/ 2>&1)"
    expect: "accept 200"
solution: |
  sudo sed -i -e 's/^worker_processes .*/worker_processes 2;/' -e 's/worker_connections  *[0-9]*;/&\n    multi_accept on;/' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/accept.conf > /dev/null <<'EOF'
  server {
      listen 80 reuseport;
      server_name static.example.test;
      root /home/learner/lab/task-accept/site;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
