---
id: retries-and-error-pages
title: "Retries and intercepted errors"
summary: "When an attempt fails, nginx can pass the request to the next server of its group, and proxy_next_upstream says which failures count: by default an error or a timeout, never an answer the back end sent, never a POST that already reached it, never a body already streamed. Limit retries by count and by time, see each rule in $upstream_addr, then replace error answers with your own pages: error_page for nginx's errors, proxy_intercept_errors for the back end's, a named location to fall back to another server. The lesson ends with the map of every proxy_ directive of this module to its fastcgi_, uwsgi_, scgi_, memcached_ and grpc_ twins, and with how Apache httpd, HAProxy, Caddy, Traefik and Envoy do the same jobs."
minutes: 45
objectives:
  - "Fail over to a backup server with the default `proxy_next_upstream error timeout`, and read each attempt in `$upstream_addr` and `$upstream_status`"
  - "Retry on a status with `http_503`, and see the last server's answer passed on when every server fails"
  - "Show that a POST that reached the back end and a streamed body are not retried, and what `non_idempotent` changes"
  - "Limit retries with `proxy_next_upstream_tries` and `proxy_next_upstream_timeout`, and see that the timeout never cuts an attempt short"
  - "Replace nginx's own errors with `error_page`, the back end's with `proxy_intercept_errors`, and fall back to another server from a named location"
  - "Map every `proxy_` directive of this module to its `fastcgi_`, `uwsgi_`, `scgi_`, `memcached_` and `grpc_` twins"
  - "Compare timeouts, buffering, retries and error pages in Apache httpd, HAProxy, Caddy, Traefik and Envoy, and say when you would pick each"
sources:
  - title: "nginx: proxy_next_upstream"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream
  - title: "nginx: proxy_next_upstream_tries"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_tries
  - title: "nginx: proxy_next_upstream_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_timeout
  - title: "nginx: proxy_intercept_errors"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_intercept_errors
  - title: "nginx: error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx: the server directive of upstream (backup, max_fails)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: $upstream_addr"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_addr
  - title: "nginx source: src/http/ngx_http_upstream.c (ngx_http_upstream_next, test_next, intercept_errors)"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
  - title: "nginx: Module ngx_http_fastcgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html
  - title: "nginx: Module ngx_http_uwsgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_uwsgi_module.html
  - title: "nginx: Module ngx_http_scgi_module"
    url: https://nginx.org/en/docs/http/ngx_http_scgi_module.html
  - title: "nginx: Module ngx_http_memcached_module"
    url: https://nginx.org/en/docs/http/ngx_http_memcached_module.html
  - title: "nginx: Module ngx_http_grpc_module"
    url: https://nginx.org/en/docs/http/ngx_http_grpc_module.html
  - title: "nginx: CHANGES (next_upstream_tries and _timeout in 1.7.5, non_idempotent in 1.9.13)"
    url: https://nginx.org/en/CHANGES
  - title: "Apache httpd: mod_proxy (ProxyTimeout, ProxyBadHeader, ProxyErrorOverride, ProxyPass parameters)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: core (TimeOut)"
    url: https://httpd.apache.org/docs/2.4/mod/core.html#timeout
  - title: "HAProxy 3.2 configuration manual (timeout connect, server, queue, retries, retry-on, option redispatch, errorfile)"
    url: https://www.haproxy.org/download/3.2/doc/configuration.txt
  - title: "Caddy: reverse_proxy (transport timeouts, flush_interval, lb_try_duration, handle_response)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: ServersTransport (forwardingTimeouts)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/
  - title: "Traefik: the Retry middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/
  - title: "Traefik: the Errors middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/errorpages/
  - title: "Traefik: services (responseForwarding.flushInterval)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Envoy: route_components.proto (route timeout, idle_timeout, retry_policy)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/route/v3/route_components.proto
  - title: "Envoy: cluster.proto (connect_timeout)"
    url: https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/cluster/v3/cluster.proto
  - title: "Envoy: router filter (x-envoy-retry-on conditions)"
    url: https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/http/http_filters/router_filter.rst
---

## The next server

A request that fails on one server of a group can go to another. [`proxy_next_upstream`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream) "specifies in which cases a request should be passed to the next server":

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_next_upstream error \| timeout \| denied \| invalid_header \| http_500 \| http_502 \| http_503 \| http_504 \| http_403 \| http_404 \| http_429 \| non_idempotent \| off ...;` | `proxy_next_upstream error timeout;` | `http`, `server`, `location` |
| `proxy_next_upstream_tries number;` | `proxy_next_upstream_tries 0;` | `http`, `server`, `location` |
| `proxy_next_upstream_timeout time;` | `proxy_next_upstream_timeout 0;` | `http`, `server`, `location` |

- **`error`**: "an error occurred while establishing a connection with the server, passing a request to it, or reading the response header". **`timeout`**: the same three steps, timed out. These are the 502s and 504s of the last two lessons, before the header.
- **`invalid_header`**: "a server returned an empty or invalid response", a header too big among them.
- **`http_500`** and the other codes: the server answered with that status. `http_429` since 1.11.13.
- **`non_idempotent`**: normally "requests with a non-idempotent method (`POST`, `LOCK`, `PATCH`) are not passed to the next server if a request has been sent to an upstream server (1.9.13); enabling this option explicitly allows retrying such requests".
- **`denied`** (1.29.3), "the server denied the connection", is NGINX Plus only: it goes with Plus's `proxy_allow_upstream`, which open-source nginx does not have, so there is nothing to retry.
- **`off`** "disables passing a request to the next server".

Two limits run through all of it: "passing a request to the next server is only possible if nothing has been sent to a client yet", and with a streamed request body, not once the body has started.

A plain `proxy_pass` to one address has one server, and nothing to pass to. Retries need an `upstream` group with two servers or more, which [[upstreams-and-load-balancing]] covers in full; this lesson uses the least of it.

## The lab

Three back ends, and two groups:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```
<!-- capture: nlab's line for three back ends -->

```sh runnable
sudo tee /etc/nginx/conf.d/retry.conf > /dev/null <<'EOF'
log_format retry '$status rt=$request_time us="$upstream_status" ua="$upstream_addr" "$request"';

upstream app {
    server 127.0.0.1:8081 max_fails=0;
    server 127.0.0.1:8082 backup;
}

upstream trio {
    server 127.0.0.1:8081 max_fails=0;
    server 127.0.0.1:8082 max_fails=0;
    server 127.0.0.1:8083 max_fails=0;
}

server {
    listen 80;
    server_name api.example.test;
    access_log /var/log/nginx/retry.log retry;
    client_max_body_size 10m;

    location / {
        proxy_pass http://app;
    }

    location /checked/ {
        proxy_next_upstream error timeout http_503;
        proxy_pass http://app/;
    }

    location /trio/ {
        proxy_read_timeout 1s;
        proxy_pass http://trio/;
    }

    location /trio-any/ {
        proxy_read_timeout 1s;
        proxy_next_upstream error timeout non_idempotent;
        proxy_pass http://trio/;
    }

    location /trio-streamed/ {
        proxy_read_timeout 1s;
        proxy_request_buffering off;
        proxy_pass http://trio/;
    }

    location /trio-two/ {
        proxy_read_timeout 1s;
        proxy_next_upstream_tries 2;
        proxy_pass http://trio/;
    }

    location /trio-time/ {
        proxy_read_timeout 1s;
        proxy_next_upstream_timeout 1500ms;
        proxy_pass http://trio/;
    }
}
EOF
```

- **`upstream app`**: app1, and app2 marked **`backup`**, which "will be passed requests when the primary servers are unavailable" ([server](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server)). With one primary, every request goes to app1 first, so each attempt in the log is predictable.
- **`upstream trio`**: three servers in turn, round robin, for the limits.
- **`max_fails=0`** "disables the accounting of attempts". By default a server that fails is taken out for 10 seconds, as the last lesson's `no live upstreams` showed; here every request tries every server afresh, so each example stands on its own. [[health-failover-and-affinity]] puts the accounting back to work.
- **`log_format retry`**: one entry per attempt in `$upstream_status` and `$upstream_addr`, separated by commas.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3; do curl -sS -m 10 http://api.example.test/ | jq -r .app; done
app1
app1
app1
```
<!-- capture: three times app1: the backup gets nothing while app1 is up -->

## Failing over

Stop app1:

```console runnable
$ nlab kill app1; for i in 1 2; do curl -sS -m 10 http://api.example.test/ | jq -r .app; done; tail -n 2 /var/log/nginx/retry.log; tail -n 1 /var/log/nginx/error.log | cut -c1-120
app1 stopped
app2
app2
200 rt=0.002 us="502, 200" ua="127.0.0.1:8081, 127.0.0.1:8082" "GET / HTTP/1.1"
200 rt=0.001 us="502, 200" ua="127.0.0.1:8081, 127.0.0.1:8082" "GET / HTTP/1.1"
2026/11/16 13:10:04 [error] 2701#2701: *9 connect() failed (111: Connection refused) while connecting to upstream,
```
<!-- capture: both requests answered by app2 after a refused attempt on app1. The error line may instead read "upstream prematurely closed connection" if a kept-alive connection to app1 was reused before nginx saw it close; the retry is the same -->

- **The client got 200 from app2**, twice, and never knew.
- **`us="502, 200"`**, **`ua="127.0.0.1:8081, 127.0.0.1:8082"`**: the first attempt, at app1, failed as a 502 would have; the second, at the backup, answered.
- **The error log** still records each failed attempt at `error`. A failover that works is silent to users and loud in the log, which is how it should be.

```console runnable
$ nlab revive app1; curl -sS -m 10 http://api.example.test/ | jq -r .app
app1 on http://127.0.0.1:8081
app1
```

With `max_fails=0`, app1 is used again at once. With the default `max_fails=1`, nginx would have skipped it for `fail_timeout`, 10 seconds, after the first failure, and the second request would have gone to app2 directly.

## Retrying on a status

An answer is never retried by default: nginx passes on whatever status the back end sends. `nlab sick app1` makes app1's `/health` answer 503:

```console runnable
$ nlab sick app1; for p in / /checked/; do curl -sS -m 10 -o /dev/null -w "${p}health: %{http_code}\n" "http://api.example.test${p}health"; done; tail -n 2 /var/log/nginx/retry.log
app1: /health answers 503
/health: 503
/checked/health: 200
503 rt=0.001 us="503" ua="127.0.0.1:8081" "GET /health HTTP/1.1"
200 rt=0.003 us="503, 200" ua="127.0.0.1:8081, 127.0.0.1:8082" "GET /checked/health HTTP/1.1"
```
<!-- capture: 503 passed through /, retried to app2 through /checked/ -->

- **`/`**: one attempt, app1's 503 passed to the client.
- **`/checked/`**, with `http_503`: app1's 503 was thrown away and the request went to app2.

When every server fails, the last answer goes to the client, not nginx's error page. Make app2 sick too:

```console runnable
$ nlab sick app2; curl -sS -m 10 -w ' %{http_code}\n' http://api.example.test/checked/health; tail -n 1 /var/log/nginx/retry.log; nlab well app1; nlab well app2
app2: /health answers 503
{"app": "app2", "health": "sick"}
 503
503 rt=0.002 us="503, 503" ua="127.0.0.1:8081, 127.0.0.1:8082" "GET /checked/health HTTP/1.1"
app1: /health answers 200
app2: /health answers 200
```
<!-- capture: app2's own JSON with 503; two attempts -->

In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c), a status is retried only while more than one try is left; the last one is handled like any answer. An error or a timeout on the last try, by contrast, ends with nginx's own 502 or 504.

Which statuses to list? `http_502`, `http_503` and `http_504` are what a broken server or one behind its own proxy sends; a 500 is often the request's fault, and retrying it on every server runs a failing request three times. The docs also say which answers count against a server in its `max_fails` accounting: `error`, `timeout`, `denied` and `invalid_header` always; `http_500`, `http_502`, `http_503`, `http_504` and `http_429` "only if they are specified in the directive"; `http_403` and `http_404` "are never considered unsuccessful attempts", though they can be retried. A 404 retried on another server is how two servers that each hold part of the content are tried in turn.

## What is never retried

A request is replayed only if replaying it is safe. Three back ends that each take three seconds, behind a one-second read timeout, with each method:

```console runnable
$ for m in GET POST PUT; do curl -sS -m 10 -o /dev/null -X $m -w "$m /trio/: %{http_code} after %{time_total} s\n" 'http://api.example.test/trio/slow?s=3'; done; curl -sS -m 10 -o /dev/null -X POST -w "POST /trio-any/: %{http_code} after %{time_total} s\n" 'http://api.example.test/trio-any/slow?s=3'; tail -n 4 /var/log/nginx/retry.log
GET /trio/: 504 after 3.005112 s
POST /trio/: 504 after 1.002384 s
PUT /trio/: 504 after 3.004678 s
POST /trio-any/: 504 after 3.004901 s
504 rt=3.005 us="504, 504, 504" ua="127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083" "GET /trio/slow?s=3 HTTP/1.1"
504 rt=1.002 us="504" ua="127.0.0.1:8082" "POST /trio/slow?s=3 HTTP/1.1"
504 rt=3.004 us="504, 504, 504" ua="127.0.0.1:8083, 127.0.0.1:8081, 127.0.0.1:8082" "PUT /trio/slow?s=3 HTTP/1.1"
504 rt=3.005 us="504, 504, 504" ua="127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083" "POST /trio-any/slow?s=3 HTTP/1.1"
```
<!-- capture: GET and PUT tried three servers in about 3 s, POST one in 1 s, POST with non_idempotent three; the order of the addresses varies -->

- **`GET` and `PUT`**: three attempts, one second each, every server once (round robin moves on each time), then nginx's 504. With three servers, a request can be tried three times: the number of tries is the number of servers, unless limited.
- **`POST`**: one attempt. The request had reached app2 and timed out; POST is not idempotent (sending it twice may order twice), so nginx would not send it again.
- **`POST` to `/trio-any/`**, with `non_idempotent`: three attempts. Only for back ends where a repeated POST does no harm, or that recognise a repeat by an idempotency key.

`PUT` is idempotent by definition (sending it twice leaves the same state as once), and so are `GET`, `HEAD`, `DELETE` and `OPTIONS`. Whether an application honours that is another matter; nginx goes by the method.

A POST that never reached the back end is a different case: with app1 refusing connections, as in the failover above, a POST goes to the backup, since nothing was sent.

### A streamed body

The same PUT with a body, streamed and buffered:

```console runnable
$ head -c 307200 /dev/zero > ~/lab/300k.bin; for p in trio-streamed trio; do curl -sS -m 20 -o /dev/null -X PUT --limit-rate 100k --data-binary @$HOME/lab/300k.bin -w "PUT /$p/: %{http_code} after %{time_total} s\n" "http://api.example.test/$p/slow?s=3"; done; tail -n 2 /var/log/nginx/retry.log
PUT /trio-streamed/: 504 after 4.004315 s
PUT /trio/: 504 after 6.005872 s
504 rt=4.004 us="504" ua="127.0.0.1:8083" "PUT /trio-streamed/slow?s=3 HTTP/1.1"
504 rt=6.005 us="504, 504, 504" ua="127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083" "PUT /trio/slow?s=3 HTTP/1.1"
```
<!-- capture: the streamed PUT is tried once (about 4 s), the buffered one three times (about 6 s) -->

- **`/trio-streamed/`**, `proxy_request_buffering off`: the body went to the back end as it arrived, three seconds, then one second of read timeout. One attempt: nginx kept no copy of the body to send again.
- **`/trio/`**: nginx read the body first, three seconds, then tried each server for a second from its copy.

### After the first byte

"If an error or timeout occurs in the middle of the transferring of a response, fixing this is impossible." A stream whose second line is late:

```console runnable
$ curl -sS -m 10 'http://api.example.test/trio/stream?n=3&every=3'; echo "curl exit $?"; tail -n 1 /var/log/nginx/retry.log
app3 line 1/3
curl: (18) transfer closed with outstanding read data remaining
curl exit 18
200 rt=1.003 us="200" ua="127.0.0.1:8083" "GET /trio/stream?n=3&every=3 HTTP/1.1"
```
<!-- capture: one line from whichever server, curl exit 18, one attempt; the app number varies -->

One attempt: the header, a 200, had come, so the timeout could not be retried.

## Limiting retries

Retrying three slow servers took three times the timeout. [`proxy_next_upstream_tries`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_tries) (1.7.5) "limits the number of possible tries for passing a request to the next server", and [`proxy_next_upstream_timeout`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_timeout) (1.7.5) "limits the time during which a request can be passed to the next server". For both, "the 0 value turns off this limitation".

```console runnable
$ for p in trio trio-two trio-time; do curl -sS -m 10 -o /dev/null -w "/$p/: %{http_code} after %{time_total} s\n" "http://api.example.test/$p/slow?s=3"; done; tail -n 3 /var/log/nginx/retry.log
/trio/: 504 after 3.004377 s
/trio-two/: 504 after 2.003690 s
/trio-time/: 504 after 2.003921 s
504 rt=3.004 us="504, 504, 504" ua="127.0.0.1:8082, 127.0.0.1:8083, 127.0.0.1:8081" "GET /trio/slow?s=3 HTTP/1.1"
504 rt=2.003 us="504, 504" ua="127.0.0.1:8082, 127.0.0.1:8083" "GET /trio-two/slow?s=3 HTTP/1.1"
504 rt=2.003 us="504, 504" ua="127.0.0.1:8081, 127.0.0.1:8082" "GET /trio-time/slow?s=3 HTTP/1.1"
```
<!-- capture: three, two and two attempts; 3, 2 and 2 seconds; the addresses vary -->

- **`proxy_next_upstream_tries 2`**: two attempts, the first one included.
- **`proxy_next_upstream_timeout 1500ms`**: also two, and two seconds, not one and a half. The limit is checked only when an attempt fails: after the first, one second had passed, under 1.5, so a second attempt started; after the second, two seconds had passed, and nginx stopped. A running attempt keeps its full timeouts. In the [source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c), `ngx_http_upstream_next()` compares the time since the first attempt with the limit before it starts another.

So the worst case for a client is roughly tries x (connect + read timeout). With the defaults, 60-second timeouts and a group of five, that is five minutes. Set the tries, the timeout, or both, to what a client will wait.

## Error pages

Retries hide some failures; for the rest, the page the client sees can be yours. Two tools, for two kinds of error:

- **`error_page`** ([[serving-static-content]]) handles the errors nginx makes itself, a 502 because nothing listened, a 504 because nothing answered, wherever they come from.
- **[`proxy_intercept_errors`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_intercept_errors)** "determines whether proxied responses with codes greater than or equal to 300 should be passed to a client or be intercepted and redirected to nginx for processing with the `error_page` directive." Without it, an error the back end sends passes through untouched.

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_intercept_errors on \| off;` | `proxy_intercept_errors off;` | `http`, `server`, `location` |

A shop with one page for 502, 503 and 504:

```sh runnable
mkdir -p ~/lab/shop/errors && printf '<h1>Back soon</h1>\n' > ~/lab/shop/errors/5xx.html
sudo tee /etc/nginx/conf.d/pages.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;
    access_log /var/log/nginx/retry.log retry;
    root /home/learner/lab/shop;
    error_page 502 503 504 /errors/5xx.html;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }

    location /caught/ {
        proxy_intercept_errors on;
        proxy_pass http://127.0.0.1:8081/;
    }

    location /down/ {
        proxy_pass http://127.0.0.1:8089/;
    }

    location /catalog/ {
        proxy_intercept_errors on;
        error_page 404 = @old;
        proxy_pass http://127.0.0.1:8081/;
    }

    location @old {
        proxy_pass http://127.0.0.1:8082;
    }

    location /errors/ {
        internal;
    }
}
EOF
```

- **`error_page 502 503 504 /errors/5xx.html`** at server level, inherited by every location that sets no `error_page` of its own.
- **`/down/`** proxies to port 8089, where nothing listens: nginx's own 502.
- **`/catalog/`** sends a 404 from app1 to the named location **`@old`**, which asks app2. "If there is no need to change URI and method during internal redirection it is possible to pass error processing into a named location"; `=` with no code means the answer's own status.
- **`location /errors/ { internal; }`**: the page is reachable only through `error_page`, not by a client asking for it.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://shop.example.test/down/ 2>/dev/null | grep -q 'Back soon' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /down/ /status/503 /caught/status/503 /caught/status/404 /catalog/status/404; do printf '%-20s %s  %s\n' "$p" "$(curl -sS -m 10 -o ~/lab/body.txt -w '%{http_code}' "http://shop.example.test$p")" "$(head -c 44 ~/lab/body.txt | tr -d '\n')"; done; tail -n 5 /var/log/nginx/retry.log
/down/               502  <h1>Back soon</h1>
/status/503          503  {"app": "app1", "status": 503}
/caught/status/503   503  <h1>Back soon</h1>
/caught/status/404   404  {"app": "app1", "status": 404}
/catalog/status/404  200  {"app": "app2", "port": 8082, "method": "GET
502 rt=0.000 us="502" ua="127.0.0.1:8089" "GET /down/ HTTP/1.1"
503 rt=0.001 us="503" ua="127.0.0.1:8081" "GET /status/503 HTTP/1.1"
503 rt=0.001 us="503" ua="127.0.0.1:8081" "GET /caught/status/503 HTTP/1.1"
404 rt=0.001 us="404" ua="127.0.0.1:8081" "GET /caught/status/404 HTTP/1.1"
200 rt=0.003 us="404 : 200" ua="127.0.0.1:8081 : 127.0.0.1:8082" "GET /catalog/status/404 HTTP/1.1"
```
<!-- capture: the five statuses and bodies as shown; the colon-separated attempts for /catalog/ -->

- **`/down/`**: nginx's own 502, replaced by the page, with no `proxy_intercept_errors`. The status stays 502.
- **`/status/503`** through `location /`: app1's own 503 and its JSON, untouched. `error_page` does not see a back end's answers on its own.
- **`/caught/status/503`**: the same answer, intercepted: the page, still with 503.
- **`/caught/status/404`**: intercepted only if `error_page` lists the code. 404 is not listed, so app1's answer passes.
- **`/catalog/status/404`**: app1's 404 went to `@old`, app2 was asked for the same URI, `/catalog/status/404`, which is not one of labapp's endpoints, and it echoed the request with 200. **`us="404 : 200"`** and **`ua="127.0.0.1:8081 : 127.0.0.1:8082"`**: "If an internal redirect from one server group to another happens, initiated by X-Accel-Redirect or error_page, then the server addresses from different groups are separated by colons."

Details that bite:

- **`/catalog/` has its own `error_page`**, so it does not inherit the server's: "These directives are inherited from the previous configuration level if and only if there are no error_page directives defined on the current level." A 503 there is not replaced.
- **A URI target changes the method to GET**: an `error_page` with a URI makes "an internal redirect to the specified uri with the client request method changed to "GET"". A named location keeps the method, which a fallback to another back end needs for a POST.
- **The back end's headers do not come along.** An intercepted answer is replaced by the error page's response; a `Retry-After` from the application is lost. In the source, the one exception is a 401's `WWW-Authenticate`, which nginx copies so the client can still authenticate.
- **An error while serving the error page** gets nginx's built-in page, unless `recursive_error_pages on` ([[serving-static-content]]).

```console runnable
$ sudo rm /etc/nginx/conf.d/retry.conf /etc/nginx/conf.d/pages.conf; sudo nginx -s reload
```

## The same directives for other back ends

Every directive of this module has twins in the modules for other protocols. They take the same syntax, defaults and contexts, and do the same thing for their protocol: [[fastcgi-uwsgi-and-scgi]] uses the FastCGI, uwsgi and SCGI ones, and [[grpc-and-http2-backends]] the gRPC ones. "None" means the module has no such directive.

| `proxy_` | FastCGI | uwsgi | SCGI | memcached | gRPC |
| --- | --- | --- | --- | --- | --- |
| `proxy_buffering` | `fastcgi_buffering` | `uwsgi_buffering` | `scgi_buffering` | none | none |
| `proxy_buffer_size` | `fastcgi_buffer_size` | `uwsgi_buffer_size` | `scgi_buffer_size` | `memcached_buffer_size` | `grpc_buffer_size` |
| `proxy_buffers` | `fastcgi_buffers` | `uwsgi_buffers` | `scgi_buffers` | none | none |
| `proxy_busy_buffers_size` | `fastcgi_busy_buffers_size` | `uwsgi_busy_buffers_size` | `scgi_busy_buffers_size` | none | none |
| `proxy_limit_rate` | `fastcgi_limit_rate` | `uwsgi_limit_rate` | `scgi_limit_rate` | none | none |
| `proxy_temp_path` | `fastcgi_temp_path` | `uwsgi_temp_path` | `scgi_temp_path` | none | none |
| `proxy_max_temp_file_size` | `fastcgi_max_temp_file_size` | `uwsgi_max_temp_file_size` | `scgi_max_temp_file_size` | none | none |
| `proxy_temp_file_write_size` | `fastcgi_temp_file_write_size` | `uwsgi_temp_file_write_size` | `scgi_temp_file_write_size` | none | none |
| `proxy_request_buffering` | `fastcgi_request_buffering` | `uwsgi_request_buffering` | `scgi_request_buffering` | none | none |
| `proxy_connect_timeout` | `fastcgi_connect_timeout` | `uwsgi_connect_timeout` | `scgi_connect_timeout` | `memcached_connect_timeout` | `grpc_connect_timeout` |
| `proxy_send_timeout` | `fastcgi_send_timeout` | `uwsgi_send_timeout` | `scgi_send_timeout` | `memcached_send_timeout` | `grpc_send_timeout` |
| `proxy_read_timeout` | `fastcgi_read_timeout` | `uwsgi_read_timeout` | `scgi_read_timeout` | `memcached_read_timeout` | `grpc_read_timeout` |
| `proxy_ignore_client_abort` | `fastcgi_ignore_client_abort` | `uwsgi_ignore_client_abort` | `scgi_ignore_client_abort` | none | none |
| `proxy_socket_keepalive` | `fastcgi_socket_keepalive` | `uwsgi_socket_keepalive` | `scgi_socket_keepalive` | `memcached_socket_keepalive` | `grpc_socket_keepalive` |
| `proxy_socket_rcvbuf` | `fastcgi_socket_rcvbuf` | `uwsgi_socket_rcvbuf` | `scgi_socket_rcvbuf` | none | `grpc_socket_rcvbuf` |
| `proxy_socket_sndbuf` | `fastcgi_socket_sndbuf` | `uwsgi_socket_sndbuf` | `scgi_socket_sndbuf` | none | `grpc_socket_sndbuf` |
| `proxy_send_lowat` | `fastcgi_send_lowat` | none | none | none | none |
| `proxy_next_upstream` | `fastcgi_next_upstream` | `uwsgi_next_upstream` | `scgi_next_upstream` | `memcached_next_upstream` | `grpc_next_upstream` |
| `proxy_next_upstream_tries` | `fastcgi_next_upstream_tries` | `uwsgi_next_upstream_tries` | `scgi_next_upstream_tries` | `memcached_next_upstream_tries` | `grpc_next_upstream_tries` |
| `proxy_next_upstream_timeout` | `fastcgi_next_upstream_timeout` | `uwsgi_next_upstream_timeout` | `scgi_next_upstream_timeout` | `memcached_next_upstream_timeout` | `grpc_next_upstream_timeout` |
| `proxy_intercept_errors` | `fastcgi_intercept_errors` | `uwsgi_intercept_errors` | `scgi_intercept_errors` | none | `grpc_intercept_errors` |

Where they differ:

- **`fastcgi_next_upstream`**, **`uwsgi_next_upstream`** and **`scgi_next_upstream`** take the same list without `http_502` and `http_504`. **`memcached_next_upstream`** takes `error | timeout | denied | invalid_response | not_found | off`. **`grpc_next_upstream`** takes the full list.
- **`fastcgi_buffering`** appeared in 1.5.6; before it, FastCGI responses were always buffered. **`fastcgi_send_lowat`** is the only twin of `proxy_send_lowat`, and Linux ignores it the same way.
- **The socket buffer twins** all appeared in 1.31.3, with a `tunnel_` pair for the tunnel module ([[websockets-and-streaming]]); memcached has none.
- **The temporary paths** of the package are compiled in beside `proxy_temp`: `/var/cache/nginx/fastcgi_temp`, `uwsgi_temp` and `scgi_temp`, the ones a private nginx moves ([[installing-and-running]]).
- **memcached and gRPC** keep only what their protocols use: no response or request buffering directives, no temporary files.

## How others do it

Every reverse proxy decides the same things: how long to wait, whether to hold the response, when to try another server, and what the client sees when it all fails.

| | Connect | Waiting for the answer | Buffering and streaming | Retries |
| --- | --- | --- | --- | --- |
| **nginx** | `proxy_connect_timeout 60s` | `proxy_read_timeout 60s`, per gap | Buffers responses and request bodies, to disk past the memory buffers; `proxy_buffering off` and `proxy_request_buffering off` stream | `proxy_next_upstream error timeout` by default; `_tries` and `_timeout`; a POST already sent and a streamed body are not retried |
| **Apache httpd** | `ProxyPass ... connectiontimeout=`, defaulting to the worker's `timeout` | `ProxyTimeout`, default the server's `TimeOut 60`; `timeout=` per worker | Data passes through a `ProxyIOBufferSize` buffer, 8192 bytes; `flushpackets=on` or `auto` flushes each chunk, for mod_proxy_ajp and mod_proxy_fcgi | A balancer fails over to another member, up to `maxattempts`; `retry=60` keeps a failed worker out; `failonstatus` and `failontimeout` put a worker in error |
| **HAProxy** | `timeout connect`, infinite if unset (with a warning) | `timeout server`, inactivity; `timeout queue` for a request waiting for a `maxconn` slot, then 503 | Streams; `option http-buffer-request` waits for the request body | `retries`; `retry-on`, by default `conn-failure`, also `empty-response`, `response-timeout`, status codes; `option redispatch` moves a retry to another server, the last retry by default |
| **Caddy** | `transport http { dial_timeout }`, 3s | `response_header_timeout`, `read_timeout`, `write_timeout`: none by default | Partly buffers; flushes at once for event streams and unknown lengths; `flush_interval -1` never buffers | Off by default: `lb_retries`, `lb_try_duration`, `lb_try_interval` 250ms; `lb_retry_match`, only GET once a request was sent |
| **Traefik** | `serversTransport` `forwardingTimeouts.dialTimeout`, 30s | `responseHeaderTimeout`, 0s, none | `responseForwarding.flushInterval` 100ms, streaming responses at once; the Buffering middleware for bodies | The Retry middleware: `attempts`, `initialInterval` for exponential backoff; on no reply, or a `status` list; non-idempotent methods only with `retryNonIdempotentMethod` |
| **Envoy** | cluster `connect_timeout`, 5s | route `timeout`, 15s, for the whole response and its retries; `per_try_timeout`; route `idle_timeout` | Streams; a buffer filter for request bodies | `retry_policy`: `retry_on` (`5xx`, `gateway-error`, `reset`, `connect-failure` ...), `num_retries` 1; none without a policy |

Error pages:

- **nginx**: `error_page` for its own errors, `proxy_intercept_errors on` for the back end's.
- **Apache httpd**: `ProxyErrorOverride On [code ...]` (the list since 2.4.47) sends the back end's 4xx and 5xx to `ErrorDocument`; `ProxyBadHeader IsError | Ignore | StartBody` decides what a header line without a colon does, by default "a 502 (Bad Gateway) response".
- **HAProxy**: `errorfile` replaces errors HAProxy generates, and "is not meant to rewrite errors returned by the server".
- **Caddy**: `handle_response` with a status matcher runs a route of its own in place of the back end's answer; `replace_status` and `copy_response` change or keep it.
- **Traefik**: the Errors middleware "returns a custom page in lieu of the default, according to configured ranges of HTTP Status codes", fetched from another service.

Sources: Apache's [mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html) and [core](https://httpd.apache.org/docs/2.4/mod/core.html#timeout); HAProxy's [configuration manual](https://www.haproxy.org/download/3.2/doc/configuration.txt); Caddy's [reverse_proxy](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy); Traefik's [ServersTransport](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/serverstransport/), [services](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/), [Retry](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/) and [Errors](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/errorpages/) pages; Envoy's [route_components.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/route/v3/route_components.proto), [cluster.proto](https://github.com/envoyproxy/envoy/blob/main/api/envoy/config/cluster/v3/cluster.proto) and [router filter](https://github.com/envoyproxy/envoy/blob/main/docs/root/configuration/http/http_filters/router_filter.rst).

What stands out:

- **Only nginx buffers to disk by default.** The others stream, or buffer a little in memory. That is nginx's protection for application servers with a fixed pool of workers; behind the others, slow clients reach the application.
- **Who retries by default.** nginx moves to the next server on an error or a timeout before the header; HAProxy retries only failed connections unless `retry-on` says more; Caddy, Traefik and Envoy do not retry until told to.
- **Totals and gaps.** nginx's read timeout counts each silence, so a slow stream lives; Envoy's route timeout is a total that includes every retry, and its docs warn that without a `per_try_timeout` a request that times out is never retried. Caddy and Traefik wait for a header forever unless a timeout is set.
- **Replays.** nginx, Caddy and Traefik keep POSTs from being sent twice by default; HAProxy's manual warns that any `retry-on` beyond `conn-failure` is "very dangerous" without replay protection.

When you would pick each, for this job:

- **nginx**: in front of application servers that must be shielded from slow clients, with per-location timeouts and retries that stop at the first byte sent.
- **Apache httpd**: when the site already runs on it, with `ProxyErrorOverride` for one look across many back ends and a balancer manager to take workers out by hand.
- **HAProxy**: when retries must be chosen per failure type, with queues in front of busy servers (`maxconn` and `timeout queue`).
- **Caddy**: for a front door with automatic HTTPS where retries by time window (`lb_try_duration`) are enough.
- **Traefik**: when routes come and go with containers and the retry policy belongs to each route as a middleware.
- **Envoy**: in a service mesh, with per-try timeouts, retry budgets and the rest of its resilience controls set from a control plane.

A CDN or a cloud load balancer in front of nginx has its own timeouts and makes its own 502s and 504s, so a 504 a user reports may never have reached nginx; [[cdns-and-cloud-load-balancers]] lists what each one sets. Part 8 runs Apache httpd, HAProxy, Caddy, Traefik and Envoy beside nginx.

```mistakes
- **Expecting retries with a single `proxy_pass` address.** One server has no next; retries need an `upstream` group.
- **Adding `http_500` to `proxy_next_upstream` everywhere.** A request that breaks the application then breaks it on every server.
- **`non_idempotent` on a payment endpoint.** A POST that timed out may have been processed; sending it again may charge twice.
- **Forgetting the worst case.** Tries multiply the timeouts; set `proxy_next_upstream_tries` or `_timeout` to what a client will wait.
- **Expecting `error_page` to replace the back end's 5xx.** It needs `proxy_intercept_errors on`.
- **An `error_page` in a location, expecting the server's to stay.** It replaces all inherited ones.
- **Intercepting a 503 and losing `Retry-After`.** The error page's response carries none of the back end's headers.
```

## Practice

```quiz
id: rt-default
question: "With the default `proxy_next_upstream`, which failures send a GET to the next server of a group?"
options:
  - text: "A refused or failed connection"
    correct: true
  - text: "No response header within proxy_read_timeout"
    correct: true
  - "A 503 from the back end"
  - "A timeout after half the body was sent to the client"
explain: "error and timeout, before the header; answers are retried only when listed, and nothing after the first byte."
```

```quiz
id: rt-post
question: "A POST reaches app1, which times out. The group has three servers and the default `proxy_next_upstream`. What happens?"
options:
  - "It is retried on the two other servers"
  - text: "It is not retried: nginx answers 504"
    correct: true
  - "It is retried on the same server"
  - "nginx answers 502"
explain: "A non-idempotent request that was sent is retried only with non_idempotent."
```

```quiz
id: rt-last
question: "`proxy_next_upstream error timeout http_503;` and both servers answer 503. What does the client get?"
options:
  - "nginx's 502 page"
  - "nginx's 503 page"
  - text: "The second server's own 503 answer"
    correct: true
  - "A 504"
explain: "A status is retried only while tries remain; the last answer is passed on."
```

```quiz
id: rt-timeout
question: "`proxy_read_timeout 4s;` and `proxy_next_upstream_timeout 5s;`, three slow servers. How long until the client gets its 504?"
options:
  - "5 seconds"
  - text: "8 seconds: the second attempt starts at 4 s and runs its full 4 s"
    correct: true
  - "4 seconds"
  - "12 seconds"
explain: "The limit is checked only when an attempt fails; it never cuts one short."
```

```quiz
id: rt-intercept
question: "A location has `error_page 503 /sorry.html;` and no `proxy_intercept_errors`. The back end answers 503. What does the client get?"
options:
  - "/sorry.html with 503"
  - text: "The back end's own 503 answer"
    correct: true
  - "nginx's built-in 503 page"
  - "A 502"
explain: "error_page alone handles nginx's own errors; the back end's need proxy_intercept_errors on."
```

```quiz
id: rt-twin
question: "Which directive sets the read timeout for a PHP-FPM back end reached with `fastcgi_pass`?"
options:
  - "proxy_read_timeout"
  - text: "fastcgi_read_timeout"
    correct: true
  - "client_body_timeout"
  - "send_timeout"
explain: "Every proxy_ directive of this module has its fastcgi_, uwsgi_ and scgi_ twin, and most have memcached_ and grpc_ ones."
```

```quiz
id: rt-others
question: "Which of these retries nothing until it is configured to?"
options:
  - text: "Caddy's reverse_proxy"
    correct: true
  - text: "Envoy without a retry_policy"
    correct: true
  - "nginx's proxy_pass to an upstream group"
  - "HAProxy with retries set"
explain: "nginx retries errors and timeouts by default; HAProxy retries failed connections."
```

```task
id: rt-failover
title: A backup that catches failures
goal: |
  Write `/etc/nginx/conf.d/www.conf` with an upstream group `site` of app1 (`127.0.0.1:8081`) with `backup` app2 (`127.0.0.1:8082`), and a server for `www.example.test` on port 80 that passes every request to it. GET requests that app1 refuses, or answers with 503, must be answered by app2. Reload.
hints:
  - "`upstream site { server 127.0.0.1:8081; server 127.0.0.1:8082 backup; }`"
  - "`proxy_next_upstream error timeout http_503;` adds the 503 to the default cases."
setup: |
  nlab backends 2
  nlab well app1 >/dev/null
  nlab well app2 >/dev/null
checks:
  - name: With app1 well, app1 answers
    run: curl -sS -m 10 http://www.example.test/ 2>&1 | jq -r '.app // .' 2>&1
    expect: app1
    within: 30
  - name: A 503 from app1 is answered by app2
    run: |
      nlab sick app1 >/dev/null 2>&1; r=$(curl -sS -m 10 http://www.example.test/health 2>&1 | jq -r '(.app // "?") + " " + (.health // "?")' 2>&1); nlab well app1 >/dev/null 2>&1; echo "$r"
    expect: app2 ok
  - name: With app1 stopped, app2 answers
    run: |
      nlab kill app1 >/dev/null 2>&1; r=$(curl -sS -m 10 http://www.example.test/ 2>&1 | jq -r '.app // .' 2>&1); nlab revive app1 >/dev/null 2>&1; echo "$r"
    expect: app2
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  upstream site {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082 backup;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_next_upstream error timeout http_503;
          proxy_pass http://site;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rt-pages
title: One page for every outage
goal: |
  `/home/learner/lab/pages/oops.html` holds the shop's outage page. Write `/etc/nginx/conf.d/shop.conf` with a server for `shop.example.test` on port 80 that passes every request to app1 (`127.0.0.1:8081`) and answers every 502, 503 and 504, whether nginx or app1 produced it, with that page and the original status. Other errors from app1, such as 404, pass through unchanged. Clients must not be able to ask for `/oops.html` directly. Reload.
hints:
  - "`root /home/learner/lab/pages;` and `error_page 502 503 504 /oops.html;` in the server."
  - "`proxy_intercept_errors on;` hands app1's own 503 to `error_page`."
  - "`location = /oops.html { internal; }`"
setup: |
  nlab backends 1
  mkdir -p /home/learner/lab/pages
  printf 'Sorry, try again soon\n' > /home/learner/lab/pages/oops.html
checks:
  - name: app1's 503 gets the page, with 503
    run: printf '%s ' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/status/503 2>&1)"; curl -sS -m 10 http://shop.example.test/status/503 2>&1 | head -n 1
    expect: 503 Sorry, try again soon
    within: 30
  - name: app1's 404 passes through
    run: printf '%s ' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/status/404 2>&1)"; curl -sS -m 10 http://shop.example.test/status/404 2>&1 | jq -r '.app // .' 2>&1
    expect: 404 app1
  - name: With app1 stopped, nginx's 502 gets the page
    run: |
      nlab kill app1 >/dev/null 2>&1; r=$(printf '%s ' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>&1)"; curl -sS -m 10 http://shop.example.test/ 2>&1 | head -n 1); nlab revive app1 >/dev/null 2>&1; echo "$r"
    expect: 502 Sorry, try again soon
  - name: The page cannot be asked for directly
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/oops.html 2>&1
    expect: "404"
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/pages;
      error_page 502 503 504 /oops.html;

      location / {
          proxy_intercept_errors on;
          proxy_pass http://127.0.0.1:8081;
      }

      location = /oops.html {
          internal;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
