---
id: keep-alive-connections
title: "Keep-alive connections"
summary: "An HTTP/1.1 connection carries many requests, and nginx decides how long it waits for the next one, how many it serves and how long one connection may live. Watch one connection with $connection and $connection_requests while keepalive_timeout, keepalive_requests and keepalive_time end it, turn keep-alive off for old browsers with keepalive_disable, keep a reload from cutting a connection that was just used with the 1.27.4 keepalive_min_timeout, and tell HTTP keep-alive from the TCP keepalive probes that so_keepalive sets."
minutes: 40
objectives:
  - "Explain what a persistent HTTP/1.1 connection saves, and read the `Connection` and `Keep-Alive` response headers"
  - "Follow one connection with `$connection`, `$connection_requests` and `$connection_time`"
  - "End idle connections with `keepalive_timeout`, and send the `Keep-Alive` header with its second parameter"
  - "Cap a connection by its number of requests with `keepalive_requests` and by its age with `keepalive_time`"
  - "Say what `keepalive_disable` does for old MSIE and Safari, and why"
  - "Keep a just-used connection from being closed by a reload or by connection reuse with `keepalive_min_timeout` (1.27.4)"
  - "Tell HTTP keep-alive from TCP keepalive, and set the probes with `listen ... so_keepalive=`"
sources:
  - title: "nginx: keepalive_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout
  - title: "nginx: keepalive_requests"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_requests
  - title: "nginx: keepalive_time"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_time
  - title: "nginx: keepalive_disable"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_disable
  - title: "nginx: keepalive_min_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_min_timeout
  - title: "nginx: listen (the so_keepalive parameter)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#listen
  - title: "nginx: embedded variables of ngx_http_core_module"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx: ngx_http_v2_module (the directives obsolete since 1.19.7)"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
  - title: "nginx: CHANGES (keepalive_min_timeout in 1.27.4)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx-devel: the keepalive_min_timeout commit"
    url: https://mailman.nginx.org/pipermail/nginx-devel/2025-February/YFALQHBRNQSA7UWDJMM2EZB56YNL6JEL.html
  - title: "nginx source: src/http/ngx_http_request.c (ngx_http_set_keepalive)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: src/http/ngx_http_core_module.c (ngx_http_update_location_config)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "nginx source: src/core/ngx_connection.c (SO_KEEPALIVE and TCP_KEEPIDLE)"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_connection.c
  - title: "RFC 9112: HTTP/1.1, Persistence and Failures and Timeouts"
    url: https://www.rfc-editor.org/rfc/rfc9112.html#section-9.3
  - title: "ss(8): the -o timer field"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
  - title: "Apache httpd core: KeepAliveTimeout"
    url: https://httpd.apache.org/docs/2.4/mod/core.html#keepalivetimeout
---

## One connection, many requests

An HTTP/1.1 connection is persistent unless one side says otherwise. [RFC 9112 section 9.3](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.3) makes it the default: after a response, the client may send its next request on the same TCP connection, and a side that wants to stop sends `Connection: close`. The second request skips the TCP handshake, and on HTTPS the TLS handshake too, and it starts on a connection whose congestion window has already grown. HTTP/1.0 had the same thing as an extension: a 1.0 client asks for it with `Connection: keep-alive`, and nginx honours that.

The cost is on the server: every idle connection is an open socket, a slot out of `worker_connections`, and some memory. nginx's event loop makes an idle connection cheap, as [[what-nginx-is]] showed, but not free, so nginx decides how long to wait for the next request, how many requests one connection may carry, and how long it may live in all. Five directives of [ngx_http_core_module](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout) do it:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `keepalive_timeout timeout [header_timeout];` | `keepalive_timeout 75s;` | `http`, `server`, `location` | |
| `keepalive_requests number;` | `keepalive_requests 1000;` | `http`, `server`, `location` | 0.8.0 |
| `keepalive_time time;` | `keepalive_time 1h;` | `http`, `server`, `location` | 1.19.10 |
| `keepalive_disable none \| browser ...;` | `keepalive_disable msie6;` | `http`, `server`, `location` | |
| `keepalive_min_timeout timeout;` | `keepalive_min_timeout 0;` | `http`, `server`, `location` | 1.27.4 |

The stock `nginx.conf` sets `keepalive_timeout 65;` in its `http` block, so the lab's nginx waits 65 seconds, not 75. As [[the-configuration-language]] showed, a file in `conf.d` cannot set `keepalive_timeout` again at `http` level ("is duplicate"); this lesson sets it in servers and locations, which is another level.

Since 1.19.7 the same directives govern HTTP/2 connections: the HTTP/2 module's `http2_idle_timeout` and `http2_max_requests` are obsolete and their pages say to use `keepalive_timeout` and `keepalive_requests` instead ([ngx_http_v2_module](https://nginx.org/en/docs/http/ngx_http_v2_module.html)). [[http2-and-http3]] covers HTTP/2 itself; this lesson uses HTTP/1.1, where every step can be seen.

## Watching one connection

Three variables follow a connection ([embedded variables](https://nginx.org/en/docs/http/ngx_http_core_module.html#variables)):

- **`$connection`**: the "connection serial number", a counter nginx gives each new connection;
- **`$connection_requests`**: the "current number of requests made through a connection", 1 for the first;
- **`$connection_time`** (1.19.10): the "connection time in seconds with a milliseconds resolution", the connection's age.

curl can reuse a connection only inside one command, so a small Python client does the watching. It sends requests over one `http.client` connection with pauses between them, and prints, for each, the time, the status, the `Connection` header and the body:

```sh runnable
cat > ~/lab/ka.py <<'EOF'
import http.client, sys, time

host, _, path = sys.argv[1].partition("/")
delays = [0.0] + [float(d) for d in sys.argv[2:]]
conn = http.client.HTTPConnection(host, 80, timeout=10)
start = time.monotonic()
for n, delay in enumerate(delays, 1):
    time.sleep(delay)
    at = time.monotonic() - start
    try:
        conn.request("GET", "/" + path)
        r = conn.getresponse()
        body = r.read().decode().strip()
        print(f"{at:5.1f} s  #{n}  {r.status}  {str(r.getheader('Connection')):10}  {body}")
    except ConnectionError as e:
        print(f"{at:5.1f} s  #{n}  the server had closed the connection ({type(e).__name__})")
        conn.close()
EOF
```

- **`python3 ~/lab/ka.py HOST[/PATH] D1 D2 ...`** sends one request at once, then one more after each pause, in seconds.
- **`http.client`** keeps the connection open between requests. When a response says `Connection: close`, it closes its side and opens a new connection for the next request by itself.
- **A request on a connection the server has already closed** fails with `RemoteDisconnected` or another `ConnectionError`; the script prints it and goes on, on a new connection. A browser would retry such a request on a new connection, if it is safe to retry.

Three servers, one for each limit:

```sh runnable
sudo tee /etc/nginx/conf.d/keepalive.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    default_type text/plain;
    error_log /var/log/nginx/error.log info;
    keepalive_timeout 5s 5s;

    location / {
        return 200 "conn=$connection req=$connection_requests age=${connection_time}s pid=$pid\n";
    }
    location /guarded {
        keepalive_min_timeout 3s;
        return 200 "conn=$connection req=$connection_requests age=${connection_time}s pid=$pid\n";
    }
}

server {
    listen 80;
    server_name www.example.test;
    default_type text/plain;
    keepalive_requests 3;
    return 200 "conn=$connection req=$connection_requests\n";
}

server {
    listen 80;
    server_name api.example.test;
    default_type text/plain;
    keepalive_time 4s;
    return 200 "conn=$connection req=$connection_requests age=${connection_time}s\n";
}
EOF
```

- **`error_log /var/log/nginx/error.log info;`** lowers this server's error log level to `info`, where nginx writes what happens to client connections; the stock level, `notice`, hides it ([[logging]] covers levels).
- **`${connection_time}s`**: the braces end the variable's name before the `s`, as [[variables-and-maps]] showed.
- **`$pid`** is the number of the worker that answered; the reload test below needs it.
- **A `return` at server level** answers every request of the server; the two other servers need no location.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '^conn=' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - http://example.test/ | tr -d '\r' | grep -v -e '^Date:' -e '^Server:'
HTTP/1.1 200 OK
Content-Type: text/plain
Content-Length: 33
Connection: keep-alive
Keep-Alive: timeout=5

conn=2 req=1 age=0.000s pid=1210
```
<!-- capture: the Keep-Alive header with timeout=5; the connection number, length and pid vary -->

- **`Connection: keep-alive`**: nginx will keep the connection open after this response. nginx sends the header on every HTTP/1.1 response, with `keep-alive` or `close`.
- **`Keep-Alive: timeout=5`**: the second parameter of `keepalive_timeout`, in seconds. Without a second parameter nginx sends no `Keep-Alive` header. The docs say the two "may differ", and [[the-configuration-language]] showed what an unquoted `1h 30m` does with that. The header only informs the client; the first parameter is what nginx does.
- **`req=1 age=0.000s`**: a new connection, a millisecond old or less.

## keepalive_timeout: the wait for the next request

"The first parameter sets a timeout during which a keep-alive client connection will stay open on the server side. The zero value disables keep-alive client connections." Four requests, after pauses of 2, 4 and 6 seconds, then one more at once:

```console runnable
$ python3 ~/lab/ka.py example.test 2 4 6 0
  0.0 s  #1  200  keep-alive  conn=5 req=1 age=0.000s pid=1210
  2.0 s  #2  200  keep-alive  conn=5 req=2 age=2.002s pid=1210
  6.0 s  #3  200  keep-alive  conn=5 req=3 age=6.004s pid=1210
 12.0 s  #4  the server had closed the connection (RemoteDisconnected)
 12.0 s  #5  200  keep-alive  conn=9 req=1 age=0.000s pid=1211
```
<!-- capture: requests 1 to 3 on one connection; request 4 after a 6 s pause fails; request 5 is req=1 on a new connection. Numbers and pids vary -->

- **#1 to #3** went over one connection, `conn=5`, its request counter going 1, 2, 3 and its age growing. The pauses of 2 and 4 seconds were shorter than the 5-second timeout.
- **#4** came after 6 idle seconds. nginx had closed the connection at 5, and the script's request found it closed. On a real network the request might be in flight when the close happens: [RFC 9112 section 9.5](https://www.rfc-editor.org/rfc/rfc9112.html#section-9.5) calls this a known race of persistent connections, and clients retry idempotent requests on a new connection for that reason.
- **#5** opened a new connection: a new number, `req=1`, maybe another worker.

The timeout is the time from the end of one response to the first byte of the next request. Once that byte arrives, `client_header_timeout` takes over for the rest of the request, as the next lesson shows. The default of `keepalive_timeout`, 75 seconds and 65 in the stock file, is long next to other servers: Apache httpd's `KeepAliveTimeout` is 5 seconds ([core](https://httpd.apache.org/docs/2.4/mod/core.html#keepalivetimeout)). A long timeout helps clients that come back slowly, such as a browser reading a page, and costs one idle connection per client meanwhile; a short one frees connections and makes clients reconnect.

What nginx wrote about the connections, at `info`:

```console runnable
$ grep -E 'keepalive|closed' /var/log/nginx/error.log | tail -n 2
2026/11/16 12:00:12 [info] 1210#1210: *5 client 127.0.0.1 closed keepalive connection
2026/11/16 12:00:13 [info] 1211#1211: *9 client 127.0.0.1 closed keepalive connection
```
<!-- capture: lines like these; nginx's own timeout close of connection 5 writes nothing, the client's closes write these -->

- **`[info]`** is the level, **`1210#1210`** the worker's process and thread id, and **`*5`** the connection number, the same as `$connection`.
- **`client 127.0.0.1 closed keepalive connection`** is written when the client closes an idle connection: here the script's, as it exited, and curl's from the first test.
- **nginx closing an idle connection on its timeout writes nothing**, at any level but `debug`. There is no line for connection 5 at 5 seconds: an idle close is not an error.

`keepalive_timeout 0;` turns keep-alive off, and every response says `Connection: close`. That costs a new connection per request, so it is for a location whose clients should not hold connections, never a default.

## keepalive_requests: requests per connection

`keepalive_requests` "sets the maximum number of requests that can be served through one keep-alive connection. After the maximum number of requests are made, the connection is closed." The docs give the reason: "Closing connections periodically is necessary to free per-connection memory allocations." Each connection has a memory pool that only grows while it lives; `connection_pool_size` sets its first block, as the fourth lesson of this module explains. Before 1.19.10 the default was 100; it is 1000 now.

```console runnable
$ python3 ~/lab/ka.py www.example.test 0 0 0 0
  0.0 s  #1  200  keep-alive  conn=12 req=1
  0.0 s  #2  200  keep-alive  conn=12 req=2
  0.0 s  #3  200  close       conn=12 req=3
  0.0 s  #4  200  keep-alive  conn=13 req=1
  0.0 s  #5  200  keep-alive  conn=13 req=2
```
<!-- capture: the third response says close, the fourth is req=1 on a new connection -->

- **#3** was the third request on the connection, so its response said **`Connection: close`**, and nginx closed the connection after sending it. Nothing failed: the client knew, and opened a new connection for #4.

That is the difference from a timeout: nginx ends the connection with a response that says so, and the client is never caught sending into a closed connection.

## keepalive_time: the age of a connection

`keepalive_time` (1.19.10) "limits the maximum time during which requests can be processed through one keep-alive connection. After this time is reached, the connection is closed following the subsequent request processing." A request every 1.5 seconds, with the limit at 4:

```console runnable
$ python3 ~/lab/ka.py api.example.test 1.5 1.5 1.5 1.5
  0.0 s  #1  200  keep-alive  conn=15 req=1 age=0.000s
  1.5 s  #2  200  keep-alive  conn=15 req=2 age=1.502s
  3.0 s  #3  200  keep-alive  conn=15 req=3 age=3.004s
  4.5 s  #4  200  close       conn=15 req=4 age=4.506s
  6.0 s  #5  200  keep-alive  conn=16 req=1 age=0.000s
```
<!-- capture: the request at 4.5 s, the first past 4 s of connection age, gets Connection: close -->

- **#4** was the first request on a connection older than 4 seconds, so nginx served it and closed the connection with it, as with `keepalive_requests`.

A client that never pauses longer than `keepalive_timeout` could otherwise hold one connection for days. `keepalive_time` bounds that, which matters when connections should move: after a configuration change, to new workers after a reload, or to other machines when a load balancer in front spreads new connections.

## Why nginx decides at each request

The three limits are checked in one place, when nginx has chosen the location for a request: `ngx_http_update_location_config()` in the [core module's source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c) turns keep-alive off for this request if `keepalive_timeout` is 0, if the connection has carried `keepalive_requests` requests, if it is older than `keepalive_time`, or for the browsers below. So the values that count are those of the location the request ended in, and a location can end the connections of its own clients:

```nginx
location /download/ {
    keepalive_timeout 0;        # every download closes its connection
}
```

## keepalive_disable: old browser bugs

`keepalive_disable` "disables keep-alive connections with misbehaving browsers". Its parameters:

- **`msie6`**, the default: "disables keep-alive connections with old versions of MSIE, once a POST request is received". The source's comment: "MSIE may wait for some time if an response for a POST request was sent over a keepalive connection". nginx counts MSIE 4, 5 and 6 (6 without the `SV1` token) as `msie6`.
- **`safari`**: "disables keep-alive connections with Safari and Safari-like browsers on macOS and macOS-like operating systems", for the WebKit bug the source cites, where Safari "may send a POST request to a closed keepalive connection and may stall for some time". Before 1.1.18 it was on by default, for every system.
- **`none`**: keep-alive for every browser.

```console runnable
$ for m in GET POST; do printf '%-4s MSIE 6: ' $m; curl -sS -m 10 -o /dev/null -D - -X $m -A 'Mozilla/4.0 (compatible; MSIE 6.0; Windows NT 5.1)' http://example.test/ | tr -d '\r' | grep -i '^connection'; done
GET  MSIE 6: Connection: keep-alive
POST MSIE 6: Connection: close
```
<!-- capture: keep-alive for the GET, close for the POST -->

**`-A`** sets the `User-Agent` and **`-X`** the method. The default `msie6` closed the connection after the POST only. No browser in use sends these `User-Agent`s, so the directive changes nothing for real traffic today; leave it alone, or write `keepalive_disable none;` to say so.

## keepalive_min_timeout: a reload does not cut a busy connection

A connection waiting for its next request is idle, and nginx closes idle connections in two more situations besides their timeout:

- **on a reload**: an old worker that is told to shut down gracefully closes its idle connections at once, and waits only for those still in the middle of a request ([[reloads-and-upgrades]]);
- **when it runs out of connections**: a worker with all `worker_connections` in use closes idle keep-alive connections to accept new ones, and warns `worker_connections are not enough, reusing connections`.

A client that sends its next request just then finds the connection closing under it. `keepalive_min_timeout` (1.27.4) "sets a timeout during which a keep-alive client connection will not be closed on the server side for connection reuse or on graceful shutdown of worker processes". The [commit](https://mailman.nginx.org/pipermail/nginx-devel/2025-February/YFALQHBRNQSA7UWDJMM2EZB56YNL6JEL.html) gives the purpose: it "allows clients that send multiple requests over the same connection without delay ... to avoid receiving a TCP RST in response to one of them", the RFC 9112 tear-down problem the last lesson of this module takes apart, which matters most for requests a client cannot safely retry. It also says: "It is not recommended to set keepalive_min_timeout to large values".

The client below sends one request, reloads nginx, waits until the worker that answered is shutting down, and sends a second request on the same connection:

```sh runnable
cat > ~/lab/reload.py <<'EOF'
import http.client, subprocess, sys, time

path = sys.argv[1]
conn = http.client.HTTPConnection("example.test", 80, timeout=10)

def ask(n):
    try:
        conn.request("GET", path)
        r = conn.getresponse()
        body = r.read().decode().strip()
        print(f"#{n}  {r.status}  {r.getheader('Connection')}  {body}")
        return body
    except ConnectionError as e:
        print(f"#{n}  the server had closed the connection ({type(e).__name__})")
        return ""

pid = ask(1).rpartition("pid=")[2]
subprocess.run(["sudo", "nginx", "-s", "reload"], check=True)
state = "still running"
for _ in range(40):
    try:
        with open(f"/proc/{pid}/cmdline") as f:
            title = f.read()
    except FileNotFoundError:
        state = "gone"
        break
    if "shutting down" in title:
        state = "shutting down"
        break
    time.sleep(0.25)
print(f"after the reload, worker {pid} is {state}")
ask(2)
EOF
```

- **`subprocess.run(["sudo", "nginx", "-s", "reload"])`** reloads from inside the script, so both requests use the same connection.
- **The loop** reads the worker's process title from `/proc/PID/cmdline` every quarter second, ten seconds at most, until it says `shutting down` or the process is gone.

```console runnable
$ python3 ~/lab/reload.py /
#1  200  keep-alive  conn=20 req=1 age=0.000s pid=1211
after the reload, worker 1211 is gone
#2  the server had closed the connection (RemoteDisconnected)

$ python3 ~/lab/reload.py /guarded
#1  200  keep-alive  conn=31 req=1 age=0.000s pid=1305
after the reload, worker 1305 is shutting down
#2  200  keep-alive  conn=31 req=2 age=0.284s pid=1305
```
<!-- capture: on / the old worker closes the idle connection and #2 fails (the worker may show as shutting down or gone); on /guarded #2 is served by the same pid -->

- **On `/`** the connection was idle when the old worker began its graceful shutdown, so the worker closed it at once, then had nothing left to do and exited. Request #2 found the connection closed.
- **On `/guarded`** the connection was within its 3 seconds of `keepalive_min_timeout`, so the old worker kept it, and served #2 itself: the same `pid` and the same `conn`, `req=2`. In the source, `ngx_http_set_keepalive()` marks the connection idle, the state a shutdown or a reuse looks for, only once the minimum has passed; until then it is treated like a connection in the middle of a request. A request that finishes on a shutting-down worker gets another minimum, after which the worker closes the connection and exits.

The cost is that old workers live up to that long after a reload, and a worker that is out of connections cannot take these back. Values of a second or two cover clients that send requests back to back.

## TCP keepalive is something else

HTTP keep-alive keeps a connection open for more requests. **TCP keepalive** is a kernel feature that sends empty probe segments on a connection that has been silent for a while, to find out whether the other end is still there, for a peer whose machine vanished without closing its connections. Linux turns it on per socket with `SO_KEEPALIVE`, and its timings are `TCP_KEEPIDLE` (silence before the first probe), `TCP_KEEPINTVL` (between probes) and `TCP_KEEPCNT` (probes before the connection is dropped). curl turns it on for its own connections unless told `--no-keepalive`.

nginx sets it on the listening socket with the `so_keepalive` parameter of [`listen`](https://nginx.org/en/docs/http/ngx_http_core_module.html#listen) (1.1.11), which [[servers-and-locations]] listed among the socket options:

- **`so_keepalive=on`** turns `SO_KEEPALIVE` on with the system's timings, **`off`** turns it off; without the parameter "the operating system's settings will be in effect".
- **`so_keepalive=keepidle:keepintvl:keepcnt`** sets the three timings for the socket, on Linux, NetBSD, DragonFly, FreeBSD and macOS (macOS since 1.29.0). "One or two parameters may be omitted": `so_keepalive=30m::10` sets the idle time to 30 minutes and 10 probes, and leaves the interval at the system's default.

Connections the kernel accepts on that socket inherit the options. The system's defaults first:

```console runnable
$ sysctl net.ipv4.tcp_keepalive_time net.ipv4.tcp_keepalive_intvl net.ipv4.tcp_keepalive_probes
net.ipv4.tcp_keepalive_time = 7200
net.ipv4.tcp_keepalive_intvl = 75
net.ipv4.tcp_keepalive_probes = 9
```
<!-- capture: Linux's defaults, 7200, 75 and 9 -->

Two hours of silence, then a probe every 75 seconds, and 9 lost probes drop the connection: `so_keepalive=on` alone would find a dead peer after more than two hours. A server on its own port with its own timings:

```console runnable
$ sudo tee /etc/nginx/conf.d/probes.conf > /dev/null <<'EOF'
> server {
>     listen 8093 so_keepalive=2m:20s:3;
>     default_type text/plain;
>     return 200 "tcp keepalive\n";
> }
> EOF

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://127.0.0.1:8093/ >/dev/null 2>&1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; exec 3<>/dev/tcp/127.0.0.1/8093; ss -tno state established '( sport = :8093 )'; exec 3<&-
Recv-Q Send-Q Local Address:Port  Peer Address:Port
0      0          127.0.0.1:8093     127.0.0.1:49814 timer:(keepalive,1min59sec,0)
```
<!-- capture: a keepalive timer of just under 2 minutes on the server's end; the peer port varies -->

- **`exec 3<>/dev/tcp/127.0.0.1/8093`** is bash opening a TCP connection on file descriptor 3, and **`exec 3<&-`** closes it.
- **`ss -tno state established '( sport = :8093 )'`**: TCP sockets (`-t`), numeric (`-n`), with timers (`-o`), established, whose source port is 8093: nginx's end of the connection.
- **`timer:(keepalive,1min59sec,0)`**: the format is `timer:(name,expire_time,retrans)`, and `keepalive` is the "tcp keep alive timer" ([ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html)). The first probe is due in just under 2 minutes, `keepidle`; `0` probes have been sent. After it, a probe every 20 seconds, and 3 unanswered ones drop the connection.

With the stock `keepalive_timeout`, nginx closes an idle HTTP connection after 65 seconds, long before a 2-minute probe. TCP keepalive matters for connections that stay silent longer: a request waiting on a slow back end, a WebSocket or a stream ([[websockets-and-streaming]]), and through firewalls and NAT boxes that forget idle connections. The probes keep such a box's state alive, and the dead-peer check frees a slot that would otherwise wait for a timeout.

```console runnable
$ sudo rm /etc/nginx/conf.d/keepalive.conf /etc/nginx/conf.d/probes.conf; sudo nginx -s reload
```

```mistakes
- **Setting `keepalive_timeout` in a `conf.d` file at `http` level.** The stock `nginx.conf` sets it there already; set it in a server or a location.
- **Reading the `Keep-Alive` header as what nginx does.** It is the second parameter, sent to the client; the first parameter is the real timeout.
- **`keepalive_timeout 0` as a default.** Every request then pays for a new connection, and a new TLS handshake on HTTPS.
- **Huge `keepalive_requests` and `keepalive_time`.** A connection's memory is freed only when it closes, and long-lived connections never move to new workers or new machines.
- **Expecting an idle close in the error log.** nginx writes nothing when its own timeout closes an idle connection; only a client's close is logged, at `info`.
- **Large `keepalive_min_timeout` values.** Old workers live that long after each reload, and a worker short of connections cannot reuse these.
- **Confusing `so_keepalive` with HTTP keep-alive.** It sets kernel probes on silent TCP connections; it keeps no connection open for more requests.
```

## Practice

```quiz
id: ka-header
question: "A server has `keepalive_timeout 30s 10s;`. What does it do?"
options:
  - "Keeps idle connections 10 seconds and tells clients 30"
  - text: "Keeps idle connections 30 seconds and sends `Keep-Alive: timeout=10`"
    correct: true
  - "Keeps connections 30 seconds in all and 10 seconds between requests"
  - "It is invalid: the two values must be equal"
explain: "The first parameter is nginx's own timeout; the second only fills the Keep-Alive header, and the docs say the two may differ."
```

```quiz
id: ka-requests
question: "With `keepalive_requests 3;`, what happens to the third request on a connection?"
options:
  - "It is refused with 400"
  - "It is served and the connection stays open for a fourth"
  - text: "It is served with `Connection: close`, and nginx closes the connection after it"
    correct: true
  - "nginx closes the connection before reading it"
explain: "The check runs when the request's location is chosen: the connection has carried 3 requests, so keep-alive is off for this response."
```

```quiz
id: ka-time
question: "A client sends a request every second for an hour, on one connection, to a server with the defaults. What ends the connection?"
options:
  - "keepalive_timeout, after 75 seconds"
  - text: "keepalive_requests, after its 1000th request, since 1000 seconds come before keepalive_time's hour"
    correct: true
  - "Nothing: the connection lasts as long as the client keeps it busy"
  - "client_header_timeout, after 60 seconds"
explain: "A pause of a second never reaches the idle timeout. 1000 requests at one a second take about 17 minutes, before keepalive_time's 1h would end it."
```

```quiz
id: ka-idle-log
question: "nginx closes an idle keep-alive connection because its timeout ran out. What does the error log at level info say?"
options:
  - "client timed out (110: Connection timed out) while waiting for request"
  - "client closed keepalive connection"
  - text: "Nothing"
    correct: true
  - "keepalive connection closed by timeout"
explain: "An idle close on nginx's own timer is normal and not logged; 'closed keepalive connection' is written when the client closes."
```

```quiz
id: ka-min
question: "What does `keepalive_min_timeout 2s;` change?"
options:
  - "Idle connections are never closed before 2 seconds, even by keepalive_timeout 1s"
  - text: "For 2 seconds after a response, a reload's graceful shutdown or connection reuse will not close the connection"
    correct: true
  - "Clients must wait 2 seconds between requests"
  - "nginx sends Keep-Alive: timeout=2"
explain: "Until the minimum has passed the connection is not marked idle, so neither a shutting-down worker nor a worker short of connections closes it."
```

```quiz
id: ka-so
question: "`listen 443 ssl so_keepalive=10m:1m:5;`: what does the kernel do with a connection that has been silent for 10 minutes?"
options:
  - "nginx closes it, as with keepalive_timeout 10m"
  - text: "It starts sending TCP keepalive probes, one a minute, and drops the connection after 5 unanswered ones"
    correct: true
  - "It sends an HTTP request to the client"
  - "Nothing, unless the client also sets so_keepalive"
explain: "keepidle 10m, keepintvl 1m, keepcnt 5. It is TCP's dead-peer check, not HTTP keep-alive."
```

```task
id: ka-shop
title: Count requests on a connection
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` on port 80 whose `/` answers, as `text/plain`, with the number of the request on its connection and a newline. Keep idle connections 20 seconds and tell clients so with a `Keep-Alive: timeout=20` header, and close each connection with its fourth request. Reload.

  One `curl` command with several URLs of the same host reuses one connection, so five URLs should print `1 2 3 4 1`.
hints:
  - "`$connection_requests` is the request's number on its connection."
  - "`keepalive_timeout` takes the timeout and the value for the header: `keepalive_timeout 20s 20s;`"
  - "`keepalive_requests 4;` makes the fourth response say `Connection: close`."
checks:
  - name: Five URLs on one curl count 1 2 3 4 1
    run: curl -sS -m 10 http://shop.example.test/ http://shop.example.test/ http://shop.example.test/ http://shop.example.test/ http://shop.example.test/ 2>&1 | tr '\n' ' '
    expect: 1 2 3 4 1
    within: 30
  - name: The response carries Keep-Alive timeout=20
    run: curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^keep-alive'
    expect: "Keep-Alive: timeout=20"
  - name: The fourth response says Connection close
    run: curl -sS -m 10 -D - http://shop.example.test/ http://shop.example.test/ http://shop.example.test/ http://shop.example.test/ 2>&1 | tr -d '\r' | grep -i '^connection:' | tr '\n' ' '
    expect: "Connection: keep-alive Connection: keep-alive Connection: keep-alive Connection: close"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      default_type text/plain;
      keepalive_timeout 20s 20s;
      keepalive_requests 4;
      location / { return 200 "$connection_requests\n"; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ka-probes
title: Probe silent connections
goal: |
  Write `/etc/nginx/conf.d/probes.conf` with a server on port 8096 that answers every request with `probes` and a newline, and whose connections send TCP keepalive probes after 3 minutes of silence, one every 30 seconds, and are dropped after 5 unanswered probes. Reload.
hints:
  - "TCP keepalive is a parameter of `listen`: `so_keepalive=keepidle:keepintvl:keepcnt`."
  - "Times take units: `3m`, `30s`."
checks:
  - name: nginx answers on 8096
    run: curl -sS -m 10 http://127.0.0.1:8096/ 2>&1
    expect: probes
    within: 30
  - name: A new connection has a keepalive timer of about 3 minutes
    run: |
      python3 -c '
      import re, socket, subprocess
      s = socket.create_connection(("127.0.0.1", 8096), timeout=5)
      out = subprocess.run(["ss", "-tnoH", "state", "established", "( sport = :8096 )"], capture_output=True, text=True).stdout
      m = re.search(r"timer:\(keepalive,[^,]*", out)
      print(m.group(0) if m else "no keepalive timer: " + out.strip())
      ' 2>&1
    match: 'timer:\(keepalive,(2min5[0-9]sec|3min)'
  - name: The listen line sets the interval and the count
    run: sudo nginx -T 2>/dev/null | grep -o -E 'so_keepalive=[^; ]+' | head -n 1
    match: 'so_keepalive=(3m|180s?):30s?:5'
solution: |
  sudo tee /etc/nginx/conf.d/probes.conf > /dev/null <<'EOF'
  server {
      listen 8096 so_keepalive=3m:30s:5;
      default_type text/plain;
      return 200 "probes\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
