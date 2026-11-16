---
id: reading-502-and-504
title: "502 and 504, cause by cause"
summary: "502 Bad Gateway means nginx got no usable answer from the back end; 504 Gateway Time-out means it gave up waiting. Each has half a dozen causes, and the client sees the same page for all of them. The error log does not: it names the cause and the phase in one line. Produce each cause in turn, a closed port, a stopped back end, one that dies mid-request, a missing socket, TLS spoken to a plain port, a header too big, a group with no live servers and a timeout, read each line, tell nginx's own 502 from one the application sent, and end with a routine that goes from an access log line to the cause."
minutes: 35
objectives:
  - "Produce a 502 from a closed port and a stopped back end, and read `connect() failed (111: Connection refused)`"
  - "Produce a 502 from a back end that dies mid-request, and read `upstream prematurely closed connection`"
  - "Read the `crit` line of a missing Unix socket, and know its `Permission denied` twin"
  - "Produce the 502 of TLS spoken to a plain HTTP port, and read `wrong version number`"
  - "See a group whose servers all failed answer `no live upstreams` at once"
  - "Tell a back end's own 502 or 504 from nginx's, and follow a routine from the access log to the cause"
sources:
  - title: "nginx: Module ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: upstream variables ($upstream_addr, $upstream_status)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_addr
  - title: "nginx: server parameters max_fails and fail_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx source: src/event/ngx_event_connect.c (connect errors and their levels)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_connect.c
  - title: "nginx source: src/http/ngx_http_upstream.c (prematurely closed, too big header, no live upstreams)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx source: src/http/ngx_http_upstream_round_robin.c (temporarily disabled)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.c
  - title: "nginx source: src/http/ngx_http_special_response.c (the built-in 502 and 504 pages)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c
  - title: "RFC 9110: 502 Bad Gateway and 504 Gateway Timeout"
    url: https://www.rfc-editor.org/rfc/rfc9110.html#name-502-bad-gateway
---

## Two codes, many causes

[RFC 9110](https://www.rfc-editor.org/rfc/rfc9110.html#name-502-bad-gateway) defines both from the point of view of a proxy like nginx:

- **502 Bad Gateway**: "the server, while acting as a gateway or proxy, received an invalid response from an inbound server it accessed while attempting to fulfill the request." nginx stretches "invalid" to "none at all": a refused connection is a 502 too.
- **504 Gateway Timeout**: "the server, while acting as a gateway or proxy, did not receive a timely response from an upstream server it needed to access in order to complete the request."

The client sees nginx's page and nothing else. The causes are in two places: the error log, one line per failure, and the upstream variables in the access log. This lesson makes each cause happen and reads both.

## The lab

One back end, app1. Port 8082 has nothing on it, nor has 8089, nor a socket in `~/lab`:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/diag.conf > /dev/null <<'EOF'
log_format diag '$status us="$upstream_status" ua="$upstream_addr" uct="$upstream_connect_time" uht="$upstream_header_time" "$request"';

upstream pair {
    zone pair 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/diag.log diag;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /closed/ {
        proxy_pass http://127.0.0.1:8089/;
    }

    location /socket/ {
        proxy_pass http://unix:/home/learner/lab/app.sock:/;
    }

    location /tls/ {
        proxy_connect_timeout 3s;
        proxy_pass https://127.0.0.1:8081/;
    }

    location /quick/ {
        proxy_read_timeout 1s;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /pair/ {
        proxy_pass http://pair/;
    }
}
EOF
```

- **`log_format diag`**: the status, then [`$upstream_status`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_addr) and **`$upstream_addr`**, "the IP address and port, or the path to the UNIX-domain socket of the upstream server", then the connect and header times. Several attempts give several values, separated by commas, so they are quoted.
- **`upstream pair`**: a server group of app1 and port 8082, where nothing listens, for the last case. [[upstreams-and-load-balancing]] covers groups; **`zone pair 64k`** keeps the group's state in memory all workers share, so what one worker learns about a failed server, all of them know.
- **`/socket/`**: a Unix socket path, between `unix:` and the last colon.
- **`/tls/`**: `https://` to app1, which speaks plain HTTP. The TLS handshake counts against `proxy_connect_timeout`, which keeps this case short.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/diag.log
200 us="200" ua="127.0.0.1:8081" uct="0.000" uht="0.001" "GET /bytes/5 HTTP/1.1"
```
<!-- capture: a 200 in the diag format -->

A healthy request: one attempt, to app1, connected and answered within a millisecond.

## A closed port

```console runnable
$ curl -sS -m 10 http://example.test/closed/; tail -n 1 /var/log/nginx/diag.log; tail -n 1 /var/log/nginx/error.log
<html>
<head><title>502 Bad Gateway</title></head>
<body>
<center><h1>502 Bad Gateway</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
502 us="502" ua="127.0.0.1:8089" uct="-" uht="-" "GET /closed/ HTTP/1.1"
2026/11/16 13:00:05 [error] 2601#2601: *4 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET /closed/ HTTP/1.1", upstream: "http://127.0.0.1:8089/", host: "example.test"
```
<!-- capture: nginx's 502 page with its version; uct -; the connect() failed (111) line. On some kernels the line reads "connect() to 127.0.0.1:8089 failed (111: ...)" -->

- **The page** is nginx's built-in one ([ngx_http_special_response.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c)), with the version because `server_tokens` is on ([[headers-and-cors]]). Every 502 nginx makes looks like this; `error_page` replaces it (the next lesson).
- **`uct="-"`**: no connection.
- **`connect() failed (111: Connection refused)`**: the kernel at 127.0.0.1 answered the SYN with a reset, because nothing listens on 8089. 111 is `ECONNREFUSED`. It comes back at once, so the 502 is instant.

## A back end that is down

From nginx's side, a stopped back end is a closed port:

```console runnable
$ nlab kill app1; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/; tail -n 1 /var/log/nginx/error.log; nlab revive app1
app1 stopped
502
2026/11/16 13:00:22 [error] 2601#2601: *5 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8081/", host: "example.test"
app1 on http://127.0.0.1:8081
```
<!-- capture: the same refused line, for 8081 -->

- **`nlab kill app1`** stops app1 and waits until it is gone; **`nlab revive app1`** starts it again and waits until it answers.
- **The same line**, with app1's address. A refused connection says "nothing listens here": the application crashed, has not started yet, or listens on another port or address. A back end listening only on `::1` while nginx connects to `127.0.0.1` gives this line too.

## A back end that dies mid-request

A request in flight when app1 dies. The command starts a three-second request in the background, waits until app1 has counted it (labapp's `/count` goes up when a request arrives), then kills app1:

```console runnable
$ n=$(curl -sS -m 5 http://127.0.0.1:8081/count | jq .count); curl -sS -m 10 -o /dev/null -w 'client: %{http_code} after %{time_total} s\n' 'http://example.test/slow?s=3' & i=0; until [ "$(curl -sS -m 5 http://127.0.0.1:8081/count 2>/dev/null | jq .count 2>/dev/null)" -gt "$n" ] 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done; nlab kill app1; wait; tail -n 1 /var/log/nginx/diag.log; tail -n 1 /var/log/nginx/error.log; nlab revive app1
[1] 2655
client: 502 after 0.412734 s
app1 stopped
[1]+  Done                    curl -sS -m 10 -o /dev/null -w 'client: %{http_code} after %{time_total} s\n' 'http://example.test/slow?s=3'
502 us="502" ua="127.0.0.1:8081" uct="0.000" uht="-" "GET /slow?s=3 HTTP/1.1"
2026/11/16 13:00:41 [error] 2601#2601: *7 upstream prematurely closed connection while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /slow?s=3 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=3", host: "example.test"
app1 on http://127.0.0.1:8081
```
<!-- capture: a 502 well before 3 s; uct a number and uht -; the prematurely closed line; "client:" and "app1 stopped" may come in either order -->

- **`uct="0.000"`, `uht="-"`**: connected, request sent, no header.
- **`upstream prematurely closed connection while reading response header from upstream`**: the back end's end of the connection closed (the kernel closed it when the process died) while nginx waited for the header. In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c), a read of zero bytes there writes this line and counts as an `error`.
- If the dying process had unread data in its socket, the kernel sends a reset instead, and the line reads **`recv() failed (104: Connection reset by peer)`**. Same cause.

In production this is a worker killed for using too much memory, a crash on one request, an application restart that does not wait for requests in flight, or a back end's own timeout that closes the connection without an answer. If it happens to every request on one URL, suspect the request; at a steady rate across URLs, the process.

If the back end dies after the header, while sending the body, the line ends **`while reading upstream`**, and the client gets the 200 and a cut body, like the cut stream of the last lesson.

## A missing socket

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/socket/; tail -n 1 /var/log/nginx/diag.log; tail -n 1 /var/log/nginx/error.log
502
502 us="502" ua="unix:/home/learner/lab/app.sock" uct="-" uht="-" "GET /socket/ HTTP/1.1"
2026/11/16 13:01:10 [crit] 2601#2601: *9 connect() to unix:/home/learner/lab/app.sock failed (2: No such file or directory) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET /socket/ HTTP/1.1", upstream: "http://unix:/home/learner/lab/app.sock:/", host: "example.test"
```
<!-- capture: crit, not error; "connect() to unix:... failed (2: No such file or directory)" -->

- **`[crit]`**: in [ngx_event_connect.c](https://github.com/nginx/nginx/blob/master/src/event/ngx_event_connect.c), refused, reset and unreachable are logged at `error`, and every other `connect()` failure at `crit`. A missing file is not a network condition; nginx treats it as a configuration fault.
- **`connect() to unix:... failed`**: a Unix socket fails inside the `connect()` call itself, so the message names the address; a TCP refusal comes back later, as an event, and reads `connect() failed`.
- **`2: No such file or directory`**: the socket is not there. The application is not running, or it makes its socket somewhere else.

Its twin is **`(13: Permission denied)`**: the socket exists, but nginx's workers, user `nginx`, may not write to it. A PHP-FPM pool whose `listen.owner` and `listen.mode` leave out nginx's user is the classic case ([[fastcgi-uwsgi-and-scgi]]).

## TLS to a plain port

`https://` to a back end that speaks plain HTTP:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/tls/; tail -n 1 /var/log/nginx/diag.log; tail -n 1 /var/log/nginx/error.log
502
502 us="502" ua="127.0.0.1:8081" uct="-" uht="-" "GET /tls/ HTTP/1.1"
2026/11/16 13:01:30 [error] 2601#2601: *10 SSL_do_handshake() failed (SSL: error:0A00010B:SSL routines::wrong version number) while SSL handshaking to upstream, client: 127.0.0.1, server: example.test, request: "GET /tls/ HTTP/1.1", upstream: "https://127.0.0.1:8081/", host: "example.test"
```
<!-- capture: 502; the SSL_do_handshake wrong version number line; if labapp ever waits for more bytes instead of answering, a 504 "while SSL handshaking to upstream" after 3 s instead -->

- **`uct="-"`**: with TLS, `$upstream_connect_time` "includes time spent on handshake", and the handshake never finished.
- **`while SSL handshaking to upstream`**: nginx sent a TLS ClientHello; app1 took it for a garbled HTTP request and answered with an HTTP error page; OpenSSL read those bytes as a TLS record, found no TLS version in them, and reported **`wrong version number`** (`0A00010B` is OpenSSL 3's code for it).

The reverse mistake, `http://` to a TLS port, depends on the back end: nginx as a back end answers `400 The plain HTTP request was sent to HTTPS port`, a valid HTTP answer that nginx passes on, and others close the connection, which reads `upstream prematurely closed connection`. TLS to back ends, and verifying them, are [[mutual-tls-and-upstream-tls]].

## A header too big, and a timeout

Two causes from the lessons before, in this lesson's format:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "http://example.test/headers?X-Big=$(head -c 5000 /dev/zero | tr '\0' a)"; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://example.test/quick/slow?s=3'; tail -n 2 /var/log/nginx/diag.log | sed -E 's/a{20,}/a.../g'; tail -n 2 /var/log/nginx/error.log | sed -E 's/a{20,}/a.../g' | cut -c1-150
502
504
502 us="502" ua="127.0.0.1:8081" uct="0.000" uht="-" "GET /headers?X-Big=a... HTTP/1.1"
504 us="504" ua="127.0.0.1:8081" uct="0.000" uht="-" "GET /quick/slow?s=3 HTTP/1.1"
2026/11/16 13:01:52 [error] 2601#2601: *12 upstream sent too big header while reading response header from upstream, client: 127.0.0.1, server: exa
2026/11/16 13:01:53 [error] 2601#2601: *13 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 127.0
```
<!-- capture: 502 then 504; uht - for both; the too big header and timed out lines -->

Both have `uct` a number and `uht="-"`: connected, no usable header. The access log cannot tell them apart; the status and the error log can. **`cut -c1-150`** keeps the start of each error line, where the cause is.

## No live upstreams

A group fails over from one server to the next (the next lesson is about how), and remembers failures: a server that fails is taken out for `fail_timeout`, 10 seconds by default ([server](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server), [[health-failover-and-affinity]]). With app1 stopped, both members of `pair` fail:

```console runnable
$ nlab kill app1; for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/pair/; done; tail -n 2 /var/log/nginx/diag.log; grep -E 'temporarily|no live' /var/log/nginx/error.log | cut -c1-120; nlab revive app1
app1 stopped
502
502
502 us="502, 502" ua="127.0.0.1:8081, 127.0.0.1:8082" uct="-, -" uht="-, -" "GET /pair/ HTTP/1.1"
502 us="502" ua="pair" uct="-" uht="-" "GET /pair/ HTTP/1.1"
2026/11/16 13:02:10 [warn] 2601#2601: *15 upstream server temporarily disabled while connecting to upstream, client
2026/11/16 13:02:10 [warn] 2601#2601: *15 upstream server temporarily disabled while connecting to upstream, client
2026/11/16 13:02:10 [error] 2601#2601: *16 no live upstreams while connecting to upstream, client: 127.0.0.1, serve
app1 on http://127.0.0.1:8081
```
<!-- capture: the first 502 tried both servers; the second tried none, with ua="pair"; two warn lines and one no live upstreams line. The order of the two addresses may vary -->

- **The first request**: two attempts, both refused, `us="502, 502"`; each failure marked its server as unavailable, the **`[warn] upstream server temporarily disabled`** lines (round robin's `max_fails`, 1 by default, was reached).
- **The second**: no attempt at all. **`ua="pair"`**: "If a server cannot be selected, the variable keeps the name of the server group." **`no live upstreams while connecting to upstream`**: every server was marked down, so nginx answered 502 without trying.

For ten seconds after a total failure, every request to the group gets this instant 502, even if a server comes back in the meantime. The line itself is never the cause: look for the failures logged just before it.

## The back end's own 502

An application behind nginx can send 502 and 504 itself, and many sit behind a second proxy that does. labapp's `/status/502`:

```console runnable
$ n=$(wc -l < /var/log/nginx/error.log); curl -sS -m 10 -i http://example.test/status/502 | tr -d '\r' | grep -v '^Date:'; tail -n 1 /var/log/nginx/diag.log; echo "new error log lines: $(( $(wc -l < /var/log/nginx/error.log) - n ))"
HTTP/1.1 502 Bad Gateway
Server: nginx/1.31.8
Content-Type: application/json
Content-Length: 31
Connection: keep-alive
X-App: app1

{"app": "app1", "status": 502}
502 us="502" ua="127.0.0.1:8081" uct="0.000" uht="0.001" "GET /status/502 HTTP/1.1"
new error log lines: 0
```
<!-- capture: app1's JSON with X-App; uht a number; no new error log line -->

- **`uht="0.001"`**: a header arrived. nginx's own 502s and 504s never have a header time.
- **No error log line**: nginx saw nothing wrong; it passed on a response.
- **`X-App: app1`** and a JSON body: the application's answer. `Server: nginx/1.31.8` does not mean nginx made it: by default nginx replaces the back end's `Server` and `Date` headers with its own.

So the first question for any 502 is whose it is. If it is the application's, look behind nginx: the application's log, or the next proxy.

## The causes, side by side

| Cause | Code | Error log line | `uct` / `uht` |
| --- | --- | --- | --- |
| Nothing listens: closed port, stopped back end, wrong address | 502 | `connect() failed (111: Connection refused) while connecting to upstream` | `-` / `-` |
| Host or network unreachable | 502 | `connect() failed (113: No route to host)` or `(101: Network is unreachable)` | `-` / `-` |
| Unix socket missing, or not writable by nginx | 502 | `[crit] connect() to unix:... failed (2: No such file or directory)`, `(13: Permission denied)` | `-` / `-` |
| TLS to a plain port | 502 | `SSL_do_handshake() failed (... wrong version number) while SSL handshaking to upstream` | `-` / `-` |
| Back end closed before answering | 502 | `upstream prematurely closed connection while reading response header from upstream`, or `recv() failed (104: Connection reset by peer)` | number / `-` |
| Header larger than `proxy_buffer_size` | 502 | `upstream sent too big header while reading response header from upstream` | number / `-` |
| Header that is not valid HTTP | 502 | `upstream sent invalid header` | number / `-` |
| Every server of a group marked down | 502 | `no live upstreams while connecting to upstream`; `$upstream_addr` is the group's name | `-` / `-` |
| A name in a variable with no `resolver` | 502 | `no resolver defined to resolve NAME` ([[reverse-proxy-basics]]) | none |
| No connection within `proxy_connect_timeout` | 504 | `upstream timed out (110: Connection timed out) while connecting to upstream` | `-` / `-` |
| Back end stopped reading the request | 504 | `... while sending request to upstream` | number / `-` |
| No header within `proxy_read_timeout` | 504 | `... while reading response header from upstream` | number / `-` |
| The application's own 502 or 504 | 502, 504 | nothing | number / number |
| Failure after the header | the status sent, a cut body | `... while reading upstream` | number / number |

One surprise is not in the table because it is not an error code. A back end that does not speak HTTP at all, an SSH port or a database, gets nginx's request and answers with bytes that have no status line. nginx then writes `upstream sent no valid HTTP/1.0 header` at `error`, and in the [proxy module's source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c) treats the bytes as an HTTP/0.9 response, passed to the client with no status line or headers at all, which curl refuses unless given `--http0.9`. A wrong port number can therefore look like garbage instead of a 502.

## A routine

1. **Read the access log line.** Is `$upstream_addr` there? None means nginx answered without a back end.
2. **Is `$upstream_header_time` a number?** Then a back end answered with that status: it is the application's 502 or 504. Look behind nginx.
3. **Find the error log line.** The connection number after the pid, `*16`, is the same for every line of one connection, and the `request:` and `upstream:` fields name the request and the back end tried.
4. **Read the cause, then the phase.** The words before `while` are the cause; the words after are the step: connecting, sending the request, reading the header, reading the body.
5. **Several attempts?** `$upstream_status` and `$upstream_addr` list each one. A `no live upstreams` line points at the failures before it.

[[troubleshooting]] adds the debug log and `strace` for the cases the error log cannot settle. [[observability]] turns these variables into metrics, so a rise in 502s shows before users report it.

```console runnable
$ sudo rm /etc/nginx/conf.d/diag.conf; sudo nginx -s reload
```

```mistakes
- **Restarting nginx for a 502.** nginx is the messenger; the cause is in the error log, and nearly always in the back end or the configuration.
- **Reading only the access log.** It says 502; only the error log says refused, closed, too big or unreachable.
- **Blaming nginx for the application's 502.** A header time and no error line mean the application sent it.
- **Chasing `no live upstreams`.** It follows other failures; fix those.
- **`https://` in `proxy_pass` to a plain HTTP port, or the other way round.** `wrong version number` or a closed connection.
- **Missing the `crit` line.** A missing or forbidden Unix socket is logged at `crit`; a filter for `[error]` alone misses it.
```

## Practice

```quiz
id: rd-refused
question: "The error log says `connect() failed (111: Connection refused) while connecting to upstream`. What is it?"
options:
  - "The back end is slow"
  - text: "Nothing listens on that address and port: the back end is down, not started, or elsewhere"
    correct: true
  - "A firewall drops the packets"
  - "The back end's header is too big"
explain: "A firewall that drops packets gives a connect timeout, a 504."
```

```quiz
id: rd-premature
question: 'A 502 has `uct="0.002"`, `uht="-"` and `upstream prematurely closed connection while reading response header from upstream`. What happened?'
options:
  - "nginx could not connect"
  - text: "The back end accepted the request and closed the connection before sending a header"
    correct: true
  - "The client left early"
  - "The response was too large"
explain: "A crash, a killed worker, or the back end's own timeout."
```

```quiz
id: rd-whose
question: "How do you tell an application's own 502 from one nginx made?"
options:
  - "By the Server header"
  - text: "The application's has a number in $upstream_header_time and no error log line"
    correct: true
  - "nginx's 502s have no body"
  - "They cannot be told apart"
explain: "nginx replaces the back end's Server header with its own, so that header proves nothing."
```

```quiz
id: rd-nolive
question: "Right after a burst of failures, every request to a group gets an instant 502 with `no live upstreams`, and `$upstream_addr` holds the group's name. Why?"
options:
  - "The group has no servers configured"
  - text: "Every server was marked unavailable for fail_timeout after failing, so nginx tried none"
    correct: true
  - "The resolver failed"
  - "proxy_next_upstream is off"
explain: "Ten seconds by default; the failures before it are the cause."
```

```quiz
id: rd-crit
question: "Why might a filter for `[error]` lines miss a missing PHP-FPM socket?"
options:
  - text: "nginx logs a failed connect() to a missing or forbidden Unix socket at crit"
    correct: true
  - "Socket errors are logged at info"
  - "nginx logs them to the access log"
  - "They are not logged"
explain: "Refused, reset and unreachable are error; other connect() failures are crit."
```

```task
id: rd-shop
title: Fix the shop
goal: |
  The setup wrote `/etc/nginx/conf.d/shop.conf` for `shop.example.test`, and three paths fail. Find each cause in the error log, then fix `shop.conf` so that:

  - `/cart/` is answered by app2, which serves the cart on `127.0.0.1:8082`;
  - `/search/?s=2` is answered (a search may take up to 3 seconds);
  - `/account/?X-Token=` followed by 5,000 letters is answered.

  Keep each location's back end URI as it is. Test and reload.
hints:
  - "`curl` each path, then `tail /var/log/nginx/error.log`: refused, timed out, and too big header."
  - "The cart's `proxy_pass` names the wrong port; `/search/` needs `proxy_read_timeout` above 3 seconds; `/account/` needs `proxy_buffer_size 8k;`."
setup: |
  nlab backends 2
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /cart/ {
          proxy_pass http://127.0.0.1:8087/;
      }

      location /search/ {
          proxy_read_timeout 1s;
          proxy_pass http://127.0.0.1:8081/slow;
      }

      location /account/ {
          proxy_pass http://127.0.0.1:8081/headers;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The cart is answered by app2
    run: curl -sS -m 10 http://shop.example.test/cart/ 2>&1 | jq -r '.app // .' 2>&1
    expect: app2
    within: 30
  - name: A 2-second search is answered
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://shop.example.test/search/?s=2' 2>&1
    expect: "200"
  - name: The account page with a 5000-letter token is answered
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://shop.example.test/account/?X-Token=$(head -c 5000 /dev/zero | tr '\0' a)" 2>&1
    expect: "200"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /cart/ {
          proxy_pass http://127.0.0.1:8082/;
      }

      location /search/ {
          proxy_read_timeout 5s;
          proxy_pass http://127.0.0.1:8081/slow;
      }

      location /account/ {
          proxy_buffer_size 8k;
          proxy_pass http://127.0.0.1:8081/headers;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
