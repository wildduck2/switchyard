---
id: tcp-proxying-and-balancing
title: "TCP proxying and balancing"
summary: "Spread TCP connections over a stream upstream group with a shared zone, pick a balancing method (round robin, hash, least_conn, least_time since 1.31.0, random), stop an echo server and watch nginx try the next one, see what max_fails counts in stream, and set the timeouts, half-close, rate limits and socket options a long-lived TCP session needs."
minutes: 45
objectives:
  - "Balance TCP connections over an `upstream` group in stream and explain what its `zone` changes"
  - "Choose between round robin, `hash`, `least_conn`, `least_time` and `random` for a TCP service"
  - "Read nginx's error log when a back end refuses a connection, and explain what `max_fails` counts in stream"
  - "Set `proxy_connect_timeout`, `proxy_timeout` and `proxy_next_upstream` for a TCP service"
  - "Use `proxy_half_close` for protocols that close one direction first"
  - "Name the stream proxy's rate, buffer and socket directives and the NGINX Plus-only ones"
sources:
  - title: "nginx: Module ngx_stream_upstream_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_upstream_module.html
  - title: "nginx: Module ngx_stream_proxy_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html
  - title: "nginx: Module ngx_stream_core_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: ngx_stream_proxy_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/stream/ngx_stream_proxy_module.c
resources:
  - title: "nginx: TCP and UDP Load Balancing (admin guide)"
    url: https://docs.nginx.com/nginx/admin-guide/load-balancer/tcp-udp-load-balancer/
    kind: guide
    note: The vendor's walk-through, with the NGINX Plus health checks marked.
---

## A group of TCP servers

[[upstreams-and-load-balancing]] built `upstream` groups for http. Stream has its own [upstream module](https://nginx.org/en/docs/stream/ngx_stream_upstream_module.html) with the same shape and most of the same methods, and it balances **connections**: nginx picks a server when the client connects, and every byte of that session goes to it. There is no per-request balancing inside one TCP connection, because stream does not know where one request ends.

Start the three echo servers and add the stream include, as in [the first lesson](how-stream-works):

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103

$ grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
```

```sh runnable
sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
stream {
    log_format session '$remote_addr [$time_local] $protocol $status '
                       '$bytes_sent $bytes_received $session_time '
                       '"$upstream_addr" "$upstream_connect_time"';
    access_log /var/log/nginx/stream.log session;

    upstream echo {
        zone echo 64k;
        server 127.0.0.1:9101;
        server 127.0.0.1:9102;
        server 127.0.0.1:9103;
    }

    server {
        listen     127.0.0.1:8092;
        proxy_pass echo;
    }
}
EOF
```

- **`upstream echo { }`**, in the `stream` block, names a group. `proxy_pass echo;` sends each session to one of its servers. The name lives in stream's own namespace: an http `upstream echo` elsewhere is a different group.
- **`server 127.0.0.1:9101;`** in an upstream: an address with an "obligatory port" (stream has no default port, as there is no scheme), or `unix:/path`. A name that resolves to several addresses adds a server for each.
- **`zone echo 64k;`** keeps the group's configuration and run-time state (whose turn it is, which server failed, how many connections each has) in shared memory, so all the worker processes see one state. Without it each worker balances on its own: with several workers, six connections could go to `tcp1` six times, each landing on a different worker that starts its own rotation at the first server. 64 KB holds a few hundred servers.
- `$upstream_connect_time` is how long nginx took to connect to the back end, in seconds with milliseconds.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :8092' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4 5 6; do printf 'hi\n' | nc -q 1 -w 5 127.0.0.1 8092; done
tcp1: hi
tcp2: hi
tcp3: hi
tcp1: hi
tcp2: hi
tcp3: hi
```
<!-- capture: six connections rotate through all three; the starting server may differ -->

The default method is weighted round robin: each new connection goes to the next server, and a server with `weight=2` gets two turns for each one of the others'. It counts connections, not bytes: a client that holds its connection for an hour still counted once.

### The server parameters

The stream `server` takes the http one's parameters, minus those about HTTP:

| Parameter | Default | Meaning |
| --- | --- | --- |
| `weight=N` | 1 | Share of the round robin |
| `max_conns=N` | 0 (no limit) | At most N connections at a time to this server; per worker without a `zone` |
| `max_fails=N` | 1 | Failures within `fail_timeout` that mark the server unavailable; 0 turns the accounting off |
| `fail_timeout=T` | 10s | The window for `max_fails`, and how long the server stays unavailable |
| `backup` | | Used only when every primary server is unavailable; not with `hash` or `random` |
| `down` | | Never used |
| `resolve` | | Re-resolve the name while nginx runs; needs a `zone` and a `resolver`; open source since 1.27.3 |
| `service=name` | | Resolve a DNS SRV record (with `resolve`); open source since 1.27.3 |
| `slow_start=T` | 0 | NGINX Plus only: ramp a recovered server's weight up from zero |

The docs say what a failure is: "an unsuccessful attempt is an error or timeout while establishing a connection with the server." In stream nothing else counts. nginx cannot tell a good answer from a bad one in a protocol it does not parse, so a back end that accepts the connection and then answers garbage, or closes at once, is healthy as far as `max_fails` goes. And "If there is only a single server in a group, max_fails, fail_timeout and slow_start parameters are ignored": that server is never marked down.

There is no `keepalive` in stream upstreams: every client connection gets its own back-end connection, opened when the client connects and closed when the session ends.

## Balancing methods

| Directive | Sends each connection to | Since |
| --- | --- | --- |
| (none) | The next server in weighted round robin | |
| `hash key [consistent];` | The server the hashed key maps to; `consistent` uses ketama, so adding or removing a server moves few keys | 1.11.2 for variables in the key |
| `least_conn;` | The server with the fewest active connections, weights counted | |
| `least_time connect \| first_byte \| last_byte [inflight];` | The server with the lowest average time and fewest active connections | open source since 1.31.0 |
| `random [two [method]];` | A random server; with `two`, the better of two random picks by `least_conn` (default) or `least_time` | 1.15.1 |

There is no `ip_hash` in stream; `hash $remote_addr` does that job, and `hash $remote_addr consistent` does it so that a server joining or leaving moves only the clients that were on it. This is how a protocol with state on the server, a game session or a database with sticky connections, keeps a client on one back end:

```sh runnable
sudo sed -i 's/^        zone echo 64k;$/        zone echo 64k;\n        hash $remote_addr consistent;/' /etc/nginx/stream.conf
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; sleep 1; for a in 127.0.0.2 127.0.0.3 127.0.0.4 127.0.0.5 127.0.0.2 127.0.0.3 127.0.0.4 127.0.0.5; do printf "$a\n" | nc -s $a -q 1 -w 5 127.0.0.1 8092; done
tcp3: 127.0.0.2
tcp1: 127.0.0.3
tcp1: 127.0.0.4
tcp2: 127.0.0.5
tcp3: 127.0.0.2
tcp1: 127.0.0.3
tcp1: 127.0.0.4
tcp2: 127.0.0.5
```
<!-- capture: which server each source address maps to; what matters is that the second round repeats the first -->

- `sed` adds the line after `zone`, so the group now reads `zone echo 64k; hash $remote_addr consistent;`. The `sleep 1` gives the reload a moment: the listener on 8092 was already there, so polling for it would prove nothing.
- Each client sends its own source address (`-s`) and gets the same server the second time round. Which server a given address maps to is the hash's business; that it does not change is the point.

`least_conn` is the method for long sessions of uneven length: round robin sends the next connection to a server that might still hold a hundred long ones. `least_time` (connect time, time to the first byte, or the whole session) was NGINX Plus only until 1.31.0 (its page: "Prior to 1.31.0, this directive was available as part of our commercial subscription"). The `random` page still marks its `least_time` method as "available as a part of our commercial subscription"; `random two least_conn` is the open-source form.

Put the plain round robin back before the next part:

```console runnable
$ sudo sed -i '/hash \$remote_addr consistent;/d' /etc/nginx/stream.conf; sudo nginx -t -q && sudo nginx -s reload
```

## A server goes away

Stop `tcp2` and send six more connections:

```console runnable
$ nlab stop tcp2
stopped: tcp2

$ sleep 1; for i in 1 2 3 4 5 6; do printf 'hi\n' | nc -q 1 -w 5 127.0.0.1 8092; done
tcp1: hi
tcp3: hi
tcp1: hi
tcp3: hi
tcp1: hi
tcp3: hi
```
<!-- capture: every connection is answered, by tcp1 and tcp3 only -->

Every client got an answer. The log shows how:

```console runnable
$ grep -E 'Connection refused|temporarily disabled' /var/log/nginx/error.log | tail -n 2; grep ', ' /var/log/nginx/stream.log | tail -n 1
2026/11/16 10:31:07 [error] 2310#2310: *41 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: 127.0.0.1:8092, upstream: "127.0.0.1:9102", bytes from/to client:0/0, bytes from/to upstream:0/0
2026/11/16 10:31:07 [warn] 2310#2310: *41 upstream server temporarily disabled while connecting to upstream, client: 127.0.0.1, server: 127.0.0.1:8092, upstream: "127.0.0.1:9102", bytes from/to client:0/0, bytes from/to upstream:0/0
127.0.0.1 [16/Nov/2026:10:31:07 +0000] TCP 200 9 3 1.004 "127.0.0.1:9102, 127.0.0.1:9103" "-, 0.000"
```
<!-- capture: the error then the warn for 9102 on one connection, and the session line with two addresses and two connect times, the first one `-` -->

- **`connect() failed (111: Connection refused) while connecting to upstream`**: nothing listens on 9102 any more, so the kernel refused nginx's connection. The stream error context lists the client, the `server:` (nginx's listening address), the `upstream:` it tried, and the bytes moved so far: none, as the session had not started.
- **`upstream server temporarily disabled`** (a `[warn]`): that was 9102's first failure, `max_fails=1` by default, so nginx stops sending it connections for `fail_timeout`, 10 seconds, and then tries it again with one connection.
- **`"127.0.0.1:9102, 127.0.0.1:9103"`**: the same session tried 9102, failed, and went to 9103, which answered. Every `$upstream_` variable lists one value per attempt, separated by `, `, and `$upstream_connect_time` has one for each, `-` for the attempt that never connected. That `grep ', '` finds the line is how you spot retried sessions in a stream log.

That next attempt is [`proxy_next_upstream`](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_next_upstream), `on` by default: "When a connection to the proxied server cannot be established, determines whether a client connection will be passed to the next server." Only the connection counts. Once the back end accepted the client's session, there is no going back: if it dies halfway, nginx cannot replay bytes it has already passed on, and the client's connection is closed. Two directives bound the retries: `proxy_next_upstream_tries N` (0, no limit, is the default; counting the first attempt) and `proxy_next_upstream_timeout T` (0, none).

How long a connect may take before it counts as failed is `proxy_connect_timeout`, 60 seconds by default. A refused connection fails at once, but a back end that has vanished from the network makes the kernel retransmit its SYN and the client waits the whole minute. Inside one data centre, a few seconds is plenty:

```nginx
proxy_connect_timeout 3s;
proxy_next_upstream_tries 2;
```

### When nothing is left

Stop the other two:

```console runnable
$ nlab stop tcp1; nlab stop tcp3
stopped: tcp1
stopped: tcp3

$ sleep 1; for i in 1 2; do printf 'hi\n' | nc -q 1 -w 5 127.0.0.1 8092; echo "nc: $?"; done; grep 'no live upstreams' /var/log/nginx/error.log | tail -n 1; tail -n 2 /var/log/nginx/stream.log
nc: 0
nc: 0
2026/11/16 10:31:41 [error] 2310#2310: *49 no live upstreams while connecting to upstream, client: 127.0.0.1, server: 127.0.0.1:8092, upstream: "echo", bytes from/to client:0/0, bytes from/to upstream:0/0
127.0.0.1 [16/Nov/2026:10:31:40 +0000] TCP 502 0 0 0.001 "127.0.0.1:9101, 127.0.0.1:9102, 127.0.0.1:9103" "-, -, -"
127.0.0.1 [16/Nov/2026:10:31:41 +0000] TCP 502 0 0 0.000 "echo" "-"
```
<!-- capture: the two 502 lines; which addresses the first one lists (and whether it ends with "echo") depends on which servers were still marked usable, and what a refused attempt prints as its connect time -->

- `nc` printed nothing and exited 0 both times: nginx accepted the connection, found no back end and closed it. The client cannot tell this from a server that closed on it.
- **The first session** tried every server nginx still believed in and was refused by each, marking each one unavailable as it went. When the tries run out, nginx gives up with 502.
- **The second session**, a second later, found every server in `echo` marked unavailable and tried none: **`no live upstreams`**. When "a server cannot be selected, the variable keeps the name of the server group", hence `"echo"` in `$upstream_addr` and in the error line's `upstream:`, with `-` for a connect time that never happened.
- **`TCP 502`**: in stream, 502 means no back end could be reached.

Bring them back with `nlab tcp`, which restarts any stopped server. nginx tries each again after its 10 seconds:

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103
```

Stream has no active health checks in open source: nginx learns a server is down only when a real client's connection to it fails, and learns it is back only by trying again after `fail_timeout`. NGINX Plus has `health_check` in stream (TCP, UDP, with `send` and `expect` strings to match); without it, take a server out with `down` and a reload, or run a script that does. [[upstreams-and-load-balancing]] covered the same gap for http.

## Timeouts, half-close and idle sessions

[`proxy_timeout`](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_timeout) "Sets the timeout between two successive read or write operations on client or proxied server connections. If no data is transmitted within this time, the connection is closed." The default is 10 minutes. It is an idle timeout, reset by every byte, not a limit on the session's length. Set it short and watch an idle session end:

```console runnable
$ sudo sed -i 's/^        proxy_pass echo;$/        proxy_pass echo;\n        proxy_timeout 3s;/' /etc/nginx/stream.conf; sudo nginx -t -q && sudo nginx -s reload; sleep 1

$ exec 3<>/dev/tcp/127.0.0.1/8092; printf 'hi\n' >&3; time timeout 15 cat <&3; exec 3>&-
tcp1: hi

real	0m3.004s
user	0m0.001s
sys	0m0.000s
```
<!-- capture: the answer, then cat returning after about 3 s -->

- `exec 3<>/dev/tcp/127.0.0.1/8092` is bash opening a TCP connection on file descriptor 3 (bash fakes the path `/dev/tcp/HOST/PORT`; no such file exists).
- `printf 'hi\n' >&3` sends a line; `timeout 15 cat <&3` prints what comes back until the connection closes, or gives up after 15 seconds. `time` measures it.
- **`real 0m3.004s`**: after the answer, nothing moved for three seconds and nginx closed both connections. `exec 3>&-` closes bash's end.

```console runnable
$ tail -n 1 /var/log/nginx/stream.log
127.0.0.1 [16/Nov/2026:10:33:12 +0000] TCP 200 9 3 3.002 "127.0.0.1:9101" "0.000"
```
<!-- capture: status 200 and about 3 s -->

An idle timeout ends the session with **200**, not an error: from nginx's side the session simply finished. Long-lived protocols (database pools, MQTT, SSH, WebSocket-like games) need a `proxy_timeout` longer than their own keepalive interval, or they get cut every time they go quiet. For the same reason, `proxy_socket_keepalive on` turns on TCP keepalive (`SO_KEEPALIVE`) on nginx's connections to the back end (1.15.6; off by default, leaving the OS settings), and `so_keepalive=` on the `listen` does it on the client's side, so a dead peer is found even when nothing is sent.

### Half-close

TCP lets one side say "I have nothing more to send" (a FIN) while still reading. Some protocols rely on it: the client sends a request, closes its sending direction, and waits for the answer. By default nginx treats either side's FIN as the end of the session. The echo servers show it: text with no newline comes back only when the client stops sending.

```console runnable
$ printf 'no newline' | nc -N -w 5 127.0.0.1 8092; echo "[end]"
[end]
```

`-N` makes `nc` shut down its sending direction once its input ends, which sends the FIN. nginx saw the client's FIN, ended the session and closed the back-end connection, so the answer `tcp1` sent back was never delivered. [`proxy_half_close`](https://nginx.org/en/docs/stream/ngx_stream_proxy_module.html#proxy_half_close) (1.21.4) "Enables or disables closing each direction of a TCP connection independently": with it, nginx passes the FIN on to the back end and keeps the other direction open "until both sides close the connection".

```console runnable
$ sudo sed -i 's/^        proxy_timeout 3s;$/        proxy_timeout 3s;\n        proxy_half_close on;/' /etc/nginx/stream.conf; sudo nginx -t -q && sudo nginx -s reload; sleep 1; printf 'no newline' | nc -N -w 5 127.0.0.1 8092; echo "[end]"
tcp1: no newline
[end]
```
<!-- capture: nothing before [end] without half-close, the echo with it -->

### The other proxy directives

| Directive | Default | What it does | Since |
| --- | --- | --- | --- |
| `proxy_buffer_size size;` | `16k` | The buffer for each direction of a session | 1.9.4 |
| `proxy_download_rate rate;` | `0` (off) | Bytes per second read from the back end, per connection | 1.9.3 |
| `proxy_upload_rate rate;` | `0` (off) | Bytes per second read from the client, per connection | 1.9.3 |
| `proxy_bind address [transparent] \| off;` | | The local address of nginx's connections to the back end; `transparent` (1.11.0) uses a non-local one, such as the client's own | 1.9.2 |
| `proxy_socket_keepalive on \| off;` | `off` | `SO_KEEPALIVE` on back-end connections | 1.15.6 |
| `proxy_socket_rcvbuf size;`, `proxy_socket_sndbuf size;` | | `SO_RCVBUF` and `SO_SNDBUF` on back-end connections; `0` cancels an inherited value | 1.31.3 |
| `proxy_bind_dynamic on \| off;` | `off` | NGINX Plus only: redo the bind on each connection attempt | 1.29.3 |
| `proxy_session_drop on \| off;` | `off` | NGINX Plus only: end live sessions to a server removed from the group or marked down | 1.15.8 |

- The rate limits are per connection: "if the client simultaneously opens two connections, the overall rate will be twice as much as the specified limit." For a per-client total, combine them with a connection limit ([the last lesson](limits-logs-and-mail)).
- `proxy_bind 127.0.0.2;` makes the back end see connections from 127.0.0.2; [lesson 5](proxy-protocol-tls-and-pass) uses that. `proxy_bind $remote_addr transparent;` makes them come from the client's own address, which needs nginx's workers to have `CAP_NET_ADMIN` and the back end's replies routed back through the nginx machine: a setup for firewalls and routers, not for a lab.
- The open-source way to `proxy_session_drop` is a reload: old workers keep their sessions until they end, so a server taken out with `down` keeps its live sessions; ending them takes a restart, or `proxy_timeout` running out.

## Names, variables and the resolver

`proxy_pass` in stream also takes a name, and since 1.11.3 variables. A name is looked up once at start-up through `/etc/hosts`, like any `server` line. A variable is worked out per session: if it holds the name of an upstream group, nginx uses the group; otherwise it needs a `resolver` in the stream `server` or `stream` block, the stream core's own copy of the directive, with `resolver_timeout` (30s). Inside an upstream, the `resolve` parameter re-resolves a server's name while nginx runs; since 1.27.3 the stream upstream also has its own `resolver` and `resolver_timeout`, so the group can use a different DNS server from the rest. The lab's DNS is `nlab dns` on 127.0.0.1:8053, and nginx never reads `/etc/hosts` for these:

```nginx
upstream db {
    zone db 64k;
    resolver 127.0.0.1:8053 valid=10s;
    resolver_timeout 5s;
    server db.example.test:5432 resolve;
}
```

[[upstreams-and-load-balancing]] ran `resolve` for http, and the stream version behaves the same. One more upstream directive is NGINX Plus only: `state file;` keeps a group that the Plus API changes at run time, and cannot be used with `server` lines. The open-source way to change a group is to edit the file and reload.

```mistakes
- **Balancing without a `zone`.** Each worker keeps its own rotation and its own failure counts; with several workers the spread is uneven and a dead server is found once per worker.
- **Expecting `max_fails` to catch a bad answer.** In stream only a failed or timed-out connect counts; a back end that accepts and misbehaves stays in the group.
- **A `proxy_timeout` shorter than the protocol's own idle time.** The session is closed, logged as 200, and the client sees a dropped connection.
- **Leaving `proxy_connect_timeout` at 60 seconds.** A back end that vanished holds every new client for a minute before nginx tries the next one.
- **Looking for `ip_hash` or `keepalive` in stream.** Use `hash $remote_addr consistent`; every session opens its own back-end connection.
- **A request-then-FIN protocol without `proxy_half_close on`.** The answer never arrives.
```

## Practice

```quiz
id: tp-zone
question: "What does `zone echo 64k;` change in a stream upstream?"
options:
  - text: "The workers share one state: the rotation, the failure counts and the connection counts"
    correct: true
  - "It caches the back ends' answers in 64 KB"
  - "It turns on health checks"
  - "It limits each server to 64 thousand connections"
explain: "Without a zone, each worker balances and counts failures on its own."
```

```quiz
id: tp-max-fails
question: "In a stream upstream, which of these counts towards a server's `max_fails`?"
options:
  - text: "A connection refused while nginx connects to it"
    correct: true
  - text: "A timeout while connecting to it"
    correct: true
  - text: "The server closing the connection right after accepting it"
    why: "The connection was established, so it was not a failure to connect."
  - text: "The server sending an error message in its protocol"
    why: "nginx does not parse the protocol it carries."
explain: "\"an unsuccessful attempt is an error or timeout while establishing a connection with the server.\""
```

```quiz
id: tp-sticky
question: "A game server keeps each player's state in memory. Which method keeps a player on one of four servers, and moves the fewest players when a fifth is added?"
options:
  - "`ip_hash;`"
  - text: "`hash $remote_addr consistent;`"
    correct: true
  - "`least_conn;`"
  - "`random two;`"
explain: "Stream has no ip_hash; consistent (ketama) hashing remaps only a few keys when the group changes."
```

```quiz
id: tp-retry
question: "A client's session has been running for a minute when its back end crashes. What does nginx do?"
options:
  - "It reconnects the session to the next server and carries on"
  - text: "It closes the client's connection: only a failure to connect is passed to the next server"
    correct: true
  - "It holds the client until the server comes back"
  - "It replays the session's bytes to the next server"
explain: "proxy_next_upstream acts \"When a connection to the proxied server cannot be established\"."
```

```quiz
id: tp-idle
question: "`proxy_timeout 3s;` is set. A client sends one line, gets the answer, and then sends nothing. What happens?"
options:
  - "The session runs until the client closes it"
  - text: "After three idle seconds nginx closes both connections and logs status 200"
    correct: true
  - "After three seconds nginx logs a 504"
  - "The session ends after three seconds in total, even if data is still flowing"
explain: "proxy_timeout is the time between two reads or writes, and an idle end is a normal end."
```

```quiz
id: tp-half-close
question: "A client sends a request, then shuts down its sending side and waits for the answer. Through nginx it gets nothing. What fixes it?"
options:
  - "`proxy_timeout 10m;`"
  - text: "`proxy_half_close on;`"
    correct: true
  - "`tcp_nodelay off;`"
  - "`proxy_next_upstream on;`"
explain: "Without half-close, nginx ends the session at the client's FIN."
```

```quiz
id: tp-plus
question: "Which of these stream directives are NGINX Plus only?"
options:
  - text: "`proxy_session_drop`"
    correct: true
  - text: "`state`"
    correct: true
  - text: "`least_time`"
    why: "Open source since 1.31.0."
  - text: "`resolve` on an upstream server"
    why: "Open source since 1.27.3."
explain: "proxy_bind_dynamic and slow_start are Plus only too."
```

```task
id: tp-pool
title: A balanced TCP pool that survives a dead server
goal: |
  The echo servers run and `nginx.conf` includes `/etc/nginx/stream.conf` (the setup makes sure). Write `/etc/nginx/stream.conf` with a stream upstream group named `tcp_pool`, kept in a shared zone, holding `tcp1`, `tcp2` and `tcp3` (127.0.0.1:9101 to 9103), and a server on 127.0.0.1:8095 that balances connections over it with round robin. When one server is down, every client must still get an answer, and nginx should give up connecting to a server after 2 seconds. Reload.

  The checks send connections, then stop `tcp2` and send more, then start it again.
setup: |
  nlab tcp > /dev/null
  grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
  [ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`upstream tcp_pool { zone tcp_pool 64k; server 127.0.0.1:9101; ... }` inside `stream { }`."
  - "`proxy_pass tcp_pool;` and `proxy_connect_timeout 2s;` in a server with `listen 127.0.0.1:8095;`. `proxy_next_upstream` is on by default."
checks:
  - name: the config is valid and has the zone
    run: sudo nginx -T 2>/dev/null | grep -Eq '^\s*zone\s+tcp_pool\b' && echo zone || echo "no zone tcp_pool in the config"
    expect: "zone"
  - name: six connections reach all three servers
    run: |
      nlab tcp > /dev/null 2>&1
      i=0; until ss -Hltn '( sport = :8095 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      for n in 1 2 3 4 5 6; do printf 'x\n' | nc -q 1 -w 5 127.0.0.1 8095 2>&1; done | cut -d: -f1 | sort -u | paste -sd' ' -
    expect: "tcp1 tcp2 tcp3"
    within: 30
  - name: with tcp2 stopped, all six are answered by tcp1 and tcp3
    run: |
      nlab stop tcp2 > /dev/null 2>&1
      out=$(for n in 1 2 3 4 5 6; do printf 'x\n' | nc -q 1 -w 5 127.0.0.1 8095 2>&1; done)
      nlab tcp > /dev/null 2>&1
      echo "$(echo "$out" | grep -c '^tcp[13]: x$') answered: $(echo "$out" | cut -d: -f1 | sort -u | paste -sd' ' -)"
    expect: "6 answered: tcp1 tcp3"
  - name: connect timeout is 2s
    run: sudo nginx -T 2>/dev/null | grep -Eq '^\s*proxy_connect_timeout\s+2s;' && echo set || echo "no proxy_connect_timeout 2s;"
    expect: "set"
solution: |
  sudo tee /etc/nginx/stream.conf > /dev/null <<'EOF'
  stream {
      upstream tcp_pool {
          zone tcp_pool 64k;
          server 127.0.0.1:9101;
          server 127.0.0.1:9102;
          server 127.0.0.1:9103;
      }

      server {
          listen                127.0.0.1:8095;
          proxy_pass            tcp_pool;
          proxy_connect_timeout 2s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
