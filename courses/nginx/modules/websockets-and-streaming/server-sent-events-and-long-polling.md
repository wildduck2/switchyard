---
id: server-sent-events-and-long-polling
title: "Server-sent events and long polling"
summary: "Not every live page needs a WebSocket. Server-sent events are one long HTTP response that the server keeps writing to, and long polling is a request the server answers only when it has news. Both are plain HTTP, so nginx proxies them without any upgrade, but each meets one of its defaults: buffering holds an event stream back, and the read timeout cuts a poll held too long. Read the event stream format, let the application switch buffering off with X-Accel-Buffering, watch nginx hide that header and proxy_ignore_headers take the switch away, pass Last-Event-ID through for reconnections, and fit a long poll inside proxy_read_timeout."
minutes: 40
objectives:
  - "Read an event stream: `text/event-stream`, the `id`, `event`, `data` and `retry` fields, and comment lines"
  - "Let the application switch buffering off per response with `X-Accel-Buffering: no`, see nginx hide the header, and take the switch away with `proxy_ignore_headers`"
  - "Explain how `EventSource` reconnects with `Last-Event-ID`, and why a stream needs a heartbeat shorter than `proxy_read_timeout`"
  - "Say why event streams want HTTP/2 between the browser and nginx"
  - "Explain long polling, see that buffering does not delay it, and keep its hold time inside `proxy_read_timeout`"
  - "Choose between polling, long polling, server-sent events and WebSockets"
sources:
  - title: "nginx: proxy_buffering and X-Accel-Buffering"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffering
  - title: "nginx: proxy_ignore_headers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers
  - title: "nginx: proxy_hide_header"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header
  - title: "nginx: proxy_read_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_read_timeout
  - title: "nginx: add_header"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header
  - title: "nginx: http2_max_concurrent_streams"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_concurrent_streams
  - title: "WHATWG HTML: Server-sent events"
    url: https://html.spec.whatwg.org/multipage/server-sent-events.html
  - title: "MDN: Using server-sent events"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Server-sent_events/Using_server-sent_events
  - title: "RFC 6202: Known Issues and Best Practices for the Use of Long Polling and Streaming in Bidirectional HTTP"
    url: https://www.rfc-editor.org/rfc/rfc6202
  - title: "nginx source: ngx_http_proxy_module.c (the X-Accel headers hidden by default)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
---

## One response that never ends

A WebSocket is a new protocol on an old connection. Often the browser only needs to **hear** from the server: a progress bar, a feed of prices, the tokens of a language model as they are produced. **Server-sent events** do that with nothing but HTTP: the browser asks once, with `new EventSource(url)`, and the server answers with `Content-Type: text/event-stream` and keeps the response open, writing an **event** whenever it has one. To nginx this is an ordinary response that happens to be long and slow, so no `Upgrade`, no `Connection` header and no 101.

The format is in the [WHATWG HTML standard](https://html.spec.whatwg.org/multipage/server-sent-events.html), and [MDN](https://developer.mozilla.org/en-US/docs/Web/API/Server-sent_events/Using_server-sent_events) sums it up: "Each notification is sent as a block of text terminated by a pair of newlines." Inside a block, each line is a field:

- **`data:`** the message. Several `data:` lines in a row are joined with newlines.
- **`event:`** a name; the browser dispatches the message to the listener for that name instead of `onmessage`.
- **`id:`** the event's ID, which the browser remembers as its "last event ID".
- **`retry:`** "The reconnection time ... in milliseconds", how long the browser waits before reconnecting.
- **A line that starts with `:`** is a comment and is ignored: "a server can send a comment periodically to keep the connection alive."

labapp's `/sse?n=N&every=S` sends N events, one every S seconds, the first at once.

## The lab

[[buffering-timeouts-and-errors]] showed buffering hold a stream back until it ended, and `proxy_buffering off` let it through line by line. That lesson also named the other switch: "Buffering can also be enabled or disabled by passing “yes” or “no” in the “X-Accel-Buffering” response header field. This capability can be disabled using the `proxy_ignore_headers` directive." With it, the application decides per response, and nginx's configuration stays buffered for everything else. labapp does not send the header, so a small server inside nginx stands in for an application that does: it passes app1's answers on unbuffered and adds `X-Accel-Buffering: no` to them.

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/sse.conf > /dev/null <<'EOF'
# stands in for an application that sends X-Accel-Buffering: no itself
server {
    listen 127.0.0.1:8099;

    location / {
        proxy_pass http://127.0.0.1:8081;
        proxy_buffering off;
        add_header X-Accel-Buffering no;
    }
}

server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /app/ {
        proxy_pass http://127.0.0.1:8099/;
    }

    location /ignored/ {
        proxy_pass http://127.0.0.1:8099/;
        proxy_ignore_headers X-Accel-Buffering;
    }
}
EOF
```

- **The server on `127.0.0.1:8099`**: [`add_header`](https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header) puts `X-Accel-Buffering: no` on its 200 answers. For the front server below, this is the application.
- **`location /`**: app1 directly, buffered as usual.
- **`location /app/`**: the "application", with its header. The URI part `/` removes `/app/`.
- **`location /ignored/`**: the same, with [`proxy_ignore_headers X-Accel-Buffering;`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_headers): nginx no longer lets the header change its buffering.

The helper from [[buffering-timeouts-and-errors]] prints each line it reads with the seconds since it started:

```sh runnable
cat > ~/lab/when.py <<'EOF'
import sys, time

start = time.monotonic()
for line in iter(sys.stdin.readline, ""):
    print(f"{time.monotonic() - start:4.1f} s  {line}", end="", flush=True)
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/app/ 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sSN -m 10 'http://example.test/app/sse?n=2&every=1'
id: 1
event: tick
data: app1 event 1/2

id: 2
event: tick
data: app1 event 2/2

```

Two blocks, each ended by an empty line: an `id`, an event name `tick`, and the data. In a browser, `source.addEventListener("tick", ...)` would receive `app1 event 1/2`, then `app1 event 2/2`, and the source's last event ID would be `2`. **`-N`** stops curl from holding its own output.

## The application's switch

The headers the browser gets, and the ones the "application" sent:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null 'http://example.test/app/sse?n=1'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 12:40:00 GMT
Content-Type: text/event-stream
Transfer-Encoding: chunked
Connection: keep-alive
X-App: app1
Cache-Control: no-cache

$ curl -sS -m 10 -D - -o /dev/null 'http://127.0.0.1:8099/sse?n=1' | grep -i '^x-accel'
X-Accel-Buffering: no
```
<!-- capture: no X-Accel-Buffering in the first answer, present in the second; the order of the header lines -->

- **`-D - -o /dev/null`**: curl writes the response headers to standard output (`-D -`) and throws the body away; with `n=1` the stream ends after one event.
- **`Content-Type: text/event-stream`** and **`Cache-Control: no-cache`** are labapp's, as an event stream should send them: no cache may store a live feed.
- **`Transfer-Encoding: chunked`**: the length is unknown, so the body goes in chunks; an event stream ends only when the connection does.
- **No `X-Accel-Buffering`** in what the browser got, although the "application" sent it, as the second command shows. In [`ngx_http_proxy_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c) it is on the list of headers hidden by default, and the [`proxy_hide_header`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_hide_header) page says so: "By default, nginx does not pass the header fields “Date”, “Server”, “X-Pad”, and “X-Accel-...” from the response of a proxied server to a client." It is an instruction to nginx, not information for the browser.

What the switch does, through all three locations, timing the `data:` lines:

```console runnable
$ for p in / /app/ /ignored/; do echo "== $p"; curl -sSN -m 10 "http://example.test${p}sse?n=3&every=1" | grep --line-buffered '^data' | python3 ~/lab/when.py; done
== /
 2.0 s  data: app1 event 1/3
 2.0 s  data: app1 event 2/3
 2.0 s  data: app1 event 3/3
== /app/
 0.0 s  data: app1 event 1/3
 1.0 s  data: app1 event 2/3
 2.0 s  data: app1 event 3/3
== /ignored/
 2.0 s  data: app1 event 1/3
 2.0 s  data: app1 event 2/3
 2.0 s  data: app1 event 3/3
```
<!-- capture: / and /ignored/ all at about 2 s; /app/ one a second from 0 -->

- **`/`**: buffered, so nginx held the three events until the stream ended, as [[buffering-timeouts-and-errors]] explained: buffered output waits for `postpone_output` bytes or the end.
- **`/app/`**: the `X-Accel-Buffering: no` from the "application" switched buffering off for this one response, and each event arrived when it was written.
- **`/ignored/`**: the same response, the same header, but `proxy_ignore_headers` made nginx disregard it, and the stream was held again.
- **`grep --line-buffered`** passes each line on at once; a plain `grep` into a pipe would hold its own output and spoil the timing.

So the choice is where the knowledge lives: `proxy_buffering off` in a location when the path is known to stream, `X-Accel-Buffering: no` from the application when only it knows, and `proxy_ignore_headers X-Accel-Buffering` when the application cannot be trusted with that choice.

## Reconnecting: Last-Event-ID

An event stream ends some day: a deploy, a dropped network, a timeout. The browser then reconnects by itself, after the reconnection time (the `retry` field, or the browser's own default), and the standard says what it sends: when the source's last event ID is not empty, it sets "(`Last-Event-ID`, lastEventIDValue) in request's header list". The server can start from the event after that one, and nothing is lost. It is an end-to-end request header, so nginx passes it like any other:

```console runnable
$ curl -sS -m 10 -H 'Last-Event-ID: 2' http://example.test/ | jq -r '.headers["Last-Event-ID"]'
2
```

labapp's `/sse` ignores it, but its echo shows it arrives. The standard also gives the server a way to stop the reconnections: "a client can be told to stop reconnecting using the HTTP 204 No Content response code."

What ends a stream behind nginx is most often `proxy_read_timeout`, 60 seconds of silence from the back end. [[buffering-timeouts-and-errors]] showed the result: a 200 cut short, the chunked body never finished. The browser takes that as a lost connection and reconnects with `Last-Event-ID`, so the stream survives, at the cost of a reconnect a minute. The fix is a heartbeat: the standard's authoring notes advise "a comment line (one starting with a ':' character) every 15 seconds or so", against "legacy proxy servers" that drop quiet connections, and any comment resets nginx's timer as well. With a heartbeat every 15 seconds the default 60-second timeout has room for three lost ones; without a heartbeat, raise `proxy_read_timeout` in the stream's location above the longest silence.

## Many streams: HTTP/1.1 and HTTP/2

MDN states the limit every SSE application meets: "When not used over HTTP/2, SSE suffers from a limitation to the maximum number of open connections, which can be especially painful when opening multiple tabs, as the limit is per browser and is set to a very low number (6)." Each `EventSource` holds one of a browser's six HTTP/1.1 connections to the host for as long as the page is open; the seventh tab waits. Over HTTP/2 every stream is a stream on one connection. So serve event streams on a server with `http2 on` ([[http2-and-http3]]); nginx caps a connection's streams with [`http2_max_concurrent_streams`](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_concurrent_streams), 128 by default. Between nginx and the back end each stream is still one HTTP/1.1 request on a connection of its own, so the two-connections arithmetic of the last lesson applies to every open stream.

## Long polling

Before `EventSource` there was **long polling**, and it is still everywhere: chat fallbacks, job queues, CI runners asking for work. [RFC 6202](https://www.rfc-editor.org/rfc/rfc6202) defines it against plain polling: "The server achieves these efficiencies by responding to a request only when a particular event, status, or timeout has occurred. Once the server sends a long poll response, typically the client immediately sends a new long poll request." Each poll is an ordinary request; its answer is an ordinary, complete response, sent late.

labapp's `/slow?s=N`, which answers after N seconds, stands in for a poll that waits N seconds for news. Through the buffered `location /`:

```console runnable
$ curl -sS -m 10 -o /dev/null -w 'status %{http_code}, first byte after %{time_starttransfer} s, done after %{time_total} s\n' 'http://example.test/slow?s=3'
status 200, first byte after 3.004 s, done after 3.004 s
```
<!-- capture: the first byte and the end both at about 3 s -->

The answer left nginx the moment it arrived, buffering or not: buffering holds a response until it is complete or big enough, and a poll's answer is complete when it is sent. So long polling needs no `proxy_buffering off`. What it needs is a timeout plan, because a poll waits on purpose, with nothing on the wire:

- **The back end's hold time is the poll's length.** RFC 6202: "Several experiments have shown success with timeouts as high as 120 seconds, but generally 30 seconds is a safer value."
- **`proxy_read_timeout` must be longer than the hold time.** While the back end holds the poll, nginx is waiting for the response header, and its 60-second default fits a 30-second hold. A hold of 90 seconds gets a 504 at 60, every time.
- **A timed-out poll is a failed server.** A timeout while waiting for the header counts against `max_fails`, and with the default `proxy_next_upstream error timeout` the idempotent `GET` is retried on the next server, which holds it again. [[health-failover-and-affinity]] watched one slow request take every server out of rotation this way; a long poll held past the read timeout is that slow request, sent by every client.
- **Every hop counts.** RFC 6202 warns that a timeout set too high meets "a 504 Gateway Timeout answer from a proxy", and notes that "The default timeout value in a browser is 300 seconds, but most network infrastructures include proxies and servers whose timeouts are not that long." A load balancer in front of nginx with a 60-second idle timeout caps the hold too.
- **Each waiting poll holds two connections** in nginx, as a WebSocket does.

```console runnable
$ sudo rm /etc/nginx/conf.d/sse.conf; sudo nginx -s reload
```

## Which one

| | Who sends | Connection | What nginx needs |
| --- | --- | --- | --- |
| Polling | the client asks every few seconds, mostly for nothing | a short request each time | nothing |
| Long polling | the server answers when it has news; the client asks again at once | one waiting request | `proxy_read_timeout` above the hold time |
| Server-sent events | the server, as often as it likes, text only | one response that stays open | buffering off (`proxy_buffering off` or `X-Accel-Buffering: no`), a heartbeat under `proxy_read_timeout`, HTTP/2 to the browser |
| WebSocket | both sides, text or binary | an upgraded connection | `Upgrade` and `Connection` passed, a heartbeat under `proxy_read_timeout`, `least_conn` |

Server-sent events are the simplest answer when only the server talks: plain HTTP, automatic reconnection with `Last-Event-ID`, and nothing for nginx to upgrade. WebSockets are for conversations. Long polling is what works through every proxy and library, at the price of a request per message.

```mistakes
- **Proxying an event stream with buffering on.** Events arrive in bursts or at the end; switch buffering off for the stream's location, or have the application send `X-Accel-Buffering: no`.
- **Looking for `X-Accel-Buffering` in the browser's headers to see whether it worked.** nginx hides every `X-Accel-` header; time the events instead.
- **A stream with no heartbeat behind the 60-second `proxy_read_timeout`.** It is cut every minute, and every client reconnects.
- **Many `EventSource` tabs over HTTP/1.1.** The browser's six connections per host run out; turn on HTTP/2.
- **Long polls held longer than `proxy_read_timeout`.** Every poll ends in a 504, counts as a failure against its server, and is retried on the next one.
- **Switching buffering off for long polling.** It changes nothing for a complete response; buffering is not what delays a poll.
```

## Practice

```quiz
id: sl-format
question: "In an event stream, what ends one event?"
options:
  - "A line with `end:`"
  - text: "An empty line: each event is a block of lines followed by a blank one"
    correct: true
  - "The end of the response"
  - "A `data:` line"
explain: "Within the block, id, event, data and retry are fields; a line starting with : is a comment."
```

```quiz
id: sl-accel
question: "A back end sends `X-Accel-Buffering: no` with an event stream through a location with default settings. What happens?"
options:
  - text: "nginx passes that response unbuffered, and does not pass the header itself to the client"
    correct: true
  - "Nothing; only proxy_buffering in the configuration counts"
  - "The browser receives the header and disables its own buffering"
  - "nginx refuses the response"
explain: "X-Accel- headers are instructions to nginx, hidden from clients by default."
```

```quiz
id: sl-ignore
question: "How do you stop a back end from turning buffering off with `X-Accel-Buffering`?"
options:
  - "`proxy_hide_header X-Accel-Buffering;`"
  - text: "`proxy_ignore_headers X-Accel-Buffering;`"
    correct: true
  - "`proxy_buffering on;`"
  - "`add_header X-Accel-Buffering yes;`"
explain: "Hiding a header only keeps it from the client; ignoring it keeps it from changing what nginx does."
```

```quiz
id: sl-lastid
question: "An event stream is cut by nginx's read timeout. What does the browser do?"
options:
  - "Shows an error and stops"
  - text: "Waits the reconnection time and asks again, sending the last event's ID in Last-Event-ID"
    correct: true
  - "Retries the last event"
  - "Falls back to long polling"
explain: "Unless the server answers 204, which tells it to stop reconnecting."
```

```quiz
id: sl-h2
question: "Why serve server-sent events over HTTP/2?"
options:
  - "HTTP/1.1 cannot stream"
  - text: "Over HTTP/1.1 each EventSource holds one of the browser's six connections to the host; over HTTP/2 they are streams on one connection"
    correct: true
  - "nginx buffers HTTP/1.1 streams"
  - "EventSource requires HTTP/2"
explain: "nginx's http2_max_concurrent_streams, 128 by default, caps the streams per connection."
```

```quiz
id: sl-poll
question: "A long-poll back end holds each request for up to 90 seconds. nginx proxies it with the defaults. What happens?"
options:
  - "The polls work; buffering waits for them"
  - text: "Polls with no news get 504 after 60 seconds, count as failures and are retried on the next server"
    correct: true
  - "nginx streams the poll to the client"
  - "The back end gets 499"
explain: "Hold for less than proxy_read_timeout, about 30 seconds, or raise the timeout in that location."
```

```task
id: sl-live
title: "A live feed on a strict site"
goal: |
  The setup wrote `/etc/nginx/conf.d/news.conf`: a server for `www.example.test` on port 80 that passes everything to app1 (`127.0.0.1:8081`) and gives up on a back end silent for 2 seconds (`proxy_read_timeout 2s;` at server level). Rewrite that file with one more location: requests under `/live/` reach app1 with `/live/` removed (`/live/sse` becomes `/sse`), their responses pass to the client as they arrive, and gaps of up to 5 seconds between events do not end the stream. Every other path keeps the 2-second limit. Reload.
hints:
  - "`location /live/ { proxy_pass http://127.0.0.1:8081/; ... }`"
  - "In it, `proxy_buffering off;` and `proxy_read_timeout 10s;`, which overrides the server's value for that location only."
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/news.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      proxy_read_timeout 2s;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "Under /live/ the first event arrives at once, and all three come, 4 seconds apart"
    run: |
      out=$(curl -sS -m 20 -w '\n%{time_starttransfer} %{exitcode}' 'http://www.example.test/live/sse?n=3&every=4' 2>/dev/null); last=$(printf '%s\n' "$out" | tail -n 1); n=$(printf '%s\n' "$out" | grep -c '^data:'); printf '%s %s\n' "$n" "$last" | awk '{ print (($1 == 3 && $2 < 1.5 && $3 == 0) ? "streamed" : "got " $0) }'
    expect: streamed
    within: 60
  - name: "Elsewhere a 3-second gap still ends the response"
    run: |
      curl -sS -m 10 -o /dev/null 'http://www.example.test/stream?n=2&every=3' 2>/dev/null; echo "exit code $?"
    expect: "exit code 18"
solution: |
  sudo tee /etc/nginx/conf.d/news.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      proxy_read_timeout 2s;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }

      location /live/ {
          proxy_pass http://127.0.0.1:8081/;
          proxy_buffering off;
          proxy_read_timeout 10s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sl-longpoll
title: "Room for a long poll, and no more"
goal: |
  Write `/etc/nginx/conf.d/poll.conf` with a server for `api.example.test` on port 80 where requests under `/poll/` reach app1 (`127.0.0.1:8081`) with `/poll/` removed. The application holds each poll for up to 3 seconds before it answers. nginx must wait for that, and answer 504 for a poll that has had no answer after 5 seconds. Reload. labapp's `/slow?s=N` answers after N seconds.
hints:
  - "`location /poll/ { proxy_pass http://127.0.0.1:8081/; }`"
  - "`proxy_read_timeout 5s;` in it. The poll's answer is complete, so buffering can stay on."
setup: |
  nlab backends 1 > /dev/null
checks:
  - name: "A poll answered after 3 seconds gets through"
    run: |
      curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://api.example.test/poll/slow?s=3' 2>&1
    expect: "200"
    within: 30
  - name: "A poll with no answer after 5 seconds gets 504"
    run: |
      t=$(curl -sS -m 15 -o /dev/null -w '%{http_code} %{time_total}' 'http://api.example.test/poll/slow?s=9' 2>&1); echo "$t" | awk '{ print (($1 == 504 && $2 >= 4.5 && $2 < 7) ? "504 after about 5 s" : "got " $0) }'
    expect: "504 after about 5 s"
solution: |
  sudo tee /etc/nginx/conf.d/poll.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location /poll/ {
          proxy_pass http://127.0.0.1:8081/;
          proxy_read_timeout 5s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
