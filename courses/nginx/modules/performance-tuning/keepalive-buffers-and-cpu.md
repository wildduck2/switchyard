---
id: keepalive-buffers-and-cpu
title: "Keep-alive, buffers and CPU"
summary: "The last costs a request carries: new connections, memory and CPU. Measure what keep-alive saves on the client side with ab and the TIME-WAIT count, cap it with keepalive_requests and count the closes, compare a bare proxy_pass with an upstream group that keeps its connections, work out when a proxy runs out of ports, add up the buffers a connection and a request hold, measure gzip levels, full TLS handshakes and HTTP/2 multiplexing as CPU, and see how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs size the same things."
minutes: 45
objectives:
  - "Measure keep-alive to clients with `ab`, with and without `-k`, and count the TIME-WAIT sockets it saves"
  - "Set `keepalive_timeout`, `keepalive_requests` and `keepalive_time` for clients, and predict the closes `keepalive_requests` causes"
  - "Keep connections to a back end with an `upstream` group and `keepalive`, measure the difference from a bare `proxy_pass`, and size the upstream's `keepalive_requests`, `keepalive_time` and `keepalive_timeout`"
  - "Work out how fast new connections to one back end exhaust the local port range"
  - "Add up the buffers per connection and per request, and say which to raise when nginx warns about temporary files"
  - "Measure the CPU cost of `gzip_comp_level`, of full TLS handshakes, and of HTTP/2 with one stream against ten"
  - "Compare how Apache httpd, HAProxy, Caddy, Traefik, Envoy and the CDNs handle workers, connections and buffers"
sources:
  - title: "nginx: ngx_http_core_module (keepalive_timeout, keepalive_requests, keepalive_time, client buffers)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_requests
  - title: "nginx: ngx_http_upstream_module (keepalive, keepalive_requests, keepalive_time, keepalive_timeout)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive
  - title: "nginx: ngx_http_proxy_module (proxy_buffering, proxy_buffers, proxy_buffer_size, proxy_busy_buffers_size)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_gzip_module"
    url: https://nginx.org/en/docs/http/ngx_http_gzip_module.html
  - title: "nginx: ngx_http_ssl_module"
    url: https://nginx.org/en/docs/http/ngx_http_ssl_module.html
  - title: "nginx: ngx_http_v2_module"
    url: https://nginx.org/en/docs/http/ngx_http_v2_module.html
  - title: "Linux kernel: IP sysctl (ip_local_port_range, tcp_tw_reuse)"
    url: https://docs.kernel.org/networking/ip-sysctl.html
  - title: "Apache httpd: event MPM"
    url: https://httpd.apache.org/docs/2.4/mod/event.html
  - title: "HAProxy 3.2 configuration manual (nbthread, maxconn, fd-hard-limit, tune.bufsize)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy blog: HAProxy Forwards Over 2 Million HTTP Requests per Second on a Single AWS Arm Instance"
    url: https://www.haproxy.com/blog/haproxy-forwards-over-2-million-http-requests-per-second-on-a-single-aws-arm-instance
  - title: "Caddy: reverse_proxy (transport keepalive options)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: ServersTransport"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/
  - title: "Go 1.25 release notes (container-aware GOMAXPROCS)"
    url: https://go.dev/doc/go1.25
  - title: "Envoy: Threading model"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/intro/threading_model
---

## The setup

One worker again, so that each measurement is one worker's work, and a 1 KiB file:

```console runnable
$ sudo sed -i 's/^worker_processes .*/worker_processes 1;/' /etc/nginx/nginx.conf; mkdir -p ~/lab/site; printf '%01023d\n' 0 > ~/lab/site/1k.txt; cat /usr/share/common-licenses/* > ~/lab/site/licenses.txt 2>/dev/null; wc -c ~/lab/site/*
  1024 /home/learner/lab/site/1k.txt
324173 /home/learner/lab/site/licenses.txt
325197 total
```
<!-- capture: the size of licenses.txt depends on the base-files package -->

`licenses.txt` is every license text in `/usr/share/common-licenses`, a few hundred kilobytes of English for the gzip section; `2>/dev/null` hides complaints about any folder in there.

```sh runnable
sudo tee /etc/nginx/conf.d/bench.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    root /home/learner/lab/site;
    access_log off;

    location /ka10/ {
        alias /home/learner/lab/site/;
        keepalive_requests 10;
    }

    location /gz1/ {
        alias /home/learner/lab/site/;
        gzip on;
        gzip_types text/plain;
        gzip_comp_level 1;
    }

    location /gz9/ {
        alias /home/learner/lab/site/;
        gzip on;
        gzip_types text/plain;
        gzip_comp_level 9;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/ka10/1k.txt)" = 200 ] && [ "$(ps --ppid "$(cat /run/nginx.pid)" -o args= | grep -c 'worker process')" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

## Keep-alive to clients

[[connections-and-limits]] watched one connection carry many requests. Here is what that saves, 2,000 requests from 10 clients, without and with keep-alive:

```console runnable
$ for k in "" -k; do b=$(ss -Htan state time-wait '( sport = :80 )' | wc -l); echo "${k:-without -k}"; ab $k -n 2000 -c 10 http://static.example.test/1k.txt 2>/dev/null | grep -E '^(Complete|Keep-Alive|Requests per second)'; echo "new TIME-WAIT on port 80: $(( $(ss -Htan state time-wait '( sport = :80 )' | wc -l) - b ))"; done
without -k
Complete requests:      2000
Requests per second:    6870.52 [#/sec] (mean)
new TIME-WAIT on port 80: 2000
-k
Complete requests:      2000
Keep-Alive requests:    2000
Requests per second:    14102.37 [#/sec] (mean)
new TIME-WAIT on port 80: 0
```
<!-- capture: about 2000 new TIME-WAIT sockets without -k and about 0 with it; the keep-alive rate higher; the rates themselves vary -->

- **`${k:-without -k}`** prints `k`, or the words `without -k` when it is empty; **`ab $k`** passes `-k` or nothing.
- **`ss -Htan state time-wait '( sport = :80 )'`**: TCP sockets on the server's port 80 in **TIME-WAIT**, the state a closed connection stays in on the side that closed first, for about a minute, so that stray packets of the old connection cannot be taken for a new one ([[reverse-proxy-basics]] counted them on the back-end side).

Without `-k`, ab sends HTTP/1.0 requests without keep-alive, nginx closes each connection after its response, and every request leaves a TIME-WAIT socket on the server and costs a handshake. With keep-alive, ten connections carried all 2,000 requests. The rate roughly doubled here, on loopback, where a handshake costs no network round trip at all; across a real network each new connection also costs the client a round trip before its first byte, and over HTTPS a TLS handshake (below).

The three client-side settings, all in `http`, `server` and `location` ([[connections-and-limits]] has the details):

| Directive | Default | What it bounds |
| --- | --- | --- |
| [`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_timeout) | `75s` (the stock file sets 65) | how long an idle connection waits for its next request; `0` turns keep-alive off |
| [`keepalive_requests`](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_requests) | `1000` (100 before 1.19.10) | requests per connection |
| [`keepalive_time`](https://nginx.org/en/docs/http/ngx_http_core_module.html#keepalive_time) | `1h` | a connection's age; checked when a request ends |

An idle keep-alive connection is cheap in nginx: when a connection goes idle, nginx frees the request's memory and the large header buffers ("If after the end of request processing a connection is transitioned into the keep-alive state, these buffers are released"), so what remains is a slot in `worker_connections`, a descriptor, and the kernel's socket. A long `keepalive_timeout` is therefore mostly a question of slots and descriptors, which the third lesson sized. `keepalive_requests` and `keepalive_time` exist to close connections now and then: "Closing connections periodically is necessary to free per-connection memory allocations."

What `keepalive_requests` costs can be counted exactly:

```console runnable
$ b=$(ss -Htan state time-wait '( sport = :80 )' | wc -l); ab -k -n 100 -c 1 http://static.example.test/ka10/1k.txt 2>/dev/null | grep -E '^(Complete|Keep-Alive)'; echo "new TIME-WAIT on port 80: $(( $(ss -Htan state time-wait '( sport = :80 )' | wc -l) - b ))"
Complete requests:      100
Keep-Alive requests:    90
new TIME-WAIT on port 80: 10
```
<!-- capture: 100 complete, exactly 90 keep-alive, about 10 new TIME-WAIT -->

With **`keepalive_requests 10`**, every tenth response carries `Connection: close`, and ab, one request at a time (**`-c 1`**), counts it as not kept alive: 100 requests, 10 closes, 10 new connections. At the default of 1,000 a busy client reconnects once per thousand requests, which is nothing; a value as low as 10 makes every tenth request pay for a new connection.

## Keep-alive to back ends

Each request nginx proxies needs a connection to a back end. [[reverse-proxy-basics]] counted the connections and [[upstreams-and-load-balancing]] watched the pool: since 1.29.7 every `upstream` group keeps idle connections by default, `keepalive 32 local`, up to 32 per worker and per location, and nginx speaks HTTP/1.1 to it without a `Connection` header. A bare `proxy_pass http://127.0.0.1:8081` is an implicit upstream and keeps nothing. Here is what that difference costs in requests a second:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
upstream app {
    server 127.0.0.1:8081;
}

server {
    listen 80;
    server_name api.example.test;
    access_log off;

    location /plain/ {
        proxy_pass http://127.0.0.1:8081/;
    }

    location /keep/ {
        proxy_pass http://app/;
    }
}
EOF
```

- **`/plain/`**: a bare address, so a new connection to app1 for every request.
- **`/keep/`**: the group `app`, with its default pool of up to 32 idle connections for this location in each worker.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/keep/bytes/100)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in plain keep; do b=$(ss -Htan state time-wait '( sport = :8081 or dport = :8081 )' | wc -l); printf '/%-7s' "$p/"; wrk -t1 -c10 -d3s http://api.example.test/$p/bytes/100 | grep -E '^Requests/sec'; echo "         new TIME-WAIT with port 8081: $(( $(ss -Htan state time-wait '( sport = :8081 or dport = :8081 )' | wc -l) - b ))"; done
/plain/ Requests/sec:   1830.27
         new TIME-WAIT with port 8081: 5491
/keep/  Requests/sec:   4512.66
         new TIME-WAIT with port 8081: 0
```
<!-- capture: thousands of new TIME-WAIT sockets for /plain/ and about 0 for /keep/; /keep/ with the higher rate; the rates vary -->

- **`wrk -t1 -c10 -d3s`**: ten client connections for three seconds, kept alive on the client side in both cases, so that only the back-end side differs.
- **`/bytes/100`**: labapp answers 100 bytes of text, so the work per request is tiny and the connection is most of the cost.

Through `/plain/`, every request paid for a new connection to app1, a handshake and a close, and left a socket in TIME-WAIT. labapp makes it worse, as many back ends do: it starts a thread for each connection, so a new connection costs the back end a thread too. Through `/keep/`, the ten client connections needed about ten back-end connections, and they stayed open for the whole run.

### When a proxy runs out of ports

Each connection nginx opens to a back end takes a local port from `net.ipv4.ip_local_port_range`, 32768 to 60999 by default, so 28,232 ports for one back-end address and port. A connection that nginx closes holds its port in TIME-WAIT for about 60 seconds. So without keep-alive:

28,232 ports / 60 seconds = about 470 new connections a second

to a single back end, and the next `connect()` fails with `EADDRNOTAVAIL`, which nginx logs as `connect() to 127.0.0.1:8081 failed (99: Cannot assign requested address)` and answers 502. The `/plain/` run above opened more than that every second without trouble only because `net.ipv4.tcp_tw_reuse` is `2` by default: loopback connections may reuse a port in TIME-WAIT. Across a real network the default does not apply, and keep-alive to the back end is what keeps a busy proxy inside the limit. The kernel settings themselves, and `proxy_bind` to spread connections over several local addresses, are the other way out; this course reads the kernel's values and does not change them.

### Sizing the pool

[[upstreams-and-load-balancing]] covers the four `upstream` directives in detail; for performance, three points:

- [`keepalive`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive) caps the **idle** connections a worker keeps, not the connections it opens: under load a worker opens as many as its requests need. Size it near the number of requests a worker usually has in flight to the group. Too small, and every burst ends with closes that the next burst pays for again; too large, and the back end holds idle connections, which cost labapp a thread each.
- [`keepalive_requests`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_requests) (default 1000) and [`keepalive_time`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_time) (default 1h) close a busy connection now and then; at their defaults that costs one new connection per thousand requests.
- [`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_timeout) (default 60s) must stay shorter than the back end's own idle timeout, or the back end closes first and a request sent at that moment fails.

Two configurations quietly empty the pool, both from [[websockets-and-streaming]] and [[reverse-proxy-basics]]: a `proxy_set_header Connection close;` left from an old configuration, and a WebSocket map whose `''` line sends `close` for every request without an `Upgrade` header. Since 1.29.7 that line should be `'' '';`. Either one turns `/keep/` back into `/plain/`, and only a TIME-WAIT count or the back end's `client` port shows it.

## Buffers: memory per connection and per request

Every buffer in nginx is sized per connection or per request, and memory is the size times how many are in use at once. The ones a static site and a proxy use, with the modules that taught them:

| Buffer | Directive and default | When it is allocated |
| --- | --- | --- |
| Request line and headers | [`client_header_buffer_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_header_buffer_size) `1k` | for each request being read |
| Long request lines and headers | [`large_client_header_buffers`](https://nginx.org/en/docs/http/ngx_http_core_module.html#large_client_header_buffers) `4 8k` | "only on demand", released when the connection goes idle ([[connections-and-limits]]) |
| Request body | [`client_body_buffer_size`](https://nginx.org/en/docs/http/ngx_http_core_module.html#client_body_buffer_size) `8k\|16k` | per request with a body; the rest goes to a temporary file ([[connections-and-limits]]) |
| Response header from a back end | [`proxy_buffer_size`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffer_size) `4k\|8k` | per proxied request ([[buffering-timeouts-and-errors]]) |
| Response body from a back end | [`proxy_buffers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffers) `8 4k\|8k`, of which [`proxy_busy_buffers_size`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_busy_buffers_size) `8k\|16k` may be sending to the client | as needed, with [`proxy_buffering`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_buffering) `on`, the rest to a temporary file ([[buffering-timeouts-and-errors]]) |
| File reads without sendfile | `output_buffers` `2 32k` | per response (last lesson) |
| Compression | [`gzip_buffers`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_buffers) `32 4k\|16 8k` | per compressed response ([[compression-and-response-filters]]) |
| TLS records | [`ssl_buffer_size`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_buffer_size) `16k` | per TLS connection sending ([[tls-in-nginx]]) |
| HTTP/2 input | [`http2_recv_buffer_size`](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_recv_buffer_size) `256k` | once per worker |

`postpone_output` adds nothing to this: it only holds back output smaller than 1,460 bytes until there is more.

Two rules follow. First, defaults are small on purpose: a proxy with 10,000 responses in flight holds at most 36 KB each with `proxy_buffers 8 4k`, 360 MB, and 5 GB with `8 64k`. Second, raise a buffer where nginx says it is short and nowhere else. The sign for responses is the warning `an upstream response is buffered to a temporary file` in the error log ([[buffering-timeouts-and-errors]]): raise `proxy_buffers` in the location whose responses produce it, to hold the usual response size, not in `http` for every location. With `proxy_buffering off`, nginx uses only `proxy_buffer_size` and passes the response on as it arrives, which saves memory and ties the back end to the client's speed.

## CPU: gzip levels

[`gzip_comp_level`](https://nginx.org/en/docs/http/ngx_http_gzip_module.html#gzip_comp_level) "Sets a gzip compression level of a response. Acceptable values are in the range from 1 to 9." The default is 1. [[compression-and-response-filters]] compared the sizes; here is the CPU, one worker compressing the same 300 KB file each time:

```console runnable
$ for l in 1 9; do curl -sS -m 10 -H 'Accept-Encoding: gzip' -o /dev/null -w "level $l: %{size_download} bytes, " http://static.example.test/gz$l/licenses.txt; h2load --h1 -n 200 -c 4 -H 'Accept-Encoding: gzip' http://static.example.test/gz$l/licenses.txt | grep '^finished'; done
level 1: 113302 bytes, finished in 1.02s, 196.08 req/s, 21.67MB/s
level 9: 88245 bytes, finished in 3.81s, 52.49 req/s, 4.42MB/s
```
<!-- capture: level 9 smaller by some per cent and several times slower; the sizes depend on the file and the rates vary -->

- **`-H 'Accept-Encoding: gzip'`**: both tools ask for gzip, so every response is compressed on the fly.

One worker compressing is busy for the whole run, so requests a second here is roughly one over the CPU time per response. Level 9 saved some more bytes and cost several times the CPU. For text compressed on every request, low levels (1 to 5) usually give most of the saving; the higher levels are worth it only for files compressed once, ahead of time, and served with `gzip_static` ([[compression-and-response-filters]]), where the CPU is spent once, not per request.

## CPU: TLS handshakes

A full TLS handshake costs the server a signature with its private key and a key exchange; the requests after it cost only symmetric encryption, which current CPUs do quickly. A certificate for `example.test` from the lab CA, and a server on 443:

```console runnable
$ nlab cert example.test > /dev/null; ls ~/lab/certs
example.test.crt  example.test.key
```

```sh runnable
sudo tee /etc/nginx/conf.d/tls.conf > /dev/null <<'EOF'
server {
    listen 443 ssl;
    http2 on;
    server_name example.test;
    ssl_certificate     /home/learner/lab/certs/example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/example.test.key;
    root /home/learner/lab/site;
    access_log off;
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' https://example.test/1k.txt)" = 200 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for k in "" -disable-keepalive; do echo "${k:-kept connections}"; hey -n 2000 -c 10 $k https://example.test/1k.txt | grep -E 'Requests/sec|DNS\+dialup|^  \['; done
kept connections
  Requests/sec:	9875.1102
  DNS+dialup:	0.0001 secs, 0.0000 secs, 0.0089 secs
  [200]	2000 responses
-disable-keepalive
  Requests/sec:	1489.3302
  DNS+dialup:	0.0058 secs, 0.0021 secs, 0.0310 secs
  [200]	2000 responses
```
<!-- capture: 2000 responses both times; with -disable-keepalive DNS+dialup in milliseconds and requests a second several times lower -->

- **`hey -disable-keepalive`**: a new connection, and so a full TLS handshake, for every request. hey does not resume TLS sessions.
- **`DNS+dialup`** (average, fastest, slowest): the time to get a connection, which for HTTPS includes the handshake; with kept connections it is spent ten times, so its average is near zero.

The difference between the two rates is mostly the handshakes. Three things cut that cost, all in [[tls-in-nginx]]: keep-alive, so that a client does one handshake for many requests; session resumption, so that a returning client skips the signature ([`ssl_session_cache`](https://nginx.org/en/docs/http/ngx_http_ssl_module.html#ssl_session_cache) `shared:SSL:10m` holds about 40,000 sessions for all workers; "one megabyte of the cache contains about 4000 sessions"); and an ECDSA certificate, whose signatures cost far less CPU than RSA's. `nlab cert` makes ECDSA keys; `nlab cert --rsa example.test` makes an RSA one, if you want to run the same two hey commands against it.

## CPU: HTTP/2 multiplexing

HTTP/2 carries many requests at once on one connection, as streams. h2load's **`-m`** sets how many streams each client keeps open:

```console runnable
$ for m in 1 10; do echo "-m $m"; h2load -n 10000 -c 1 -m $m https://example.test/1k.txt | grep -E '^(Application|finished)'; done
-m 1
Application protocol: h2
finished in 2.10s, 4761.90 req/s, 5.12MB/s
-m 10
Application protocol: h2
finished in 0.82s, 12195.12 req/s, 13.05MB/s
```
<!-- capture: h2 both times; the run with ten streams finishes sooner; the values vary -->

- **`-c 1`**: one client, one connection, one TLS handshake. **`-m 1`**: one request at a time on it, each waiting for the last, like HTTP/1.1 without pipelining. **`-m 10`**: ten at a time.

The same connection and the same handshake carried more requests a second with ten streams: the worker had ten requests to work on per wake-up instead of one, and the client never waited idle. [`http2_max_concurrent_streams`](https://nginx.org/en/docs/http/ngx_http_v2_module.html#http2_max_concurrent_streams), 128 by default, caps the streams per connection ([[http2-and-http3]]). Each open stream holds its own request's memory, so the cap is also a memory limit per connection.

## How others do it

Every server in this course faces the same three questions: how many threads or processes, how many connections, and how much buffer per connection. They answer with different defaults and different knobs:

| Product | Concurrency | Main knobs | Defaults worth knowing |
| --- | --- | --- | --- |
| nginx | a process per CPU, one event loop each, optional thread pools for disk | `worker_processes`, `worker_connections`, `worker_rlimit_nofile`, `keepalive` | `worker_processes auto` counts CPUs online, not the quota |
| Apache httpd | MPMs: `prefork` (a process per connection), `worker` (a thread per connection), [`event`](https://httpd.apache.org/docs/2.4/mod/event.html) (threads, plus a listener thread that holds idle keep-alive connections) | `MaxRequestWorkers`, `ThreadsPerChild`, `ServerLimit`, `AsyncRequestWorkerFactor` | event: `AsyncRequestWorkerFactor 2`, so at most (2 + 1) times `MaxRequestWorkers` connections |
| HAProxy | one process, threads with an event loop each | [`nbthread`](https://docs.haproxy.org/3.2/configuration.html), `maxconn`, `fd-hard-limit`, `tune.bufsize` | `nbthread` defaults to the CPUs the process is bound to; `maxconn` is computed from the file-descriptor limit; `fd-hard-limit 1048576`; `tune.bufsize 16384` per buffer |
| Caddy | Go: goroutines on `GOMAXPROCS` threads | Go's `GOMAXPROCS`; [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) transport `keepalive`, `keepalive_idle_conns_per_host` | Go 1.25 sets `GOMAXPROCS` from the cgroup quota ([Go 1.25](https://go.dev/doc/go1.25)); back-end idle connections kept `2m`, 32 per host |
| Traefik | Go, like Caddy | [`serversTransport`](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/) `maxIdleConnsPerHost`, `forwardingTimeouts` | `idleConnTimeout 90s`; few knobs beyond these |
| Envoy | "single process, multiple threads": a main thread and `--concurrency` worker threads ([Threading model](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/intro/threading_model)) | `--concurrency`, per-listener `connection_balance_config` | workers "rely on the kernel to perform the balancing between threads", like nginx's shared socket |
| CDNs | someone else's servers | cache rules, origin keep-alive | most connections, TLS handshakes and compression never reach your nginx |

A few notes on the rows:

- **Apache httpd's event MPM** is closest to nginx's model for idle connections: a keep-alive connection waiting for its next request does not hold a worker thread. With `prefork` and `worker`, it does, which is why `KeepAliveTimeout` used to be kept short on Apache.
- **HAProxy** sizes itself from the file-descriptor limit, where nginx makes you set `worker_connections` and `worker_rlimit_nofile`. Its benchmark culture is strong and vendor-run: HAProxy's maintainer measured 2 million requests a second on one 64-core AWS Arm instance, with empty responses, heavy tuning and the network card's packet rate as the limit ([HAProxy blog](https://www.haproxy.com/blog/haproxy-forwards-over-2-million-http-requests-per-second-on-a-single-aws-arm-instance)). Like nginx's own posts in this module, read such numbers as a ceiling on someone else's hardware.
- **Caddy and Traefik** are Go programs; their concurrency is the Go runtime's, and `GOMAXPROCS` is the equivalent of `worker_processes`. Since Go 1.25 the runtime reads the container's CPU quota, the thing `worker_processes auto` misses.
- **Envoy** recommends "the number of worker threads to be equal to the number of hardware threads on the machine", and can force an even spread of connections over its workers where the kernel's is not good enough.
- **CDNs** move the work instead of tuning it: they terminate TLS and keep-alive with the clients, compress and cache, and keep a few long-lived connections to your origin.

When you would pick each: nginx when you want static files, proxying and caching in one process with explicit, predictable knobs; Apache httpd's event MPM when you need its modules or `.htaccess` and want nginx-like idle connections; HAProxy for a proxy that sizes itself and exposes the most load-balancing detail; Caddy or Traefik when automatic HTTPS and configuration from service discovery matter more than tuning; Envoy for a service mesh or many dynamic listeners; a CDN in front of any of them when the clients are spread over the world.

```mistakes
- **A bare `proxy_pass` to an address on a busy proxy.** It keeps no connections; put the address in an `upstream` group.
- **`keepalive` in an `upstream` read as a connection limit.** It caps the idle connections kept per worker; busy workers open more.
- **An upstream `keepalive_timeout` longer than the back end's idle timeout.** The back end closes first, and a request sent at that moment fails.
- **A leftover `Connection: close` to the back end.** From `proxy_set_header` or an old WebSocket map; every request then opens a connection.
- **Trusting loopback on port exhaustion.** `tcp_tw_reuse` defaults to loopback only; across a network 470 new connections a second to one back end use up the default range.
- **Raising buffers in `http` for every location.** Memory is per request in flight; raise them where the temporary-file warning appears.
- **`gzip_comp_level 9` on every request.** Most of the saving comes at low levels; precompress files for the highest.
- **Benchmarking HTTPS without keep-alive and calling it nginx's speed.** That measures handshakes; say which you measured.
- **Comparing products by vendor benchmarks.** Each vendor's test is a ceiling on its own hardware; measure your traffic on yours.
```

## Practice

```quiz
id: kb-implicit
question: "`proxy_pass http://127.0.0.1:8081;` with no upstream block, in nginx 1.31.8. How many requests does each back-end connection carry?"
options:
  - text: One; an implicit upstream has no keepalive cache
    correct: true
  - Up to 1000, the upstream keepalive_requests default
  - Up to 32 at a time
  - As many as the client sends on its connection
explain: The default keepalive 32 local applies to upstream {} groups only.
```

```quiz
id: kb-ka10
question: "With `keepalive_requests 10;`, ab sends 100 requests one at a time with `-k`. What does it report?"
options:
  - text: "Keep-Alive requests: 90"
    correct: true
  - "Keep-Alive requests: 100"
  - "Keep-Alive requests: 10"
  - "Failed requests: 10"
explain: Every tenth response carries Connection close, so ten of the hundred are not kept alive.
```

```quiz
id: kb-ports
question: Without keep-alive and without TIME-WAIT reuse, about how many new connections a second can a proxy open to one back-end address and port with the default local port range?
options:
  - text: About 470, 28,232 ports held for about 60 seconds each
    correct: true
  - About 65,000
  - About 28,000
  - Unlimited; ports are reused at once
explain: Each closed connection holds its port in TIME-WAIT for about a minute.
```

```quiz
id: kb-buffers
question: "The error log shows `an upstream response is buffered to a temporary file` for requests to `/reports/` only. What is the fix?"
options:
  - text: Raise proxy_buffers in the /reports/ location to hold its usual response size
    correct: true
  - Raise proxy_buffers in the http block for every location
  - Raise client_body_buffer_size
  - Raise worker_connections
explain: Buffer memory is per request in flight, so raise it only where the responses need it.
```

```quiz
id: kb-gzip
question: Text responses are compressed on every request. Level 1 gives 113 KB at 196 requests a second; level 9 gives 88 KB at 52. What is the usual choice?
options:
  - text: A low level on the fly, and level 9 only for files compressed once ahead of time with gzip_static
    correct: true
  - Level 9 everywhere, since bandwidth costs more than CPU
  - No compression at all
  - Level 9 for small files and level 1 for large ones
explain: Higher levels save a few more per cent for several times the CPU per request.
```

```quiz
id: kb-tls
question: "hey with `-disable-keepalive` over HTTPS gives a much lower rate than with kept connections. What does the difference mostly measure?"
options:
  - text: Full TLS handshakes, one per request
    correct: true
  - The cost of HTTP/2
  - The size of the TLS records
  - DNS lookups
explain: hey does not resume sessions, so each new connection costs a signature and a key exchange.
```

```quiz
id: kb-envoy
question: How does Envoy spread connections over its worker threads by default?
options:
  - text: Every worker accepts on every listener and relies on the kernel, like nginx's shared socket
    correct: true
  - The main thread accepts and hands each connection to the least busy worker
  - One worker per listener
  - By a hash of the client address, like reuseport
explain: Its threading model doc says so; connection_balance_config can force an even spread.
```

```task
id: kb-upstream-keepalive
title: An API that keeps its connections
goal: |
  Back end app1 runs on 127.0.0.1:8081 (the setup starts it). Add `/etc/nginx/conf.d/api.conf` with:

  - an upstream group `api` with the server `127.0.0.1:8081` that keeps up to 16 idle connections per worker;
  - a server for `api.example.test` on port 80 that proxies everything to the group and closes each client connection after 50 requests.

  Test and reload.
hints:
  - "`upstream api { server 127.0.0.1:8081; keepalive 16; }`"
  - "`keepalive_requests 50;` in the server is the client side; the one in an `upstream` block is the back-end side."
  - "Two URLs in one curl command share a connection to nginx; labapp's `client` field then shows whether nginx reused its connection to app1: `curl -sS -m 10 http://api.example.test/ http://api.example.test/ | jq -r .client`"
setup: |
  ss -Hltn '( sport = :8081 )' | grep -q . || nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/api.conf /etc/nginx/conf.d/proxy.conf
  sudo nginx -t -q && sudo nginx -s reload
checks:
  - name: api.example.test reaches app1
    run: |
      i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/ 2>/dev/null)" = 200 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
      curl -sS -m 10 -D - -o /dev/null http://api.example.test/ 2>&1 | grep -i '^x-app:' | tr -d '\r' | tr 'A-Z' 'a-z'
    expect: "x-app: app1"
    within: 40
  - name: The group keeps 16 idle connections
    run: |
      sudo nginx -T 2>/dev/null | awk '{$1=$1}1' | grep -E '^keepalive [0-9]' | sort -u | paste -sd ' '
    expect: "keepalive 16;"
  - name: Two requests reuse one connection to app1
    run: |
      n=$(curl -sS -m 10 http://api.example.test/ http://api.example.test/ 2>&1 | jq -r .client 2>&1 | awk -F: '{print $NF}' | sort -u | wc -l)
      echo "$n back-end connection(s)"
    expect: "1 back-end connection(s)"
  - name: Clients get 50 requests per connection
    run: |
      ab -k -n 200 -c 1 http://api.example.test/bytes/100 2>/dev/null | grep -E '^(Complete|Keep-Alive) requests:' | tr -s ' ' | paste -sd ';'
    expect: "Complete requests: 200;Keep-Alive requests: 196"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      server 127.0.0.1:8081;
      keepalive 16;
  }

  server {
      listen 80;
      server_name api.example.test;
      keepalive_requests 50;

      location / {
          proxy_pass http://api;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
