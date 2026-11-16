---
id: streams-frames-and-limits
title: "Streams, frames and limits"
summary: "Six slow requests take one second over one HTTP/2 connection and six over HTTP/1.1 pipelining: measure it with h2load, and read what HPACK saves. Then look at the frames nginx sends with nghttp, SETTINGS, WINDOW_UPDATE and DATA, and set what they carry: http2_max_concurrent_streams, http2_body_preread_size, http2_chunk_size and http2_recv_buffer_size. End HTTP/2 connections with keepalive_requests and keepalive_timeout, the directives that replaced the obsolete http2_* ones, and know the RFC 9218 priorities of 1.31.7 and the headers 1.31.0 refuses."
minutes: 40
objectives:
  - "Measure multiplexing against HTTP/1.1 pipelining and parallel connections with `h2load`, and read every line of its report"
  - "Read HPACK's header savings in h2load's traffic line"
  - "Read the SETTINGS, WINDOW_UPDATE, HEADERS and DATA frames nginx sends, with `nghttp -nv`"
  - "Set `http2_max_concurrent_streams`, `http2_body_preread_size`, `http2_chunk_size` and `http2_recv_buffer_size`, and see each one on the wire"
  - "End HTTP/2 connections with `keepalive_requests` and `keepalive_timeout`, and replace the obsolete `http2_*` directives"
  - "Say what the RFC 9218 priorities (1.31.7) and the 1.31.0 header rules change"
sources:
  - title: "nginx: ngx_http_v2_module"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
  - title: "nginx: http2_max_concurrent_streams"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_concurrent_streams
  - title: "nginx: http2_body_preread_size"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_body_preread_size
  - title: "nginx: http2_chunk_size"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_chunk_size
  - title: "nginx: http2_recv_buffer_size"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_recv_buffer_size
  - title: "nginx: keepalive_requests"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_requests
  - title: "nginx: CHANGES (RFC 9218 in 1.31.7, connection-specific headers in 1.31.0)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/v2/ngx_http_v2.c (SETTINGS, REFUSED_STREAM and GOAWAY)"
    url: https://github.com/nginx/nginx/blob/master/src/http/v2/ngx_http_v2.c
  - title: "nginx source: src/http/v2/ngx_http_v2_module.c (the obsolete directives)"
    url: https://github.com/nginx/nginx/blob/master/src/http/v2/ngx_http_v2_module.c
  - title: "h2load(1)"
    url: https://nghttp2.org/documentation/h2load.1.html
  - title: "nghttp(1)"
    url: https://nghttp2.org/documentation/nghttp.1.html
  - title: "RFC 9113: HTTP/2"
    url: https://www.rfc-editor.org/rfc/rfc9113.html
  - title: "RFC 9218: Extensible Prioritization Scheme for HTTP"
    url: https://www.rfc-editor.org/rfc/rfc9218.html
resources:
  - title: "nghttp2.org: h2load how-to"
    url: https://nghttp2.org/documentation/h2load-howto.html
    kind: guide
    note: "More of h2load's options, including timing scripts and rate modes."
---

## A back end that is slow on purpose

Multiplexing shows when responses take time. `labapp`'s `/slow?s=1` answers after one second; nginx passes `/slow` to it and serves files from `~/lab/site` itself:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081

$ nlab cert www.example.test
/home/learner/lab/certs/www.example.test.crt and www.example.test.key for www.example.test, signed by the lab CA /etc/nlab/ca/ca.crt

$ mkdir -p ~/lab/site && echo hello > ~/lab/site/index.html && python3 -c 'import sys; sys.stdout.write("a" * 20000)' > ~/lab/site/20k.txt && wc -c ~/lab/site/20k.txt
20000 /home/learner/lab/site/20k.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/streams.conf > /dev/null <<'EOF'
log_format streams '$connection $connection_requests $server_protocol "$request" $status $request_time';

server {
    listen 443 ssl;
    server_name www.example.test;
    ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
    http2 on;
    access_log /var/log/nginx/streams.log streams;
    root /home/learner/lab/site;

    location /slow {
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`log_format streams`** logs, per request, the connection's serial number, `$connection`, the request's place on it, `$connection_requests`, the protocol, the request line, the status and `$request_time`, the seconds from the first byte of the request to the log line ([[logging]]).
- **`proxy_pass http://127.0.0.1:8081;`** hands `/slow` requests to app1; [[reverse-proxy-basics]] teaches it. nginx talks HTTP/1.1 to the back end whatever the client spoke, one back-end connection per request in flight.
- **`http2 on;`** and the two `ssl_certificate` lines are the previous lesson's.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 https://www.example.test/ 2>/dev/null | grep -qx hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -w '%{http_version}\n' https://www.example.test/
hello
2
```

## Six slow requests, three ways

[h2load](https://nghttp2.org/documentation/h2load.1.html) is nghttp2's load tool; it speaks HTTP/2 by default and HTTP/1.1 with `--h1`. Six requests over one connection, all six in flight at once:

```console runnable
$ h2load -n 6 -c 1 -m 6 'https://www.example.test/slow?s=1' | grep -E '^(Application protocol|finished in|requests:|status codes:)'
Application protocol: h2
finished in 1.01s, 5.94 req/s, 2.35KB/s
requests: 6 total, 6 started, 6 done, 6 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 6 2xx, 0 3xx, 0 4xx, 0 5xx

$ tail -n 6 /var/log/nginx/streams.log
7 3 HTTP/2.0 "GET /slow?s=1 HTTP/2.0" 200 1.004
7 1 HTTP/2.0 "GET /slow?s=1 HTTP/2.0" 200 1.005
7 2 HTTP/2.0 "GET /slow?s=1 HTTP/2.0" 200 1.005
7 5 HTTP/2.0 "GET /slow?s=1 HTTP/2.0" 200 1.005
7 4 HTTP/2.0 "GET /slow?s=1 HTTP/2.0" 200 1.005
7 6 HTTP/2.0 "GET /slow?s=1 HTTP/2.0" 200 1.005
```
<!-- capture: about 1 s in all; six lines with one connection number and requests 1 to 6 in the order they finished; the numbers vary -->

- **`-n 6`**: "Number of requests across all clients"; **`-c 1`**: "Number of concurrent clients", here one client and so one connection; **`-m 6`**: "Max concurrent streams to issue per session", six at once.
- **`Application protocol: h2`**: what ALPN chose. h2load also prints the TLS version, cipher and key exchange, which the `grep` leaves out.
- **`finished in 1.01s`**: six one-second requests in a second, with the rate it makes and the bytes per second.
- **`requests:`**: `total` asked for, `started`, `done`, `succeeded` with a 2xx or 3xx, `failed` (errors and other statuses), `errored` (a subset of failed: network and stream errors) and `timeout`.
- **`status codes:`** counts the responses by class.
- **The log**: one connection, number 7, carried requests 1 to 6, all finished after a second, in whatever order the back end answered.

The same six over HTTP/1.1, still one connection and six requests sent at once:

```console runnable
$ h2load --h1 -n 6 -c 1 -m 6 'https://www.example.test/slow?s=1' | grep -E '^(Application protocol|finished in|requests:)'
Application protocol: http/1.1
finished in 6.02s, 1.00 req/s, 0.40KB/s
requests: 6 total, 6 started, 6 done, 6 succeeded, 0 failed, 0 errored, 0 timeout

$ tail -n 6 /var/log/nginx/streams.log | cut -d ' ' -f 1-3,7
9 1 HTTP/1.1 1.003
9 2 HTTP/1.1 1.002
9 3 HTTP/1.1 1.002
9 4 HTTP/1.1 1.003
9 5 HTTP/1.1 1.002
9 6 HTTP/1.1 1.002
```
<!-- capture: about 6 s in all, one connection, requests in order, each about 1 s -->

- **`--h1`**: "Short hand for `--alpn-list=http/1.1` `--no-tls-proto=http/1.1`", HTTP/1.1 only.
- **`-m 6`** over HTTP/1.1 means pipelining: h2load writes all six requests at once. HTTP/1.1 responses must come back in order, so nginx answers them one after the other.
- **`finished in 6.02s`**, while **each `$request_time` is a second**: nginx starts timing a pipelined request when it starts reading it, after the one before has been answered. The waiting in line, head-of-line blocking, shows in the total and in no log line.

What browsers do instead is open more connections:

```console runnable
$ h2load --h1 -n 6 -c 6 -m 1 'https://www.example.test/slow?s=1' | grep -E '^(finished in|requests:)'; tail -n 6 /var/log/nginx/streams.log | cut -d ' ' -f 1-3 | sort -n
finished in 1.01s, 5.93 req/s, 2.36KB/s
requests: 6 total, 6 started, 6 done, 6 succeeded, 0 failed, 0 errored, 0 timeout
10 1 HTTP/1.1
11 1 HTTP/1.1
12 1 HTTP/1.1
13 1 HTTP/1.1
14 1 HTTP/1.1
15 1 HTTP/1.1
```
<!-- capture: about 1 s, six connections each with one request; the numbers vary -->

A second again, at the price of six TCP connections and six TLS handshakes. HTTP/2 got the same second from one. On loopback each handshake is cheap; across an ocean, each costs round trips, and each connection starts with a small congestion window.

## HPACK: headers sent as indexes

h2load's `traffic` line counts the header bytes on the wire. A hundred small requests over each protocol:

```console runnable
$ h2load -n 100 -c 1 https://www.example.test/ | grep '^traffic:'; h2load --h1 -n 100 -c 1 https://www.example.test/ | grep '^traffic:'
traffic: 4.35KB (4459) total, 2.59KB (2653) headers (space savings 81.24%), 600B (600) data
traffic: 23.83KB (24400) total, 23.24KB (23800) headers (space savings 0.00%), 600B (600) data
```
<!-- capture: HTTP/2's header bytes are a fraction of HTTP/1.1's; the exact numbers and percentage vary -->

- **`total`**: application bytes received, after decryption.
- **`headers`**: bytes of response headers as they travelled, HPACK-compressed for HTTP/2.
- **`space savings`**: "(1 - headers / decompressed_headers) * 100". HTTP/1.1 sends headers as text every time: 0%.
- **`data`**: the bodies, `hello` and a newline a hundred times.

HPACK keeps a table of headers already sent on the connection, on both sides. The first response sends `server: nginx/1.31.8`, `content-type: text/html` and the rest in full; later responses send a byte or two each, an index into that table. Only what changed, such as `date` once a second, is sent again. The savings are per connection, which is one more reason HTTP/2 keeps one connection open.

## The frames nginx sends

`nghttp`, the HTTP/2 client in the same package as h2load, prints every frame with `-v`; `-n` throws the body away:

```console runnable
$ nghttp -nv https://www.example.test/20k.txt | grep -A 5 'recv SETTINGS frame <length=24'; nghttp -nv https://www.example.test/20k.txt | grep -A 1 'recv WINDOW_UPDATE'
[  0.004] recv SETTINGS frame <length=24, flags=0x00, stream_id=0>
          (niv=4)
          [SETTINGS_MAX_CONCURRENT_STREAMS(0x03):128]
          [SETTINGS_INITIAL_WINDOW_SIZE(0x04):65536]
          [SETTINGS_MAX_FRAME_SIZE(0x05):16777215]
          [SETTINGS_NO_RFC7540_PRIORITIES(0x09):1]
[  0.004] recv WINDOW_UPDATE frame <length=4, flags=0x00, stream_id=0>
          (window_size_increment=2147418112)
```
<!-- capture: the four settings and the increment; times vary -->

- **`[  0.004]`**: seconds since nghttp started. **`recv`**: a frame nghttp received; `send` lines are its own.
- **`SETTINGS frame <length=24, flags=0x00, stream_id=0>`**: settings belong to the connection, stream 0; four settings of six bytes each; flags `0x00`, not an acknowledgement.
- **`SETTINGS_MAX_CONCURRENT_STREAMS:128`**: `http2_max_concurrent_streams`, how many streams the client may have open at once.
- **`SETTINGS_INITIAL_WINDOW_SIZE:65536`**: `http2_body_preread_size`, 64k: how many bytes of request body a client may send on each stream before nginx's flow control stops it.
- **`SETTINGS_MAX_FRAME_SIZE:16777215`**: the largest frame nginx accepts, the protocol's maximum, 2^24 - 1.
- **`SETTINGS_NO_RFC7540_PRIORITIES:1`**: nginx ignores the old priority signals, as below.
- **`WINDOW_UPDATE` on stream 0, `2147418112`**: nginx opens the connection's own receive window from the protocol's start value of 65535 to its maximum, 2^31 - 1: the per-stream windows are the limit that matters.

The response to one request, stream 1, the first odd number:

```console runnable
$ nghttp -nv https://www.example.test/20k.txt | grep -E 'recv \(stream_id=1\)|recv DATA frame'
[  0.005] recv (stream_id=1) :status: 200
[  0.005] recv (stream_id=1) server: nginx/1.31.8
[  0.005] recv (stream_id=1) date: Mon, 16 Nov 2026 12:00:00 GMT
[  0.005] recv (stream_id=1) content-type: text/plain
[  0.005] recv (stream_id=1) content-length: 20000
[  0.005] recv (stream_id=1) last-modified: Mon, 16 Nov 2026 11:59:30 GMT
[  0.005] recv (stream_id=1) etag: "6919bc72-4e20"
[  0.005] recv (stream_id=1) accept-ranges: bytes
[  0.005] recv DATA frame <length=8192, flags=0x00, stream_id=1>
[  0.005] recv DATA frame <length=8192, flags=0x00, stream_id=1>
[  0.005] recv DATA frame <length=3616, flags=0x01, stream_id=1>
```
<!-- capture: the header names in lower case, three DATA frames of 8192, 8192 and 3616 with END_STREAM (0x01) on the last; dates and ETag vary -->

- **`:status: 200`** is the status line, a pseudo-header; every other name is lower case.
- **Three DATA frames**: 8192 + 8192 + 3616 = 20000. nginx cut the body into chunks of `http2_chunk_size`, 8k by default.
- **`flags=0x01`**, END_STREAM, on the last: the response is complete and the stream closes.

## The limits, one by one

| Directive | Default | Context | What it sets |
| --- | --- | --- | --- |
| `http2_max_concurrent_streams number;` | 128 | `http`, `server` | "the maximum number of concurrent HTTP/2 streams in a connection" |
| `http2_body_preread_size size;` (1.11.0) | 64k | `http`, `server` | "the size of the buffer per each request in which the request body may be saved before it is started to be processed" |
| `http2_chunk_size size;` | 8k | `http`, `server`, `location` | "the maximum size of chunks into which the response body is sliced" |
| `http2_recv_buffer_size size;` | 256k | `http` | "the size of the per worker input buffer" |

**`http2_chunk_size`**: the docs' trade-off is "A too low value results in higher overhead. A too high value impairs prioritization due to HOL blocking": a big frame of one stream holds the connection while frames of other streams wait. Zero is refused ("the http2 chunk size cannot be zero"); a frame is also never larger than the client's own SETTINGS_MAX_FRAME_SIZE, 16384 unless it asks for more.

**`http2_body_preread_size`** is sent as the initial window, so a client can start an upload at once without waiting for nginx; once the request reaches a handler that reads the body, such as `proxy_pass`, nginx opens the window with WINDOW_UPDATE frames as it reads. The value cannot exceed 2^31 - 1 ("the maximum body preread buffer size is ...").

**`http2_recv_buffer_size`** is one buffer per worker, shared by all its HTTP/2 connections, into which nginx reads from the sockets; it is set only in `http`, and a value of 16 bytes or less is "too small". The default rarely needs a change.

**`http2_max_concurrent_streams`** protects memory: each open stream is a request in progress. Set it low to see what a client meets:

```console runnable
$ sudo sed -i -e 's/^    http2 on;$/&\n    http2_max_concurrent_streams 2;\n    error_log \/var\/log\/nginx\/error.log info;/' /etc/nginx/conf.d/streams.conf; sudo nginx -t 2>&1 | tail -n 1; sudo nginx -s reload
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until nghttp -nv https://www.example.test/ 2>/dev/null | grep -q 'MAX_CONCURRENT_STREAMS(0x03):2]' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; h2load -n 6 -c 1 -m 6 'https://www.example.test/slow?s=1' | grep -E '^(finished in|requests:)'; grep -o 'concurrent streams exceeded [0-9]*' /var/log/nginx/error.log | sort | uniq -c
finished in 1.01s, 1.98 req/s, 0.80KB/s
requests: 6 total, 6 started, 6 done, 2 succeeded, 4 failed, 4 errored, 0 timeout
      4 concurrent streams exceeded 2
```
<!-- capture: two succeed and four are refused with "concurrent streams exceeded 2" at info; the split may differ if h2load reads the SETTINGS sooner -->

- **The `sed`** adds two lines after `http2 on;`: the limit, and an `info` error log for this server, the level where nginx reports refused streams.
- **The loop** asks with nghttp until the new workers' SETTINGS say 2.
- **`2 succeeded, 4 failed, 4 errored`**: h2load sent its six requests right after the TLS handshake, before nginx's SETTINGS had arrived; that is allowed, since until then a client only knows the protocol's start value, unlimited, and nghttp2 itself sends up to 100. nginx accepted two streams and refused the four others with RST_STREAM and the code REFUSED_STREAM.
- **`concurrent streams exceeded 2`**, at `info`, once per refused stream.

RFC 9113 section 8.7 makes REFUSED_STREAM a promise that the request was not processed, so a client may send it again, and browsers do. A client that waits for the SETTINGS or keeps within them never sees one:

```console runnable
$ h2load -n 6 -c 1 -m 2 'https://www.example.test/slow?s=1' | grep -E '^(finished in|requests:)'
finished in 3.02s, 1.99 req/s, 0.79KB/s
requests: 6 total, 6 started, 6 done, 6 succeeded, 0 failed, 0 errored, 0 timeout
```
<!-- capture: about 3 s, all six succeed -->

Two at a time, three seconds. The default, 128, is more than any page needs at once, and browsers open no more than the server allows; lower it when memory per connection matters more, as for API clients that open hundreds of streams.

## Ending HTTP/2 connections

Since 1.19.7 the HTTP/2 module has no timeouts or request limits of its own: the core module's keep-alive directives govern HTTP/2 connections too ([[connections-and-limits]]). The old ones are still accepted, with a warning:

| Obsolete since 1.19.7 | Use instead |
| --- | --- |
| `http2_idle_timeout` (3m) | `keepalive_timeout`, the idle time between requests |
| `http2_max_requests` (1000) | `keepalive_requests`, requests per connection |
| `http2_recv_timeout` (30s) | `client_header_timeout`, the wait for more data |
| `http2_max_field_size` (4k) | `large_client_header_buffers` |
| `http2_max_header_size` (16k) | `large_client_header_buffers` |

```console runnable
$ printf 'http2_idle_timeout 3m;\nhttp2_max_requests 500;\nhttp2_recv_timeout 30s;\n' | sudo tee /etc/nginx/conf.d/old-h2.conf > /dev/null; sudo nginx -t 2>&1 | grep warn; sudo rm /etc/nginx/conf.d/old-h2.conf
nginx: [warn] the "http2_idle_timeout" directive is obsolete, use the "keepalive_timeout" directive instead in /etc/nginx/conf.d/old-h2.conf:1
nginx: [warn] the "http2_max_requests" directive is obsolete, use the "keepalive_requests" directive instead in /etc/nginx/conf.d/old-h2.conf:2
nginx: [warn] the "http2_recv_timeout" directive is obsolete, use the "client_header_timeout" directive instead in /etc/nginx/conf.d/old-h2.conf:3
```
<!-- capture: the three warnings and their line numbers -->

- **`printf '...\n...' | sudo tee`** writes three lines into a file in `conf.d`, at `http` level, where all three were allowed.
- **`grep warn`** keeps the warnings; the test still passes, and the file goes again with `rm`.

The source, [ngx_http_v2_module.c](https://github.com/nginx/nginx/blob/master/src/http/v2/ngx_http_v2_module.c), maps each old name to its replacement and otherwise ignores it: the value written is not used, so a configuration that still says `http2_idle_timeout 10m;` gets the 65 seconds of `keepalive_timeout` in the stock `nginx.conf`.

`keepalive_requests` on an HTTP/2 connection counts streams. When a new stream reaches the limit, nginx sends GOAWAY, "no new streams after this one", serves the streams it has, and closes; [ngx_http_v2.c](https://github.com/nginx/nginx/blob/master/src/http/v2/ngx_http_v2.c) checks `keepalive_timeout 0`, `keepalive_requests` and `keepalive_time` at each new stream. curl's `%{num_connects}` shows when a transfer needed a new connection:

```console runnable
$ sudo sed -i 's/^    http2_max_concurrent_streams 2;$/    keepalive_requests 3;/' /etc/nginx/conf.d/streams.conf; sudo nginx -t 2>&1 | tail -n 1; sudo nginx -s reload
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until nghttp -nv https://www.example.test/ 2>/dev/null | grep -q 'MAX_CONCURRENT_STREAMS(0x03):128]' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; u=https://www.example.test/; curl -sS -m 10 -w '%{num_connects} ' -o /dev/null $u -o /dev/null $u -o /dev/null $u -o /dev/null $u -o /dev/null $u; echo
1 0 0 1 0
```

- **Five URLs, one curl**, each with its own `-o /dev/null`: curl reuses its HTTP/2 connection while it can.
- **`1 0 0 1 0`**: the first transfer connected; the second and third reused the connection; the third was the third stream, so nginx sent GOAWAY with it, and the fourth transfer had to connect again.

The default of 1000 exists because "closing connections periodically is necessary to free per-connection memory allocations", as the obsolete `http2_max_requests` entry explains.

## Priorities and refused headers

A client can tell the server which responses matter most. RFC 7540 did it with a tree of stream dependencies that few implementations got right; [RFC 9218](https://www.rfc-editor.org/rfc/rfc9218.html) replaced it with a `priority` header, `u=0` to `u=7` for urgency (3 by default) and `i` for responses that are useful in pieces, such as progressive images. CHANGES for 1.31.7: "Change: the ngx_http_v2_module now uses the RFC 9218 prioritization scheme, and RFC 7540 priority signals are ignored." That is the `SETTINGS_NO_RFC7540_PRIORITIES:1` above, which RFC 9218 section 2.1 defines. nghttp's `--extpri` sets the header; browsers already send it, `u=0` for the page itself.

CHANGES for 1.31.0: "Change: now nginx rejects HTTP/2 and HTTP/3 requests with the "Connection", "Proxy-Connection", "Keep-Alive", "Transfer-Encoding", "Upgrade" header lines, and "TE" with any value other than "trailers"." RFC 9113 section 8.2.2 calls a message with such connection-specific fields malformed. A well-behaved client never sends them, curl drops them by itself, and a request that has one is answered 400.

```mistakes
- **Benchmarking HTTP/2 with HTTP/1.1 tools.** `ab` and `wrk` speak HTTP/1.1 only; use h2load and say which protocol and how many streams.
- **Reading `$request_time` as the time a client waited.** A pipelined request waits in line before its timer starts.
- **Setting `http2_max_concurrent_streams` very low.** Clients that send before they read the SETTINGS get refused streams.
- **Keeping `http2_idle_timeout` or `http2_max_requests`.** They are ignored with a warning; set `keepalive_timeout` and `keepalive_requests`.
- **Putting `http2_recv_buffer_size` in a server.** It is set once, in `http`, per worker.
- **Raising `http2_chunk_size` to speed up downloads.** Big frames delay other streams, and the client's frame size caps them anyway.
```

## Practice

```quiz
id: sf-pipeline
question: "Six one-second requests are pipelined on one HTTP/1.1 connection. What do the access log and the client see?"
options:
  - "Six request times of 6 s, and 6 s in all"
  - text: "Six request times of about 1 s, and about 6 s in all"
    correct: true
  - "Six request times of 1 s, and 1 s in all"
  - "nginx refuses pipelined requests"
explain: "Each request's timer starts when nginx starts reading it, after the previous response; the wait in line is invisible in the log."
```

```quiz
id: sf-preread
question: "What does a client learn from nginx's SETTINGS_INITIAL_WINDOW_SIZE?"
options:
  - "The response chunk size"
  - text: "How many bytes of request body it may send on each stream before nginx's flow control stops it: `http2_body_preread_size`"
    correct: true
  - "The number of streams it may open"
  - "The size of nginx's per-worker buffer"
explain: "64k by default, sent as 65536."
```

```quiz
id: sf-refused
question: "With `http2_max_concurrent_streams 2;`, a client sends six requests before it has read nginx's SETTINGS. What happens to the extra four?"
options:
  - "They wait in nginx until a stream is free"
  - text: "nginx resets them with REFUSED_STREAM, and the client may send them again"
    correct: true
  - "nginx closes the connection with GOAWAY"
  - "They are answered 429"
explain: "REFUSED_STREAM promises the request was not processed; nginx logs 'concurrent streams exceeded' at info."
```

```quiz
id: sf-chunk
question: "A 20000-byte file is sent over HTTP/2 with the default `http2_chunk_size`. Which DATA frames does the client receive?"
options:
  - "One of 20000 bytes"
  - "Two of 16384 and 3616 bytes"
  - text: "8192, 8192 and 3616 bytes, the last with END_STREAM"
    correct: true
  - "Five of 4096 bytes"
explain: "The default chunk is 8k; the client's frame size limit, 16384, would cap a larger one."
```

```quiz
id: sf-obsolete
question: "`http2_max_requests 50;` is in a configuration running on nginx 1.31.8. What happens?"
options:
  - "Each HTTP/2 connection is closed after 50 requests"
  - text: "nginx warns that it is obsolete and ignores it; `keepalive_requests` decides"
    correct: true
  - "nginx refuses to start"
  - "It overrides keepalive_requests for HTTP/2"
explain: "Obsolete since 1.19.7."
```

```quiz
id: sf-hpack
question: "Why does HPACK save more the longer a connection lives?"
options:
  - text: "Both sides keep a table of headers already sent on that connection, so repeated headers become small indexes"
    correct: true
  - "It compresses bodies too"
  - "It caches responses"
  - "It removes the Date header"
explain: "The table is per connection; a new connection starts it again."
```

```task
id: sf-tune
title: Tune an HTTP/2 server
goal: |
  The certificate `/home/learner/lab/certs/www.example.test.crt` (and its `.key`) and the folder `/home/learner/lab/site`, with a 10000-byte `10k.txt`, are ready, and the setup removed this lesson's `streams.conf`, whose server has the same name. Write `/etc/nginx/conf.d/tuned.conf` with an HTTPS server on port 443 for `www.example.test` that serves that folder over HTTP/2 and:

  - lets a client have at most 32 streams open at once;
  - lets it send 128 kilobytes of request body per stream before nginx reads it;
  - cuts response bodies into DATA frames of 4 kilobytes;
  - closes each connection after its second request.

  Reload.
hints:
  - "`http2_max_concurrent_streams 32;`, `http2_body_preread_size 128k;`, `http2_chunk_size 4k;`"
  - "Requests per connection are `keepalive_requests`, which HTTP/2 uses since 1.19.7."
  - "Look at the result with `nghttp -nv https://www.example.test/10k.txt`."
setup: |
  nlab cert www.example.test > /dev/null
  mkdir -p /home/learner/lab/site
  python3 -c 'import sys; sys.stdout.write("a" * 10000)' > /home/learner/lab/site/10k.txt
  if [ -e /etc/nginx/conf.d/streams.conf ]; then sudo rm -f /etc/nginx/conf.d/streams.conf; sudo nginx -s reload; fi
checks:
  - name: The file is served over HTTP/2
    run: curl -sS -m 10 -o /dev/null -w '%{http_version} %{size_download}' https://www.example.test/10k.txt 2>&1
    expect: "2 10000"
    within: 30
  - name: nginx's SETTINGS carry 32 streams and a 128k window
    run: timeout 10 nghttp -nv https://www.example.test/10k.txt 2>&1 | awk '/ recv SETTINGS frame/ {f=1; next} /^\[/ {f=0} f' | grep -o -E 'SETTINGS_(MAX_CONCURRENT_STREAMS|INITIAL_WINDOW_SIZE)\(0x0[34]\):[0-9]+'
    expect: |
      SETTINGS_MAX_CONCURRENT_STREAMS(0x03):32
      SETTINGS_INITIAL_WINDOW_SIZE(0x04):131072
  - name: DATA frames are 4096 bytes
    run: timeout 10 nghttp -nv https://www.example.test/10k.txt 2>&1 | grep -o 'recv DATA frame <length=[0-9]*' | head -n 1
    expect: "recv DATA frame <length=4096"
  - name: The third request needs a new connection
    run: u=https://www.example.test/10k.txt; curl -sS -m 10 -w '%{num_connects}' -o /dev/null $u -o /dev/null $u -o /dev/null $u 2>&1
    expect: "101"
solution: |
  sudo tee /etc/nginx/conf.d/tuned.conf > /dev/null <<'EOF'
  server {
      listen 443 ssl;
      server_name www.example.test;
      ssl_certificate     /home/learner/lab/certs/www.example.test.crt;
      ssl_certificate_key /home/learner/lab/certs/www.example.test.key;
      http2 on;
      http2_max_concurrent_streams 32;
      http2_body_preread_size 128k;
      http2_chunk_size 4k;
      keepalive_requests 2;
      root /home/learner/lab/site;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
