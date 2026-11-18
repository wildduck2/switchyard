---
id: the-connection-to-the-back-end
title: "The connection to the back end"
summary: "Since 1.29.7 nginx speaks HTTP/1.1 to back ends and sends no Connection header, and every upstream {} group keeps up to 32 idle connections per worker, where every nginx before opened a new connection for each request. A bare proxy_pass to an address still does: it gets no cache. Prove a reused connection from the back end's own view, see what a bare address, HTTP/1.0 and Connection close cost, why chunked answers to HTTP/1.0 are the back end's bug, and the 1.31.4 rule that Host and :authority are always sent. Then choose the source address with proxy_bind, meet the NGINX Plus-only proxy_bind_dynamic, proxy_allow_upstream and proxy_request_dynamic, and compare the whole module with Apache httpd, HAProxy, Caddy, Traefik and Envoy."
minutes: 40
objectives:
  - "State the 1.29.7 defaults: `proxy_http_version 1.1` and no `Connection` header everywhere, `keepalive 32 local` in every `upstream` block, and no cache for a bare `proxy_pass` to an address"
  - "Prove a reused back end connection from labapp's `client` port, and see a bare address, HTTP/1.0, `Connection: close` and `keepalive 0` open one per request"
  - "Explain why a chunked answer to an HTTP/1.0 request is the back end's bug"
  - "Apply the 1.31.4 rule: `Host` always sent to HTTP/1.1 back ends, `:authority` to HTTP/2 and gRPC ones"
  - "Choose the source address of back end connections with `proxy_bind`, and say what `transparent` needs"
  - "Name the NGINX Plus-only `proxy_bind_dynamic`, `proxy_allow_upstream` and `proxy_request_dynamic`, and the open-source ways round them"
  - "Compare passing, Host, client addresses, trust and redirects in Apache httpd, HAProxy, Caddy, Traefik and Envoy"
sources:
  - title: "nginx: proxy_http_version"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version
  - title: "nginx: keepalive in the upstream block"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive
  - title: "nginx: CHANGES (1.29.7 defaults, 1.31.4 Host and :authority)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx FAQ: chunked encoding responses from a backend"
    url: https://nginx.org/en/docs/faq/chunked_encoding_from_backend.html
  - title: "nginx: proxy_bind"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_bind
  - title: "nginx: proxy_bind_dynamic (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_bind_dynamic
  - title: "nginx: proxy_allow_upstream (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_allow_upstream
  - title: "nginx: proxy_request_dynamic (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_request_dynamic
  - title: "nginx: proxy_pass_trailers"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_trailers
  - title: "nginx source: ngx_http_upstream_keepalive_module.c (the default cache skips implicit upstreams)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_keepalive_module.c
  - title: "nginx source: the Host fallback in ngx_http_proxy_create_request"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_proxy_module.c
  - title: "RFC 9112: HTTP/1.1, the Host header (section 3.2)"
    url: https://www.rfc-editor.org/rfc/rfc9112.html#section-3.2
  - title: "Apache httpd: mod_proxy (ProxyPass, ProxyPassReverse, ProxyPreserveHost, the X-Forwarded headers)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: mod_remoteip"
    url: https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html
  - title: "HAProxy 3.2 configuration manual (option forwardfor, http-request, backend and server)"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy: add an X-Forwarded-For header"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/proxying-essentials/client-ip-preservation/add-x-forward-for-header/
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: HTTP routers"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/router/
  - title: "Traefik: HTTP services (passHostHeader)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Traefik: entry points (forwardedHeaders)"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Traefik: StripPrefix middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/stripprefix/
  - title: "Envoy: HTTP header manipulation (x-forwarded-for)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_conn_man/headers.rst
  - title: "Envoy: the demo configuration (route_config and clusters)"
    url: https://github.com/envoyproxy/envoy/blob/main/configs/envoy-demo.yaml
---

## The 1.29.7 defaults

For most of its life nginx spoke HTTP/1.0 to back ends, sent `Connection: close`, and opened a new TCP connection for every request. Keeping connections took three lines everyone copied: `keepalive` in an `upstream` block, `proxy_http_version 1.1;`, and `proxy_set_header Connection "";`. nginx 1.29.7 (March 2026) made that the default for `upstream` groups, in two lines of its changelog:

- "Change: now the "keepalive" directive in the "upstream" block is enabled by default."
- "Change: now ngx_http_proxy_module supports keepalive by default; the default value for "proxy_http_version" is "1.1"; the "Connection" proxy header is not sent by default anymore."

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_http_version 1.0 \| 1.1 \| 2;` | `proxy_http_version 1.1;` | `http`, `server`, `location` |
| `keepalive connections [local];` | `keepalive 32 local;` | `upstream` |

- [`proxy_http_version`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_http_version) (1.1.4): "Since 1.29.7, version 1.1 is used by default. Before 1.29.7, version 1.0 was used by default." Version `2` (1.29.4) speaks HTTP/2 to the back end and "requires the ngx_http_v2_module module"; [[grpc-and-http2-backends]] uses it.
- [`keepalive`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive): "The connections parameter sets the maximum number of idle keepalive connections to upstream servers that are preserved in the cache of each worker process." 32 by default. **`local`** (1.29.7), also the default, means the cached connections "are not shared between different locations". It "does not limit the total number of connections to upstream servers": busy workers open as many as they need, and only the idle ones are kept. `keepalive 0` turns the cache off. Its companions `keepalive_requests` (1000), `keepalive_time` (1h) and `keepalive_timeout` (60s) end cached connections, and [[upstreams-and-load-balancing]] tunes them all.

The default cache belongs to `upstream` blocks. A `proxy_pass` to a bare address, `proxy_pass http://127.0.0.1:8081;` with no `upstream {}` around it, is an **implicit upstream**, and the function that gives every group its default `keepalive 32 local` passes over those: `/* skip implicit upstreams */ if (uscfp[i]->srv_conf == NULL) continue;` in `ngx_http_upstream_keepalive_init_main_conf`. So a bare address gets HTTP/1.1 and no `Connection` header like everything else, and still a new connection for every request, as the next section shows. To keep connections to one back end, give it a group of one: `upstream app { server 127.0.0.1:8081; }` and `proxy_pass http://app;`.

nginx.org's stable 1.30 has these defaults too; Ubuntu's own package, 1.28.3, does not, and on anything older than 1.29.7 the three copied lines are still needed. On 1.31.8 they do no harm.

## Seeing a connection reused

labapp's `client` is the address and port of the connection it was asked on. The same port twice means the same connection. Five locations: two `upstream` groups and one bare address:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream app {
    server 127.0.0.1:8081;
}
upstream app_nocache {
    server 127.0.0.1:8081;
    keepalive 0;
}

server {
    listen 80;
    server_name example.test;

    location /keep/ {
        proxy_pass http://app;
    }
    location /plain/ {
        proxy_pass http://127.0.0.1:8081;
    }
    location /http10/ {
        proxy_http_version 1.0;
        proxy_pass http://app;
    }
    location /close/ {
        proxy_set_header Connection close;
        proxy_pass http://app;
    }
    location /zero/ {
        proxy_pass http://app_nocache;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/zero/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in keep plain http10 close zero; do printf '%-9s %s\n' "/$p/" "$(curl -sS -m 10 "http://example.test/$p/" "http://example.test/$p/" | jq -r .client | paste -sd ' ' -)"; done
/keep/    127.0.0.1:43120 127.0.0.1:43120
/plain/   127.0.0.1:43122 127.0.0.1:43124
/http10/  127.0.0.1:43126 127.0.0.1:43128
/close/   127.0.0.1:43130 127.0.0.1:43132
/zero/    127.0.0.1:43134 127.0.0.1:43136
```
<!-- capture: the same port twice for /keep/ only, two ports for /plain/ and the rest; the port numbers vary -->

**One curl with two URLs** sends both requests on its one connection to nginx, so both reach the same nginx worker, and each worker has its own cache. `paste -sd ' ' -` joins the two answers on one line.

- **`/keep/`**, the defaults: the second request went out on the connection the first one used. No TCP handshake, and for an HTTPS back end no TLS handshake either.
- **`/plain/`**, the same back end as a bare address with no `upstream` block: two connections. The request was HTTP/1.1 with no `Connection` header, so labapp kept its side open, but an implicit upstream has no cache, and nginx closed the connection after the answer.
- **`/http10/`**: an HTTP/1.0 request without a `Connection: keep-alive` asks the server to close after answering, and labapp did.
- **`/close/`**: an HTTP/1.1 request with `Connection: close` says the same.
- **`/zero/`**: labapp would have kept the connection, but `keepalive 0` gives nginx nowhere to keep it, so nginx closed it.

labapp's log shows the versions, and its echo the header:

```console runnable
$ tail -n 10 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | uniq -c; curl -sS -m 10 http://example.test/close/ | jq -c .headers
      2 GET /keep/ HTTP/1.1
      2 GET /plain/ HTTP/1.1
      2 GET /http10/ HTTP/1.0
      2 GET /close/ HTTP/1.1
      2 GET /zero/ HTTP/1.1
{"Host":"app","Connection":"close","User-Agent":"curl/8.18.0","Accept":"*/*"}
```
<!-- capture: HTTP/1.0 only for /http10/; the explicit Connection header for /close/ -->

`uniq -c` counts repeated lines. `Host: app` is `$proxy_host`, the group's name, as in the third lesson. What a new connection per request costs shows in the kernel: each closed connection stays in `TIME-WAIT` for about a minute, holding a port, and at a few thousand requests a second the ports run out. Count them for 200 requests through each kind of location:

```console runnable
$ for p in keep plain close; do b=$(ss -Htan state time-wait '( sport = :8081 or dport = :8081 )' | wc -l); ab -q -n 200 -c 10 "http://example.test/$p/" > /dev/null; a=$(ss -Htan state time-wait '( sport = :8081 or dport = :8081 )' | wc -l); echo "/$p/: $((a - b)) new connections in TIME-WAIT"; done
/keep/: 0 new connections in TIME-WAIT
/plain/: 200 new connections in TIME-WAIT
/close/: 200 new connections in TIME-WAIT
```
<!-- capture: about 0 for /keep/ and about 200 for /plain/ and /close/; older entries expiring during the run can lower the later ones -->

**`/plain/`** closed its connections from nginx's side, **`/close/`** from labapp's, and the filter counts both ends of port 8081.

- **`ss -Htan state time-wait '( ... )'`** lists TCP sockets (`-t`) by number (`-n`), of all states (`-a`) narrowed to `time-wait`, with no header line (`-H`), to or from port 8081; `wc -l` counts them before and after.
- **`ab -q -n 200 -c 10`**, ApacheBench, sends 200 requests, 10 at a time, quietly; its report goes to `/dev/null`.
- **`/keep/`** reused a few connections for all 200 requests. **`/plain/`** and **`/close/`** made 200 each, and left 200 sockets waiting each time.

A location can still send a `Connection` header when it needs one: WebSockets need `Connection: upgrade` ([[websockets-and-streaming]]), and trailers from the back end need `proxy_set_header Connection "te";` with `TE: trailers` and [`proxy_pass_trailers`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass_trailers) `on` (1.27.2, [[headers-and-cors]]), whose docs example still carries the line `# proxy_http_version 1.1;  #for versions before 1.29.7`.

## Chunked answers and HTTP/1.0

An HTTP/1.1 server that does not know the length of an answer in advance sends it in **chunks**, each preceded by its size in hexadecimal, and ends with a chunk of size 0. HTTP/1.0 has no chunks: the answer ends when the server closes the connection. labapp's `/stream` does both, by the request's version:

```console runnable
$ curl -sS -m 10 --raw 'http://127.0.0.1:8081/stream?n=2&every=0' | tr -d '\r'; echo ==; curl -sS -m 10 --raw --http1.0 'http://127.0.0.1:8081/stream?n=2&every=0'
e
app1 line 1/2

e
app1 line 2/2

0

==
app1 line 1/2
app1 line 2/2
```
<!-- capture: the chunk sizes e and 0 for HTTP/1.1, plain lines for HTTP/1.0 -->

**`--raw`** stops curl from decoding the chunks, and `tr -d '\r'` removes the carriage returns of the framing. Each line, `app1 line 1/2` and its newline, is 14 bytes, `e` in hexadecimal, and `0` ends the body. With `--http1.0` labapp sends plain bytes and closes.

The nginx FAQ [Why nginx doesn't handle chunked encoding responses from my backend properly?](https://nginx.org/en/docs/faq/chunked_encoding_from_backend.html) is about back ends that get this wrong: they send HTTP/1.0 responses in chunks, and the client sees the sizes in the body, "something framed in decimal numbers like 47". The answer: "Your backend violates HTTP specification ... The "chunked" transfer-codings must not be used with HTTP/1.0. You'd need to either fix your backend application or upgrade to nginx version 1.1.4 and newer, where an additional code was introduced to handle such erratic backend behavior." (The 47 is hexadecimal, 71 bytes.) With HTTP/1.1 the default now, nginx rarely asks in HTTP/1.0 at all; through nginx both of labapp's answers arrive as clean lines, re-chunked or not for the client as nginx sees fit. How nginx buffers a stream like this, and how to make it pass each line at once, is [[buffering-timeouts-and-errors]] and [[websockets-and-streaming]].

## Host and :authority are always sent (1.31.4)

HTTP/1.1 requires a `Host` header: "A client MUST send a Host header field in all HTTP/1.1 request messages" ([RFC 9112, section 3.2](https://www.rfc-editor.org/rfc/rfc9112.html#section-3.2)). Yet `proxy_set_header Host "";`, or a variable that came out empty, such as `$http_host` for a client that sent no `Host`, made nginx send an HTTP/1.1 request without one. 1.31.4 closed that: "Change: now HTTP/2 and gRPC requests to backends are always sent with the ":authority" pseudo-header, and HTTP/1.1 requests - with the "Host" header." In the source, an empty `Host` value for an HTTP/1.1 request falls back to `$proxy_host`.

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80 default_server;
    server_name example.test;

    location /empty/ {
        proxy_set_header Host "";
        proxy_pass http://127.0.0.1:8081;
    }
    location /empty10/ {
        proxy_http_version 1.0;
        proxy_set_header Host "";
        proxy_pass http://127.0.0.1:8081;
    }
    location /client/ {
        proxy_set_header Host $http_host;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/empty/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /empty/ /empty10/ /client/; do printf '%-10s %s\n' "$p" "$(curl -sS -m 10 "http://example.test$p" | jq -r '.headers.Host // "(no Host)"')"; done; printf '%-10s %s\n' "/client/" "$(curl -sS -m 10 --http1.0 -H 'Host:' http://127.0.0.1/client/ | jq -r '.headers.Host // "(no Host)"') (an HTTP/1.0 client with no Host)"
/empty/    127.0.0.1:8081
/empty10/  (no Host)
/client/   example.test
/client/   127.0.0.1:8081 (an HTTP/1.0 client with no Host)
```
<!-- capture: the empty Host falls back to 127.0.0.1:8081 for HTTP/1.1 and is left out for HTTP/1.0 -->

- **`listen 80 default_server`** makes this the server for requests with no `Host` at all, which the last line sends; the stock `default.conf` server is no longer the default for port 80.
- **`/empty/`**: the empty value would have removed `Host`; for HTTP/1.1 nginx sent `$proxy_host` instead.
- **`/empty10/`**: HTTP/1.0 does not require `Host`, and the empty value still removes it.
- **`/client/`**: `$http_host` is the client's `Host`, `example.test`. For an HTTP/1.0 client that sent none (`--http1.0 -H 'Host:'`, curl's way to send no `Host`) it is empty, and the docs' warning, "if this field is not present in a client request header then nothing will be passed", now applies only to HTTP/1.0 back ends: the HTTP/1.1 request got `127.0.0.1:8081`.

For HTTP/2 and gRPC back ends the request's authority travels in the `:authority` pseudo-header. Before 1.31.4 the docs said it was sent "by default, unless it is replaced with an explicit "Host" header field"; now it always is. [[grpc-and-http2-backends]] works with both.

## The source address: proxy_bind

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_bind address [transparent] \| off;` | none | `http`, `server`, `location` |

[`proxy_bind`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_bind) (0.8.22) "Makes outgoing connections to a proxied server originate from the specified local IP address with an optional port (1.11.2)." It takes variables (1.3.12), and `off` "cancels the effect of the proxy_bind directive inherited from the previous configuration level, which allows the system to auto-assign the local IP address and port". On Linux every address in 127.0.0.0/8 belongs to the machine, so the lab can bind to 127.0.0.2:

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
    location /partner/ {
        proxy_bind 127.0.0.2;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/partner/ 2>/dev/null | grep -q '127.0.0.2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in / /partner/; do printf '%-10s %s\n' "$p" "$(curl -sS -m 10 "http://example.test$p" | jq -r .client | cut -d: -f1)"; done
/          127.0.0.1
/partner/  127.0.0.2
```
<!-- capture: /partner/ connects from 127.0.0.2 -->

The uses are on machines with several addresses: a back end or a partner's firewall that admits one source address, traffic kept on one network, or connections spread over several source addresses, chosen by a variable, when one address runs out of ports.

`transparent` (1.11.0) goes further and connects from an address that is not the machine's, usually the client's own: `proxy_bind $remote_addr transparent;`. The back end then sees the client as the TCP source, with no header to trust. It needs privileges, "On Linux it is not required (1.13.8) as if the transparent parameter is specified, worker processes inherit the CAP_NET_RAW capability from the master process", and more: "It is also necessary to configure kernel routing table to intercept network traffic from the proxied server", since the back end answers the client's address, and those packets must be routed back through nginx. It is not run in the lab; the header-based approach of the third and fourth lessons is what most setups use.

## What NGINX Plus adds here

Three proxy directives of 1.29.3 are "available as part of our commercial subscription", NGINX Plus only:

| Directive (NGINX Plus) | Does | The open-source way |
| --- | --- | --- |
| `proxy_bind_dynamic on \| off;` | "When enabled, makes the bind operation at each connection attempt", so a retry to the next server can bind anew | `proxy_bind` with variables, worked out once per request |
| `proxy_allow_upstream string ...;` | Allows or denies each connection to a back end, "evaluated each time before a connection to a proxied server is established", for example from a `geo` on the Plus variable `$upstream_last_addr` | Fix what can be reached in the configuration: `upstream` groups or IP addresses, no host names taken from the request, a resolver you control, and an egress firewall; refuse unwanted requests before `proxy_pass` with a `map` and `return 403` |
| `proxy_request_dynamic on \| off;` | "Enables or disables creation of a separate request instance for each proxied server", such as a `Host` per server from the Plus variable `$upstream_last_server_name` | One location or one `upstream` group per back end name, each with its own `proxy_set_header Host`, or back ends that accept a common `Host` |

They matter most with the variable addresses of the second lesson, where a request decides what nginx connects to: an attacker who controls the name controls where your nginx connects, a server-side request forgery ([[hardening-nginx]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf; sudo nginx -s reload
```

```mistakes
- **Expecting `proxy_pass http://127.0.0.1:8081;` to keep connections.** A bare address is an implicit upstream with no cache; put the server in an `upstream {}` block.
- **Copying `proxy_http_version 1.1;` and `proxy_set_header Connection "";` everywhere.** Harmless on 1.29.7 and later, needed only on older nginx.
- **A stray `proxy_set_header Connection close;`.** Every request opens a new connection, and the TIME-WAIT sockets pile up.
- **`proxy_http_version 1.0;` left from an old config.** The same cost, and no chunked answers.
- **Expecting `keepalive 32` to cap connections.** It caps the idle ones kept; busy workers open more.
- **Reading an empty `Host` as "no Host".** Since 1.31.4, HTTP/1.1 back ends get `$proxy_host`.
- **`proxy_bind ... transparent` without the routing.** The back end's answers go straight to the client and are lost.
```

## Practice

```quiz
id: ct-defaults
question: "nginx 1.31.8, `upstream app { server 127.0.0.1:8081; }` and `location / { proxy_pass http://app; }`, nothing else. Which are true? Choose all that apply."
options:
  - text: "The back end gets HTTP/1.1 requests"
    correct: true
  - text: "Idle connections are kept, up to 32 per worker"
    correct: true
  - text: "No Connection header is sent"
    correct: true
  - "Each request opens a new connection"
explain: "All three became defaults in 1.29.7 for upstream groups; before it, HTTP/1.0, Connection: close and no cache."
```

```quiz
id: ct-bare
question: "nginx 1.31.8 has `location / { proxy_pass http://127.0.0.1:8081; }` and no `upstream` block. Two requests arrive on one client connection. What does the back end see?"
options:
  - "One connection for both: keepalive is on by default"
  - text: "Two connections, both HTTP/1.1 with no Connection header"
    correct: true
  - "Two HTTP/1.0 connections with Connection: close"
  - "One connection, but only if proxy_http_version 1.1 is set"
explain: "A bare address is an implicit upstream, and the default keepalive cache skips implicit upstreams; a one-server upstream block keeps the connection."
```

```quiz
id: ct-local
question: "What does the `local` in the default `keepalive 32 local;` mean?"
options:
  - "Only back ends on 127.0.0.1 are kept"
  - text: "Cached connections are not shared between locations, even to the same server"
    correct: true
  - "The cache is shared by all workers"
  - "Connections are closed after the local timeout"
explain: "Without local, any cached connection to the same server can be reused from any location."
```

```quiz
id: ct-close
question: "A location has `proxy_set_header Connection close;`. Two requests arrive on one client connection. What does the back end see?"
options:
  - "One connection for both"
  - text: "Two connections, one per request"
    correct: true
  - "No Connection header"
  - "HTTP/1.0 requests"
explain: "Connection: close asks the server to close after answering, so nothing can be reused."
```

```quiz
id: ct-chunked
question: "A back end sends an HTTP/1.0 response with `Transfer-Encoding: chunked`, and the client sees chunk sizes in the body. Whose fault is it, per the nginx FAQ?"
options:
  - "nginx's, for asking in HTTP/1.0"
  - text: "The back end's: chunked transfer coding must not be used with HTTP/1.0"
    correct: true
  - "The client's"
  - "Nobody's: it is allowed"
explain: "nginx handles it anyway since 1.1.4, and speaks HTTP/1.1 by default since 1.29.7."
```

```quiz
id: ct-host
question: "nginx 1.31.8 has `proxy_set_header Host \"\";` and `proxy_pass http://127.0.0.1:8081;`. What Host does the back end get?"
options:
  - "None"
  - text: "`127.0.0.1:8081`: since 1.31.4 an HTTP/1.1 request always carries Host"
    correct: true
  - "The client's"
  - "An empty Host header"
explain: "Only with proxy_http_version 1.0 does an empty value still remove it."
```

```quiz
id: ct-source
question: "What does `proxy_bind 192.0.2.10;` do?"
options:
  - "nginx listens on 192.0.2.10"
  - text: "Connections to back ends are made from the local address 192.0.2.10"
    correct: true
  - "Only clients from 192.0.2.10 are proxied"
  - "The back end must be at 192.0.2.10"
explain: "The address must be one of the machine's own, unless `transparent` is given."
```

```quiz
id: ct-plus
question: "Which of these are NGINX Plus only? Choose all that apply."
options:
  - text: "`proxy_allow_upstream`"
    correct: true
  - text: "`proxy_request_dynamic`"
    correct: true
  - text: "`proxy_bind_dynamic`"
    correct: true
  - "`proxy_bind`"
explain: "All three appeared in 1.29.3 for the commercial subscription; proxy_bind is open source since 0.8.22."
```

```task
id: ct-reuse
title: Bring an old configuration up to date
goal: |
  `app1` runs on 127.0.0.1:8081, and the setup writes `/etc/nginx/conf.d/legacy.conf`, a configuration from nginx's HTTP/1.0 days: `api.example.test`'s `/` proxies to app1's bare address with `proxy_http_version 1.0;` and `proxy_set_header Connection close;`, so every request opens a new connection. Its `/direct/` is a bare `proxy_pass` with the 1.31.8 defaults, there for comparison: leave it as it is. Change `/` so that two requests on one client connection (`curl URL URL`) reach app1 on one connection, app1 receives HTTP/1.1 requests with no `Connection` header, and the `Host` it receives stays `api.example.test`. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/legacy.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_http_version 1.0;
          proxy_set_header   Host $host;
          proxy_set_header   Connection close;
          proxy_pass         http://127.0.0.1:8081;
      }
      location /direct/ {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "Remove the two lines that turn reuse off; `/direct/` shows that is not enough."
  - "A bare address has no connection cache: put app1 in `upstream app { server 127.0.0.1:8081; }` and `proxy_pass http://app;`."
  - "Keep the `Host` line; the location still has its own `proxy_set_header` list."
checks:
  - name: two requests on one client connection share one back end connection on /
    run: |
      out=$(curl -sS -m 10 http://api.example.test/ http://api.example.test/ 2>&1 | jq -r .client 2>&1); echo "$out" | wc -l | tr -d ' '; echo "$out" | sort -u | wc -l | tr -d ' '
    expect: |
      2
      1
    within: 30
  - name: the bare address on /direct/ still opens one connection per request
    run: |
      out=$(curl -sS -m 10 http://api.example.test/direct/ http://api.example.test/direct/ 2>&1 | jq -r .client 2>&1); echo "$out" | wc -l | tr -d ' '; echo "$out" | sort -u | wc -l | tr -d ' '
    expect: |
      2
      2
  - name: app1 receives HTTP/1.1 and no Connection header
    run: |
      curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r '.headers.Connection // "no Connection header"' 2>&1; tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2 | cut -d' ' -f3
    expect: |
      no Connection header
      HTTP/1.1
  - name: Host is still api.example.test
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .headers.Host 2>&1
    expect: api.example.test
solution: |
  sudo tee /etc/nginx/conf.d/legacy.conf > /dev/null <<'EOF'
  upstream app {
      server 127.0.0.1:8081;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_set_header Host $host;
          proxy_pass       http://app;
      }
      location /direct/ {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ct-bind
title: Reports from their own address
goal: |
  `app1` runs on 127.0.0.1:8081. The reporting system behind it only accepts connections from 127.0.0.3. Write `/etc/nginx/conf.d/reports.conf`, a server for `shop.example.test` on port 80 that proxies `/reports/` to app1 with its connections coming from 127.0.0.3, and every other path to app1 from the default address. Reload. labapp's JSON has the connection's address in `client`.
setup: |
  nlab backends 1 > /dev/null
  sudo rm -f /etc/nginx/conf.d/reports.conf
  sudo nginx -s reload
hints:
  - "`proxy_bind 127.0.0.3;` in the `/reports/` location only."
checks:
  - name: /reports/ connects from 127.0.0.3
    run: |
      curl -sS -m 10 http://shop.example.test/reports/ 2>&1 | jq -r .client 2>&1 | cut -d: -f1
    expect: 127.0.0.3
    within: 30
  - name: other paths connect from 127.0.0.1
    run: |
      curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .client 2>&1 | cut -d: -f1
    expect: 127.0.0.1
solution: |
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location /reports/ {
          proxy_bind 127.0.0.3;
          proxy_pass http://127.0.0.1:8081;
      }
      location / {
          proxy_pass http://127.0.0.1:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

## How others do it

Every proxy in this course passes a request on and an answer back. They differ in what they change on the way by default: the path, the `Host`, the headers that say who the client was, and whether they trust a proxy in front.

| | Pass to a back end | The path | Host by default | Client address sent | Trusting a proxy in front | Back end's redirects |
| --- | --- | --- | --- | --- | --- | --- |
| **nginx** | `location` with `proxy_pass` | kept, or the location's prefix replaced by a URI part | the `proxy_pass` host, `$proxy_host` | nothing until `proxy_set_header` | realip: `set_real_ip_from`, `real_ip_header`, `real_ip_recursive` | `proxy_redirect default` rewrites `Location` and `Refresh`; `proxy_cookie_*` |
| **Apache httpd** | `ProxyPass "/path" "url"` (mod_proxy, mod_proxy_http) | the path's prefix replaced, slash for slash | the `ProxyPass` host; `ProxyPreserveHost On` for the client's | `X-Forwarded-For`, `-Host` and `-Server`, by default | mod_remoteip: `RemoteIPHeader`, `RemoteIPTrustedProxy`, `RemoteIPInternalProxy` | `ProxyPassReverse`, `ProxyPassReverseCookiePath`, `ProxyPassReverseCookieDomain` |
| **HAProxy** | a `frontend` choosing a `backend` of `server` lines | unchanged; `http-request set-path` and `replace-path` change it | the client's, unchanged | `option forwardfor` adds `X-Forwarded-For`; `http-request set-header` for the rest | `http-request set-src` from a header, on an ACL of trusted sources | `http-response replace-header Location ...` |
| **Caddy** | `reverse_proxy [matcher] upstreams` | unchanged; `handle_path` strips a prefix | the client's, unchanged (an HTTPS upstream's own since 2.11.0) | `X-Forwarded-For`, `-Proto` and `-Host`, by default | `trusted_proxies` | none of its own; `header_down` can replace |
| **Traefik** | a router (`rule: Host(...) && Path(...)`) to a service of server `url`s | unchanged; the StripPrefix middleware strips | the client's (`passHostHeader` true) | the `X-Forwarded-*` headers, appending to `X-Forwarded-For` | `forwardedHeaders.trustedIPs` on the entry point | none; StripPrefix sends `X-Forwarded-Prefix` for the application |
| **Envoy** | a listener's HTTP connection manager, its `route_config` of virtual hosts and routes, to `clusters` | unchanged; a route's `prefix_rewrite` changes it | the client's; `host_rewrite_literal` or `auto_host_rewrite` | `x-forwarded-for` appended only with `use_remote_address` | `xff_num_trusted_hops` | none in the router |

**Apache httpd.** [mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html) maps a path to a URL with `ProxyPass "/foo" "http://foo.example.com/bar"`, the same prefix replacement as nginx's URI part, and the same warning: "If the first argument ends with a trailing /, the second argument should also end with a trailing /, and vice versa." It sends the `ProxyPass` host unless `ProxyPreserveHost On`, which it says "should normally be turned Off", the opposite of the usual nginx advice. Unlike nginx it tells the back end who asked without being told: with `ProxyAddHeaders On`, the default, mod_proxy_http adds `X-Forwarded-For` ("The IP address of the client"), `X-Forwarded-Host` and `X-Forwarded-Server`, though not `X-Forwarded-Proto`, which takes `RequestHeader set`. `ProxyPassReverse` is `proxy_redirect`, for "the Location, Content-Location and URI headers on HTTP redirect responses", but never implied: every mount needs both lines. [mod_remoteip](https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html) is realip, walking the header "in Right-to-Left order"; its `RemoteIPTrustedProxy` refuses private addresses a proxy reports, where `RemoteIPInternalProxy` accepts them.

**HAProxy.** A `frontend` accepts, chooses a `backend` with `use_backend` or `default_backend`, and the backend's `server` lines are the addresses ([3.2 manual](https://docs.haproxy.org/3.2/configuration.html)). HAProxy is a load balancer first and leaves the request as the client sent it: path, `Host` and all. [`option forwardfor`](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/proxying-essentials/client-ip-preservation/add-x-forward-for-header/), in a `defaults`, `frontend`, `listen` or `backend` section, adds the client's address in `X-Forwarded-For`, as a header line of its own after any the client sent, so the server must read the last one; `except` skips a network, and `if-none` adds it only "when it isn't already present", which trusts the client. Everything else is `http-request set-header`, such as `http-request set-header X-Forwarded-Proto https if { ssl_fc }`, which replaces a client's value as nginx's `proxy_set_header` does. And it keeps server connections open by default: "By default HAProxy operates in keep-alive mode with regards to persistent connections", which nginx only matched in 1.29.7, and then only for `upstream` groups.

**Caddy.** [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) takes a matcher and upstreams, and "Upstream addresses cannot contain paths or query strings": the path goes unchanged, and `handle_path /prefix/*` strips a prefix before it, with the warning to "be aware of the subfolder problem", the one `proxy_redirect` and `proxy_cookie_path` exist for. Its defaults are the opposite of nginx's: "By default, Caddy passes through incoming headers, including Host, to the backend without modifications", except that it sets `X-Forwarded-For`, `X-Forwarded-Proto` and `X-Forwarded-Host`, and "will ignore their values from incoming requests, to prevent spoofing" unless the client is in `trusted_proxies`. `header_up` and `header_down` set, add with `+`, delete with `-` and replace with a regular expression on the way up and down. For an HTTPS upstream it sends the upstream's own name since v2.11.0, "so it is no longer necessary to explicitly override the Host header".

**Traefik.** An [HTTP router](https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/router/) "is in charge of connecting incoming requests to the services that can handle them", by a rule such as ``Host(`example.com`) && Path(`/api`)``, through middlewares, to a [service](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/) of server URLs, usually discovered from Docker labels or Kubernetes objects rather than written by hand. `passHostHeader` "Allows forwarding of the client Host header to server. By default, passHostHeader is true." The [StripPrefix](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/stripprefix/) middleware "strips the matching path prefix and stores it in an X-Forwarded-Prefix header", so the application can build its own links where nginx would rewrite them. Trust lives on the [entry point](https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/): `forwardedHeaders.trustedIPs` lists the sources whose `X-Forwarded-*` are believed, `forwardedHeaders.insecure` believes everyone ("only for tests purposes"), and Traefik appends the client's address to `X-Forwarded-For` unless `notAppendXForwardedFor`.

**Envoy.** A listener's HTTP connection manager holds a `route_config` of virtual hosts and routes, and each route names one of the `clusters`, whose `load_assignment` lists the endpoints; the [demo configuration](https://github.com/envoyproxy/envoy/blob/main/configs/envoy-demo.yaml) is one of each, with `host_rewrite_literal` to send the upstream's name. A route's `prefix_rewrite` is nginx's URI part. Envoy's [`x-forwarded-for`](https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_conn_man/headers.rst) rules are explicit about trust: it appends only when `use_remote_address` is true, and with it false, "which is the default", it "operates in a transparent mode". `xff_num_trusted_hops` is `real_ip_recursive` counted in hops: "the trusted client address is the (N+1)th address from the right end of XFF", and "Downstream x-forwarded-proto headers will only be trusted if xff_num_trusted_hops is non-zero".

**Load balancers and CDNs in front.** They are the proxies the fourth lesson trusted. An AWS Application Load Balancer appends to `X-Forwarded-For` by default and can preserve or remove it instead, and adds `X-Forwarded-Proto` and `X-Forwarded-Port`; Cloudflare sends `CF-Connecting-IP` with one address. Each documents its address ranges for `set_real_ip_from`.

When you would pick each for this job:

- **nginx**, when the proxy also serves files and must control exactly what the back end gets: the URI to the byte, each header, the redirects and cookies coming back, and the client's address through any chain of trusted hops.
- **Apache httpd**, when Apache already runs the site, or `.htaccess` must sit beside the proxy, and X-Forwarded headers by default save lines.
- **HAProxy**, when the job is balancing, and the request should pass untouched except for exactly the headers you add.
- **Caddy**, when the least configuration should give sane forwarded headers, the client's `Host` and automatic HTTPS.
- **Traefik**, when routes and back ends come from Docker or Kubernetes and change without a reload.
- **Envoy**, when a control plane drives many proxies, and trust in forwarded headers is counted in hops.

```quiz
id: ct-others-host
question: "Which of these send the client's own Host to the back end unless told otherwise? Choose all that apply."
options:
  - text: "HAProxy"
    correct: true
  - text: "Caddy, to an HTTP upstream"
    correct: true
  - text: "Traefik, with passHostHeader at its default"
    correct: true
  - "nginx and Apache httpd"
explain: "nginx sends $proxy_host and Apache the ProxyPass host, unless ProxyPreserveHost On."
```

```quiz
id: ct-others-trust
question: "Which setting is the counterpart of nginx's `real_ip_recursive` with trusted proxies, counted in hops?"
options:
  - "HAProxy's `option forwardfor if-none`"
  - text: "Envoy's `xff_num_trusted_hops`"
    correct: true
  - "Caddy's `header_up`"
  - "Apache's `ProxyAddHeaders`"
explain: "Envoy trusts the (N+1)th address from the right; nginx trusts by address instead of by count."
```
