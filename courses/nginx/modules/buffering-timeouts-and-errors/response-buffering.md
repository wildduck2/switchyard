---
id: response-buffering
title: "Response buffering"
summary: "Between a fast back end and a slow client, nginx decides who waits. With proxy_buffering on, the default, it reads the whole response as fast as the back end sends it, into memory and then a temporary file, and the back end is free in a fraction of a second while the client downloads for minutes. With it off, nginx passes each piece on as it arrives, which a stream needs, and the back end waits for the slowest client. Measure both in $upstream_response_time, watch a stream held back and let through, size the buffers, and slow the reading on purpose with proxy_limit_rate."
minutes: 40
objectives:
  - "Say what nginx does with a proxied response when `proxy_buffering` is on and when it is off"
  - "Show a back end freed from a slow client, by comparing `$upstream_response_time` with `$request_time`"
  - "See a stream held back by buffering and passed line by line without it, and explain `postpone_output`"
  - "Name the cases for `proxy_buffering off`, and the `X-Accel-Buffering` header that switches it per response"
  - "Size the memory buffers with `proxy_buffers` and `proxy_busy_buffers_size`, and do the sum for many slow clients"
  - "Slow the reading from a back end with `proxy_limit_rate`, with a variable since 1.27.0"
sources:
  - title: "nginx: proxy_buffering"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffering
  - title: "nginx: proxy_buffers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffers
  - title: "nginx: proxy_busy_buffers_size"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_busy_buffers_size
  - title: "nginx: proxy_limit_rate"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_limit_rate
  - title: "nginx: postpone_output"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#postpone_output
  - title: "nginx: $upstream_response_time and the other upstream variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "nginx source: src/event/ngx_event_pipe.c (the buffered pipe)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event_pipe.c
  - title: "nginx source: src/http/ngx_http_upstream.c (unbuffered mode flushes, and is never cached)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx: CHANGES (variables in proxy_limit_rate, 1.27.0)"
    url: https://nginx.org/en/CHANGES
  - title: "Gunicorn: deploying behind a proxy that buffers slow clients"
    url: https://gunicorn.org/deploy/
  - title: "curl man page: --limit-rate, -N and --write-out"
    url: https://curl.se/docs/manpage.html
---

## Who waits for whom

A proxied response crosses two connections at two speeds. The back end is close: on the same machine or in the same data center, it can hand over a megabyte in a millisecond. The client is far: a phone on a train may take a minute for the same megabyte. Someone has to hold the response while the client takes it, and [`proxy_buffering`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffering) decides who:

- **On**, the default: "nginx receives a response from the proxied server as soon as possible, saving it into the buffers set by the `proxy_buffer_size` and `proxy_buffers` directives. If the whole response does not fit into memory, a part of it can be saved to a temporary file on the disk." nginx holds the response; the back end is done as soon as it has sent it.
- **Off**: "the response is passed to a client synchronously, immediately as it is received. nginx will not try to read the whole response from the proxied server." The back end holds it, and sends no faster than the client reads.

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_buffering on \| off;` | `proxy_buffering on;` | `http`, `server`, `location` |
| `proxy_buffer_size size;` | `proxy_buffer_size 4k\|8k;` | `http`, `server`, `location` |
| `proxy_buffers number size;` | `proxy_buffers 8 4k\|8k;` | `http`, `server`, `location` |
| `proxy_busy_buffers_size size;` | `proxy_busy_buffers_size 8k\|16k;` | `http`, `server`, `location` |
| `proxy_limit_rate rate;` | `proxy_limit_rate 0;` | `http`, `server`, `location` |

`4k|8k` means "one memory page", 4 KB on most platforms. `proxy_buffer_size` holds the response header and the next lesson is about it; the temporary file and its limits are there too. This lesson measures what buffering buys and what it costs.

[[reverse-proxy-basics]] passed requests to app1 and read what came back. Everything here sits between those two steps.

## The lab

One back end, and a server with three locations: the default, buffering off, and a limited reading rate. A log format records the two times this lesson compares:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```
<!-- capture: nlab's one line -->

```sh runnable
sudo tee /etc/nginx/conf.d/buffering.conf > /dev/null <<'EOF'
log_format buf '$status $body_bytes_sent rt=$request_time urt=$upstream_response_time "$request"';

map $arg_speed $backend_rate {
    slow     1m;
    default  0;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/buf.log buf;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /unbuffered/ {
        proxy_buffering off;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /limited/ {
        proxy_limit_rate $backend_rate;
        proxy_pass http://127.0.0.1:8081/;
    }
}
EOF
```

- **`log_format buf`**, at `http` level since `conf.d` is read there: the status, the body bytes sent to the client, **`$request_time`** ("time elapsed since the first bytes were read from the client" until the log line is written) and **`$upstream_response_time`**, which "keeps time spent on receiving the response from the upstream server" ([variables](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables)). The first is the client's time, the second the back end's.
- **`/unbuffered/`** and **`/limited/`** pass to app1 with a URI part, `/`, so `/unbuffered/bytes/70` reaches app1 as `/bytes/70` ([[reverse-proxy-basics]]).
- **`map $arg_speed $backend_rate`** is for the last section: `1m` when the query string has `speed=slow`, else `0`.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/bytes/5 2>/dev/null | grep -qx abcde || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/bytes/70
abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ-_
abcde
```
<!-- capture: the 70 bytes: one 65-byte line, then abcde -->

The loop waits, a quarter second at a time and ten seconds at most, until the new workers answer, since a reload returns at once. **`/bytes/N`** makes labapp send N bytes of a 65-byte line repeated, with a `Content-Length`; 70 bytes is one line and five letters.

One more helper. `when.py` prints each line it reads with the seconds since it started, so a stream's timing shows:

```sh runnable
cat > ~/lab/when.py <<'EOF'
import sys, time

start = time.monotonic()
for line in iter(sys.stdin.readline, ""):
    print(f"{time.monotonic() - start:4.1f} s  {line}", end="", flush=True)
EOF
```

## A slow client

A 32 MB download, taken at 8 MB a second: four seconds for the client. Once with buffering, once without:

```console runnable
$ for p in / /unbuffered/; do curl -sS -m 30 --limit-rate 8M -o /dev/null -w "$p %{http_code} %{size_download} %{time_total}\n" "http://example.test${p}bytes/33554432"; done; tail -n 2 /var/log/nginx/buf.log
/ 200 33554432 4.012870
/unbuffered/ 200 33554432 4.011432
200 33554432 rt=4.013 urt=0.142 "GET /bytes/33554432 HTTP/1.1"
200 33554432 rt=4.011 urt=3.296 "GET /unbuffered/bytes/33554432 HTTP/1.1"
```
<!-- capture: both downloads take about 4 s; urt is a fraction of a second for / and close to 4 s for /unbuffered/; the exact times vary -->

- **`--limit-rate 8M`**: curl reads at 8 MB a second at most, "for both downloads and uploads"; the suffixes are 1024-based, so 32 MB (33554432 bytes) takes four seconds. It stands in for a slow network.
- **`-w "... %{http_code} %{size_download} %{time_total}"`**: the status, the bytes received and the seconds the whole transfer took. Both took four seconds: the client cannot tell the two locations apart.
- **`urt=0.142`** for `/`: app1 was finished after a seventh of a second. nginx read the 32 MB as fast as app1 wrote it and kept it, and the client took it from nginx.
- **`urt=3.296`** for `/unbuffered/`: app1 was held for nearly the whole download, writing at the client's pace. The part of a second between `urt` and `rt` is what the kernel's socket buffers between nginx and curl held at the end, a few megabytes on loopback.

Where did nginx keep 32 MB? Not in memory: the buffers are 36 KB. The error log says:

```console runnable
$ grep 'temporary file' /var/log/nginx/error.log
2026/11/16 12:20:04 [warn] 2101#2101: *3 an upstream response is buffered to a temporary file /var/cache/nginx/proxy_temp/1/00/0000000001 while reading upstream, client: 127.0.0.1, server: example.test, request: "GET /bytes/33554432 HTTP/1.1", upstream: "http://127.0.0.1:8081/bytes/33554432", host: "example.test"
```
<!-- capture: one warn line, for the buffered request only; the file number and the connection number vary -->

- **`[warn]`**: nginx writes this every time a response spills to disk, at `warn`, above the stock `notice`, so it is always in the log.
- **`/var/cache/nginx/proxy_temp/1/00/0000000001`**: the temporary file, under the package's compiled-in temporary path, in subfolders named from the end of the file's number. The next lesson takes it apart.
- **`while reading upstream`**: what nginx was doing, reading the response body from the back end. **`upstream:`** is the back end and the URI it was sent.

No such line for `/unbuffered/`: without buffering there is nothing to spill.

## Why the back end's time matters

A back end usually has a fixed number of workers: PHP-FPM's `pm.max_children`, Gunicorn's worker processes, a thread pool. Each one serves one request at a time, from the first byte read to the last byte written. If writing the last byte takes as long as the client takes to read it, a hundred clients on slow phones hold a hundred workers, and the hundred-and-first user waits for nothing but the network of others. With buffering, each worker is free after the fraction of a second it takes to hand over the response, and nginx, which holds thousands of connections in one process ([[what-nginx-is]]), does the waiting.

This is one of the main reasons to put nginx in front of an application server at all. Gunicorn's documentation puts it bluntly: "When using the default synchronous workers you must ensure the proxy buffers slow clients; otherwise Gunicorn becomes vulnerable to denial-of-service attacks" ([Gunicorn](https://gunicorn.org/deploy/)). A client does not even have to be slow by accident: reading a few bytes a second on purpose is a cheap attack, and buffering moves its cost onto nginx's disk and away from the application.

The price is the temporary file: disk writes for every large response to a slow client. The next lesson caps it, or turns it off where streaming suits better.

## A stream

Some responses are not finished when they start: a feed of server-sent events, a progress log, the tokens of a language model, a CSV export written row by row. labapp's `/stream?n=N&every=S` sends N lines, one every S seconds, the first at once:

```console runnable
$ for p in / /unbuffered/; do echo "== $p"; curl -sSN -m 10 "http://example.test${p}stream?n=4&every=1" | python3 ~/lab/when.py; done
== /
 3.0 s  app1 line 1/4
 3.0 s  app1 line 2/4
 3.0 s  app1 line 3/4
 3.0 s  app1 line 4/4
== /unbuffered/
 0.0 s  app1 line 1/4
 1.0 s  app1 line 2/4
 2.0 s  app1 line 3/4
 3.0 s  app1 line 4/4
```
<!-- capture: through / all four lines arrive together at about 3 s; through /unbuffered/ one a second from 0 -->

- **`-N`**, `--no-buffer`, stops curl from holding its own output, so each line reaches `when.py` as curl receives it.
- **Through `/`**, nothing for three seconds, then all four lines together, when the response ended. app1 sent the first at once; nginx had it, and held it.
- **Through `/unbuffered/`**, one line a second, as app1 wrote them.

Buffering held the lines for two reasons. Buffered output is passed on without a flush, and nginx's output filter waits until it has [`postpone_output`](https://nginx.org/en/docs/http/ngx_http_core_module.html#postpone_output) bytes to send, 1460 by default ("the transmission of client data will be postponed until nginx has at least size bytes of data to send"), or the end of the response: four lines of 14 bytes, and a header, never reach that. In unbuffered mode, nginx marks every piece it reads to be flushed at once ([ngx_http_upstream.c](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c)). A busier stream, with kilobytes a second, gets through buffered mode too, but in bursts, not as the back end wrote it.

So `proxy_buffering off` is for responses that must arrive as they are made: event streams, long polling, streamed API answers, live logs. The back end then holds a worker for each listener, which is the point of a stream anyway, and it should be written for that (an async server, not a pool of synchronous workers, as Gunicorn's page goes on to say).

Turning buffering off has other effects:

- **No caching.** In nginx's source, an unbuffered response frees its cache entry before it starts: `proxy_cache` ([[proxy-caching]]) never stores it.
- **No `proxy_limit_rate`**, below: "The limitation works only if buffering of responses from the proxied server is enabled."
- **Reads of `proxy_buffer_size` at a time.** "The maximum size of the data that nginx can receive from the server at a time is set by the `proxy_buffer_size` directive."

### X-Accel-Buffering

The back end can decide per response: "Buffering can also be enabled or disabled by passing "yes" or "no" in the "X-Accel-Buffering" response header field." An application that streams one endpoint sends `X-Accel-Buffering: no` on it, and nginx's configuration stays buffered for everything else. `proxy_ignore_headers X-Accel-Buffering` takes that switch away from the back end. [[websockets-and-streaming]] uses it with server-sent events.

## The buffers in memory

[`proxy_buffers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffers) "sets the number and size of the buffers used for reading a response from the proxied server, for a single connection": eight pages by default, 32 KB, plus the 4 KB `proxy_buffer_size` that takes the first part. They are allocated as a response needs them, and given back when it ends.

[`proxy_busy_buffers_size`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_busy_buffers_size) "limits the total size of buffers that can be busy sending a response to the client while the response is not yet fully read. In the meantime, the rest of the buffers can be used for reading the response and, if needed, buffering part of the response to a temporary file." By default "the size of two buffers", 8 KB. Some buffers are handed to the client's connection, the rest keep reading from the back end, and whatever does not fit goes to the file.

The sum is per response in flight. With the defaults, at most 36 KB each:

| Responses in flight | `proxy_buffers 8 4k` (36 KB each) | `proxy_buffers 8 64k` (516 KB each) |
| --- | --- | --- |
| 1,000 | 36 MB | 516 MB |
| 10,000 | 360 MB | 5 GB |

Bigger buffers do not make a response faster; they keep more of it out of the temporary file. Raise them when your usual responses, an HTML page or a JSON answer of 100 to 200 KB, keep showing up in `buffered to a temporary file` lines: `proxy_buffers 16 16k;` holds 256 KB in memory. Leave large downloads to the temporary file, or stream them, as the next lesson shows. Sizes must also follow rules that `nginx -t` checks, which the next lesson meets.

In the lab the warning needed 32 MB before it appeared: on loopback, the kernel's socket buffers take several megabytes on their own. Over a real network, with smaller windows and slower clients, much smaller responses reach the file.

## proxy_limit_rate

[`proxy_limit_rate`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_limit_rate) (1.7.7) "limits the speed of reading the response from the proxied server. The rate is specified in bytes per second. The zero value disables rate limiting. The limit is set per a request, and so if nginx simultaneously opens two connections to the proxied server, the overall rate will be twice as much as the specified limit." Since 1.27.0 the value can contain variables, which the lab's map uses:

```console runnable
$ for q in '' '?speed=slow'; do curl -sS -m 30 -o /dev/null -w "limited/bytes/4194304$q %{time_total}\n" "http://example.test/limited/bytes/4194304$q"; done; tail -n 2 /var/log/nginx/buf.log
limited/bytes/4194304 0.031228
limited/bytes/4194304?speed=slow 3.995641
200 4194304 rt=0.031 urt=0.030 "GET /limited/bytes/4194304 HTTP/1.1"
200 4194304 rt=3.996 urt=3.995 "GET /limited/bytes/4194304?speed=slow HTTP/1.1"
```
<!-- capture: the plain request is fast; with speed=slow both times are about 4 s -->

- **`$backend_rate`** is `0` for the first request, so no limit, and `1m`, a megabyte a second, for the second: 4 MB took four seconds.
- **`urt` equals `rt`**: this limit slows the reading from the back end, so the back end is held for the whole time, and the client, however fast, gets the response no faster.

That is what it is for: protecting a back end or a link to it, a storage server that large downloads would drain, one request at a time. Limiting what clients download is a different directive, `limit_rate`, in [[rate-and-connection-limits]].

```console runnable
$ sudo rm /etc/nginx/conf.d/buffering.conf; sudo nginx -s reload
```

```mistakes
- **Turning `proxy_buffering off` everywhere "for speed".** Every slow client then holds a back end worker for its whole download; buffering is what protects the application.
- **Leaving it on for a stream.** Server-sent events and streamed answers arrive all at once, or in bursts; switch it off for those locations, or send `X-Accel-Buffering: no`.
- **Expecting an unbuffered response to be cached.** nginx never stores it.
- **Raising `proxy_buffers` to hold whole downloads.** Memory is per response in flight; 512 KB buffers for 10,000 clients is 5 GB. Raise them for typical pages, leave big files to the temporary file.
- **Using `proxy_limit_rate` to slow clients.** It slows nginx's reading from the back end, and holds the back end longer; client rates are `limit_rate`.
```

## Practice

```quiz
id: rb-who
question: "With `proxy_buffering on`, a back end sends a 50 MB file to a client on a slow link. When is the back end done with the request?"
options:
  - "When the client has received the last byte"
  - text: "Soon after it has sent the file: nginx keeps it in buffers and a temporary file and feeds the client"
    correct: true
  - "Never: nginx keeps the connection open"
  - "After proxy_read_timeout"
explain: "$upstream_response_time ends when nginx has read the whole response; $request_time ends when the client has it."
```

```quiz
id: rb-off
question: "Which locations should have `proxy_buffering off`?"
options:
  - "Every location, so responses start sooner"
  - text: "Ones whose responses are streams that must arrive as they are written, such as server-sent events"
    correct: true
  - "Ones with large downloads"
  - "Ones that proxy to slow back ends"
explain: "Large downloads and slow back ends are exactly what buffering protects."
```

```quiz
id: rb-postpone
question: "A buffered location proxies a stream of short lines, one a second. The client sees nothing until the stream ends. Why?"
options:
  - "nginx waits for the Content-Length"
  - text: "Buffered output is not flushed, and nginx holds output until it has postpone_output bytes (1460) or the response ends"
    correct: true
  - "The back end buffers it"
  - "The client's TCP window is closed"
explain: "Unbuffered mode flushes every piece it reads."
```

```quiz
id: rb-accel
question: "How can a back end turn buffering off for one response without a change to nginx's configuration?"
options:
  - "Send `Cache-Control: no-store`"
  - "Send `Transfer-Encoding: chunked`"
  - text: "Send `X-Accel-Buffering: no`"
    correct: true
  - "Close the connection after each line"
explain: "Unless proxy_ignore_headers X-Accel-Buffering is set."
```

```quiz
id: rb-memory
question: "With `proxy_buffer_size 4k;` and `proxy_buffers 8 4k;`, about how much memory can 5,000 responses in flight use for these buffers?"
options:
  - "20 MB"
  - text: "180 MB"
    correct: true
  - "1.8 GB"
  - "Nothing: they use temporary files"
explain: "36 KB each: eight 4 KB buffers and the 4 KB header buffer."
```

```quiz
id: rb-limit
question: "What does `proxy_limit_rate 2m;` limit?"
options:
  - "Each client's download rate"
  - text: "How fast nginx reads each response from the back end, two megabytes a second per request"
    correct: true
  - "The total rate to all back ends"
  - "The rate of new connections to the back end"
explain: "It works only with buffering on, and holds the back end longer."
```

```task
id: rb-live
title: Stream one path
goal: |
  Write `/etc/nginx/conf.d/www.conf` with a server for `www.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`), buffered as usual, except that responses under `/live/` are passed to the client as they arrive. A request for `/live/stream?n=3&every=2` must reach app1 as `/stream?n=3&every=2`. Reload.
hints:
  - "Two locations: `location /` with `proxy_pass http://127.0.0.1:8081;` and `location /live/` with `proxy_pass http://127.0.0.1:8081/;`, whose URI part replaces `/live/`."
  - "`proxy_buffering off;` in the `/live/` location."
setup: |
  nlab backends 1
checks:
  - name: The first line of /live/stream arrives at once, and all three lines come
    run: |
      out=$(curl -sS -m 10 -w '\n%{time_starttransfer}' 'http://www.example.test/live/stream?n=3&every=2' 2>&1); t=$(printf '%s\n' "$out" | tail -n 1); printf '%s\n' "$out" | grep -c '^app1 line'; awk -v t="$t" 'BEGIN { print ((t < 1.5) ? "first byte at once" : "first byte after " t " s") }'
    expect: |
      3
      first byte at once
    within: 30
  - name: The same stream outside /live/ is still buffered
    run: |
      t=$(curl -sS -m 10 -o /dev/null -w '%{time_starttransfer}' 'http://www.example.test/stream?n=3&every=2' 2>&1); awk -v t="$t" 'BEGIN { print ((t >= 3) ? "held until the end" : "first byte after " t " s") }'
    expect: held until the end
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }

      location /live/ {
          proxy_buffering off;
          proxy_pass http://127.0.0.1:8081/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rb-gentle
title: Read gently from a file store
goal: |
  Write `/etc/nginx/conf.d/static.conf` with a server for `static.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) and reads each response from app1 at no more than 1 megabyte a second. Reload.
hints:
  - "`proxy_limit_rate 1m;` with `proxy_pass http://127.0.0.1:8081;`. It needs buffering, which is on by default."
setup: |
  nlab backends 1
checks:
  - name: A 3 MB response takes between 2.5 and 6 seconds
    run: |
      t=$(curl -sS -m 20 -o /dev/null -w '%{http_code} %{time_total}' http://static.example.test/bytes/3145728 2>&1); echo "$t" | awk '{ print (($1 == 200 && $2 >= 2.5 && $2 < 6) ? "limited" : "got " $0) }'
    expect: limited
    within: 30
  - name: A small response is still quick
    run: |
      t=$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{time_total}' http://static.example.test/bytes/1000 2>&1); echo "$t" | awk '{ print (($1 == 200 && $2 < 1) ? "quick" : "got " $0) }'
    expect: quick
solution: |
  sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name static.example.test;

      location / {
          proxy_limit_rate 1m;
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
