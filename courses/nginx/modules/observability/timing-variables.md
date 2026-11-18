---
id: timing-variables
title: "Request and upstream timing variables"
summary: "nginx measures every request with several clocks: one for the whole request, and three for each attempt at a back end. Learn where each starts and stops, log them with the size, connection and cache variables in a JSON format, and use them to tell a slow back end from a streaming one and from a slow client, read retries and internal redirects in the comma and colon lists, and see why a cache hit has no upstream timing at all."
minutes: 40
objectives:
  - "Say where `$request_time`, `$upstream_connect_time`, `$upstream_header_time` and `$upstream_response_time` start and stop"
  - "Log them with `$request_length`, `$bytes_sent`, `$body_bytes_sent`, `$connection`, `$connection_requests`, `$msec`, `$pipe`, `$upstream_addr`, `$upstream_status` and `$upstream_cache_status` in a JSON format"
  - "Tell a slow back end, a streaming back end and a slow client apart from the timers"
  - "Read a retry in the comma lists and an internal redirect in the colon lists"
  - "Explain why a cache hit has empty upstream fields, and what that does to latency numbers"
sources:
  - title: "nginx: ngx_http_upstream_module, embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "nginx: ngx_http_core_module, embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx: Module ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
resources:
  - title: "nginx source: ngx_http_upstream.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
    kind: reference
    note: "Search for start_time, connect_time and header_time to see where each upstream timer starts and stops."
---

## The clocks

nginx keeps one clock for the request as a whole and three for each attempt it makes at a back end. Every one is in seconds with millisecond resolution.

| Variable | Starts | Stops |
| --- | --- | --- |
| `$request_time` | when nginx reads the first bytes of the request from the client | when the request is logged, after the last byte of the response was handed to the client's socket |
| `$upstream_connect_time` (1.9.1) | when nginx starts connecting to the back end | when the connection is made, TLS handshake included |
| `$upstream_header_time` (1.7.10) | the same moment | when the whole response header has been read from the back end |
| `$upstream_response_time` | the same moment | when the whole response has been read from the back end |

The three upstream clocks share their start, so they nest: connect time is part of header time, and header time is part of response time. Header time is the back end's **time to first byte**; response time minus header time is how long the body took to come. `$request_time` holds all of it, plus what happens on the client's side: a slow upload before the back end is contacted, and a slow download after it is done.

The docs give the rest of the rule ([upstream variables](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables)): "Times of several connections are separated by commas and colons like addresses in the `$upstream_addr` variable." One value per attempt; this lesson makes several.

The other variables in this lesson's log, from the core and log modules:

- **`$request_length`**: "request length (including request line, header, and request body)".
- **`$bytes_sent`** and **`$body_bytes_sent`**: bytes sent to the client, with and without the response header.
- **`$connection`**: "connection serial number", the same for every request on one connection; **`$connection_requests`**: "current number of requests made through a connection", 1 for the first.
- **`$msec`**: "time in seconds with a milliseconds resolution at the time of the log write".
- **`$pipe`**: "`p` if request was pipelined, `.` otherwise".
- **`$upstream_addr`**: the address of each back end tried; **`$upstream_status`**: the status each one gave; **`$upstream_cache_status`**: what the cache did, `MISS`, `BYPASS`, `EXPIRED`, `STALE`, `UPDATING`, `REVALIDATED` or `HIT`.

## A log with every clock

Three back ends:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

A JSON format, as [[logging]] taught it, with the numbers that always have a value left bare and the upstream values in quotes, because they can be empty or lists. Two upstream groups, a location that redirects internally, and a small cache:

```sh runnable
sudo tee /etc/nginx/conf.d/timing.conf > /dev/null <<'EOF'
log_format  timing  escape=json
    '{"msec":$msec,"uri":"$request_uri","status":$status,'
    '"request_time":$request_time,"request_length":$request_length,'
    '"bytes_sent":$bytes_sent,"body_bytes_sent":$body_bytes_sent,'
    '"connection":$connection,"connection_requests":$connection_requests,"pipe":"$pipe",'
    '"upstream_addr":"$upstream_addr","upstream_status":"$upstream_status",'
    '"upstream_connect_time":"$upstream_connect_time",'
    '"upstream_header_time":"$upstream_header_time",'
    '"upstream_response_time":"$upstream_response_time",'
    '"upstream_cache_status":"$upstream_cache_status"}';

upstream apps {
    server  127.0.0.1:8081;
}
upstream flaky {
    server  127.0.0.1:8083 max_fails=0;
    server  127.0.0.1:8081 backup;
}

proxy_cache_path  /var/cache/nginx/timing  levels=1:2  keys_zone=timing:1m  max_size=10m;

server {
    listen       80;
    server_name  api.example.test;
    access_log   /var/log/nginx/timing.json  timing;

    location /app/ {
        proxy_pass  http://apps/;
    }
    location /flaky/ {
        proxy_pass  http://flaky/;
    }
    location = /fallback {
        proxy_pass              http://apps/status/404;
        proxy_intercept_errors  on;
        error_page              404 = @app2;
    }
    location @app2 {
        proxy_pass  http://127.0.0.1:8082;
    }
    location /cached/ {
        proxy_cache  timing;
        proxy_pass   http://apps/;
    }
}
EOF
```

- **`flaky`** tries app3 on 8083 first, and app1 only as a `backup`, used when no primary server works. `max_fails=0` turns off nginx's failure accounting for 8083, so it is never marked unavailable and every request tries it first ([[health-failover-and-affinity]]).
- **`/fallback`** asks app1 for `/status/404`; `proxy_intercept_errors on` lets `error_page` act on the back end's 404, and `= @app2` sends the request to a named location that asks app2, whose status the client gets.
- **`/cached/`** caches what app1 allows: labapp's `/cache?max_age=N` sets `Cache-Control: max-age=N` ([[proxy-caching]]).

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://api.example.test/app/; [ -s /var/log/nginx/timing.json ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null http://api.example.test/app/; tail -n 1 /var/log/nginx/timing.json | jq .
{
  "msec": 1794910200.123,
  "uri": "/app/",
  "status": 200,
  "request_time": 0.002,
  "request_length": 82,
  "bytes_sent": 433,
  "body_bytes_sent": 236,
  "connection": 12,
  "connection_requests": 1,
  "pipe": ".",
  "upstream_addr": "127.0.0.1:8081",
  "upstream_status": "200",
  "upstream_connect_time": "0.000",
  "upstream_header_time": "0.002",
  "upstream_response_time": "0.002",
  "upstream_cache_status": ""
}
```
<!-- capture: one proxied line; times, sizes and the connection number vary -->

A fast back end: everything within a few milliseconds, connect time 0.000. Since 1.29.7, an `upstream {}` group keeps idle connections to its servers by default, so after the first request nginx reuses one and the connect costs nothing. `request_length` 82 is `curl`'s request line and three headers; `bytes_sent` is the body plus about 200 bytes of response header. `upstream_cache_status` is empty: this location has no cache.

## A slow back end, and one that streams

labapp's `/slow?s=1` waits a second before it answers anything; `/stream?n=3&every=1` sends its first line at once and two more a second apart:

```console runnable
$ curl -sS -m 10 -o /dev/null 'http://api.example.test/app/slow?s=1'; curl -sS -m 10 -o /dev/null 'http://api.example.test/app/stream?n=3&every=1'; tail -n 2 /var/log/nginx/timing.json | jq -c '{uri, request_time, upstream_header_time, upstream_response_time}'
{"uri":"/app/slow?s=1","request_time":1.003,"upstream_header_time":"1.002","upstream_response_time":"1.002"}
{"uri":"/app/stream?n=3&every=1","request_time":2.004,"upstream_header_time":"0.001","upstream_response_time":"2.004"}
```
<!-- capture: slow has header time near 1 s; stream has header time near 0 and response time near 2 s -->

Both took a second or more, for different reasons:

- **`/slow`**: header time 1.002. The back end took a second to *start* answering. That is a slow back end: a query, a lock, a full queue.
- **`/stream`**: header time 0.001, response time 2.004. The back end answered at once and then took two seconds to finish. Streaming, a large body being generated, or a long poll looks like this, and a timeout on the time to first byte would never fire for it ([[buffering-timeouts-and-errors]]).

Logging only `$upstream_response_time`, the common choice, cannot tell the two apart.

## A slow client

Now the back end is fast and the client is slow. `curl --limit-rate 1M` reads at most a megabyte per second, and the response is 4,000,000 bytes:

```console runnable
$ curl -sS -m 30 -o /dev/null --limit-rate 1M http://api.example.test/app/bytes/4000000; tail -n 1 /var/log/nginx/timing.json | jq -c '{uri, request_time, upstream_response_time, body_bytes_sent}'; grep 'buffered to a temporary file' /var/log/nginx/error.log | tail -n 1 | cut -c1-150
{"uri":"/app/bytes/4000000","request_time":3.701,"upstream_response_time":"0.031","body_bytes_sent":4000000}
2026/11/17 10:10:12 [warn] 2071#2071: *41 an upstream response is buffered to a temporary file /var/cache/nginx/proxy_temp/1/00/0000000001 while
```
<!-- capture: request_time a few seconds against upstream_response_time a few hundredths; the warn line -->

The back end was done in 31 milliseconds; the client took almost four seconds. With proxy buffering on, the default, nginx read the whole response into memory buffers and, for what did not fit, a temporary file (the `warn` line says so), freeing the back end, and then fed the client at its own pace. **`$request_time` far above `$upstream_response_time` means the time went to the client**, not the back end. Mobile clients on weak networks produce exactly this pattern, and a dashboard of request times alone would blame the back end for it.

A slow upload is the same on the way in. `--limit-rate 200k` sends 800,000 bytes at 200 KB per second to labapp's `POST /upload`:

```console runnable
$ head -c 800000 /dev/zero > ~/lab/body.bin; curl -sS -m 30 --limit-rate 200k --data-binary @$HOME/lab/body.bin http://api.example.test/app/upload; echo; tail -n 1 /var/log/nginx/timing.json | jq -c '{uri, request_time, request_length, upstream_response_time}'
{"bytes": 800000}
{"uri":"/app/upload","request_time":3.912,"request_length":800172,"upstream_response_time":"0.004"}
```
<!-- capture: request_time about 4 s, request_length a little over 800000, upstream time a few ms -->

`$request_length` counts the body, so it is 800,000 plus the request line and headers. The clock started with the first bytes, nginx read the whole body before contacting the back end (request buffering, also on by default), and the back end took four milliseconds. `client_max_body_size`, 1 MB by default, is why the file stops at 800,000 bytes.

## Retries: the comma lists

Stop app3, and ask `flaky`:

```console runnable
$ nlab kill app3; curl -sS -m 10 http://api.example.test/flaky/ | jq -r .app; tail -n 1 /var/log/nginx/timing.json | jq -c '{status, upstream_addr, upstream_status, upstream_connect_time, upstream_header_time, upstream_response_time}'; tail -n 1 /var/log/nginx/error.log | cut -c1-120
app3 stopped
app1
{"status":200,"upstream_addr":"127.0.0.1:8083, 127.0.0.1:8081","upstream_status":"502, 200","upstream_connect_time":"-, 0.000","upstream_header_time":"-, 0.001","upstream_response_time":"0.000, 0.001"}
2026/11/17 10:11:00 [error] 2071#2071: *45 connect() failed (111: Connection refused) while connecting to upstream,
```
<!-- capture: the two-element lists; whether the failed attempt's connect and header times are "-" and its response time 0.000 -->

The client got app1's 200, and nothing in the response says a retry happened. The log does, position by position:

- **`127.0.0.1:8083, 127.0.0.1:8081`**: two attempts, in order.
- **`502, 200`**: the first attempt never got a response, and nginx records 502 for it; the second got 200.
- **`-, 0.000`** and **`-, 0.001`**: a `-` is a clock that never stopped. The first attempt never connected, so it has no connect or header time.
- **`0.000, 0.001`**: response time is recorded for every attempt, failed or not.

Every request now costs a refused connection first. A `", "` in `upstream_status` is the cheapest alert you can write for a failing server hidden behind a working one. One more case from the docs: "If a server cannot be selected, the variable keeps the name of the server group", and `$upstream_status` is 502, which happens when every server of a group is marked unavailable.

## Internal redirects: the colon lists

`/fallback` asks app1, gets a 404, and `error_page` sends the request on to app2, another group:

```console runnable
$ curl -sS -m 10 http://api.example.test/fallback | jq -r .app; tail -n 1 /var/log/nginx/timing.json | jq -c '{status, upstream_addr, upstream_status, upstream_response_time}'
app2
{"status":200,"upstream_addr":"127.0.0.1:8081 : 127.0.0.1:8082","upstream_status":"404 : 200","upstream_response_time":"0.001 : 0.001"}
```
<!-- capture: the " : " separated lists -->

"If an internal redirect from one server group to another happens, initiated by `X-Accel-Redirect` or `error_page`, then the server addresses from different groups are separated by colons." Commas separate retries within one group, ` : ` separates groups. A list can hold both: `502, 200 : 200` is a retry in the first group and then a redirect to a second.

## Connections and pipelining

bash can send two requests in a single write, before reading any answer. HTTP/1.1 calls that **pipelining**:

```console runnable
$ exec 3<>/dev/tcp/127.0.0.1/80; printf 'GET /app/ HTTP/1.1\r\nHost: api.example.test\r\n\r\nGET /app/ HTTP/1.1\r\nHost: api.example.test\r\nConnection: close\r\n\r\n' >&3; timeout 10 cat <&3 > /dev/null; exec 3<&-; tail -n 2 /var/log/nginx/timing.json | jq -c '{connection, connection_requests, pipe}'
{"connection":48,"connection_requests":1,"pipe":"."}
{"connection":48,"connection_requests":2,"pipe":"p"}
```
<!-- capture: same connection number, requests 1 and 2, pipe "." then "p" -->

Same `connection` number, so the same TCP connection; `connection_requests` counts 1 and 2; and the second request is marked `p`, because it was already waiting in nginx's buffer when the first one finished. `Connection: close` on the second makes nginx close afterwards, which ends `cat`. Ordinary keepalive (one request, wait for the answer, the next) gives `connection_requests` 1, 2, 3 with `pipe` `.`. Browsers do not pipeline; seeing `p` in a log usually means a script or a tool. A `connection_requests` that is always 1 means clients or a load balancer in front open a connection per request, which [[performance-tuning]] cares about.

## When the request started

`$msec` is the time of the log write, the end of the request. Its start is `$msec` minus `$request_time`:

```console runnable
$ grep '/app/bytes/4000000' /var/log/nginx/timing.json | tail -n 1 | jq -r '"ended \(.msec | floor | todate), started \(.msec - .request_time | floor | todate)"'
ended 2026-11-17T10:10:12Z, started 2026-11-17T10:10:08Z
```
<!-- capture: the two times, about request_time apart -->

This matters when two logs are lined up: nginx writes a line when a request ends, a back end usually when it starts, so a slow request appears in nginx's log seconds after its line in the back end's.

## Cache hits have no upstream

Ask for a cacheable response twice:

```console runnable
$ for n in 1 2; do curl -sS -m 10 -o /dev/null 'http://api.example.test/cached/cache?max_age=60'; done; tail -n 2 /var/log/nginx/timing.json | jq -c '{upstream_cache_status, upstream_addr, upstream_status, upstream_response_time, request_time}'
{"upstream_cache_status":"MISS","upstream_addr":"127.0.0.1:8081","upstream_status":"200","upstream_response_time":"0.002","request_time":0.002}
{"upstream_cache_status":"HIT","upstream_addr":"","upstream_status":"","upstream_response_time":"","request_time":0.000}
```
<!-- capture: MISS with upstream fields, HIT with all upstream fields empty -->

A `HIT` never contacts a back end, so every upstream field is empty. Two consequences for metrics: latency computed from `upstream_response_time` covers only the misses, so it says how the back end does, not what clients saw; and percentiles from `request_time` mix fast hits with slow misses, so a rising hit ratio makes the median look better while the back end is no faster. Compute both, and split by `upstream_cache_status`.

## Strings in, numbers out

The upstream fields are strings in the log because they can be empty, `-` or lists. Where you read the log, convert them. jq's `tonumber?` gives nothing for what is not a number, and `//` supplies a default:

```console runnable
$ jq -c 'select(.uri == "/flaky/" or .uri == "/fallback") | {uri, upstream_response_time, attempts: (.upstream_response_time | split(", ") | length), last: (.upstream_response_time | split(", ") | last | tonumber? // null)}' /var/log/nginx/timing.json
{"uri":"/flaky/","upstream_response_time":"0.000, 0.001","attempts":2,"last":0.001}
{"uri":"/fallback","upstream_response_time":"0.001 : 0.001","attempts":1,"last":null}
```
<!-- capture: the two lines; /fallback's colon list does not split on ", " and gives null -->

The `/fallback` line shows the trap: its list is separated by ` : `, not `, `, so splitting on commas leaves `0.001 : 0.001`, which is no number. A reader of these fields splits on both. Two more upstream variables are worth knowing for the same log: `$upstream_bytes_received` (1.11.4) and `$upstream_bytes_sent` (1.15.8), the bytes exchanged with each back end, and `$connection_time` (1.19.10), how long the client's connection has been open. `$upstream_queue_time` (1.13.9) measures time in an upstream queue, which only NGINX Plus has.

Which clock answers which question:

| Question | Look at |
| --- | --- |
| Do clients wait? | `request_time` |
| Is the back end slow to start answering? | `upstream_header_time` |
| Is the back end slow to finish? | `upstream_response_time` minus `upstream_header_time` |
| Is connecting slow (TLS, distance, no keepalive)? | `upstream_connect_time` |
| Is the client slow? | `request_time` far above `upstream_response_time` |
| Was a request retried, or redirected? | `, ` or ` : ` in `upstream_status` |
| Did the cache answer? | `upstream_cache_status`, and empty upstream fields |

```console runnable
$ nlab stop
stopped: app1 app2
```
<!-- capture: nlab stop's line with app3 already stopped -->

```mistakes
- **Logging only `$upstream_response_time`.** It cannot tell a slow first byte from a long body; log `$upstream_header_time` too.
- **Blaming the back end for a high `$request_time`.** Compare it with the upstream times: a slow client makes it high on its own.
- **Leaving upstream variables bare in JSON.** They can be empty, `-` or `0.002, 1.003`.
- **Splitting lists on commas only.** An internal redirect separates groups with ` : `.
- **Computing back-end latency from all requests.** Cache hits have no upstream time; filter or split by cache status.
- **Reading `$msec` as the start of the request.** It is the log write; subtract `$request_time`.
```

## Practice

```quiz
id: tv-nest
question: "Which is true of one attempt at a back end?"
options:
  - text: "`$upstream_connect_time` ≤ `$upstream_header_time` ≤ `$upstream_response_time`, since all three start when the attempt starts"
    correct: true
  - text: "The three add up to `$upstream_response_time`"
    why: "They overlap; each includes the one before."
  - text: "`$upstream_header_time` starts when the connection is made"
  - text: "They include the time spent reading the client's body"
    why: "The body is read before the attempt starts, when request buffering is on."
explain: "Header time is time to first byte; response time minus header time is the body."
```

```quiz
id: tv-client
question: "A line has `request_time` 6.2 and `upstream_response_time` \"0.040\". What is slow?"
options:
  - text: "The client: the back end finished in 40 ms and nginx spent six seconds sending or receiving on the client's side"
    correct: true
  - text: "The back end"
  - text: "nginx's disk"
  - text: "Nothing; the two are measured differently"
explain: "A slow download after buffering, or a slow upload before the back end was contacted."
```

```quiz
id: tv-stream
question: "`upstream_header_time` is \"0.002\" and `upstream_response_time` is \"9.800\". What kind of back end response is this?"
options:
  - text: "One that started at once and took almost ten seconds to finish: streaming or a long body"
    correct: true
  - text: "A back end that took almost ten seconds to start answering"
    why: "That would show in the header time."
  - text: "A failed connection"
  - text: "A cache hit"
    why: "A hit has no upstream times at all."
explain: "Time to first byte was 2 ms; the body took the rest."
```

```quiz
id: tv-lists
question: "`$upstream_status` is `502, 504 : 200`. What happened?"
options:
  - text: "Two servers in one group failed (502, then 504), then an internal redirect sent the request to another group, which answered 200"
    correct: true
  - text: "Three retries in one group"
    why: "` : ` separates groups, not retries."
  - text: "The client sent three requests"
  - text: "nginx answered 502 to the client"
explain: "Commas separate attempts within a group, colons separate groups."
```

```quiz
id: tv-hit
question: "Why is `$upstream_response_time` empty on some lines of a proxy with a cache?"
options:
  - text: "Those were cache hits: nginx answered from the cache and never contacted a back end"
    correct: true
  - text: "The back end was too fast to measure"
    why: "That would be 0.000."
  - text: "The log format is wrong"
  - text: "The request was pipelined"
explain: "`$upstream_cache_status` is `HIT` on those lines."
```

```quiz
id: tv-pipe
question: "Two lines share a `$connection` number; the second has `$connection_requests` 2 and `$pipe` `.`. What does that say?"
options:
  - text: "Two requests on one kept-alive connection, the second sent after the first was answered"
    correct: true
  - text: "The second request was pipelined"
    why: "That would be `p`."
  - text: "Two connections from one client"
  - text: "A retry"
explain: "`$pipe` is `p` only when the request was already waiting when the previous one ended."
```

```task
id: tv-timing-log
title: A timing log for the shop
goal: |
  The setup runs app1 to app3 on 8081 to 8083 and stops app3. Write `/etc/nginx/conf.d/shop.conf`: a server on port 80 for `shop.example.test` with two upstream groups,

  - one with app1 (127.0.0.1:8081), used by `location /app/`, which passes `/app/X` to the back end as `/X`;
  - one that tries app3 (127.0.0.1:8083) first, with failure accounting off, and app1 only as a backup, used by `location /retry/`, which passes `/retry/X` as `/X`.

  Log every request to `/var/log/nginx/shop-timing.json` in a format named `shoptiming`, one JSON object per line, with the keys `uri` (`$request_uri`), `status` and `request_time` as numbers, and `upstream_addr`, `upstream_status`, `upstream_header_time` and `upstream_response_time` as strings. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/timing.conf /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
  nlab backends 3 > /dev/null
  nlab kill app3 > /dev/null 2>&1 || true
hints:
  - "`upstream shop_retry { server 127.0.0.1:8083 max_fails=0; server 127.0.0.1:8081 backup; }`"
  - "`proxy_pass http://shop_app/;` with the slash at the end strips `/app/`."
  - "Keep every `$upstream_` variable in quotes, and add `escape=json`."
checks:
  - name: A slow back end shows in request_time and upstream_header_time
    run: |
      curl -sS -m 10 -o /dev/null 'http://shop.example.test/app/slow?s=1' 2>&1
      tail -n 1 /var/log/nginx/shop-timing.json 2>&1 | jq -r '"\(.uri) \(.status) \(.request_time >= 1) \((.upstream_header_time | tonumber) >= 1)"' 2>&1
    expect: /app/slow?s=1 200 true true
    within: 40
  - name: A retry shows in the comma lists
    run: |
      curl -sS -m 10 -o /dev/null http://shop.example.test/retry/retry-check 2>&1
      tail -n 1 /var/log/nginx/shop-timing.json 2>&1 | jq -r '"\(.uri) \(.upstream_status) | \(.upstream_addr)"' 2>&1
    expect: /retry/retry-check 502, 200 | 127.0.0.1:8083, 127.0.0.1:8081
  - name: status and request_time are numbers, the upstream fields strings
    run: tail -n 1 /var/log/nginx/shop-timing.json | jq -r '[(.status | type), (.request_time | type), (.upstream_status | type), (.upstream_response_time | type)] | join(" ")' 2>&1
    expect: number number string string
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  log_format  shoptiming  escape=json
      '{"uri":"$request_uri","status":$status,"request_time":$request_time,'
      '"upstream_addr":"$upstream_addr","upstream_status":"$upstream_status",'
      '"upstream_header_time":"$upstream_header_time",'
      '"upstream_response_time":"$upstream_response_time"}';

  upstream shop_app {
      server  127.0.0.1:8081;
  }
  upstream shop_retry {
      server  127.0.0.1:8083 max_fails=0;
      server  127.0.0.1:8081 backup;
  }

  server {
      listen       80;
      server_name  shop.example.test;
      access_log   /var/log/nginx/shop-timing.json  shoptiming;

      location /app/ {
          proxy_pass  http://shop_app/;
      }
      location /retry/ {
          proxy_pass  http://shop_retry/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
