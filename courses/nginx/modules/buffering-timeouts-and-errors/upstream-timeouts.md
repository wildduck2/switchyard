---
id: upstream-timeouts
title: "Connect, send and read timeouts"
summary: "Three timers guard the talk with a back end: one for opening the connection, one for each gap while nginx sends the request, one for each gap while it reads the answer. When one runs out, nginx answers 504 Gateway Time-out, unless the answer had already started, and then the client gets a cut 200. Produce each timeout against a port that never answers, a back end that never reads and one that is slow, read the phase in the error log and the times in the upstream variables, keep a back end working after the client leaves, and set the socket options of back end connections."
minutes: 40
objectives:
  - "Say what `proxy_connect_timeout`, `proxy_send_timeout` and `proxy_read_timeout` each measure, and which ones count gaps"
  - "Produce a 504 from each, and read the phase from the error log's `while ...` words"
  - "Read `$upstream_connect_time`, `$upstream_header_time` and `$upstream_response_time` for each case, and what a `-` means"
  - "See a stream survive gaps shorter than the read timeout, and a 200 cut short when a gap is longer"
  - "Keep a request with the back end going after the client leaves with `proxy_ignore_client_abort`, and read the 499 without it"
  - "Set `proxy_socket_keepalive`, `proxy_socket_rcvbuf` and `proxy_socket_sndbuf` (1.31.3) and see them in `ss`, and know that Linux ignores `proxy_send_lowat`"
sources:
  - title: "nginx: proxy_connect_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_connect_timeout
  - title: "nginx: proxy_send_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_send_timeout
  - title: "nginx: proxy_read_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_read_timeout
  - title: "nginx: proxy_ignore_client_abort"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_client_abort
  - title: "nginx: proxy_socket_keepalive"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_socket_keepalive
  - title: "nginx: proxy_socket_rcvbuf"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_socket_rcvbuf
  - title: "nginx: proxy_socket_sndbuf"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_socket_sndbuf
  - title: "nginx: proxy_send_lowat"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_send_lowat
  - title: "nginx: upstream variables ($upstream_connect_time, $upstream_header_time)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_connect_time
  - title: "nginx source: src/http/ngx_http_upstream.c (the timers, upstream timed out, finalizing after the header)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/os/unix/ngx_linux_config.h (SO_SNDLOWAT on Linux)"
    url: https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_linux_config.h
  - title: "nginx: CHANGES (the socket buffer directives, 1.31.3)"
    url: https://nginx.org/en/CHANGES
  - title: "socket(7): SO_RCVBUF, SO_SNDBUF, SO_KEEPALIVE"
    url: https://man7.org/linux/man-pages/man7/socket.7.html
  - title: "tcp(7): tcp_keepalive_time"
    url: https://man7.org/linux/man-pages/man7/tcp.7.html
  - title: "ss(8): timers and socket memory"
    url: https://man7.org/linux/man-pages/man8/ss.8.html
---

## Three timers

A proxied request has four steps on the back end's connection: open it, send the request (and its body), wait for the response header, read the body. Three directives time them:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_connect_timeout time;` | `proxy_connect_timeout 60s;` | `http`, `server`, `location` |
| `proxy_send_timeout time;` | `proxy_send_timeout 60s;` | `http`, `server`, `location` |
| `proxy_read_timeout time;` | `proxy_read_timeout 60s;` | `http`, `server`, `location` |

The docs, word for word, since the words matter:

- [`proxy_connect_timeout`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_connect_timeout): "Defines a timeout for establishing a connection with a proxied server. It should be noted that this timeout cannot usually exceed 75 seconds." One stretch, from the first SYN to the handshake's end.
- [`proxy_send_timeout`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_send_timeout): "Sets a timeout for transmitting a request to the proxied server. The timeout is set only between two successive write operations, not for the transmission of the whole request. If the proxied server does not receive anything within this time, the connection is closed." A gap.
- [`proxy_read_timeout`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_read_timeout): "Defines a timeout for reading a response from the proxied server. The timeout is set only between two successive read operations, not for the transmission of the whole response. If the proxied server does not transmit anything within this time, the connection is closed." A gap again, and the first gap is the back end's thinking time before its header.

The client's side has its own three timers, `client_header_timeout`, `client_body_timeout` and `send_timeout` ([[connections-and-limits]]). These are the back end's.

## The lab

One back end, and a server with a short read timeout. The other locations wait for two helpers this lesson starts on ports 9400 and 9401:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/timeouts.conf > /dev/null <<'EOF'
log_format gw '$status rt=$request_time us=$upstream_status uct=$upstream_connect_time uht=$upstream_header_time urt=$upstream_response_time "$request"';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/gw.log gw;
    error_log /var/log/nginx/error.log info;
    client_max_body_size 64m;

    location / {
        proxy_read_timeout 2s;
        proxy_pass http://127.0.0.1:8081;
    }

    location /hole/ {
        proxy_connect_timeout 2s;
        proxy_pass http://127.0.0.1:9400/;
    }

    location /deaf/ {
        proxy_send_timeout 2s;
        proxy_pass http://127.0.0.1:9401/;
    }

    location /patient/ {
        proxy_ignore_client_abort on;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`log_format gw`**: the status, the client's time, and four [upstream variables](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_connect_time): **`$upstream_status`**, the status the back end sent; **`$upstream_connect_time`**, "time spent on establishing a connection with the upstream server"; **`$upstream_header_time`**, "time spent on receiving the response header"; **`$upstream_response_time`**, the whole exchange. All three times count from the start of the connection, in seconds with millisecond resolution, and a time that never came to be prints `-`.
- **`error_log ... info`** for this server, so the line nginx writes when a client leaves early is kept; timeouts are written at `error` anyway.
- **`client_max_body_size 64m`** for the upload to `/deaf/`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/bytes/5; echo; tail -n 1 /var/log/nginx/gw.log
abcde
200 rt=0.002 us=200 uct=0.000 uht=0.001 urt=0.001 "GET /bytes/5 HTTP/1.1"
```
<!-- capture: the first line in the new format; the times vary but are milliseconds -->

On loopback, the connection takes under a millisecond, `uct=0.000`, and the header comes a millisecond later.

## The read timeout: a slow back end

labapp's `/slow?s=N` waits N seconds before it answers. One second, then five, against a two-second read timeout:

```console runnable
$ for s in 1 5; do curl -sS -m 10 -o /dev/null -w "slow?s=$s: %{http_code} after %{time_total} s\n" "http://example.test/slow?s=$s"; done; tail -n 2 /var/log/nginx/gw.log; grep 'timed out' /var/log/nginx/error.log | tail -n 1
slow?s=1: 200 after 1.004512 s
slow?s=5: 504 after 2.002811 s
200 rt=1.004 us=200 uct=0.000 uht=1.003 urt=1.003 "GET /slow?s=1 HTTP/1.1"
504 rt=2.002 us=504 uct=0.000 uht=- urt=2.002 "GET /slow?s=5 HTTP/1.1"
2026/11/16 12:50:07 [error] 2501#2501: *8 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /slow?s=5 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=5", host: "example.test"
```
<!-- capture: 200 after about 1 s; 504 after about 2 s; uht a number for the first and - for the second; the error line "while reading response header from upstream" -->

- **`uht=1.003`**: the header came after a second, inside the two-second gap.
- **`504` after two seconds**, **`uht=-`**: no header ever came. nginx closed the connection to app1 and answered `504 Gateway Time-out` with its own page. app1 was still sleeping; it found the connection gone when it tried to answer.
- **`us=504`**: `$upstream_status` holds the status nginx recorded for the attempt, here its own 504, although app1 sent nothing.
- **`upstream timed out (110: Connection timed out)`**: 110 is Linux's `ETIMEDOUT`, the error code nginx gives a timeout of its own. **`while reading response header from upstream`** is the phase: the read timer, waiting for the header.

The read timeout is the one that bites in production. Its default, 60 seconds, is a promise to wait a minute for an application to start answering. A report that takes three minutes to build gets a 504 at 60 seconds while the application goes on building it for nobody. Give such locations their own timeout, or better, make the application answer at once and do the work in the background.

## Gaps, not totals

The read timeout counts each gap. A stream with a line every 1.5 seconds runs for 4.5 seconds through the same two-second timeout; one with a line every 3 seconds does not:

```console runnable
$ curl -sS -m 10 -o /dev/null -w "every 1.5 s: %{http_code}, %{size_download} bytes after %{time_total} s\n" 'http://example.test/stream?n=4&every=1.5'; curl -sS -m 10 'http://example.test/stream?n=3&every=3'; echo "curl exit $?"; tail -n 2 /var/log/nginx/gw.log; grep 'timed out' /var/log/nginx/error.log | tail -n 1
every 1.5 s: 200, 56 bytes after 4.504 s
app1 line 1/3
curl: (18) transfer closed with outstanding read data remaining
curl exit 18
200 rt=4.504 us=200 uct=0.000 uht=0.001 urt=4.503 "GET /stream?n=4&every=1.5 HTTP/1.1"
200 rt=2.003 us=200 uct=0.000 uht=0.001 urt=2.002 "GET /stream?n=3&every=3 HTTP/1.1"
2026/11/16 12:50:30 [error] 2501#2501: *10 upstream timed out (110: Connection timed out) while reading upstream, client: 127.0.0.1, server: example.test, request: "GET /stream?n=3&every=3 HTTP/1.1", upstream: "http://127.0.0.1:8081/stream?n=3&every=3", host: "example.test"
```
<!-- capture: the 1.5 s stream completes with 56 bytes; the 3 s stream gives its first line, then curl's exit 18; both logged as 200; the error line says "while reading upstream" -->

- **Every 1.5 seconds**: four lines of 14 bytes, 56, all of them, in 4.5 seconds. No gap reached two seconds.
- **Every 3 seconds**: the header and the first line came at once, then two seconds of silence, and nginx gave up **`while reading upstream`**, the phase after the header, reading the body.
- **The client got a 200 and one line**, then the connection closed without the end of the chunked body: **curl's exit 18**, "Partial file. Only a part of the file was transferred". The status had gone out before the timeout, so a 504 was no longer possible. In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c), an error after the header turns into a flush of what nginx holds and a closed connection, with no final chunk, so the client at least knows the body is incomplete.
- **The access log says `200`** for both. A cut response is found by its error log line, its short `rt`, or its size, not by its status.

So for a stream, `proxy_read_timeout` must be longer than the longest silence: an event stream that sends a heartbeat every 30 seconds needs more than 30. [[websockets-and-streaming]] sets it for long-lived connections.

## The connect timeout: a port that never answers

A refused connection is instant; the next lesson shows its 502. A connect timeout needs a port where nobody says no: a firewall that drops packets, a host that is gone. The lab makes one with a small program, `stub.py`. In `hole` mode it listens with room for exactly one waiting connection and fills it with a connection of its own, so the kernel drops every later SYN without an answer. In `deaf` mode it accepts connections and never reads from them:

```sh runnable
cat > ~/lab/stub.py <<'EOF'
import socket, sys, time

mode, port, life = sys.argv[1], int(sys.argv[2]), float(sys.argv[3])
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port))
end = time.monotonic() + life
if mode == "hole":
    s.listen(0)
    filler = socket.create_connection(("127.0.0.1", port))
    print(f"hole on 127.0.0.1:{port} for {life:g} s: connections are never answered", flush=True)
    time.sleep(life)
else:
    s.listen(16)
    s.settimeout(0.5)
    held = []
    print(f"deaf on 127.0.0.1:{port} for {life:g} s: connections are accepted and never read", flush=True)
    while time.monotonic() < end:
        try:
            c, _ = s.accept()
            held.append(c)
        except TimeoutError:
            pass
EOF
```

- **`s.listen(0)`** gives the socket an accept queue of one, and **`create_connection`** to itself fills it. Linux drops a SYN that arrives while the queue is full, so a client's SYNs go unanswered and it retries them until it gives up.
- **`held.append(c)`** keeps each accepted connection open; nothing ever calls `recv`.
- Each runs for the seconds given, then exits.

```console runnable
$ (python3 ~/lab/stub.py hole 9400 300 > ~/lab/hole.log 2>&1 &); i=0; until [ -s ~/lab/hole.log ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cat ~/lab/hole.log; ss -Hltn '( sport = :9400 )'
hole on 127.0.0.1:9400 for 300 s: connections are never answered
LISTEN 1      0          127.0.0.1:9400      0.0.0.0:*
```
<!-- capture: the stub's line; ss shows the listener with Recv-Q 1 and Send-Q 0 -->

- **`( ... &)`** starts the program in the background from a subshell, so the shell prints no job messages, and its output goes to `hole.log`; the loop waits for its first line.
- **`ss -Hltn`**: for a listening socket, **Recv-Q** is the number of connections waiting to be accepted, 1, and **Send-Q** is the backlog `listen()` was given, 0. Linux lets one connection more wait than the backlog says, so one waiting connection fills it.

```console runnable
$ curl -sS -m 10 -o /dev/null -w "hole: %{http_code} after %{time_total} s\n" http://example.test/hole/; tail -n 1 /var/log/nginx/gw.log; grep 'timed out' /var/log/nginx/error.log | tail -n 1
hole: 504 after 2.003107 s
504 rt=2.003 us=504 uct=- uht=- urt=2.002 "GET /hole/ HTTP/1.1"
2026/11/16 12:51:12 [error] 2501#2501: *12 upstream timed out (110: Connection timed out) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET /hole/ HTTP/1.1", upstream: "http://127.0.0.1:9400/", host: "example.test"
```
<!-- capture: 504 after about 2 s; uct and uht are both -; "while connecting to upstream" -->

- **`uct=-`**: the connection was never made, so there is no connect time; **`while connecting to upstream`** says the same.
- **2 seconds**: `proxy_connect_timeout`. The kernel was still resending the SYN, and nginx stopped waiting.

"Cannot usually exceed 75 seconds": the kernel gives up on a connection attempt by itself after its SYN retries, so a longer value waits for nothing. Linux's default, `net.ipv4.tcp_syn_retries` 6, gives up after about two minutes. To a healthy back end in the same data center a connection takes well under a millisecond, so a few seconds is generous, and a short connect timeout matters most with retries, where each failed attempt adds its full timeout (the last lesson).

## The send timeout: a back end that stops reading

A back end that accepts the connection but reads nothing, and a 32 MB upload:

```console runnable
$ (python3 ~/lab/stub.py deaf 9401 300 > ~/lab/deaf.log 2>&1 &); i=0; until [ -s ~/lab/deaf.log ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cat ~/lab/deaf.log; truncate -s 32M ~/lab/32m.bin; curl -sS -m 20 -o /dev/null -w "deaf: %{http_code} after %{time_total} s\n" --data-binary @$HOME/lab/32m.bin http://example.test/deaf/upload; tail -n 1 /var/log/nginx/gw.log; grep 'timed out' /var/log/nginx/error.log | tail -n 1
deaf on 127.0.0.1:9401 for 300 s: connections are accepted and never read
deaf: 504 after 2.214052 s
504 rt=2.214 us=504 uct=0.000 uht=- urt=2.002 "POST /deaf/upload HTTP/1.1"
2026/11/16 12:51:40 [error] 2501#2501: *14 upstream timed out (110: Connection timed out) while sending request to upstream, client: 127.0.0.1, server: example.test, request: "POST /deaf/upload HTTP/1.1", upstream: "http://127.0.0.1:9401/upload", host: "example.test"
```
<!-- capture: 504 after a little over 2 s; uct a number, uht -; "while sending request to upstream" -->

- **`truncate -s 32M`** makes a 32 MB file of zeros without writing it.
- **`rt=2.214`**: nginx first read the whole upload, buffered as usual (the last lesson), in about two tenths of a second.
- **`uct=0.000`**: the connection was made; the stub accepts. Then nginx wrote until the kernel's buffers to the stub were full, a few megabytes, and the next write could not proceed. Two seconds without progress: **`while sending request to upstream`**, 504.

A send timeout in production means a back end that stopped reading: overloaded, stuck, or throttling uploads. It is the rarest of the three.

## Reading the three

| The error log says | Timer | Upstream times | The client gets |
| --- | --- | --- | --- |
| `upstream timed out ... while connecting to upstream` | `proxy_connect_timeout` | `uct=-`, `uht=-` | 504 |
| `upstream timed out ... while sending request to upstream` | `proxy_send_timeout` | `uct` a number, `uht=-` | 504 |
| `upstream timed out ... while reading response header from upstream` | `proxy_read_timeout`, before the header | `uct` a number, `uht=-` | 504 |
| `upstream timed out ... while reading upstream` | `proxy_read_timeout`, in the body | all numbers | the status already sent, a cut body |

The `while ...` words are nginx's record of what it was doing when the error happened; they are the fastest way from a 504 to the timer behind it. The next lesson does the same for every 502.

## When the client leaves first

[[connections-and-limits]] produced a 499: the client gave up before nginx had an answer, nginx noticed, and closed its connection to the back end too. [`proxy_ignore_client_abort`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_client_abort) "determines whether the connection with a proxied server should be closed when a client closes the connection without waiting for a response":

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_ignore_client_abort on \| off;` | `proxy_ignore_client_abort off;` | `http`, `server`, `location` |

A client that waits one second for a three-second answer, without and with it:

```console runnable
$ curl -sS -m 1 -o /dev/null 'http://example.test/slow?s=3'; curl -sS -m 1 -o /dev/null 'http://example.test/patient/slow?s=3'; i=0; until grep -q 'GET /patient/' /var/log/nginx/gw.log || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 2 /var/log/nginx/gw.log; grep 'prematurely' /var/log/nginx/error.log | tail -n 1
curl: (28) Operation timed out after 1001 milliseconds with 0 bytes received
curl: (28) Operation timed out after 1002 milliseconds with 0 bytes received
499 rt=1.001 us=- uct=0.000 uht=- urt=1.001 "GET /slow?s=3 HTTP/1.1"
200 rt=3.004 us=200 uct=0.000 uht=3.003 urt=3.003 "GET /patient/slow?s=3 HTTP/1.1"
2026/11/16 12:52:01 [info] 2501#2501: *16 epoll_wait() reported that client prematurely closed connection, so upstream connection is closed too while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /slow?s=3 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=3", host: "example.test"
```
<!-- capture: 499 at about 1 s for /slow; 200 at about 3 s for /patient/; one "prematurely closed" info line, for /slow only -->

- **`-m 1`**: curl gives up after a second, exit 28, and closes its connection.
- **`499`, `us=-`**: nginx saw the client leave, logged its own 499, and closed the connection to app1 at once, before any status came, so `$upstream_status` is empty. The `info` line says so: "so upstream connection is closed too".
- **`200` at three seconds** for `/patient/`: nginx kept waiting for app1, got its answer, and wrote it into a connection the client had closed. The log records the request as app1 finished it. The loop waited for that line.

Turn it on for requests whose work must finish once started: a payment, a job that must be queued, an upload being stored. Without it, the back end's connection is closed under it, and an application that notices (many frameworks cancel the request when their socket closes) stops halfway. With it, a client that gives up does not stop the work, which also means it costs the back end its full time for nobody. A response being stored in `proxy_cache` is read to the end anyway, whatever this directive says ([[proxy-caching]]).

## Socket options for back end connections

Three directives set options on the sockets nginx opens to back ends, and a fourth does nothing on Linux:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_socket_keepalive on \| off;` | `proxy_socket_keepalive off;` | `http`, `server`, `location` |
| `proxy_socket_rcvbuf size;` | none | `http`, `server`, `location` |
| `proxy_socket_sndbuf size;` | none | `http`, `server`, `location` |
| `proxy_send_lowat size;` | `proxy_send_lowat 0;` | `http`, `server`, `location` |

- [`proxy_socket_keepalive`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_socket_keepalive) (1.15.6) "configures the "TCP keepalive" behavior for outgoing connections to a proxied server. By default, the operating system's settings are in effect for the socket. If the directive is set to the value "on", the `SO_KEEPALIVE` socket option is turned on for the socket." TCP keepalive is not HTTP keep-alive: it makes the kernel probe a connection that has been idle, to find a peer that is gone, or to keep a firewall in between from forgetting the connection.
- [`proxy_socket_rcvbuf`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_socket_rcvbuf) and [`proxy_socket_sndbuf`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_socket_sndbuf), since 1.31.3, set `SO_RCVBUF` and `SO_SNDBUF`: "The special value 0 cancels the effect of the ... directive inherited from the previous configuration level, which allows keeping the operating system's settings in effect for the socket."
- [`proxy_send_lowat`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_send_lowat) would "minimize the number of send operations on outgoing connections" with kqueue's `NOTE_LOWAT` or `SO_SNDLOWAT`. "This directive is ignored on Linux, Solaris, and Windows."

A second server, for `www.example.test`, with all four:

```sh runnable
sudo tee /etc/nginx/conf.d/sock.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_socket_keepalive on;
        proxy_socket_rcvbuf 64k;
        proxy_socket_sndbuf 64k;
        proxy_send_lowat 4k;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: [warn] "proxy_send_lowat" is not supported, ignored in /etc/nginx/conf.d/sock.conf:9
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warn line naming sock.conf line 9, then the test passes -->

**`"proxy_send_lowat" is not supported, ignored`**: nginx's Linux build knows that `setsockopt(SO_SNDLOWAT)` "returns ENOPROTOOPT" there ([ngx_linux_config.h](https://github.com/nginx/nginx/blob/master/src/os/unix/ngx_linux_config.h)), and drops the directive with a warning at the line that set it. It matters only on FreeBSD and macOS.

Now look at a back end connection while a request is on it:

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null 'http://www.example.test/slow?s=3' & i=0; until ss -Htn state established '( dport = :8081 )' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; ss -Htnmo state established '( dport = :8081 )'; wait
[1] 2614
0      0          127.0.0.1:47310      127.0.0.1:8081 timer:(keepalive,119min,0)
	 skmem:(r0,rb131072,t0,tb131072,f0,w0,o0,bl0,d0)
[1]+  Done                    curl -sS -m 10 -o /dev/null 'http://www.example.test/slow?s=3'
```
<!-- capture: one connection to 8081 with a keepalive timer of about 120 min, and rb131072 and tb131072 -->

- **`ss -Htnmo state established '( dport = :8081 )'`**: established TCP connections to port 8081, nginx's end of them, with **`-m`** for memory and **`-o`** for timers ([ss(8)](https://man7.org/linux/man-pages/man8/ss.8.html)).
- **`timer:(keepalive,119min,0)`**: `SO_KEEPALIVE` is on, and the first probe is due in about two hours: `net.ipv4.tcp_keepalive_time` is 7200 seconds by default ([tcp(7)](https://man7.org/linux/man-pages/man7/tcp.7.html)). Without the directive, the line has no timer. Lower the sysctl if a firewall between nginx and the back end forgets idle connections sooner.
- **`rb131072`** and **`tb131072`**, the receive and send buffers: twice 64 KB, since "the kernel doubles this value (to allow space for bookkeeping overhead) when it is set using setsockopt(2)" ([socket(7)](https://man7.org/linux/man-pages/man7/socket.7.html)). A buffer set this way also stays that size, where the kernel otherwise grows it as the connection needs.

Fixed socket buffers are for special cases: a back end across a long, fast link that needs larger buffers than the kernel's limits allow it to grow to, or many idle connections whose memory should stay small. On loopback and in one data center, leave them unset.

```console runnable
$ sudo rm /etc/nginx/conf.d/timeouts.conf /etc/nginx/conf.d/sock.conf; sudo nginx -s reload; pkill -f '[s]tub.py'; echo stopped
stopped
```

```mistakes
- **A 60-second `proxy_read_timeout` for everything.** Slow reports get a 504 at 60 seconds while the work goes on; give them their own location, or make the work asynchronous.
- **A read timeout shorter than a stream's longest silence.** The stream is cut with a 200 in the log; set it above the heartbeat interval.
- **Reading the access log alone for timeouts.** A cut stream is logged as 200; the error log's `while reading upstream` finds it.
- **Long connect timeouts.** A healthy back end connects in microseconds; a long timeout only lengthens each failed try.
- **`proxy_ignore_client_abort on` everywhere.** Every abandoned request then costs the back end its full time.
- **Expecting `proxy_send_lowat` to do something on Linux.** nginx warns and ignores it.
- **Taking `proxy_socket_keepalive` for HTTP keep-alive.** It turns on TCP probes of idle connections; connection reuse is the upstream `keepalive` ([[upstreams-and-load-balancing]]).
```

## Practice

```quiz
id: ut-gap
question: "`proxy_read_timeout 10s;`. A back end sends its header at once, then one line every 8 seconds for two minutes. What happens?"
options:
  - "504 after 10 seconds"
  - text: "The response completes: no gap reaches 10 seconds"
    correct: true
  - "The response is cut after 10 seconds"
  - "504 after two minutes"
explain: "The read timeout is set between two successive reads."
```

```quiz
id: ut-phase
question: "The error log says `upstream timed out (110: Connection timed out) while connecting to upstream`. Which timer ran out?"
options:
  - text: "proxy_connect_timeout"
    correct: true
  - "proxy_send_timeout"
  - "proxy_read_timeout"
  - "send_timeout"
explain: "The words after while name the phase: connecting, sending request, reading response header, reading upstream."
```

```quiz
id: ut-cut
question: "A back end sends a 200 header and part of a body, then goes silent past `proxy_read_timeout`. What does the client receive?"
options:
  - "A 504 Gateway Time-out page"
  - text: "The 200 and part of the body, then a closed connection with the body incomplete"
    correct: true
  - "The complete body, late"
  - "A 502"
explain: "Once the status has gone out it cannot be changed; the access log shows 200."
```

```quiz
id: ut-dash
question: "A 504 line in the access log has `uct=-` and `uht=-`. Which phase failed?"
options:
  - text: "The connection was never established"
    correct: true
  - "The request could not be sent"
  - "The back end sent no header"
  - "The client left"
explain: "With uct a number and uht -, the connection was made and the header never came."
```

```quiz
id: ut-abort
question: "What does `proxy_ignore_client_abort on;` change when a client closes its connection before the answer?"
options:
  - "nginx sends the answer to the client again later"
  - text: "nginx keeps the request with the back end going until the back end answers"
    correct: true
  - "nginx logs 200 instead of 499 but closes the back end connection"
  - "nginx retries the request on another server"
explain: "Without it, nginx closes the back end connection at once and logs 499."
```

```quiz
id: ut-rcvbuf
question: "`proxy_socket_rcvbuf 32k;`. What receive buffer does `ss -m` show for nginx's connection to the back end?"
options:
  - "rb32768"
  - text: "rb65536"
    correct: true
  - "The kernel's default"
  - "Nothing: the directive is ignored on Linux"
explain: "The kernel doubles a buffer size set with setsockopt; proxy_send_lowat is the one Linux ignores."
```

```task
id: ut-api
title: Give up on a slow API, but not on its stream
goal: |
  Write `/etc/nginx/conf.d/api.conf` with a server for `api.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`), answers 504 when app1 has not started answering within 2 seconds, and still lets a stream through whose lines come every 1.5 seconds. Reload.
hints:
  - "`proxy_read_timeout 2s;`: it counts each gap, so a line every 1.5 seconds keeps the stream alive."
setup: |
  nlab backends 1
checks:
  - name: A 1-second answer gets through
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://api.example.test/slow?s=1' 2>&1
    expect: "200"
    within: 30
  - name: A 6-second answer gets 504 within 4 seconds
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code} %{time_total}' 'http://api.example.test/slow?s=6' 2>&1 | awk '{ print (($1 == 504 && $2 < 4) ? "504 in time" : "got " $0) }'
    expect: 504 in time
  - name: A stream with a line every 1.5 seconds arrives whole
    run: curl -sS -m 15 'http://api.example.test/stream?n=4&every=1.5' 2>&1 | tail -n 1
    expect: app1 line 4/4
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_read_timeout 2s;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ut-finish
title: Let orders finish
goal: |
  Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) with an access log at `/var/log/nginx/shop.log` in the stock `main` format. Requests under `/checkout/` go to app1 with `/checkout/` removed, and must reach the end with app1 even when the client gives up waiting. Reload.
hints:
  - "`location /checkout/ { proxy_ignore_client_abort on; proxy_pass http://127.0.0.1:8081/; }`"
  - "`access_log /var/log/nginx/shop.log main;` in the server."
setup: |
  nlab backends 1
checks:
  - name: The shop answers
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/checkout/bytes/5 2>&1
    expect: "200"
    within: 30
  - name: A checkout abandoned after 1 second is finished with app1 and logged as 200
    run: |
      curl -sS -m 1 -o /dev/null 'http://shop.example.test/checkout/slow?s=2' 2>/dev/null; i=0; until grep -q '"GET /checkout/slow?s=2 HTTP/1.1"' /var/log/nginx/shop.log 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep '"GET /checkout/slow?s=2 HTTP/1.1"' /var/log/nginx/shop.log 2>&1 | tail -n 1 | awk '{ print $9 }'
    expect: "200"
  - name: Outside /checkout/ an abandoned request is still a 499
    run: |
      curl -sS -m 1 -o /dev/null 'http://shop.example.test/slow?s=2' 2>/dev/null; i=0; until grep -q '"GET /slow?s=2 HTTP/1.1"' /var/log/nginx/shop.log 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; grep '"GET /slow?s=2 HTTP/1.1"' /var/log/nginx/shop.log 2>&1 | tail -n 1 | awk '{ print $9 }'
    expect: "499"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      access_log /var/log/nginx/shop.log main;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }

      location /checkout/ {
          proxy_ignore_client_abort on;
          proxy_pass http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
