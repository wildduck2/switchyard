---
id: old-workers-and-shutdown
title: "Old workers, graceful shutdown and QUIC"
summary: "After a reload, an old worker lives until its last client is done: a long download, a WebSocket or a slow client can keep it for hours, and frequent reloads pile old workers up. Watch one finish a download, pile up two generations, and bound them with worker_shutdown_timeout, which only takes effect for workers started after it was set. Then the shutdowns of the whole server (quit, stop, reopen, systemctl reload and restart), and why QUIC is different: UDP has no per-connection socket, so a reload can break established QUIC connections unless quic_bpf steers packets with eBPF."
minutes: 40
objectives:
  - "Watch an old worker serve a download to the end after a reload, and find it with `ps` and `ss`"
  - "Show old workers from several reloads piling up, and say what they cost"
  - "Bound them with `worker_shutdown_timeout`, knowing which workers it applies to and what the client sees"
  - "Choose between `nginx -s quit`, `stop`, `reload` and `reopen`, and between `systemctl reload` and `restart`"
  - "Explain why a reload can break established QUIC connections, and what `quic_bpf` changes and requires"
sources:
  - title: "nginx: worker_shutdown_timeout"
    url: https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout
  - title: "nginx: quic_bpf"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_bpf
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: limit_rate"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate
  - title: "nginx source: src/core/ngx_cycle.c (the shutdown timer)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_cycle.c
  - title: "nginx source: src/core/ngx_connection.c (QUIC sockets kept open by old workers)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_connection.c
  - title: "nginx source: src/event/quic/ngx_event_quic_bpf.c"
    url: https://github.com/nginx/nginx/blob/master/src/event/quic/ngx_event_quic_bpf.c
  - title: "pkg-oss: the systemd unit (debian/nginx.service)"
    url: https://github.com/nginx/pkg-oss/blob/master/debian/debian/nginx.service
resources:
  - title: "nginx: Support for QUIC and HTTP/3"
    url: https://nginx.org/en/docs/quic.html
    kind: docs
    note: "The page that says to enable quic_bpf to keep QUIC connections through reloads and upgrades."
  - title: "RFC 9000, section 10.3: Stateless Reset"
    url: https://www.rfc-editor.org/rfc/rfc9000.html#section-10.3
    kind: spec
    note: "What a QUIC endpoint sends for a packet of a connection it does not know."
---

## A download that outlives its worker

Two workers keep the listings short, and a server sends a 2,000,000-byte file at 100 kilobytes a second ([`limit_rate`](https://nginx.org/en/docs/http/ngx_http_core_module.html#limit_rate), [[rate-and-connection-limits]]), about twenty seconds per download. First the reload script from the first lesson, since `~/lab` starts empty:

```sh runnable
mkdir -p ~/lab
tee ~/lab/reload.sh > /dev/null <<'EOF'
# reload.sh: test, reload, and wait until only new workers accept
log=/var/log/nginx/error.log
m=$(cat /run/nginx.pid) || exit 1
old=$(ps --ppid "$m" -o pid=)
sudo nginx -t -q || exit 1
n=$(wc -c < "$log")
sudo nginx -s reload || exit 1
i=0
until tail -c +$((n + 1)) "$log" | grep -q 'start worker process'; do
    i=$((i + 1))
    if [ $i -ge 40 ]; then
        tail -c +$((n + 1)) "$log" | grep -E '\[(emerg|alert|crit)\]'
        echo "not reloaded"
        exit 1
    fi
    sleep 0.25
done
accepting() {
    for p in $old; do
        case "$(ps -o args= -p "$p")" in
            *"worker process") return 0 ;;
        esac
    done
    return 1
}
i=0
while accepting && [ $i -lt 40 ]; do
    i=$((i + 1))
    sleep 0.25
done
echo "reloaded"
EOF
```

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
sh ~/lab/reload.sh
```

`head -c 2000000 /dev/zero | tr '\0' x` makes a file of two million `x` characters. Start a download in the background, then reload while it runs:

```console runnable
$ curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl1.txt 2>&1 &
[1] 2210

$ i=0; until ss -Htn state established '( dport = :80 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; sh ~/lab/reload.sh; ps -o pid,etimes,args --ppid "$(cat /run/nginx.pid)"
reloaded
    PID ELAPSED COMMAND
   1203       9 nginx: worker process is shutting down
   1350       0 nginx: worker process
   1351       0 nginx: worker process

$ sudo ss -Htnp state established '( sport = :80 )'
0      0           127.0.0.1:80      127.0.0.1:41234 users:(("nginx",pid=1203,fd=3))
```
<!-- capture: one old worker shutting down beside two new ones; ss names the old worker as the owner of the download's connection -->

- **`ss -Htn state established '( dport = :80 )'`**: TCP connections to port 80, established, without the header; the loop waits until curl's connection is up, four seconds at most.
- **`ps --ppid MASTER`**: the master's children. One old worker is **`worker process is shutting down`**: it closed its listening socket and accepts nothing, but it is not done. Its partner had nothing to finish and exited at once.
- **`sudo ss -Htnp state established '( sport = :80 )'`**: the server's side of the connection, and `-p` names the process that holds it (it needs `sudo` to see processes of other users). The download belongs to the old worker, and stays there to the end: a TCP connection belongs to the process that accepted it, and no other process can take it over.

Reload again while a second download runs, and the old workers pile up:

```console runnable
$ curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl2.txt 2>&1 &
[2] 2231

$ i=0; until [ "$(ss -Htn state established '( dport = :80 )' | wc -l)" -ge 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; sh ~/lab/reload.sh; ps -o pid,etimes,rss,args --ppid "$(cat /run/nginx.pid)"
reloaded
    PID ELAPSED   RSS COMMAND
   1203      14  3520 nginx: worker process is shutting down
   1350       5  3384 nginx: worker process is shutting down
   1371       0  3290 nginx: worker process
   1372       0  3292 nginx: worker process
```
<!-- capture: two generations of old workers, each holding one download; RSS in kilobytes varies -->

Two generations of old workers now, each with its own copy of the configuration it was started with (**`RSS`**, the memory it holds, in kilobytes). Each finishes and exits on its own:

```console runnable
$ wait; cat ~/lab/dl1.txt ~/lab/dl2.txt; grep -E '1203#1203: (gracefully|exiting|exit$)|process 1203 exited' /var/log/nginx/error.log
[1]-  Done                    curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl1.txt 2>&1
[2]+  Done                    curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl2.txt 2>&1
200 2000000
200 2000000
2026/11/17 10:30:09 [notice] 1203#1203: gracefully shutting down
2026/11/17 10:30:20 [notice] 1203#1203: exiting
2026/11/17 10:30:20 [notice] 1203#1203: exit
2026/11/17 10:30:20 [notice] 1200#1200: worker process 1203 exited with code 0
```
<!-- capture: both downloads complete; replace 1203 with the first old worker's PID from the listing above, both in the command and in the lines -->

Both downloads arrived whole. The old worker logged **`gracefully shutting down`** at the reload, and **`exiting`**, **`exit`** eleven seconds later, when its download ended. Here that is seconds. A WebSocket, a server-sent events stream, a long poll or a client on a slow link can keep an old worker for hours, and a server reloaded every few minutes by a deploy tool or service discovery can collect dozens of generations, each holding its memory and its connections ([[websockets-and-streaming]] shows the WebSocket case).

## worker_shutdown_timeout

[`worker_shutdown_timeout`](https://nginx.org/en/docs/ngx_core_module.html#worker_shutdown_timeout) (1.11.11):

| Syntax | Default | Context |
| --- | --- | --- |
| `worker_shutdown_timeout time;` | none | `main` |

"Configures a timeout for a graceful shutdown of worker processes. When the time expires, nginx will try to close all the connections currently open to facilitate shutdown." With no value, an old worker waits for its clients as long as they take.

The timer belongs to the shutting-down worker: when the worker starts its graceful shutdown, it reads `worker_shutdown_timeout` from the configuration **it** was started with. So the reload that adds the directive does not bound the workers it replaces; it bounds the ones it starts, at the next reload. Add five seconds and reload once to start workers that have it:

```console runnable
$ sudo sed -i '/^pid/a worker_shutdown_timeout 5s;' /etc/nginx/nginx.conf; grep -n -A1 '^pid' /etc/nginx/nginx.conf; sh ~/lab/reload.sh
6:pid        /run/nginx.pid;
7:worker_shutdown_timeout 5s;
reloaded
```

`sed '/^pid/a TEXT'` appends a line after the one that starts with `pid`, in the main context. Now a download, and a reload during it:

```console runnable
$ curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl3.txt 2>&1 &
[1] 2260

$ i=0; until ss -Htn state established '( dport = :80 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; sh ~/lab/reload.sh; s=$(date +%s); wait; echo "ended $(( $(date +%s) - s )) s after the reload"; cat ~/lab/dl3.txt; tail -n 1 /var/log/nginx/access.log
reloaded
[1]+  Exit 18                 curl -sS -m 60 -o /dev/null -w '%{http_code} %{size_download}\n' http://static.example.test/big.txt > ~/lab/dl3.txt 2>&1
ended 5 s after the reload
curl: (18) end of response with 1446912 bytes missing
200 553088
127.0.0.1 - - [17/Nov/2026:10:32:10 +0000] "GET /big.txt HTTP/1.1" 200 553088 "-" "curl/8.18.0" "-"
```
<!-- capture: the download is cut about five seconds after the reload; curl's error 18 and the byte counts vary; the access log line keeps status 200 with the bytes actually sent -->

- **`s=$(date +%s)`** notes the time in seconds; `wait` returns when the download ends, and the difference is how long the old worker served it after the reload: five seconds.
- **`curl: (18) end of response with ... bytes missing`**: the connection closed before the `Content-Length` the server announced. The client got a partial file and an error, not a clean end.
- **The access log line** says `200`, the status that was sent, and **`553088`**, the bytes that went out before the cut. A log that only counts statuses misses these; the byte count against the file's size shows them.
- **The error log has no line** for the cut. The timer logs only at `debug` level ([[troubleshooting]] reads the debug log); at `notice` you see the usual `gracefully shutting down` and, five seconds later, `exiting`.

The same timer bounds a graceful stop of the whole server: after `nginx -s quit`, the workers wait at most `worker_shutdown_timeout` for their clients.

### Choosing a value

| Traffic | Without the timeout | A reasonable bound |
| --- | --- | --- |
| Short API requests and pages | Old workers leave in under a second | Anything; it rarely fires |
| Downloads and uploads | Old workers live as long as the slowest client | Longer than a normal large transfer, such as several minutes |
| WebSockets, server-sent events, long polls | Old workers live as long as the connections, possibly days | A few minutes, with clients that reconnect |
| Frequent reloads (service discovery, many deploys) | Generations pile up | Short enough that one reload's workers are gone before a few more reloads come |

The cost of a short bound is that every reload cuts every long connection at once, and their clients all reconnect together. The cost of none is memory and old configuration kept alive for as long as one client likes.

## Stopping the whole server

[[installing-and-running]] sent each signal; side by side:

| Command | Signal to the master | What happens |
| --- | --- | --- |
| `nginx -s reload` | `HUP` | New workers with the new configuration; old ones shut down gracefully |
| `nginx -s quit` | `QUIT` | Graceful: the master closes its listening sockets, workers finish their clients (bounded by `worker_shutdown_timeout`), then all exit |
| `nginx -s stop` | `TERM` (`INT` does the same) | Fast: workers close every connection at once; the master `SIGKILL`s any still there after about a second and a half |
| `nginx -s reopen` | `USR1` | Reopen the log files, as logrotate's `postrotate` does |
| none | `USR2`, `WINCH` | The binary upgrade, the next lesson |

`stop`'s `SIGKILL` comes from the master's loop: it sends `TERM` and waits 50 ms, doubling the wait each time, and once the wait passes a second it sends `SIGKILL` instead.

On a host with systemd, nginx.org's unit maps them like this (read it in `/lib/systemd/system/nginx.service` on such a host; the lab has no systemd):

| Command | The unit runs | Effect |
| --- | --- | --- |
| `systemctl reload nginx` | `ExecReload=/bin/sh -c "/bin/kill -s HUP $(/bin/cat /run/nginx.pid)"` | A reload, **with no test first** |
| `systemctl restart nginx` | `ExecStop` (`kill -s TERM`), then `ExecStart` | A fast stop that cuts every connection, a moment with nothing listening, and no nginx at all if the files are broken |

So on such a host: `nginx -t && systemctl reload nginx` for every change, and `restart` only for the few things a reload cannot change, such as `quic_bpf` below. Log rotation is `USR1`: the package's logrotate file sends it with `kill -USR1 \`cat /run/nginx.pid\`` after renaming the logs, as [[logging]] sets up. How a container runtime's stop signal maps onto these belongs to [[nginx-in-containers]].

## QUIC and reloads

Everything so far relied on TCP: an accepted connection is a socket of its own, held by the worker that accepted it, so an old worker keeps its connections and new ones go to new workers. QUIC runs over UDP, which has no accepted sockets. Every QUIC packet arrives on a listening UDP socket, and nginx finds the connection by the connection ID inside it ([[http2-and-http3]]).

With `listen 443 quic reuseport`, each worker reads its own UDP socket, and the kernel picks the socket for each packet by a hash of the client's address and port. At a reload:

1. The new configuration keeps those sockets, so new worker number 1 reads the socket old worker number 1 read.
2. The old worker does not close its QUIC sockets when it starts shutting down, since its connections arrive on them (`ngx_close_listening_sockets()` skips them). Now two processes read one socket.
3. A packet of a connection the old worker holds may be read by the new worker, which does not know the connection. For a packet of an established connection, it answers with a **stateless reset**, a packet that tells the client the connection is gone (RFC 9000, 10.3). The client has to start over.
4. A packet that opens a new connection and is read by the old worker is dropped, since a shutting-down worker accepts nothing new; the client sends it again.

The QUIC page sums it up: "To preserve established QUIC connections during an upgrade or reload, quic_bpf should be enabled."

### quic_bpf

[`quic_bpf`](https://nginx.org/en/docs/http/ngx_http_v3_module.html#quic_bpf):

| Syntax | Default | Context |
| --- | --- | --- |
| `quic_bpf on \| off;` | `quic_bpf off;` | `main` |

"Enables routing of QUIC packets using eBPF. When enabled, this allows supporting QUIC connection migration. Since 1.31.7, this also allows established QUIC connections to be preserved during configuration reloads and during live upgrade. The directive value cannot be changed during a configuration reload. To change the directive value, nginx must be restarted. The directive cannot be disabled during the live upgrade if QUIC BPF maps are inherited from the previous nginx instance. The directive is only supported on Linux 5.7+."

From `ngx_event_quic_bpf.c`: for each `listen ... quic reuseport`, nginx creates a BPF map of the workers' sockets (room for `worker_processes` x 32 entries) and attaches a small eBPF program to the socket group with `SO_ATTACH_REUSEPORT_EBPF`. The kernel then asks the program, not a hash, which socket gets each packet, and the program picks by the connection ID nginx chose, so packets follow their connection to its worker, through a reload, through a client's address change, and, with the maps passed to the new master in an environment variable `NGINX_BPF_MAPS`, through a binary upgrade.

It needs:

- **Linux 5.7 or later**, and nginx built with BPF support (Linux builds have it; the directive is unknown otherwise).
- **`reuseport`** on the `quic` listen; without it the directive has nothing to steer.
- **The right to create BPF maps and load programs**, which the master has as root on a normal host. In a container, the runtime's default capabilities and seccomp profile may refuse the `bpf()` call. On failure at start, nginx refuses to start: `failed to create BPF map` or `failed to load BPF program`, then `ngx_quic_bpf_module failed to initialize, check limits`.
- **A restart** to turn it on or off.

The lab's curl and h2load have no HTTP/3, so this lesson cannot hold a QUIC connection open across a reload and watch it survive. What it can show is the handshake, the sockets, and the reload's refusal to change `quic_bpf`. A QUIC server, as in [[http2-and-http3]]:

```console runnable
$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt
```

```sh runnable
sudo tee /etc/nginx/conf.d/h3.conf > /dev/null <<'EOF'
server {
    listen 443 quic reuseport;
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    return 200 "h3\n";
}
EOF
sh ~/lab/reload.sh
```

```console runnable
$ sudo ss -Hulnp '( sport = :443 )'
UNCONN 0      0            0.0.0.0:443        0.0.0.0:*    users:(("nginx",pid=1403,fd=7),("nginx",pid=1402,fd=7),("nginx",pid=1200,fd=7))
UNCONN 0      0            0.0.0.0:443        0.0.0.0:*    users:(("nginx",pid=1403,fd=8),("nginx",pid=1402,fd=8),("nginx",pid=1200,fd=8))

$ openssl s_client -quic -alpn h3 -connect www.example.test:443 < /dev/null 2>/dev/null | grep -E '^(CONNECTED|Protocol:|ALPN protocol)'
CONNECTED(00000003)
Protocol: QUICv1
ALPN protocol: h3
```
<!-- capture: two UDP sockets on 443, each listed with the master and both workers (PIDs and fd numbers vary); the QUIC handshake lines -->

**`ss -Hulnp`**: UDP sockets (`-u`) listening on 443, with their processes. Two sockets on the same port, one per worker: `reuseport` makes nginx open a copy of the listening socket for each worker. Every nginx process holds every copy, since the workers inherit them from the master, but each worker reads only its own. The master is what keeps them open from one generation of workers to the next. Now turn `quic_bpf` on with a reload:

```console runnable
$ sudo sed -i '/^pid/a quic_bpf on;' /etc/nginx/nginx.conf; sudo nginx -t -q && echo "test passed"; n=$(wc -c < /var/log/nginx/error.log); sh ~/lab/reload.sh; tail -c +$((n + 1)) /var/log/nginx/error.log | grep quic_bpf
test passed
reloaded
2026/11/17 10:40:00 [warn] 1200#1200: cannot change "quic_bpf" after reload, ignoring
```
<!-- capture: the warning at the reload; the test does not show it -->

The test passed, the reload went through, and the master logged a **`warn`** and kept `quic_bpf` off. Another change `nginx -t` cannot see, and this time the reload is not even refused: only the warning says that part was ignored. A restart turns it on. `quit` is graceful, bounded by the five seconds set above, and the start uses the full path `/usr/sbin/nginx`, as the lab's start-up does (the next lesson shows why it matters):

```warning If nginx does not start again
If the start below prints `failed to create BPF map` or `failed to load BPF program`, this node does not allow eBPF, and nginx is not running. Put it back with `sudo sed -i '/^quic_bpf/d' /etc/nginx/nginx.conf; sudo /usr/sbin/nginx`.
```

```console runnable
$ sudo nginx -s quit; i=0; while [ -e /run/nginx.pid ] && [ $i -lt 80 ]; do i=$((i+1)); sleep 0.25; done; sudo /usr/sbin/nginx; echo "exit $?"
exit 0

$ openssl s_client -quic -alpn h3 -connect www.example.test:443 < /dev/null 2>/dev/null | grep -E '^ALPN protocol'; n=$(wc -c < /var/log/nginx/error.log); sh ~/lab/reload.sh; tail -c +$((n + 1)) /var/log/nginx/error.log | grep -c quic_bpf
ALPN protocol: h3
reloaded
0
```
<!-- capture: whether this node lets nginx start with quic_bpf on; if not, the start prints the BPF errors and exits 1, and this block's text must say the node refuses eBPF -->

- The loop waits until the old master is gone, its pid file with it, twenty seconds at most.
- **`sudo /usr/sbin/nginx`** started a new master with `quic_bpf on`; `exit 0` means it got its BPF maps.
- A reload now logs nothing about `quic_bpf` (`grep -c` counts 0 lines): the value did not change. From here, a reload keeps established QUIC connections on their old workers, as TCP always did.

```mistakes
- **No `worker_shutdown_timeout` on a server with long connections.** Every reload leaves workers that live as long as their slowest client, and frequent reloads pile them up.
- **Expecting the reload that adds `worker_shutdown_timeout` to bound the workers it replaces.** Each worker uses the value it was started with; the bound applies from the next reload.
- **A timeout shorter than normal traffic.** Every reload then cuts downloads in the middle, logged as `200` with too few bytes.
- **`systemctl restart` to apply a change.** It is a fast stop and a start: cut connections, a moment with nothing listening, and no nginx if the files are broken. Test, then reload.
- **QUIC on several workers, reloaded often, without `quic_bpf`.** Established QUIC connections can be reset at each reload.
- **Turning `quic_bpf` on with a reload.** The master logs a warning and ignores it; it needs a restart.
```

## Practice

```quiz
id: ow-which
question: "You add `worker_shutdown_timeout 10s;` and reload while a long download runs on a worker. When is that download cut?"
options:
  - "Ten seconds after this reload"
  - "At once"
  - text: "Never because of this reload: the worker serving it was started without the timeout"
    correct: true
  - "Ten seconds after the master's next restart"
explain: "A worker reads the timeout from the configuration it was started with. Workers started by this reload have it, from the next reload on."
```

```quiz
id: ow-cut
question: "A download is cut by `worker_shutdown_timeout`. What does the access log show?"
options:
  - "Status 499"
  - "Status 500 and an error log line at `error`"
  - text: "The status that was sent, such as 200, and fewer bytes than the file has"
    correct: true
  - "Nothing; the request is not logged"
explain: "The response had begun, so its status stands; the byte count shows the cut. The timer itself logs only at debug level."
```

```quiz
id: ow-quic
question: "Why can a reload break an established QUIC connection when `quic_bpf` is off?"
options:
  - "Because the master closes the UDP sockets at a reload"
  - text: "Because old and new workers read the same UDP socket, and a new worker that gets a packet of a connection it does not know answers with a stateless reset"
    correct: true
  - "Because QUIC connections are bound to the master"
  - "Because TLS keys change at every reload"
explain: "TCP gives each connection its own socket, held by the old worker; UDP does not."
```

```quiz
id: ow-bpf-reload
question: "You add `quic_bpf on;` to nginx.conf and run `nginx -t && nginx -s reload`. What happens?"
options:
  - "The test fails"
  - "The reload is refused with an emerg"
  - text: "Both succeed; the master logs a warning and keeps quic_bpf off until a restart"
    correct: true
  - "quic_bpf turns on for the new workers"
explain: "\"The directive value cannot be changed during a configuration reload.\""
```

```quiz
id: ow-restart
question: "On a host with nginx.org's systemd unit, which applies a configuration change without cutting any connection?"
options:
  - "`systemctl restart nginx`"
  - text: "`nginx -t && systemctl reload nginx`"
    correct: true
  - "`systemctl stop nginx && systemctl start nginx`"
  - "`nginx -s stop && nginx`"
explain: "The unit's reload is a HUP. Restart sends TERM, a fast stop, before starting again."
```

```task
id: ow-timeout
title: Bound the old workers
goal: |
  `static.example.test` serves `big4.txt`, 4,000,000 bytes at 100 KB/s, about forty seconds per download. Make sure no old worker lives more than **10 seconds** after a reload, however long its download, and that this already holds for the workers running now. The check downloads `big4.txt`, reloads during it, and waits up to 18 seconds for the workers that were running to exit.
setup: |
  mkdir -p /home/learner/lab/www
  [ "$(stat -c %s /home/learner/lab/www/big4.txt 2>/dev/null)" = 4000000 ] || head -c 4000000 /dev/zero | tr '\0' x > /home/learner/lab/www/big4.txt
  sudo sed -i '/^quic_bpf/d; /^worker_shutdown_timeout/d' /etc/nginx/nginx.conf
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;
      root /home/learner/lab/www;
      limit_rate 100k;
  }
  EOF
  p=$(cat /run/nginx.pid 2>/dev/null)
  if [ -n "$p" ] && [ -e "/proc/$p" ]; then
    n=$(wc -c < /var/log/nginx/error.log)
    sudo nginx -s reload
    i=0; until tail -c +$((n + 1)) /var/log/nginx/error.log | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
  else
    sudo rm -f /run/nginx.pid
    sudo /usr/sbin/nginx
  fi
hints:
  - "`worker_shutdown_timeout` goes in the main context of `/etc/nginx/nginx.conf`, for example after the `pid` line."
  - "The workers running now were started without it. One reload after adding it starts workers that have it."
checks:
  - name: nginx.conf sets worker_shutdown_timeout to 10 seconds or less
    run: sudo nginx -T 2>/dev/null | grep -E '^\s*worker_shutdown_timeout' || echo "no worker_shutdown_timeout in the main context"
    match: '\s*worker_shutdown_timeout\s+([1-9]|10)s?;'
  - name: Old workers exit within 18 seconds of a reload during a long download
    run: |
      curl -sS -m 50 -o /dev/null http://static.example.test/big4.txt 2>/dev/null &
      k=$!
      i=0; until ss -Htn state established '( dport = :80 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done
      m=$(cat /run/nginx.pid)
      old=$(ps --ppid "$m" -o pid=,args= | awk '$NF == "process" && $(NF-1) == "worker" {print $1}')
      sudo nginx -s reload
      i=0; left=x
      while [ -n "$left" ] && [ $i -lt 72 ]; do
        left=""
        for p in $old; do [ -e "/proc/$p" ] && left="$left $p"; done
        [ -n "$left" ] && sleep 0.25
        i=$((i+1))
      done
      kill $k 2>/dev/null
      [ -z "$left" ] && echo "old workers gone" || echo "old workers still running 18 s after the reload:$left"
    expect: old workers gone
solution: |
  sudo sed -i '/^pid/a worker_shutdown_timeout 10s;' /etc/nginx/nginx.conf
  sudo nginx -t && sudo nginx -s reload
```
