---
id: request-headers-and-errors
title: "Request headers, 414, 494 and the 400s"
summary: "nginx reads a request's line and headers into a small buffer, then into a few large ones, and refuses what does not fit: 414 for a long request line, a 400 that says Request Header Or Cookie Too Large for a long header, and since 1.29.8 a 400 for too many header lines. That 400 is nginx's internal code 494, which error_page can catch to send the standard 431, a code nginx never sends by itself. Produce each, read the pools behind the buffers, and finish with a table of every 4xx nginx gives while it reads a request."
minutes: 40
objectives:
  - "Explain how nginx reads a header into `client_header_buffer_size` and then `large_client_header_buffers`, and which server's values count"
  - "Produce a 414 with a long request line, and a 400 Request Header Or Cookie Too Large with a long header or a large header"
  - "Limit the number of header lines with `max_headers` (1.29.8)"
  - "Explain nginx's internal code 494, and send the standard 431 with `error_page 494`"
  - "Produce the 400s for a request nginx cannot parse, and read their error log lines"
  - "Say what `connection_pool_size` and `request_pool_size` tune, and why they are left alone"
  - "Name, for every 4xx nginx gives while reading a request, its cause, its directive and its lines in both logs"
sources:
  - title: "nginx: client_header_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_buffer_size
  - title: "nginx: large_client_header_buffers"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#large_client_header_buffers
  - title: "nginx: max_headers"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#max_headers
  - title: "nginx: connection_pool_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#connection_pool_size
  - title: "nginx: request_pool_size"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#request_pool_size
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx: CHANGES (max_headers in 1.29.8)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: ngx_http_v2_module (http2_max_field_size and http2_max_header_size, obsolete since 1.19.7)"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_field_size
  - title: "nginx source: src/http/ngx_http_request.c (the header buffers and their errors)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c
  - title: "nginx source: src/http/ngx_http_request.h (494 and the other codes of nginx's own)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.h
  - title: "nginx source: src/http/ngx_http_special_response.c (the error pages, 494 sent as 400)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c
  - title: "nginx source: src/http/ngx_http_core_module.c (pool defaults and their check)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c
  - title: "RFC 6585: Additional HTTP Status Codes (431)"
    url: https://www.rfc-editor.org/rfc/rfc6585.html#section-5
  - title: "Caddy: global options (max_header_size)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Envoy: http_connection_manager.proto (max_request_headers_kb)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto
---

## How nginx reads a header

The request line and the header lines arrive before anything else, and nginx must have them all before it can pick a location. It reads them into buffers that it allocates per connection:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `client_header_buffer_size size;` | `client_header_buffer_size 1k;` | `http`, `server` | |
| `large_client_header_buffers number size;` | `large_client_header_buffers 4 8k;` | `http`, `server` | |
| `max_headers number;` | `max_headers 1000;` | `http`, `server` | 1.29.8 |
| `connection_pool_size size;` | `connection_pool_size 256\|512;` | `http`, `server` | |
| `request_pool_size size;` | `request_pool_size 4k;` | `http`, `server` | |

- **`client_header_buffer_size`** "sets buffer size for reading client request header. For most requests, a buffer of 1K bytes is enough. However, if a request includes long cookies, or comes from a WAP client, it may not fit into 1K. If a request line or a request header field does not fit into this buffer then larger buffers, configured by the large_client_header_buffers directive, are allocated."
- **`large_client_header_buffers`** "sets the maximum number and size of buffers used for reading large client request header. A request line cannot exceed the size of one buffer, or the 414 (Request-URI Too Large) error is returned to the client. A request header field cannot exceed the size of one buffer as well, or the 400 (Bad Request) error is returned to the client. Buffers are allocated only on demand." And when the connection goes into keep-alive, "these buffers are released".

So a request is read into 1 KB first. When a line does not fit, nginx takes a large buffer and moves the unfinished line into it, and the lines already read stay where they are. Three limits follow: a request line must fit in one large buffer, every header line must fit in one large buffer, and the whole header must fit in the number of buffers allowed, four by default.

Both directives, like `max_headers`, are read while the header is read, before the request's server is certain, and the docs say of the first two: "If the directive is specified on the server level, the value from the default server can be used." [[servers-and-locations]] showed why. Set them at `http` level, or in the default server of the address and port. This lesson makes its server the default.

## The lab

```sh runnable
sudo rm /etc/nginx/conf.d/default.conf
sudo tee /etc/nginx/conf.d/headers.conf > /dev/null <<'EOF'
log_format limits '$status sent=$body_bytes_sent "$request"';

server {
    listen 80 default_server;
    server_name example.test;
    default_type text/plain;
    error_log /var/log/nginx/error.log info;
    access_log /var/log/nginx/limits.log limits;
    max_headers 20;

    location / { return 200 "ok\n"; }
}
EOF
cat > ~/lab/raw.py <<'EOF'
import socket, sys, time

port, wait = int(sys.argv[1]), float(sys.argv[2])
data = sys.stdin.buffer.read().replace(b"\n", b"\r\n")
s = socket.create_connection(("127.0.0.1", port))
s.sendall(data)
start = time.monotonic()
s.settimeout(wait)
got, how = b"", "the server closed the connection"
try:
    while True:
        chunk = s.recv(65536)
        if not chunk:
            break
        got += chunk
except TimeoutError:
    how = "the connection is still open"
except ConnectionResetError:
    how = "the server reset the connection"
first = got.split(b"\r\n", 1)[0].decode() if got else "nothing"
print(f"{time.monotonic() - start:.1f} s: {how}; {len(got)} bytes back, first line: {first}")
EOF
```

- **`error_log ... info`**: nginx writes every refused request line or header at `info`, below the stock `notice` ([[logging]]).
- **`max_headers 20;`** is far below the default 1000, so a test can reach it.
- **`raw.py`** sends what it reads on standard input, with each `\n` turned into `\r\n`, and reports how the server answered; it is the second lesson's client without its pause.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -qx ok || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/
ok
```

## A long request line: 414

A path of 7000 bytes and one of 9000, made of `a`s:

```console runnable
$ for n in 7000 9000; do printf '%s-byte path: ' $n; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "http://example.test/$(head -c $n /dev/zero | tr '\0' a)"; done; tail -n 1 /var/log/nginx/limits.log | cut -c1-50; grep 'too long URI' /var/log/nginx/error.log | tail -n 1 | cut -c1-190
7000-byte path: 200
9000-byte path: 414
414 sent=168 "GET /aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
2026/11/16 12:20:03 [info] 1702#1702: *4 client sent too long URI while reading client request line, client: 127.0.0.1, server: example.test, request: "GET /aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
```
<!-- capture: 200 then 414; the access and error lines, cut to their start -->

- **`$(head -c N /dev/zero | tr '\0' a)`** makes N `a`s; curl puts them in the path.
- **7000 bytes** fit in one 8 KB buffer; **9000 bytes** do not, so nginx answered **414 Request-URI Too Large**, its 414 page, `sent=168`.
- **`client sent too long URI while reading client request line`**, at `info`. **`server: example.test`** is the default server, as the request never got as far as a `Host`. **`request:`** holds what nginx had read, all 8 KB of it, and `cut` shortens both lines.

The request line is the method, the path with its query string, and the version, so the limit is about 8 KB of URL. Search pages and APIs that put long data in query strings reach it; the fix is a larger `large_client_header_buffers` size, or a POST with a body.

## A long header line: 400

A cookie of 7000 bytes and one of 9000:

```console runnable
$ for n in 7000 9000; do printf '%s-byte cookie: ' $n; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H "Cookie: c=$(head -c $n /dev/zero | tr '\0' a)" http://example.test/; done; curl -sS -m 10 -H "Cookie: c=$(head -c 9000 /dev/zero | tr '\0' a)" http://example.test/ | head -n 5; tail -n 1 /var/log/nginx/limits.log; grep 'too long header line' /var/log/nginx/error.log | tail -n 1 | cut -c1-150
7000-byte cookie: 200
9000-byte cookie: 400
<html>
<head><title>400 Request Header Or Cookie Too Large</title></head>
<body>
<center><h1>400 Bad Request</h1></center>
<center>Request Header Or Cookie Too Large</center>
400 sent=233 "GET / HTTP/1.1"
2026/11/16 12:20:20 [info] 1702#1702: *7 client sent too long header line: "Cookie: c=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
```
<!-- capture: 200 then 400; the page's title and second line; the access log's 400; the error line names the header -->

- **`-H "Cookie: c=..."`** sends one header line of about N bytes.
- **The page** has the status 400 and its own title, **`400 Request Header Or Cookie Too Large`**: not nginx's plain 400 page.
- **The access log says 400.**
- **`client sent too long header line: "Cookie: c=aaa..."`** names the start of the header that did not fit.

The cookie is the usual culprit: a site that sets many cookies, or large ones, sends them all back on every request, and one day a user's browser sends more than 8 KB. Raise the size, for example `large_client_header_buffers 4 16k;`, at `http` level or in the default server.

## All the headers together

Each line may fit and the whole still not. Three headers of 7000 bytes, then six:

```console runnable
$ big=$(head -c 7000 /dev/zero | tr '\0' a); for n in 3 6; do h=(); for i in $(seq $n); do h+=(-H "X-Big-$i: $big"); done; printf '%s headers of 7000 bytes: ' $n; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "${h[@]}" http://example.test/; done; grep 'too large request' /var/log/nginx/error.log | tail -n 1 | cut -c1-150
3 headers of 7000 bytes: 200
6 headers of 7000 bytes: 400
2026/11/16 12:20:41 [info] 1702#1702: *9 client sent too large request while reading client request headers, client: 127.0.0.1, server: example.test
```
<!-- capture: 200 for three, 400 for six; the "too large request" line -->

- **`h=(); ... h+=(-H "...")`** builds a bash array of `-H` options, and **`"${h[@]}"`** passes them to curl one by one.
- **Six lines of 7000 bytes** needed six 8 KB buffers, two more than the four allowed: **`client sent too large request`**, and the same 400 page. Three fit in three.

The default allows about 32 KB of header in all, and no line over 8 KB.

## How many header lines: max_headers

[`max_headers`](https://nginx.org/en/docs/http/ngx_http_core_module.html#max_headers) (1.29.8) "sets the maximum allowed number of header lines in requests. If this limit is reached, the error 400 (Bad Request) is returned." Before it, only the buffers limited a header, and a header can hold thousands of tiny lines in 32 KB, each one work for nginx and for every back end behind it. curl sends three header lines of its own, `Host`, `User-Agent` and `Accept`, so 17 more make 20, the server's limit:

```console runnable
$ for n in 17 18; do h=(); for i in $(seq $n); do h+=(-H "X-H-$i: $i"); done; printf 'curl + %s headers: ' $n; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "${h[@]}" http://example.test/; done; tail -n 1 /var/log/nginx/limits.log; grep 'too many header lines' /var/log/nginx/error.log | tail -n 1 | cut -c1-170
curl + 17 headers: 200
curl + 18 headers: 400
400 sent=233 "GET / HTTP/1.1"
2026/11/16 12:21:02 [info] 1702#1702: *12 client sent too many header lines while reading client request headers, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1"
```
<!-- capture: 20 lines pass and 21 fail; the 400 of 233 bytes is the same "Request Header Or Cookie Too Large" page; the error line -->

- **20 lines passed, the 21st was refused**: in the source the counter is checked before each new line, `if (r->headers_in.count++ >= cscf->max_headers)`. Lines that nginx ignores as invalid are not counted.
- **`sent=233`**, the same size as the cookie's 400: the same page, Request Header Or Cookie Too Large.

The default of 1000 is far above any real browser, which sends twenty or so. It is a guard against floods of tiny lines, not a tuning knob. Apache's `LimitRequestFields` is 100, HAProxy's `tune.http.maxhdr` 101 and Envoy's `max_headers_count` 100: the last lesson of the module compares them.

## 494, and the 431 nginx never sends

All three header cases above went the same way, and the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.c) says why: each finalizes the request with `NGX_HTTP_REQUEST_HEADER_TOO_LARGE`, a code [ngx_http_request.h](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_request.h) defines among "our own HTTP codes":

```c
#define NGX_HTTP_REQUEST_HEADER_TOO_LARGE  494
```

**494** is not sent. In [ngx_http_special_response.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_special_response.c), nginx looks for an `error_page` for the code 494 first; when there is none, it sends its page for 494, titled "400 Request Header Or Cookie Too Large", and sets the status to 400, which is what the client and the access log get. The code exists so that an `error_page` can tell a header that was too large from any other 400. The source does the same for 495, 496 and 497, the TLS cases of [[tls-in-nginx]] and [[mutual-tls-and-upstream-tls]], and 499 is the client that left first, from the second lesson.

The standard code for this case is **431 Request Header Fields Too Large**, which [RFC 6585](https://www.rfc-editor.org/rfc/rfc6585.html#section-5) added in 2012: "the server is unwilling to process the request because its header fields are too large". nginx's header file has no 431 at all, so nginx never sends it by itself. Caddy does, for a header over its `max_header_size` of 16 KiB ([options](https://caddyserver.com/docs/caddyfile/options)), as does Envoy over its `max_request_headers_kb` of 60 KiB ([http_connection_manager.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto)). An nginx that should send the standard code catches 494:

```sh runnable
sudo tee /etc/nginx/conf.d/headers.conf > /dev/null <<'EOF'
log_format limits '$status sent=$body_bytes_sent "$request"';

server {
    listen 80 default_server;
    server_name example.test;
    default_type text/plain;
    error_log /var/log/nginx/error.log info;
    access_log /var/log/nginx/limits.log limits;
    max_headers 20;
    error_page 494 = @too-large;

    location / { return 200 "ok\n"; }
    location @too-large { return 431 "request header too large\n"; }
}
EOF
```

- **`error_page 494 = @too-large;`**: on 494, go to the named location `@too-large`, and with **`=`** and no code after it, answer with whatever status that location gives ([[serving-static-content]] covered `error_page`).
- **`return 431 "..."`**: the standard code, with a short text.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "Cookie: c=$(head -c 9000 /dev/zero | tr '\0' a)" http://example.test/ 2>/dev/null | grep -q 431 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i -H "Cookie: c=$(head -c 9000 /dev/zero | tr '\0' a)" http://example.test/ | tr -d '\r' | grep -v -e '^Date:' -e '^Server:'; tail -n 1 /var/log/nginx/limits.log
HTTP/1.1 431 
Content-Type: text/plain
Content-Length: 25
Connection: close

request header too large
431 sent=25 "GET / HTTP/1.1"
```
<!-- capture: the status line with 431 and no reason phrase; the access log records 431 -->

- **`HTTP/1.1 431 `**, with nothing after the number: nginx's table of reason phrases stops at 429, so the status line carries the code alone. Clients read the number; the phrase is decoration.
- **`Connection: close`**: a request whose header was refused does not keep its connection.
- **The access log says 431** now, the status that was sent.

## Requests nginx cannot parse

The other 400s are for requests that break HTTP's rules. Three, sent raw:

```console runnable
$ printf 'hello\n\n' | python3 ~/lab/raw.py 80 5; printf 'POST / HTTP/1.1\nHost: example.test\nContent-Length: abc\n\n' | python3 ~/lab/raw.py 80 5; printf 'POST / HTTP/1.1\nHost: example.test\nContent-Length: 5\nTransfer-Encoding: chunked\n\n' | python3 ~/lab/raw.py 80 5; grep -o -E 'client sent [^,]*' /var/log/nginx/error.log | tail -n 3
0.0 s: the server closed the connection; 314 bytes back, first line: HTTP/1.1 400 Bad Request
0.0 s: the server closed the connection; 314 bytes back, first line: HTTP/1.1 400 Bad Request
0.0 s: the server closed the connection; 314 bytes back, first line: HTTP/1.1 400 Bad Request
client sent invalid method while reading client request line
client sent invalid "Content-Length" header while reading client request headers
client sent "Content-Length" and "Transfer-Encoding" headers at the same time while reading client request headers
```
<!-- capture: three 400s sent and the connection closed each time; the three messages -->

- **`hello`**: a method must be capital letters, so this is no request line: `client sent invalid method`.
- **`Content-Length: abc`**: `client sent invalid "Content-Length" header`.
- **`Content-Length` and `Transfer-Encoding` together**: RFC 9112 says such a message "ought to be handled as an error", since two parsers may read its length differently, which is how request smuggling works ([[hardening-nginx]]). nginx refuses it.
- **`grep -o -E 'client sent [^,]*'`** prints each message up to the first comma.

Each got nginx's 400 page and a closed connection: nginx turns keep-alive off after a 400, since it can no longer trust where the next request starts. [[servers-and-locations]] produced the `Host` cases: HTTP/1.1 without `Host`, two `Host` lines, a host nginx cannot parse. Two neighbours are not 4xx: a version nginx does not know gets **505**, and a `Transfer-Encoding` other than `chunked` gets **501**. A header line whose name has characters outside letters, digits and hyphens is not refused at all by default, but skipped, which `ignore_invalid_headers` and `underscores_in_headers` control in [[hardening-nginx]].

## The memory behind the buffers

nginx gets memory for a connection and for a request from **pools**: blocks that grow as needed and are freed all at once when the connection or the request ends.

- [`connection_pool_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#connection_pool_size) "allows accurate tuning of per-connection memory allocations. This directive has minimal impact on performance and should not generally be used. By default, the size is equal to 256 bytes on 32-bit platforms and 512 bytes on 64-bit platforms." Before 1.9.8 it was 256 everywhere.
- [`request_pool_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#request_pool_size) "allows accurate tuning of per-request memory allocations. This directive has minimal impact on performance and should not generally be used." 4 KB.

Both are the size of a pool's first block, not a limit: a pool that needs more takes another block. One rule ties them to the header buffers, in the [core module's source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_core_module.c): `nginx -t` refuses a configuration where "the "large_client_header_buffers" size must be equal to or greater than "connection_pool_size"". A connection's pool lives as long as the connection, which is the memory `keepalive_requests` frees by closing connections now and then, in the first lesson. Leave both directives at their defaults.

## HTTP/2 and HTTP/3

"The limits are similarly applied in HTTP/2 and HTTP/3 connections. The size of one buffer limits the maximum size of a request header field compressed with HPACK and QPACK, respectively. Note that if Huffman encoding is applied, the actual size of decompressed name and value strings may be larger. The maximum size of the entire request header is limited after decompression." The HTTP/2 module's own `http2_max_field_size` and `http2_max_header_size` are obsolete since 1.19.7 and point to `large_client_header_buffers` ([ngx_http_v2_module](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_field_size)). [[http2-and-http3]] covers both protocols.

## Every 4xx nginx gives while reading a request

The whole module, in one table:

| Code | What the client gets | Cause | Directive | Access log | Error log |
| --- | --- | --- | --- | --- | --- |
| 400 | nginx's 400 page | a request line or header nginx cannot parse; HTTP/1.1 without `Host`, two `Host`s; a bad `Content-Length`; `Content-Length` with `Transfer-Encoding` | none | 400 | `client sent ...`, `info` |
| 400, from 494 | the page "400 Request Header Or Cookie Too Large" | a header line over one large buffer; the whole header over all of them; more than `max_headers` lines | `large_client_header_buffers`, `max_headers` | 400 | `client sent too long header line`, `too large request`, `too many header lines`, `info` |
| 400 | nothing, the client is gone | the body ended before its `Content-Length` | none | 400, 0 bytes | `client prematurely closed connection while reading client request body`, `info` |
| 408 | nothing, the connection is closed | the header not complete in time; a body that stops | `client_header_timeout`, `client_body_timeout` | 408, 0 bytes | `client timed out ... while reading client request headers`, `info`; no line for the body |
| 413 | nginx's 413 page, which browsers show badly | a body over the limit, by `Content-Length` or while reading chunks | `client_max_body_size` | 413 | `client intended to send too large body` or `chunked body`, `error` |
| 414 | nginx's 414 page | a request line over one large buffer | `large_client_header_buffers` | 414 | `client sent too long URI`, `info` |
| 431 | never, unless `error_page 494` sends it | the standard code for headers too large | `error_page 494` | 431, when sent | as for 494 |
| 494 | never | nginx's internal code for a header too large, seen only by `error_page` | `error_page 494` | written as 400 | as above |
| 499 | nothing, the client left | the client closed the connection before nginx sent the header | none | 499 | `client prematurely closed connection`, `info` |

```console runnable
$ sudo rm /etc/nginx/conf.d/headers.conf; sudo nginx -s reload
```

The reset puts `default.conf` back; the tasks below listen on ports of their own.

```mistakes
- **Raising `large_client_header_buffers` in a name-based server.** The header is read with the default server's values; set it at `http` level or in the default server.
- **Searching the access log for 494.** It is never written; look for 400 and the error log's `too long header line`, `too large request` or `too many header lines`.
- **Raising `client_header_buffer_size` to fix a 414 or a big cookie.** The limits are those of one large buffer and their number; the small buffer only decides when the large ones start.
- **Setting `max_headers` as low as a real browser.** Browsers and proxies in front add headers; leave room.
- **Expecting nginx to send 431.** It has no such code of its own; catch 494 with `error_page` if clients should see it.
- **Tuning `connection_pool_size` and `request_pool_size`.** The docs say they should not generally be used.
```

## Practice

```quiz
id: hd-414
question: "With the defaults, a client sends a request line of 10 KB. What does it get?"
options:
  - "400 Request Header Or Cookie Too Large"
  - text: "414 Request-URI Too Large"
    correct: true
  - "431 Request Header Fields Too Large"
  - "413 Request Entity Too Large"
explain: "A request line must fit in one large_client_header_buffers buffer, 8k by default."
```

```quiz
id: hd-494
question: "A browser sends a 12 KB cookie. What does the access log say?"
options:
  - "494"
  - "431"
  - text: "400"
    correct: true
  - "414"
explain: "nginx uses 494 inside, for error_page; with no error_page for it, the page and the status are 400."
```

```quiz
id: hd-total
question: "Which request does `large_client_header_buffers 4 8k;` refuse?"
options:
  - "A request with 30 header lines of 100 bytes"
  - text: "A request with six header lines of 7 KB each"
    correct: true
  - "A request with one header line of 7.5 KB"
  - "A request with a 6 KB request line"
explain: "Each line fits, but they need six 8k buffers and four are allowed: client sent too large request."
```

```quiz
id: hd-max
question: "`max_headers 50;` and a request with 51 header lines. What happens?"
options:
  - "nginx ignores the 51st line"
  - text: "400, with client sent too many header lines in the error log"
    correct: true
  - "431"
  - "nothing: the limit is per kilobyte"
explain: "max_headers (1.29.8) counts header lines; the 51st reaches the limit and the request is refused with the 494 page as 400."
```

```quiz
id: hd-431
question: "How can nginx answer a header that is too large with 431?"
options:
  - "`large_client_header_buffers 4 8k 431;`"
  - text: "`error_page 494 = @named;` and a named location with `return 431 ...;`"
    correct: true
  - "`error_page 400 =431;`"
  - "It cannot"
explain: "error_page sees the internal code 494 before nginx turns it into 400; catching 400 would catch every other 400 too."
```

```quiz
id: hd-default
question: "Port 80 has a default server and a server for `app.test` with `large_client_header_buffers 4 32k;`. A request for `app.test` has a 20 KB cookie. What happens?"
options:
  - "It passes: the app.test server allows 32k"
  - text: "It can fail with 400: the header is read with the default server's buffers, 8k"
    correct: true
  - "It always fails with 414"
  - "nginx -t refuses the configuration"
explain: "The docs say the value from the default server can be used; set it at http level or in the default server."
```

```task
id: hd-limits
title: Room for long URLs and cookies
goal: |
  Write `/etc/nginx/conf.d/big-headers.conf` with a server on port 8095 (no other server uses it) that answers every request with `ok` and a newline, accepts request lines and header lines up to 16 kilobytes, and refuses requests with more than 30 header lines. Reload.
hints:
  - "`large_client_header_buffers 4 16k;` sets the size of one large buffer, the limit for one line."
  - "`max_headers 30;` (1.29.8)."
  - "The server is the only one on 8095, so its values are the default server's."
checks:
  - name: nginx answers on 8095
    run: curl -sS -m 10 http://127.0.0.1:8095/ 2>&1
    expect: ok
    within: 30
  - name: A 12000-byte path passes and a 20000-byte one gets 414
    run: for n in 12000 20000; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' "http://127.0.0.1:8095/$(head -c $n /dev/zero | tr '\0' a)" 2>&1; done
    expect: 200 414
  - name: A 12000-byte cookie passes and a 20000-byte one gets 400
    run: |
      for n in 12000 20000; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' -H "Cookie: c=$(head -c $n /dev/zero | tr '\0' a)" http://127.0.0.1:8095/ 2>&1; done
    expect: 200 400
  - name: 30 header lines pass and 31 get 400
    run: |
      set --; for i in $(seq 27); do set -- "$@" -H "X-H-$i: $i"; done; curl -sS -m 10 -o /dev/null -w '%{http_code} ' "$@" http://127.0.0.1:8095/ 2>&1; set -- "$@" -H "X-H-28: 28"; curl -sS -m 10 -o /dev/null -w '%{http_code}' "$@" http://127.0.0.1:8095/ 2>&1
    expect: 200 400
solution: |
  sudo tee /etc/nginx/conf.d/big-headers.conf > /dev/null <<'EOF'
  server {
      listen 8095;
      default_type text/plain;
      large_client_header_buffers 4 16k;
      max_headers 30;
      location / { return 200 "ok\n"; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: hd-431-code
title: Send the standard code
goal: |
  Write `/etc/nginx/conf.d/code431.conf` with a server on port 8097 (no other server uses it) that answers every request with `ok` and a newline, as `text/plain`, and answers a request whose header is too large for its buffers with status 431 and the text `header too large` and a newline. Reload.
hints:
  - "nginx calls a header that is too large 494 inside, and `error_page` can catch that code."
  - "`error_page 494 = @big;` and `location @big { return 431 \"header too large\\n\"; }`"
checks:
  - name: nginx answers ok on 8097
    run: curl -sS -m 10 http://127.0.0.1:8097/ 2>&1
    expect: ok
    within: 30
  - name: A 20000-byte cookie gets 431
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' -H "Cookie: c=$(head -c 20000 /dev/zero | tr '\0' a)" http://127.0.0.1:8097/ 2>&1
    expect: "431"
  - name: Its body says header too large
    run: |
      curl -sS -m 10 -H "Cookie: c=$(head -c 20000 /dev/zero | tr '\0' a)" http://127.0.0.1:8097/ 2>&1
    expect: header too large
  - name: A long URL still gets 414
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' "http://127.0.0.1:8097/$(head -c 9000 /dev/zero | tr '\0' a)" 2>&1
    expect: "414"
solution: |
  sudo tee /etc/nginx/conf.d/code431.conf > /dev/null <<'EOF'
  server {
      listen 8097;
      default_type text/plain;
      error_page 494 = @big;
      location / { return 200 "ok\n"; }
      location @big { return 431 "header too large\n"; }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
