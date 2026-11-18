---
id: reading-the-logs
title: "The error log and the debug log, in anger"
summary: "The error log says why a request failed, in one line whose fields name the connection, the client, the server, the request and the back end; follow a connection number through it, and learn which level each kind of message is written at, so you know when the stock notice level hides the cause. When one line is not enough, the debug log of nginx-debug shows every step: switch to it, debug one client with debug_connection, and read a proxied request through its phases, its location search and its upstream steps, for a request that works and one that fails. Then count what that costs."
minutes: 45
objectives:
  - "Read an error log line field by field, and follow one connection number through the error and access logs"
  - "Say at which level nginx writes the messages met while troubleshooting, and which of them the stock `notice` level hides"
  - "Switch to `nginx-debug` through its systemd unit or by hand, and debug one client with `debug_connection`"
  - "Read a proxied request in the debug log: its phases, its location search, the request sent to the back end, and the upstream steps of a success and of a refusal"
  - "Explain what a debug log costs, and why it never runs for every client in production"
sources:
  - title: "nginx: A debugging log"
    url: https://nginx.org/en/docs/debugging_log.html
  - title: "nginx: debug_connection"
    url: https://nginx.org/en/docs/ngx_core_module.html#debug_connection
  - title: "nginx FAQ: accept() failed (53: Software caused connection abort)"
    url: https://nginx.org/en/docs/faq/accept_failed.html
  - title: "nginx: Development guide, HTTP phases"
    url: https://nginx.org/en/docs/dev/development_guide.html#http_phases
resources:
  - title: "nginx source: src/http/ngx_http_upstream.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
    kind: reference
    note: "Search for ngx_log_debug to see every upstream step the debug log can show, such as http next upstream and finalize http upstream request."
  - title: "nginx source: src/http/ngx_http_core_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
    kind: reference
    note: "The phase checkers, the location search's test location lines, and the cycle and body-size errors."
---

## A site that fails three ways

[[logging]] took the error log apart; this lesson uses it. One back end, and a server that serves files, proxies an API and sends a cart to a port where nothing listens:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
log_format trouble '$time_iso8601 $pid c=$connection/$connection_requests '
                   '$server_name "$request" $status rt=$request_time '
                   'ua="$upstream_addr" us="$upstream_status" uct="$upstream_connect_time" '
                   'uht="$upstream_header_time" urt="$upstream_response_time"';

server {
    listen       80;
    server_name  shop.example.test;
    root         /usr/share/nginx/html;
    access_log   /var/log/nginx/shop.access.log  trouble;
    error_log    /var/log/nginx/shop.error.log   info;

    location / {
    }
    location /api/ {
        proxy_pass http://127.0.0.1:8081/;
    }
    location /cart/ {
        proxy_pass http://127.0.0.1:8083;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/api/ 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

The `trouble` format is the last lesson's. The server logs at `info` to a file of its own.

## Following one connection

curl reuses one connection for several URLs on the same host. Two failing requests on one connection:

```console runnable
$ curl -sS -m 10 -o /dev/null -o /dev/null -w '%{http_code}\n' http://shop.example.test/cart/ http://shop.example.test/missing.html; c=$(tail -n 1 /var/log/nginx/shop.access.log | grep -o 'c=[0-9]*' | cut -d= -f2); i=0; until grep -q " \*$c client .* closed keepalive" /var/log/nginx/shop.error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 2 /var/log/nginx/shop.access.log; grep " \*$c " /var/log/nginx/shop.error.log
502
404
2026-11-17T10:10:00+00:00 1202 c=21/1 shop.example.test "GET /cart/ HTTP/1.1" 502 rt=0.000 ua="127.0.0.1:8083" us="502" uct="-" uht="-" urt="0.000"
2026-11-17T10:10:00+00:00 1202 c=21/2 shop.example.test "GET /missing.html HTTP/1.1" 404 rt=0.000 ua="-" us="-" uct="-" uht="-" urt="-"
2026/11/17 10:10:00 [error] 1202#1202: *21 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: shop.example.test, request: "GET /cart/ HTTP/1.1", upstream: "http://127.0.0.1:8083/cart/", host: "shop.example.test"
2026/11/17 10:10:00 [error] 1202#1202: *21 open() "/usr/share/nginx/html/missing.html" failed (2: No such file or directory), client: 127.0.0.1, server: shop.example.test, request: "GET /missing.html HTTP/1.1", host: "shop.example.test"
2026/11/17 10:10:00 [info] 1202#1202: *21 client 127.0.0.1 closed keepalive connection
```
<!-- capture: both requests on one connection (c=N/1 and c=N/2), and the three error log lines with *N; the numbers vary -->

Two `-o /dev/null` throw away both bodies, and `-w` prints once per URL. The command then takes the connection number from the last access log line and waits for the line that ends the connection.

The access log shows **one connection, `c=21`, carrying two requests, `/1` and `/2`**. The error log shows three lines with **`*21`**: one for each request and one for the connection itself. A connection number is not a request id: on a keep-alive connection, every request shares it, and the `request:` field tells them apart. (A request id of its own is `$request_id`, which [[observability]] logs and passes on.)

The first line, field by field:

| Field | Here | What it is |
| --- | --- | --- |
| Time | `2026/11/17 10:10:00` | local time, to the second |
| Level | `[error]` | one of the eight levels below |
| PID and thread | `1202#1202` | the worker's PID, and the thread that wrote the line: the same number unless a thread pool did |
| Connection | `*21` | `$connection`; absent from lines that belong to no connection, such as start-up and signals |
| Message | `connect() failed (111: Connection refused)` | what failed: the call, then the system's error number and its text when there is one |
| Step | `while connecting to upstream` | what nginx was doing; absent when it was not in a named step, as in the `open()` line |
| `client:` | `127.0.0.1` | the client's address |
| `server:` | `shop.example.test` | the `server_name` of the server that took the request; empty when it has none |
| `request:` | `"GET /cart/ HTTP/1.1"` | the request line |
| `upstream:` | `"http://127.0.0.1:8083/cart/"` | the back end URL nginx used, only when one was involved |
| `host:` | `"shop.example.test"` | the `Host` header |
| `referrer:` | absent here | the `Referer` header, when the request had one |

The third line, **`client 127.0.0.1 closed keepalive connection`**, has none of the request fields: it is about the connection after its last request. It is at `info`, and is in this file only because the server logs at that level.

## Which level each message is written at

An `error_log` at a level writes that level and every more severe one. The stock `notice` hides `info` and `debug`; a server at `error` would hide `warn` and `notice` too. These are the messages this module meets, at the level nginx writes them:

| Level | Messages you will meet while troubleshooting |
| --- | --- |
| `emerg` | `bind() to 0.0.0.0:80 failed (98: Address already in use)`, `still could not bind()`, `unknown directive`, `host not found in upstream`: nginx cannot start, or a reload is refused |
| `alert` | `worker process 1202 exited on signal 11`, `1024 worker_connections are not enough` |
| `crit` | `connect() to unix:/run/php/php-fpm.sock failed (2: No such file or directory)`, `accept4() failed (24: Too many open files)` |
| `error` | `connect() failed (111: Connection refused)`, `upstream timed out (110: Connection timed out)`, `upstream prematurely closed connection`, `upstream sent invalid header`, `no live upstreams`, `no resolver defined to resolve`, `open() ... failed (2: No such file or directory)`, `open() ... failed (13: Permission denied)`, `directory index of ... is forbidden`, `access forbidden by rule`, `client intended to send too large body`, `rewrite or internal redirection cycle`, `limiting requests` |
| `warn` | `upstream server temporarily disabled`, `a client request body is buffered to a temporary file`, `an upstream response is buffered to a temporary file`, `1024 worker_connections are not enough, reusing connections`, `conflicting server name` |
| `notice` | `signal 1 (SIGHUP) received`, `reconfiguring`, `start worker process`, `try again to bind() after 500ms`, `gracefully shutting down` |
| `info` | `client prematurely closed connection` (the 499), `client timed out ... while reading client request headers`, `client sent invalid method`, `client sent too long header line`, `client ... closed keepalive connection`, most TLS handshakes a client broke off |
| `debug` | every step; only `nginx-debug` writes it |

The pattern is the one [[logging]] gave: what clients do is `info`, what a request could not get is `error`, what nginx itself could not do is `crit` and above. So a problem caused by clients (they time out, they send garbage, they give up) is invisible at the stock level, and a problem with the back ends or the files is not.

One `error` line in the table's spirit looks alarming and is not. The FAQ entry [accept() failed (53: Software caused connection abort)](https://nginx.org/en/docs/faq/accept_failed.html) explains it: a client closed its connection before nginx accepted it, which browsers do with connections they opened in advance and no longer need. "This error is non-critical." The 53 is that error's number on the FreeBSD system the entry was written for; on Linux nginx calls `accept4()`, and the same error is 103. In the source, this one case is logged at `error`, running out of file descriptors at `crit`, and every other `accept` failure at `alert`.

## When one line is not enough

The error log gives the cause and the step. It does not show what nginx sent to the back end, which location a request ended in, or what happened in the steps before the failure. The debug level does, and only the second binary of nginx.org's packages writes it. [A debugging log](https://nginx.org/en/docs/debugging_log.html): "To enable a debugging log, nginx needs to be configured to support debugging during the build", and "Pre-built Linux packages provide out-of-the-box support for debugging log with the `nginx-debug` binary". [[logging]] compared the two binaries.

On a server with systemd, the package's second unit runs it, with the same configuration and the same pid file:

```console runnable
$ grep -E '^(Description|ExecStart)=' /usr/lib/systemd/system/nginx-debug.service
Description=nginx - high performance web server
ExecStart=/usr/sbin/nginx-debug -c ${CONFFILE} $cmdopts
```
<!-- capture: the unit's Description and ExecStart lines in the 1.31.8 package -->

The docs' switch is "`service nginx stop`" and "`service nginx-debug start`". With systemctl, on a server that has systemd (this node has none, so not here):

```sh
sudo systemctl stop nginx
sudo systemctl start nginx-debug
# reproduce, read the debug log, then go back
sudo systemctl stop nginx-debug
sudo systemctl start nginx
```

The two units cannot run at once: both bind the same ports and write `/run/nginx.pid`. The stop and start drop service for a moment; a binary upgrade to `nginx-debug` swaps without dropping a connection ([[reloads-and-upgrades]]). Without systemd it is the same by hand, as [[logging]] did: `sudo nginx -s quit`, wait for the pid file to go, `sudo nginx-debug`. The third way, used below, touches nothing in service: a private copy of the configuration under `/usr/sbin/nginx-debug` on a port of its own.

## A private nginx-debug that proxies

A private nginx, as in [[installing-and-running]], with the main level at `notice` and one client debugged:

```console runnable
$ mkdir -p ~/lab/dbg/logs ~/lab/dbg/temp
```

```sh runnable
tee ~/lab/dbg/nginx.conf > /dev/null <<'EOF'
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log  notice;

events {
    worker_connections  64;
    debug_connection    127.0.0.2;
}

http {
    log_format    conn  '$connection $remote_addr "$request" $status';
    access_log    logs/access.log  conn;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen       127.0.0.1:8092;
        server_name  example.test;

        location / {
            proxy_pass  http://127.0.0.1:8081;
        }
        location /cart/ {
            proxy_pass  http://127.0.0.1:8083;
        }
        location ~ \.php$ {
            return  404;
        }
    }
}
EOF
```

- **`error_log logs/error.log notice;`**: everyone at `notice`.
- **[`debug_connection`](https://nginx.org/en/docs/ngx_core_module.html#debug_connection) `127.0.0.2;`** in `events`: "Enables debugging log for selected client connections. Other connections will use logging level set by the `error_log` directive." It takes an address, a network in CIDR form, a host name, or `unix:`, and works only in a binary built `--with-debug`; the stock binary warns that it is ignored.
- **`conn`**: the access log starts with `$connection`, to find a request's lines.
- **Three locations**: two prefixes and a regular expression, so the location search has something to show.

```console runnable
$ nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; cat /proc/"$(cat ~/lab/dbg/logs/nginx.pid)"/comm; grep -c '\[debug\]' ~/lab/dbg/logs/error.log
nginx-debug
0
```

The master runs `nginx-debug`, and the polling request from 127.0.0.1 left no debug line: at `notice`, a normal request writes nothing. Now one from 127.0.0.2, which every loopback interface answers for (`curl --interface` picks the source address):

```console runnable
$ curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -w '%{http_code}\n' 'http://127.0.0.1:8092/api/users?id=7'; i=0; until grep -q '"GET /api/users' ~/lab/dbg/logs/access.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; c=$(grep '"GET /api/users' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1); i=0; until grep -q " \*$c close http connection" ~/lab/dbg/logs/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; echo "connection $c: $(grep -c " \*$c " ~/lab/dbg/logs/error.log) lines, $(grep " \*$c " ~/lab/dbg/logs/error.log | wc -c) bytes"
200
connection 3: 187 lines, 21950 bytes
```
<!-- capture: the 200; the connection number and both counts vary -->

One small proxied request: around two hundred lines and twenty kilobytes. The next three commands pick out the parts that answer questions.

## Phases and the location search

```console runnable
$ c=$(grep '"GET /api/users' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1); grep -E " \*$c (http request line|generic phase|rewrite phase|test location|using configuration|post rewrite phase|access phase|post access phase|content phase|http init upstream|http log handler)" ~/lab/dbg/logs/error.log | cut -d ' ' -f 5-
*3 http request line: "GET /api/users?id=7 HTTP/1.1"
*3 generic phase: 0
*3 rewrite phase: 1
*3 test location: "/"
*3 test location: "cart/"
*3 test location: ~ "\.php$"
*3 using configuration "/"
*3 rewrite phase: 3
*3 post rewrite phase: 4
*3 generic phase: 5
*3 generic phase: 6
*3 generic phase: 7
*3 access phase: 8
*3 access phase: 9
*3 access phase: 10
*3 post access phase: 11
*3 generic phase: 12
*3 generic phase: 13
*3 http init upstream, client timer: 0
*3 http log handler
```
<!-- capture: the order of the lines; the phase numbers and how many lines each phase has depend on the modules compiled in -->

`cut -d ' ' -f 5-` drops the date, time, level and PIDs. nginx runs every request through a fixed list of phases, and each module adds its handlers to one of them ([development guide, HTTP phases](https://nginx.org/en/docs/dev/development_guide.html#http_phases)). The debug log names the checker that runs each handler, and the number is the handler's place in the list:

| Debug line | Phase | What runs there |
| --- | --- | --- |
| `generic phase` (the first) | post-read | `realip`, which can replace the client address |
| `rewrite phase` (before the search) | server rewrite | `return`, `rewrite`, `set` and `if` written in the `server` block |
| `test location`, `using configuration` | find config | the location search |
| `rewrite phase` (after the search) | rewrite | `return`, `rewrite`, `set` and `if` written in the location |
| `post rewrite phase` | post rewrite | restarts the search when a rewrite changed the URI |
| `generic phase` | preaccess | `limit_req`, `limit_conn`, and `realip` a second time |
| `access phase` | access | `allow` and `deny`, `auth_basic`, `auth_request` |
| `post access phase` | post access | combines them for `satisfy any` |
| `generic phase` | precontent | `try_files`, `mirror` |
| `content phase` | content | `index`, `autoindex`, the static module; absent here, because for a location with a handler of its own, such as `proxy_pass`, the checker calls that handler before it writes its line |
| `http log handler` | log | `access_log` |

Two things in this order explain whole families of bugs. The rewrite phase comes before the access phase, so a `return` in a location answers before `allow`, `deny` or `auth_basic` are asked: this module's last lesson reproduces that trap. And the search ends before the rewrite phase of the location, so a `rewrite ... last` that changes the URI sends the request back through the search.

The search itself, for `/api/users`:

- **`test location: "/"`** and **`test location: "cart/"`**: the prefix locations are kept in a tree, and the log prints each node the URI is compared with, with the part already matched removed. `/` matched; `cart/` did not.
- **`test location: ~ "\.php$"`**: a prefix match that is not `=` or `^~` still lets the regular expressions try, in order. This one did not match.
- **`using configuration "/"`**: the result, the longest prefix. An exact match prints as `"=/path"`.

When a request lands in the wrong location, these lines say which were tried, and which won.

## The request nginx sent

```console runnable
$ c=$(grep '"GET /api/users' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1); sed -n "/ \*$c http proxy header:\$/,/^\"\$/p" ~/lab/dbg/logs/error.log | tr -d '\r' | sed 's/^.* \*[0-9][0-9]* //'
http proxy header:
"GET /api/users?id=7 HTTP/1.1
Host: 127.0.0.1:8081
User-Agent: curl/8.18.0
Accept: */*

"
```
<!-- capture: the request as sent: HTTP/1.1, Host 127.0.0.1:8081, no Connection header -->

The proxy module logs the whole request header it built, between quotes, on several lines. The first `sed` prints from that line to the line holding only the closing quote; `tr -d '\r'` removes the carriage returns; the second `sed` strips the prefix from the first line. This is the only place nginx shows exactly what a back end received:

- **`GET /api/users?id=7 HTTP/1.1`**: the URI unchanged, because `proxy_pass` has no URI part, and HTTP/1.1, the default since 1.29.7.
- **`Host: 127.0.0.1:8081`**: `$proxy_host`, not the client's `Host`. A back end that serves several sites by name sees the wrong one; this module's last lesson has that case.
- **No `Connection` header**, since 1.29.7; the client's `User-Agent` and `Accept` passed through ([[reverse-proxy-basics]]).

## The upstream steps

```console runnable
$ c=$(grep '"GET /api/users' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1); grep -E " \*$c (get rr peer|connect to|http upstream connect|http upstream send request$|http upstream process header|http proxy status|http proxy header done|finalize http upstream request|close http upstream connection)" ~/lab/dbg/logs/error.log | cut -d ' ' -f 5-
*3 get rr peer, try: 1
*3 connect to 127.0.0.1:8081, fd:12 #4
*3 http upstream connect: -2
*3 http upstream send request
*3 http upstream process header
*3 http proxy status 200 "200 OK"
*3 http proxy header done
*3 finalize http upstream request: 0
*3 close http upstream connection: 12
```
<!-- capture: the order; the descriptor and connection numbers vary -->

- **`get rr peer, try: 1`**: the round-robin balancer chose a server; one try left in all.
- **`connect to 127.0.0.1:8081, fd:12 #4`**: a socket, descriptor 12, connecting. **`#4`** is the back-end connection's own serial number; its lines are still logged under the client's `*3`.
- **`http upstream connect: -2`**: the connect call returned "not yet" (`NGX_AGAIN`), as a non-blocking connect does; the event loop goes on with other work.
- **`http upstream send request`**, **`http upstream process header`**: the request written, then the response read when it arrived.
- **`http proxy status 200 "200 OK"`** and **`http proxy header done`**: the back end's status line, then its headers parsed (each one has an `http proxy header: "Name: value"` line of its own).
- **`finalize http upstream request: 0`**: done, with no error.
- **`close http upstream connection: 12`**: the connection to app1 closed after one request, because a bare address in `proxy_pass` is an implicit upstream, which keeps no idle connections; only an `upstream {}` group does.

Now the cart, whose back end is not there:

```console runnable
$ curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8092/cart/x; i=0; until grep -q '"GET /cart/x' ~/lab/dbg/logs/access.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; c=$(grep '"GET /cart/x' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1); grep -E " \*$c (using configuration|get rr peer|connect to|http upstream connect|connect\(\) failed|http next upstream|finalize http upstream request|close http upstream connection|HTTP/1.1 [0-9])" ~/lab/dbg/logs/error.log | cut -d ' ' -f 3,5-
502
[debug] *5 using configuration "/cart/"
[debug] *5 get rr peer, try: 1
[debug] *5 connect to 127.0.0.1:8083, fd:12 #6
[debug] *5 http upstream connect: -2
[error] *5 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.2, server: example.test, request: "GET /cart/x HTTP/1.1", upstream: "http://127.0.0.1:8083/cart/x", host: "127.0.0.1:8092"
[debug] *5 http next upstream, 2
[debug] *5 finalize http upstream request: 502
[debug] *5 close http upstream connection: 12
[debug] *5 HTTP/1.1 502 Bad Gateway
```
<!-- capture: the refusal among the debug lines; on some kernels the connect fails at once and reads "connect() to 127.0.0.1:8083 failed (111: ...)" with "http upstream connect: -5" -->

`cut -d ' ' -f 3,5-` keeps the level this time. The `[error]` line is the one the error log has at any level; around it, the debug lines say what led to it and what followed:

- **`connect to 127.0.0.1:8083`**, then **`connect: -2`**: the connect was started like any other. The refusal came back as an event, and nginx asked the socket for its error: `111`.
- **`http next upstream, 2`**: nginx considered another server, for the failure type written in hexadecimal: `2` is an error, `4` a timeout, `8` an invalid header, `10` a 500 answer ([[health-failover-and-affinity]] covers `proxy_next_upstream`). There was no other server.
- **`finalize http upstream request: 502`**, and the response line **`HTTP/1.1 502 Bad Gateway`**: the status the client got.

For a timeout the same place shows `http next upstream, 4` and `upstream timed out`; for a back end that hung up, `upstream prematurely closed connection` after `http upstream process header`. The next lesson produces those.

Stop the private nginx:

```console runnable
$ nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log -s quit
```

## What it costs

Two hundred lines and twenty kilobytes for one small request. At a thousand requests a second that is twenty megabytes of log a second, written by the workers while they serve, and every line is formatted whether anyone reads it or not. The lines also hold every request header, `Cookie` and `Authorization` included, and the request sent to the back end with its own credentials. That is why a debug log never runs for every client of a server in service:

- **Debug only the client you are chasing**, with `debug_connection` and its address or network, as here.
- **Keep it in memory**, with `error_log memory:32m debug;`, a ring buffer the docs say has no "significant impact on performance even under high load", read with a debugger afterwards ([[logging]]).
- **Reproduce on a copy**: a private `nginx-debug` with the same configuration on another port, as here.
- **Switch back** the moment you have the lines, and delete them: they are as sensitive as a packet capture.

```mistakes
- **Taking `*N` for a request id.** It is the connection; keep-alive requests share it, and `request:` tells them apart.
- **Looking for a client problem at the stock level.** Client aborts, timeouts and bad requests are `info`; raise the level for one server.
- **Setting `debug` on the stock binary.** It writes no debug lines; check `nginx -V` for `--with-debug` and run `nginx-debug`.
- **Running both units at once.** `nginx` and `nginx-debug` share ports and the pid file; stop one, then start the other.
- **A debug log for everyone in production.** Use `debug_connection`, `memory:`, or a private copy, and delete the lines afterwards.
- **Reading a debug log top to bottom.** Find the connection number in the access log, then grep for the steps you need.
```

## Practice

```quiz
id: rl-star
question: "Three error log lines carry `*21`. What do they have in common?"
options:
  - text: "The client connection: they may belong to several requests sent over it, which the `request:` field tells apart"
    correct: true
  - text: "The request: `*21` is a request id"
    why: "Keep-alive requests share the connection number; `$request_id` is a request's own."
  - text: "The worker's PID"
    why: "That is the number before `#`."
  - text: "The back end connection"
    why: "Back-end connections have numbers of their own, but their lines are logged under the client's."
explain: "`*N` is `$connection`, the same number the access log can show."
```

```quiz
id: rl-499-level
question: "On the stock configuration, clients give up on a slow page and the access log shows 499s. What does `/var/log/nginx/error.log` show for them?"
options:
  - text: "Nothing: the `client prematurely closed connection` line is written at `info`, below the stock `notice`"
    correct: true
  - text: "An `error` line per request"
    why: "Client behaviour is logged at `info`."
  - text: "A `warn` line per request"
  - text: "A `crit` line"
explain: "Raise the level for that server with `error_log ... info;` to see them."
```

```quiz
id: rl-phase-order
question: "A location has `deny all;` and `return 200 \"ok\";`. In the debug log of a request to it, which comes first?"
options:
  - text: "`rewrite phase`, where `return` answers, so the `access phase` where `deny` would run is never reached"
    correct: true
  - text: "`access phase`, so the request is refused"
    why: "The access phase runs after the rewrite phase."
  - text: "`content phase`"
  - text: "They run at the same time"
explain: "That order is the return-before-access trap: everyone gets the 200."
```

```quiz
id: rl-next-upstream
question: "The debug log shows `http next upstream, 4` before `finalize http upstream request: 504`. What failed?"
options:
  - text: "A timeout: the failure type 4 is a timeout, 2 an error"
    correct: true
  - text: "The fourth server"
    why: "The number is the failure type, in hexadecimal."
  - text: "An invalid header"
    why: "That is 8."
  - text: "A 404 from the back end"
explain: "The same steps carry `upstream timed out` at `error`."
```

```quiz
id: rl-prod
question: "Why not leave `error_log /var/log/nginx/error.log debug;` on `nginx-debug` in production?"
options:
  - text: "Hundreds of lines per request cost disk and CPU, and they hold every header, cookies and credentials included"
    correct: true
    why: "Use `debug_connection`, `memory:` or a private copy instead."
  - text: "It is not allowed in the main context"
  - text: "nginx-debug cannot serve HTTPS"
  - text: "It only logs the first connection"
explain: "The debug log is a tool for one client and a short time."
```

```task
id: rl-debug-one-client
title: Debug one client of a running nginx-debug
goal: |
  The setup starts a private `nginx-debug` from `/home/learner/lab/task` on `127.0.0.1:8093`, which proxies to app1 and logs at `warn` to `logs/error.log`; its access log starts each line with `$connection`. Change its configuration, and reload it, so that connections from `127.0.0.2` (`curl --interface 127.0.0.2 ...`) write their debug lines, including the back end's `http proxy status`, and connections from `127.0.0.1` write none. Keep the main level at `warn`, and keep it running.
setup: |
  nlab backends 1 >/dev/null
  d=/home/learner/lab/task
  p=$(cat $d/logs/nginx.pid 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
    kill -QUIT "$p"
    i=0; while kill -0 "$p" 2>/dev/null && [ $i -lt 40 ]; do i=$((i + 1)); sleep 0.25; done
  fi
  mkdir -p $d/logs $d/temp
  rm -f $d/logs/error.log $d/logs/access.log
  cat > $d/nginx.conf <<'EOF'
  worker_processes  1;
  pid        logs/nginx.pid;
  error_log  logs/error.log  warn;

  events {
      worker_connections  64;
  }

  http {
      log_format    conn  '$connection $remote_addr "$request" $status';
      access_log    logs/access.log  conn;

      client_body_temp_path  temp/client_body;
      proxy_temp_path        temp/proxy;
      fastcgi_temp_path      temp/fastcgi;
      uwsgi_temp_path        temp/uwsgi;
      scgi_temp_path         temp/scgi;

      server {
          listen  127.0.0.1:8093;
          location / {
              proxy_pass  http://127.0.0.1:8081;
          }
      }
  }
  EOF
  /usr/sbin/nginx-debug -p $d -c nginx.conf -e logs/error.log
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
folder: /home/learner/lab/task
hints:
  - "`debug_connection 127.0.0.2;` goes in the `events` block of `~/lab/task/nginx.conf`."
  - "Reload the private copy with `nginx-debug -p ~/lab/task -c nginx.conf -e logs/error.log -s reload`."
checks:
  - name: The private master runs nginx-debug
    run: cat /proc/"$(cat /home/learner/lab/task/logs/nginx.pid 2>/dev/null)"/comm 2>&1
    expect: nginx-debug
  - name: A request from 127.0.0.2 logs the back end's status
    run: |
      d=/home/learner/lab/task; p=/two-$$
      curl -sS -m 5 -o /dev/null --interface 127.0.0.2 "http://127.0.0.1:8093$p" 2>&1
      i=0; until grep -q "\"GET $p " $d/logs/access.log || [ $i -ge 20 ]; do i=$((i + 1)); sleep 0.25; done
      c=$(grep "\"GET $p " $d/logs/access.log | tail -n 1 | cut -d ' ' -f 1)
      if [ -z "$c" ]; then echo "no access log line for $p"; else
        i=0; until grep -q " \*$c close http connection" $d/logs/error.log || [ $i -ge 20 ]; do i=$((i + 1)); sleep 0.25; done
        grep -c " \*$c http proxy status 200 " $d/logs/error.log
      fi
    expect: "1"
    within: 15
  - name: A request from 127.0.0.1 logs no debug line
    run: |
      d=/home/learner/lab/task; p=/one-$$
      curl -sS -m 5 -o /dev/null "http://127.0.0.1:8093$p" 2>&1
      i=0; until grep -q "\"GET $p " $d/logs/access.log || [ $i -ge 20 ]; do i=$((i + 1)); sleep 0.25; done
      c=$(grep "\"GET $p " $d/logs/access.log | tail -n 1 | cut -d ' ' -f 1)
      if [ -z "$c" ]; then echo "no access log line for $p"; else grep -c " \*$c " $d/logs/error.log; fi
    expect: "0"
solution: |
  sed -i 's|^    worker_connections  64;|&\n    debug_connection    127.0.0.2;|' ~/lab/task/nginx.conf
  nginx-debug -p ~/lab/task -c nginx.conf -e logs/error.log -t
  nginx-debug -p ~/lab/task -c nginx.conf -e logs/error.log -s reload
```
