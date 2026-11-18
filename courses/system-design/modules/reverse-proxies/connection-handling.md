---
id: connection-handling
title: "Connection handling"
summary: "A proxy sits between two very different populations: many client connections on one side, a small pool of backend connections on the other, and the whole value of the tier is that it does not let one map onto the other. Keep-alive stops a handshake per request on the client side; upstream connection pooling stops a fresh backend connection per request; response buffering stops a slow client from pinning a backend worker. Each one shifts work off the backend and onto the proxy. You measure the backend's connection churn with and without upstream pooling and prove the proxy, not the client count, decides how hard the backend is hit."
minutes: 32
objectives:
  - "Explain client-side keep-alive and the per-request handshake it avoids"
  - "Explain upstream connection pooling and configure nginx to reuse backend connections"
  - "Explain response buffering and how it decouples a slow client from the backend that served it"
  - "Measure the backend's accepted-connection count with and without pooling and compare"
  - "Capture the connection counts and assert the pooling invariant on the evidence, not on a live race"
sources:
  - title: "System Design Interview, volume 2 -- the proxy and connection management"
    url: https://bytebytego.com/
  - title: "NGINX docs -- ngx_http_upstream_module (keepalive)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
resources:
  - title: "NGINX docs -- ngx_http_proxy_module (proxy_buffering)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
    kind: docs
  - title: "Site Reliability Engineering -- Handling Overload"
    url: https://sre.google/sre-book/handling-overload/
    kind: reference
---

A reverse proxy is a connection impedance-matcher. On the client side it faces the open internet:
thousands of connections, most of them slow, many of them idle between requests, a lot of them
opening and closing all the time. On the backend side it faces a handful of application servers that
are expensive to connect to and have a hard limit on how many connections they can serve at once. The
entire job of the tier, beneath the routing and the TLS, is to keep those two populations from being
the same number. Three mechanisms do it, and each one takes a cost off the backend and puts it on the
proxy.

## Client-side keep-alive

Opening a TCP connection costs a round trip (the handshake), and over TLS it costs two or three more.
If a client opened a new connection for every request -- a page with sixty assets, sixty handshakes --
the latency and the socket churn would dominate everything. **Keep-alive** is the agreement to leave
the connection open after a response and reuse it for the next request. HTTP/1.1 defaults to it; the
proxy holds the client connection open for a configurable idle time and serves many requests over it.

The gain is on the wire and it is easy to see: with keep-alive, only the first request on a connection
pays for the handshake. curl will tell you how many new connections a sequence of requests actually
opened:

```console runnable
$ docker network create cx
7606b69c97c42fc25e90437c9e998d8d1b5a50adea3f424623ec6428b4c0e548
$ docker run -d --name backend --network cx nginx:1.27-alpine
54ac9b671a4b1a71194d090a3a6827a6f181fa9a03d5539840a4c62056982784
$ docker run -d --name proxy   --network cx nginx:1.27-alpine
d53038813b1ed05755b5ee8aabc736d19e86c63bc80fa3830e42077edb2ecbb8
$ docker run -d --name client  --network cx alpine:3.21 tail -f /dev/null
1cd998d12155e8209ec5f021f771028974ec21c6f32f2d27bab71f13dcbec705
$ docker exec client sh -c 'apk add --no-cache curl >/dev/null'
```

```console runnable
$ docker exec backend sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiA9IC9zdGF0dXMgewogICAgc3R1Yl9zdGF0dXM7CiAgfQogIGxvY2F0aW9uIC8gewogICAgZGVmYXVsdF90eXBlIHRleHQvcGxhaW47CiAgICByZXR1cm4gMjAwICJvayI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
$ docker exec backend nginx -s reload
2026/11/14 09:41:12 [notice] 42#42: signal process started
$ wait-for "docker exec client curl -s http://backend/status -o /dev/null" --timeout 30
```

Two requests on one curl invocation reuse the connection; `num_connects` counts how many were
actually opened:

```console runnable
$ docker exec client curl -s -o /dev/null -w 'connects=%{num_connects}\n' http://backend/ http://backend/
connects=1
okconnects=0
```

The second request reports no new connection -- `connects=1` for the pair, not 2. That is keep-alive
on the client side of the proxy, saving a handshake per request after the first.

## Upstream pooling

The backend side is the one people forget, and it is where the backend actually feels the cost. By
default, nginx talks to an upstream with HTTP/1.0 and a `Connection: close` -- it opens a fresh TCP
connection to the backend *for every single request* and tears it down after. A proxy serving ten
thousand requests a second, however nicely it reuses client connections, hammers the backend with ten
thousand new connections a second. Every one is a handshake, a socket in `TIME_WAIT` afterward, and a
slot against the backend's connection limit.

**Upstream connection pooling** fixes it: the proxy keeps a pool of open connections to the backend and
reuses them across client requests. In nginx it is three lines -- an `upstream` block with a
`keepalive` count, plus `proxy_http_version 1.1` and clearing the `Connection` header so the backend
is not told to close:

```nginx
upstream back {
  server backend:80;
  keepalive 16;
}
server {
  listen 80;
  server_name _;
  location / {
    proxy_pass http://back;
    proxy_http_version 1.1;
    proxy_set_header Connection "";
  }
}
```

To measure the difference we need to see the backend's side. nginx's `stub_status` exposes a running
count of **accepted** connections; its third line is `accepts handled requests`, and the first number
is every connection the backend has ever accepted. Watch that number move as requests pass through a
pooling proxy versus a plain one.

Stand up both proxies against the same backend. The plain one uses nginx's default per-request
connection; the pool one reuses:

```console runnable
$ docker run -d --name proxy-plain --network cx nginx:1.27-alpine
6e73e01e2f38d723fc7fe04bce999a8ecd38675ab5cf65bd39b8a34760a1604c
$ docker run -d --name proxy-pool  --network cx nginx:1.27-alpine
444304d8560b9c97a147749160dfd1a20295bb7413cf84c2cad355ccb9c3e34f
$ docker exec proxy-plain sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiAvIHsKICAgIHByb3h5X3Bhc3MgaHR0cDovL2JhY2tlbmQ7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf' && docker exec proxy-plain nginx -s reload
2026/11/14 09:41:14 [notice] 42#42: signal process started
$ docker exec proxy-pool sh -c 'echo dXBzdHJlYW0gYmFjayB7CiAgc2VydmVyIGJhY2tlbmQ6ODA7CiAga2VlcGFsaXZlIDE2Owp9CnNlcnZlciB7CiAgbGlzdGVuIDgwOwogIHNlcnZlcl9uYW1lIF87CiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9iYWNrOwogICAgcHJveHlfaHR0cF92ZXJzaW9uIDEuMTsKICAgIHByb3h5X3NldF9oZWFkZXIgQ29ubmVjdGlvbiAiIjsKICB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf' && docker exec proxy-pool nginx -s reload
2026/11/14 09:41:14 [notice] 42#42: signal process started
$ wait-for "docker exec client curl -s http://proxy-pool/ -o /dev/null" --timeout 30
```

Read the backend's accepted count, send twenty requests through the plain proxy, read it again. The
delta is about twenty -- one new backend connection per request:

```console runnable
$ before=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
$ for i in $(seq 20); do docker exec client curl -s http://proxy-plain/ -o /dev/null; done
$ after=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
$ echo "plain delta=$((after-before))"
plain delta=21
```

Now the same twenty requests through the pooling proxy. The delta is a small handful -- the pool
opened a few connections and reused them across all twenty:

```console runnable
$ before=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
$ for i in $(seq 20); do docker exec client curl -s http://proxy-pool/ -o /dev/null; done
$ after=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
$ echo "pool delta=$((after-before))"
pool delta=4
```

Same client, same twenty requests, same backend. The only thing that changed is whether the proxy
reused its backend connections, and that alone decides whether the backend accepts twenty connections
or two. This is the sense in which the proxy, not the client population, sets the load on the backend.

## Buffering: unbinding a slow client from the backend

The third mechanism is about time, not count. When the backend finishes computing a response, how long
does it stay on the hook for that request? With **response buffering** on -- nginx's default -- the
proxy reads the entire response from the backend as fast as the backend can push it, lets the backend
close and move on, and *then* dribbles the bytes out to the client at whatever speed the client can
take them. A client on a slow phone link downloading a 5 MB file holds a connection to the *proxy* for
ten seconds; the backend was finished in milliseconds.

Turn buffering off (`proxy_buffering off;`) and the backend is coupled directly to the client's
download speed: the backend worker, or thread, or goroutine, stays allocated to that request until the
last byte reaches the slow client. A few thousand slow clients and every backend worker is parked
waiting on a network it cannot hurry -- the backend is at capacity while doing no work. This is the
same slow-client exhaustion that gives rise to attacks like Slowloris, and buffering at the proxy is
the standard defence: the proxy, which is built to hold many idle and slow connections cheaply, absorbs
them so the backend, which is not, never sees them.

```mermaid
flowchart LR
  subgraph on["proxy_buffering on"]
    B1[Backend] -->|"fast burst,<br/>then free"| P1[Proxy buffer]
    P1 -->|"slow trickle"| C1[Slow client]
  end
  subgraph off["proxy_buffering off"]
    B2[Backend] -->|"held the whole<br/>download, worker pinned"| C2[Slow client]
  end
```

The trade is not free: buffering costs memory (and, past a threshold, temporary disk) on the proxy, and
it adds latency to the *first* byte for a response that is genuinely streamed -- which is why you turn
it off deliberately for Server-Sent Events, long-poll, or a streaming API, and leave it on for
everything else. The default is on because the common case is a backend you want to protect from slow
clients.

## Measure the churn, capture it, assert the invariant

The connection count a backend sees is exactly the kind of thing to assert as an invariant rather than
a value: the precise pool delta wobbles with worker count and timing, but the *relationship* does not.
The practice task sends an identical batch through a plain proxy and a pooling proxy, captures each
backend-accept delta, and asserts the invariants -- the plain proxy caused at least one backend
connection per request, the pool caused strictly fewer, and fewer than the request count.

```task
id: cx-pooling-cuts-churn
title: "Pool the upstream, cut the backend's churn"
goal: |
  The setup has built a network `cx`, a `backend` nginx exposing `stub_status` at `/status` (whose
  third line is `accepts handled requests`), a `proxy-plain` that uses nginx's default per-request
  upstream connection, a `proxy-pool` that reuses upstream connections with a keepalive pool, and a
  `client` with curl.

  Send the same batch of 20 requests through each proxy and measure how many connections the backend
  accepted for each:

  1. Read the backend's accepted-connection count (first field of the third `/status` line). Send 20
     requests through `proxy-plain`. Read the count again. Call the difference the plain delta.
  2. Do the same through `proxy-pool`. Call the difference the pool delta.
  3. Capture the event `churn` with fields `plain=<plain delta>`, `pool=<pool delta>`,
     `perrequest=yes` if the plain delta is at least 20 (`no` otherwise), and `pooled_fewer=yes` if
     the pool delta is both less than the plain delta and less than 20 (`no` otherwise).

  The deltas are transient, so capture the computed verdict and assert on it rather than racing a live
  count.
hints:
  - "Read the count: `docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}'`."
  - "Loop a batch: `for i in $(seq 20); do docker exec client curl -s http://proxy-plain/ -o /dev/null; done`."
  - "Compute booleans in the shell with `[ \"$plain\" -ge 20 ]` and `[ \"$pool\" -lt \"$plain\" ] && [ \"$pool\" -lt 20 ]`, then `cap churn ...`."
setup: |
  : > /tmp/evidence.jsonl
  docker rm -f backend proxy-plain proxy-pool client >/dev/null 2>&1
  docker network rm cx >/dev/null 2>&1
  docker network create cx >/dev/null
  docker run -d --name backend --network cx nginx:1.27-alpine >/dev/null
  docker run -d --name proxy-plain --network cx nginx:1.27-alpine >/dev/null
  docker run -d --name proxy-pool  --network cx nginx:1.27-alpine >/dev/null
  docker run -d --name client --network cx alpine:3.21 tail -f /dev/null >/dev/null
  docker exec client sh -c 'apk add --no-cache curl >/dev/null'
  docker exec backend sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiA9IC9zdGF0dXMgewogICAgc3R1Yl9zdGF0dXM7CiAgfQogIGxvY2F0aW9uIC8gewogICAgZGVmYXVsdF90eXBlIHRleHQvcGxhaW47CiAgICByZXR1cm4gMjAwICJvayI7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec backend nginx -s reload
  docker exec proxy-plain sh -c 'echo c2VydmVyIHsKICBsaXN0ZW4gODA7CiAgc2VydmVyX25hbWUgXzsKICBsb2NhdGlvbiAvIHsKICAgIHByb3h5X3Bhc3MgaHR0cDovL2JhY2tlbmQ7CiAgfQp9Cg== | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec proxy-plain nginx -s reload
  docker exec proxy-pool sh -c 'echo dXBzdHJlYW0gYmFjayB7CiAgc2VydmVyIGJhY2tlbmQ6ODA7CiAga2VlcGFsaXZlIDE2Owp9CnNlcnZlciB7CiAgbGlzdGVuIDgwOwogIHNlcnZlcl9uYW1lIF87CiAgbG9jYXRpb24gLyB7CiAgICBwcm94eV9wYXNzIGh0dHA6Ly9iYWNrOwogICAgcHJveHlfaHR0cF92ZXJzaW9uIDEuMTsKICAgIHByb3h5X3NldF9oZWFkZXIgQ29ubmVjdGlvbiAiIjsKICB9Cn0K | base64 -d > /etc/nginx/conf.d/default.conf'
  docker exec proxy-pool nginx -s reload
  wait-for "docker exec client curl -s http://proxy-plain/ -o /dev/null" --timeout 30
  wait-for "docker exec client curl -s http://proxy-pool/ -o /dev/null" --timeout 30
checks:
  - name: "the plain proxy opened at least one backend connection per request"
    run: assert-evidence churn --where perrequest=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
  - name: "the pool opened strictly fewer than the plain proxy, and fewer than the request count"
    run: assert-evidence churn --where pooled_fewer=yes >/dev/null && echo CONFIRMED
    expect: CONFIRMED
solution: |
  b1=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
  for i in $(seq 20); do docker exec client curl -s http://proxy-plain/ -o /dev/null; done
  a1=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
  plain=$((a1-b1))
  b2=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
  for i in $(seq 20); do docker exec client curl -s http://proxy-pool/ -o /dev/null; done
  a2=$(docker exec client sh -c 'curl -s http://backend/status' | awk 'NR==3{print $1}')
  pool=$((a2-b2))
  if [ "$plain" -ge 20 ]; then pr=yes; else pr=no; fi
  if [ "$pool" -lt "$plain" ] && [ "$pool" -lt 20 ]; then pf=yes; else pf=no; fi
  cap churn plain="$plain" pool="$pool" perrequest="$pr" pooled_fewer="$pf"
```

```console runnable
$ docker rm -f backend proxy-plain proxy-pool client
backend
proxy-plain
proxy-pool
client
$ docker network rm cx
Error response from daemon: error while removing network: network cx has active endpoints (name:"proxy" id:"1389e1226c86")
exit status 1
```

A reverse proxy earns its place by refusing to pass the client population straight through to the
backend. Keep-alive spares a handshake per request on the client side; upstream pooling spares a fresh
backend connection per request, so the backend's connection load is set by the proxy's pool, not by how
many clients are out there; buffering spares a backend worker from being pinned to a slow client's
download. Each one moves a cost from the backend, which is scarce, to the proxy, which is built to hold
connections cheaply. That is the whole argument for the tier, and it is why the next module -- spreading
load across several backends -- assumes the proxy is already standing in front of them.

```quiz
id: cx-upstream-default
question: "By default, how does nginx connect to an upstream backend for proxied requests, and why does it matter at scale?"
options:
  - text: "It opens a fresh TCP connection per request (HTTP/1.0 with Connection: close), so a proxy serving N requests hits the backend with N new connections unless you enable upstream keepalive"
    correct: true
  - text: "It reuses a single long-lived connection for all requests automatically, so the backend only ever sees one connection"
    correct: false
  - text: "It multiplexes all requests over one HTTP/2 connection to the backend by default"
    correct: false
  - text: "It mirrors the client's connection one-to-one, so backend connections equal client connections"
    correct: false
explain: "nginx defaults to HTTP/1.0 to the upstream and closes the connection after each response, so without pooling the backend accepts one new connection per proxied request -- every one a handshake and a socket left in TIME_WAIT. An upstream block with a keepalive count, plus proxy_http_version 1.1 and a cleared Connection header, makes nginx reuse a pool of backend connections, so the backend's connection load is set by the pool size rather than the request rate."
```

```quiz
id: cx-buffering
question: "With proxy_buffering on, a slow client downloads a large response. What is the backend doing while the client slowly receives bytes?"
options:
  - text: "Nothing for that request -- the proxy read the whole response quickly and freed the backend; the proxy holds the bytes and trickles them to the slow client on its own"
    correct: true
  - text: "Holding its worker allocated to the request until the slow client receives the last byte"
    correct: false
  - text: "Re-sending the response repeatedly until the client acknowledges it"
    correct: false
  - text: "Buffering the response itself, since the proxy only forwards headers"
    correct: false
explain: "Buffering decouples the two connections in time: nginx drains the response from the backend as fast as the backend can push it, lets the backend close and move on, then feeds the slow client at the client's pace. Turn buffering off and the backend worker stays pinned to the request for the whole slow download -- which is how a few thousand slow clients exhaust a backend while it does no real work. The proxy absorbs slow clients cheaply; the backend should not have to."
```

```quiz
id: cx-who-sets-load
question: "The same 20 requests sent through a plain proxy cause ~20 backend connections; through a pooling proxy they cause a handful. What is the general lesson?"
options:
  - text: "The proxy's connection handling, not the number of clients, decides how many connections the backend must accept -- the tier exists to decouple the two populations"
    correct: true
  - text: "Pooling makes the requests faster, which is why fewer connections are needed"
    correct: false
  - text: "The backend refuses connections once the pool is full, so the count drops"
    correct: false
  - text: "The pooling proxy drops some of the 20 requests, so the backend sees fewer"
    correct: false
explain: "All 20 requests were served in both cases -- nothing was dropped or sped into needing fewer connections. The only variable was whether the proxy reused its backend connections. A proxy sits between a large, churny client population and a small, expensive backend pool, and its connection handling is precisely what keeps the backend's connection count tied to the pool size rather than to how many clients are out on the internet."
```
