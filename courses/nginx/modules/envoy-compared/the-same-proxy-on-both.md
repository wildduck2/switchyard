---
id: the-same-proxy-on-both
title: "The same proxy on both, and when to pick Envoy"
summary: "One proxy, built twice: api.example.test with /healthz answered by the proxy, everything else to two back ends with a retry on the other one, a 2 second timeout, a header on every answer and a back end taken out after repeated failures. Compare the two configurations line by line and by length, then break things and compare what curl sees: a back end that answers but reports itself sick, a slow one, one that answers 503, one that dies. Decide when Envoy is the better tool, when nginx is, and when a site runs both, and see how Apache httpd, HAProxy, Caddy and Traefik would build the same proxy."
minutes: 45
objectives:
  - Build the same proxy on nginx and on Envoy and map each nginx directive to the Envoy field that does its job
  - Compare the two configurations honestly, by length and by what each line buys
  - Compare their behaviour with a sick, a slow, a failing and a dead back end by status codes, headers, which back end answered and the counters that rose
  - Translate an nginx proxy into an Envoy bootstrap, adding the active health check open-source nginx lacks
  - Decide when to pick Envoy, when nginx and when both, and say how Apache httpd, HAProxy, Caddy and Traefik would build the same proxy
sources:
  - title: "Envoy API: route_components.proto, the route timeout and retry policy (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto
  - title: "Envoy: HTTP header manipulation, x-forwarded-for (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_conn_man/headers.rst
  - title: "Envoy: router filter (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/router_filter.rst
  - title: "Envoy: health checking (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/health_checking.rst
  - title: "Envoy source: the /clusters admin handler (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/server/admin/clusters_handler.cc
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "Apache HTTP Server: mod_proxy"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache HTTP Server: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: Retry middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/
  - title: "Traefik: HTTP services and load balancing"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
---

## One job, two configurations

The proxy, as a list of jobs:

1. Answer `api.example.test`.
2. Answer `/healthz` with `200 ok` from the proxy itself.
3. Send everything else to app1 and app2.
4. Give up on a back end that does not connect within 1 s, and on an answer that takes more than 2 s.
5. When a back end cannot be reached or answers 502, 503 or 504, try the other one, once.
6. Stop using a back end after 3 failures, for 30 s.
7. Add `X-Proxy` to every answer, saying which proxy sent it.

Two back ends:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

nginx's version, on port 80:

```sh runnable
@include shared/nginx-proxy.sh
```

Envoy's version, on port 8580 with the admin interface on 8588, started with the `~/lab/envoy/apply` helper of the first lesson:

```sh runnable
@include shared/envoy-proxy.sh
```

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8588/ready
LIVE
$ curl -sS -m 10 http://127.0.0.1:8588/clusters | grep health_flags
apps::127.0.0.1:8081::health_flags::healthy
apps::127.0.0.1:8082::health_flags::healthy
```

Job by job:

| Job | nginx | Envoy |
| --- | --- | --- |
| 1. the name | `server_name api.example.test;` in a `server` with `listen 80;` | a listener on 8580, a virtual host with `domains: ["api.example.test"]`, and `ignore_port_in_host_matching: true` so that `Host: api.example.test:8580` matches |
| 2. `/healthz` | `location = /healthz` with `return 200 "ok\n";` | a route with `path: "/healthz"` and `direct_response` |
| 3. the back ends | `upstream apps` with two `server` lines and a `zone`, so the workers share the failure counts | cluster `apps`, `type: STATIC`, two endpoints in its `load_assignment` |
| 4. timeouts | `proxy_connect_timeout 1s;`, `proxy_read_timeout 2s;` | the cluster's `connect_timeout: 1s`, the route's `timeout: 2s` |
| 5. the retry | `proxy_next_upstream error timeout http_502 http_503 http_504;`, `proxy_next_upstream_tries 2;` (the first try counts), `proxy_next_upstream_timeout 2s;` | the route's `retry_policy`: `retry_on: connect-failure,reset,gateway-error`, `num_retries: 1` (retries only), and the `previous_hosts` predicate to pick the other host |
| 6. taking a back end out | `max_fails=3 fail_timeout=30s` on each `server` | `outlier_detection` with `consecutive_5xx: 3` and `base_ejection_time: 30s` |
| 7. the header | `add_header X-Proxy nginx always;` (`always` adds it to error answers too) | `response_headers_to_add` on the virtual host |
| not in nginx | active checks are NGINX Plus's `health_check` ([[health-failover-and-affinity]]) | `health_checks` asking `/health` every 2 s |
| not in nginx's file | `stub_status` needs a `location`; NGINX Plus's API a `location` with `api` | the `admin` block on 127.0.0.1:8588 |
| not in nginx's file | the HTTP phases run in a fixed order | `http_filters` with the router last |

Some rows are not equal. nginx's `proxy_read_timeout` limits the gap between two reads, while Envoy's route `timeout` limits the whole answer, retries included; for this proxy, where the back ends send their answer at once, they give up at the same moment. `proxy_next_upstream_timeout 2s` stops nginx from starting a retry after 2 s have passed, which Envoy's route timeout does by itself. `max_fails=3` counts failures within 30 s, `consecutive_5xx: 3` counts failures in a row, and Envoy ejects for 30 s times the number of times this host was ejected, at most `max_ejection_percent` of the cluster: 50 here, so one of the two.

How long each is:

```console runnable
$ grep -c . /etc/nginx/conf.d/proxy.conf ~/lab/envoy/proxy.yaml
/etc/nginx/conf.d/proxy.conf:22
/home/learner/lab/envoy/proxy.yaml:64
```

`grep -c .` counts lines with at least one character. 22 against 64, and the 64 hold more: the admin interface (3 lines), the active health check (7), and the scaffolding that nginx's syntax hides, three `"@type"` lines and the filter names that say which extension each block configures. Written by a control plane, as most Envoy configuration is, length matters little; written by a person, nginx's is the one a reviewer reads in a minute.

## Behaviour, side by side

### The proxy answers by itself

```console runnable
$ curl -sS -m 10 -i http://api.example.test/healthz
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Wed, 18 Nov 2026 11:00:04 GMT
Content-Type: text/plain
Content-Length: 3
Connection: keep-alive
X-Proxy: nginx

ok
$ curl -sS -m 10 -i http://api.example.test:8580/healthz
HTTP/1.1 200 OK
x-proxy: envoy
content-length: 3
content-type: text/plain
date: Wed, 18 Nov 2026 11:00:04 GMT
server: envoy

ok
```
<!-- capture: both 200 with body ok; nginx's header names are capitalised and include Connection: keep-alive, Envoy's are lower case; the date varies and Envoy's header order may differ -->

The same answer, with each server's habits: nginx writes header names capitalised, Envoy in lower case (HTTP/1.1 header names are case-insensitive, so clients do not care). `default_type text/plain` set nginx's `Content-Type`; Envoy gives a `direct_response` body `text/plain` by itself.

### What the client sees from a back end

```console runnable
$ curl -sS -m 10 -o /dev/null -D - http://api.example.test/ | tr -d '\r' | grep -i -E '^(HTTP|server|x-)'
HTTP/1.1 200 OK
Server: nginx/1.31.8
X-App: app1
X-Proxy: nginx
$ curl -sS -m 10 -o /dev/null -D - http://api.example.test:8580/ | tr -d '\r' | grep -i -E '^(HTTP|server|x-)'
HTTP/1.1 200 OK
server: envoy
x-app: app2
x-envoy-upstream-service-time: 1
x-proxy: envoy
```
<!-- capture: either app may answer; x-envoy-upstream-service-time is a small number of milliseconds; Envoy's header order may differ -->

- **`Server`**: both replace labapp's `Server: labapp` with their own. nginx drops the back end's `Server` and `Date` and writes its own; Envoy overwrites `server` (the connection manager's `server_header_transformation`, `OVERWRITE` by default).
- **`X-App`**: passed through by both, so it tells which back end answered.
- **`x-envoy-upstream-service-time`**: Envoy's addition, the back end's time in milliseconds. nginx has `$upstream_response_time` for the log ([[logging]]).

### A back end that answers but is sick

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until curl -sS -m 10 http://127.0.0.1:8588/clusters | grep -q '8082::health_flags::/failed_active_hc' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test/; done | sort | uniq -c
      3 app1
      3 app2
$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test:8580/; done | sort | uniq -c
      6 app1
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.(health_check.failure|membership_healthy)$'
cluster.apps.health_check.failure: 1
cluster.apps.membership_healthy: 1
```
<!-- capture: nginx alternates, 3 and 3; Envoy sends all six to app1; health_check.failure is 1 or more by the time the loop returns -->

app2 still answers `/` with 200, but its `/health` says 503. Envoy's health check asked, got 503, and an unexpected status marks a host unhealthy at once: no traffic until two checks in a row pass. nginx never asks `/health`: its checks are passive, so it goes on sending app2 half the requests. This is the one job of the seven nginx open source cannot do; NGINX Plus's `health_check` can, and [[health-failover-and-affinity]] built a script that does it with reloads.

```console runnable
$ nlab well app2
app2: /health answers 200
$ i=0; until curl -sS -m 10 http://127.0.0.1:8588/clusters | grep -q '8082::health_flags::healthy' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ curl -sS -m 10 http://127.0.0.1:8588/clusters | grep 8082::health_flags
apps::127.0.0.1:8082::health_flags::healthy
```

### A slow back end

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://api.example.test/slow?s=3'
504
$ grep 'timed out' /var/log/nginx/error.log | tail -n 1
2026/11/18 11:01:12 [error] 2291#2291: *41 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 127.0.0.1, server: api.example.test, request: "GET /slow?s=3 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=3", host: "api.example.test"
$ curl -sS -m 10 -w ' %{http_code}\n' 'http://api.example.test:8580/slow?s=3'
upstream request timeout 504
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.upstream_rq_timeout$'
cluster.apps.upstream_rq_timeout: 1
```
<!-- capture: both 504; nginx logs the timeout with whichever back end it tried; Envoy's body is "upstream request timeout" with no newline, so the code follows on the same line -->

Both gave up after 2 s and answered **504 Gateway Timeout**, nginx with its HTML error page, Envoy with a short text body. Neither retried: `timeout` is in nginx's `proxy_next_upstream`, but `proxy_next_upstream_timeout 2s` had run out; Envoy never retries once the route timeout has passed. Each counted it: nginx in its error log and against `max_fails`, Envoy in `upstream_rq_timeout`.

A few good requests, so that the 504 does not stay in a back end's run of failures:

```console runnable
$ for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://api.example.test/; curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://api.example.test:8580/; done; echo
200 200 200 200 200 200 200 200
```

### A back end that answers 503

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test/status/503
503 app2
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.upstream_rq_retry$'
cluster.apps.upstream_rq_retry: 0
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8580/status/503
503 app1
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.upstream_rq_retry$'
cluster.apps.upstream_rq_retry: 1
```
<!-- capture: both 503; x-app names the back end tried second, either one; the retry counter goes from 0 to 1 -->

Both tried one back end, got 503, tried the other and passed its 503 on: `http_503` in `proxy_next_upstream`, `gateway-error` in `retry_on`. The `x-app` header names the second back end. Envoy's counter shows the retry; nginx's would show only in a log format with `$upstream_addr`, which lists every server tried, here two.

One difference these GETs do not show: nginx never passes a POST, LOCK or PATCH to the next server once it was sent, unless `proxy_next_upstream` lists `non_idempotent`; Envoy retries any method that matches `retry_on`. A POST to `/status/503` reaches both back ends through Envoy and one through nginx.

### A back end that dies

```console runnable
$ nlab kill app2
app2 stopped
$ for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test/; done | sort | uniq -c
      8 200 app1
$ for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://api.example.test:8580/; done | sort | uniq -c
      8 200 app1
```

No client saw the failure. nginx's connection to app2 was refused, `error` in `proxy_next_upstream` sent the request to app1, and after the third failure app2 was out for 30 s:

```console runnable
$ grep -E 'Connection refused|temporarily disabled' /var/log/nginx/error.log | tail -n 2
2026/11/18 11:02:31 [error] 2291#2291: *63 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: api.example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8082/", host: "api.example.test"
2026/11/18 11:02:31 [warn] 2291#2291: *63 upstream server temporarily disabled while connecting to upstream, client: 127.0.0.1, server: api.example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8082/", host: "api.example.test"
```
<!-- capture: the last two lines are a refused connect and "upstream server temporarily disabled" for 8082; the worker and connection numbers vary -->

Envoy did the same with three mechanisms: the retry on `connect-failure`, the outlier detector counting the refused connections as failures in a row, and the health check failing to connect:

```console runnable
$ i=0; until curl -sS -m 10 http://127.0.0.1:8588/clusters | grep -q '8082::health_flags::/failed_active_hc' || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ curl -sS -m 10 http://127.0.0.1:8588/clusters | grep 8082::health_flags
apps::127.0.0.1:8082::health_flags::/failed_active_hc/failed_outlier_check
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=cluster.apps.(upstream_cx_connect_fail|upstream_rq_retry|upstream_rq_retry_success|outlier_detection.ejections_enforced_total)$'
cluster.apps.outlier_detection.ejections_enforced_total: 1
cluster.apps.upstream_cx_connect_fail: 4
cluster.apps.upstream_rq_retry: 5
cluster.apps.upstream_rq_retry_success: 4
```
<!-- capture: 8082 carries /failed_active_hc and usually /failed_outlier_check (the order is fixed: active check first); the counts depend on how many requests met app2 before it was taken out; upstream_rq_retry includes the 503 retry from before -->

- **`/failed_active_hc`**: the health check could not connect, twice in a row.
- **`/failed_outlier_check`**: the refused connections, added to the earlier 503, made three failures in a row; `ejections_enforced_total` counts the ejection.
- **`upstream_cx_connect_fail`**: connections refused. **`upstream_rq_retry_success`**: retries that got a good answer, every request that met app2.

nginx's evidence is lines in a log; Envoy's is counters a monitoring system can graph and alert on without parsing anything ([[observability]]).

## When to pick Envoy, when nginx

Envoy is the better tool when:

- **A program writes the configuration.** xDS changes listeners, routes, clusters, endpoints and certificates while the process runs; nginx changes by reload or, for upstream servers, NGINX Plus's API.
- **You run a mesh or a Kubernetes gateway built on it.** Istio, Envoy Gateway, Contour, Emissary-ingress and kgateway choose Envoy for you, and the control plane does the writing ([[nginx-and-kubernetes]]).
- **The resilience features must be open source.** Active health checks, outlier detection, circuit breakers and retry budgets are in the free build; on nginx the first is NGINX Plus.
- **Statistics per cluster and per host, and tracing, must come built in**, without parsing logs. Both proxies carry gRPC and HTTP/2 to back ends (nginx with `grpc_pass`, and `proxy_http_version 2` since 1.29.4, [[grpc-and-http2-backends]]); Envoy adds filters such as gRPC-Web.

nginx is the better tool when:

- **The server also serves files**, caches responses, or talks FastCGI to PHP: Envoy has no file handler, a cache marked work in progress, and no FastCGI.
- **People write and review the configuration**: a third of the lines, and `nginx -t` with a reload most teams already know.
- **The job is one site or a small fleet** where a reload once in a while costs nothing, and njs or a module covers what a filter would.

Many sites run **both**: nginx at the edge for files, caching and TLS for browsers, Envoy inside as the mesh's sidecars or gateway; or an Envoy-based gateway at the edge with nginx behind it serving a site. Weighing every server of this part together is [[choosing-a-web-server-or-proxy]]; the forks and the CDNs come first, in [[forks-and-relatives]] and [[cdns-and-cloud-load-balancers]].

```mistakes
- **Comparing timeouts by name.** `proxy_read_timeout 2s` and a route `timeout: 2s` agree only when the back end answers at once; a back end that streams for a minute is cut by Envoy, not by nginx.
- **Counting lines and stopping there.** Envoy's file holds an admin interface and an active health check that nginx's lacks; weigh what each line buys.
- **Forgetting `ignore_port_in_host_matching` or the port in `domains`.** On a port other than 80, `Host` carries the port and the virtual host does not match: 404.
- **Assuming Envoy, like nginx, will not retry a POST.** It retries whatever `retry_on` matches; restrict it when a request is not safe to repeat.
- **Assuming Envoy adds `X-Forwarded-For`.** Only with `use_remote_address: true` on the connection manager; nginx only with `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`.
```

## How others do it

nginx and Envoy built this proxy above. The other servers of this part, one line each:

| Server | The same proxy | Pick it when |
| --- | --- | --- |
| **Apache httpd** | `<Proxy "balancer://apps">` with two `BalancerMember` lines carrying mod_proxy_hcheck's `hcmethod=GET hcuri=/health` for active checks and `connectiontimeout=1 timeout=2`; [`ProxySet failonstatus=502,503,504`](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html) puts a member that answers those into its error state, and `maxattempts` bounds failover to another member; `/healthz` is a file, with `ProxyPass "/healthz" "!"` keeping it from the proxy; `Header always set X-Proxy apache` | it already serves the site, with `.htaccess` or modules only it has ([[apache-httpd-compared]]) |
| **HAProxy** | `http-request return status 200 content-type text/plain string ok if { path /healthz }`; `option httpchk GET /health` with `check` on each `server`; [`retry-on conn-failure 502 503 504`](https://docs.haproxy.org/3.2/configuration.html#4.2-retry-on) with `retries 1` and `option redispatch 1` to retry on the other server; `timeout connect 1s` and `timeout server 2s`; `observe layer7 error-limit 3 on-error mark-down` to take a server out after three bad answers in a row; `http-response set-header X-Proxy haproxy` | load balancing at high rates, TCP and HTTP, with the deepest open-source health checks and run-time control ([[haproxy-compared]]) |
| **Caddy** | `respond /healthz "ok" 200`; [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) to both with `health_uri /health`, `fail_duration 30s`, `max_fails 3` and `unhealthy_status 5xx` for passive checks, `lb_retries 1` (a retry after a failed connection, or a failed round trip for a GET, never on a 503 answer), `dial_timeout 1s` and `response_header_timeout 2s` in its `transport http` block; `header X-Proxy caddy` | a short configuration and automatic HTTPS matter most ([[caddy-compared]]) |
| **Traefik** | no middleware answers a fixed body, so `/healthz` goes to a back end; a router on ``Host(`api.example.test`)`` to a service whose load balancer has `healthCheck` (`path: /health`) and [`passiveHealthCheck`](https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/) (`maxFailedAttempts: 3`, `failureWindow: 30s`); the [Retry middleware](https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/retry/) with `attempts` and `status` for 502 to 504; `forwardingTimeouts` in a serversTransport for the 1 s and 2 s; the Headers middleware for `X-Proxy` | routes and back ends come and go with containers, found from Docker labels or Kubernetes resources ([[traefik-compared]]) |

Envoy's place among them: a proxy only, like HAProxy and Traefik, with the most resilience built in and the only one designed to be configured entirely over an API by a separate control plane; nginx and Apache httpd also serve the files, and Caddy gets its own certificates.

## Practice

```quiz
id: sp-sick
question: "app2 answers every request with 200, but its `/health` answers 503. With this lesson's two configurations, which proxy stops sending it requests?"
options:
  - "Both, after three failures"
  - text: "Only Envoy: its active health check asks `/health`; open-source nginx counts only failed real requests"
    correct: true
  - "Only nginx, through `max_fails`"
  - "Neither, because the requests succeed"
explain: "nginx's passive checks never see a failure, since every real request succeeds. Envoy's health_checks ask /health, and an unexpected status marks the host unhealthy at once. On nginx this needs NGINX Plus's health_check."
```

```quiz
id: sp-stream
question: "A back end sends a 10 minute download, a chunk every second. nginx has `proxy_read_timeout 2s`, Envoy's route `timeout: 2s`. What happens?"
options:
  - "Both cut it after 2 seconds"
  - "Neither cuts it"
  - text: "nginx lets it run, since no gap between reads reaches 2 s; Envoy cuts it after 2 s, since its route timeout covers the whole answer"
    correct: true
  - "Envoy lets it run; nginx cuts it after 2 s"
explain: "nginx times the gap between two reads. Envoy's route timeout runs until the answer is complete; long answers need `timeout: 0s` with an `idle_timeout` instead."
```

```quiz
id: sp-post
question: "A POST is sent to the first back end, which answers 503. Both proxies list 503 among the conditions to retry. What happens?"
options:
  - text: "Envoy sends the POST to the other back end; nginx passes the 503 on, unless `proxy_next_upstream` lists `non_idempotent`"
    correct: true
  - "Both send the POST to the other back end"
  - "Neither retries a POST"
  - "nginx retries it; Envoy does not"
explain: "nginx never passes a POST, LOCK or PATCH to the next server once it was sent without non_idempotent. Envoy retries whatever matches retry_on, whatever the method, unless the retry policy restricts it."
```

```quiz
id: sp-lines
question: "nginx's proxy took 22 lines, Envoy's 64. Which statement is fair?"
options:
  - "Envoy's configuration is three times as hard to run"
  - text: "Envoy's file also holds an admin interface, an active health check and type names; in a mesh a control plane writes it anyway"
    correct: true
  - "The two files do exactly the same, line for line"
  - "nginx's is shorter because it lacks retries"
explain: "Both retry, time out and take back ends out. Envoy's extra lines buy the admin interface, the active check nginx open source lacks, and the explicit extension names and types."
```

```quiz
id: sp-pick
question: "A team runs PHP through PHP-FPM, serves its images from disk and caches pages for a minute, on two servers they configure by hand. What fits best?"
options:
  - "Envoy, for its outlier detection"
  - text: "nginx: files, FastCGI and a cache are its jobs, and Envoy has no file handler, no FastCGI and a cache marked work in progress"
    correct: true
  - "Envoy under Istio"
  - "Either; they are interchangeable"
explain: "Envoy would still need a web server behind it for files and PHP. It fits when a program writes the configuration, in a mesh or gateway, or when open-source active checks and per-cluster statistics matter more."
```

```task
id: sp-translate
title: Translate an nginx proxy to Envoy, and add an active health check
goal: |
  Three back ends run, and app3's `/health` answers 503 (its other answers are fine). nginx serves `shop.example.test` on port 80 from `/etc/nginx/conf.d/shop.conf`; read it with `cat`. Its `upstream shop` has app1, app2 and app3, each `max_fails=3 fail_timeout=30s`; `location = /ping` answers `return 200 "pong\n";`; `location /` passes to the group with `proxy_connect_timeout 1s;`, `proxy_read_timeout 1s;`, `proxy_next_upstream error timeout http_503;` and `proxy_next_upstream_tries 2;`; and `add_header X-Edge nginx always;` marks every answer.

  Write `~/lab/envoy/shop.yaml` and start it with `~/lab/envoy/apply ~/lab/envoy/shop.yaml`, so that Envoy on port **8580** (admin interface on **127.0.0.1:8588**) does the same for `shop.example.test`:

  - `/ping` answered by Envoy itself, `200` with the body `pong`;
  - an `x-edge: envoy` header on every answer;
  - everything else to app1, app2 and app3, with a 1 s connect timeout and a **1 s** timeout for the answer;
  - **one retry** when a connection fails or a back end answers **503**;
  - a back end that fails **3 times in a row** taken out (outlier detection);
  - and what nginx cannot do here: an **active health check** on `/health`, so that Envoy stops sending requests to app3 while nginx goes on.
hints:
  - "The lesson's Envoy configuration is the model: change the domain, the path, the header, the timeout and the endpoints, and keep the admin block."
  - "Requests carry `Host: shop.example.test:8580`: keep `ignore_port_in_host_matching: true`, or put the port in `domains`."
  - "`retry_on: connect-failure,gateway-error` covers refused connections and 503; `num_retries: 1` is one retry."
  - "`health_checks` needs `timeout`, `interval`, `unhealthy_threshold`, `healthy_threshold` and `http_health_check: { path: \"/health\" }`."
  - "With three hosts, the default `max_ejection_percent` of 10 never lets outlier detection eject one: raise it to 50."
setup: |
  nlab backends 3 > /dev/null
  nlab sick app3 > /dev/null
  nlab stop envoy > /dev/null 2>&1 || true
  @include shared/envoy-apply.sh
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop {
      zone shop 64k;
      server 127.0.0.1:8081 max_fails=3 fail_timeout=30s;
      server 127.0.0.1:8082 max_fails=3 fail_timeout=30s;
      server 127.0.0.1:8083 max_fails=3 fail_timeout=30s;
  }
  server {
      listen 80;
      server_name shop.example.test;
      add_header X-Edge nginx always;

      location = /ping {
          default_type text/plain;
          return 200 "pong\n";
      }
      location / {
          proxy_pass http://shop;
          proxy_connect_timeout 1s;
          proxy_read_timeout 1s;
          proxy_next_upstream error timeout http_503;
          proxy_next_upstream_tries 2;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until curl -sS -m 2 http://shop.example.test/ping 2>/dev/null | grep -q pong || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
checks:
  - name: Envoy answers /ping itself, with x-edge
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - http://shop.example.test:8580/ping 2>&1 | tr -d '\r')
      b=$(curl -sS -m 10 http://shop.example.test:8580/ping 2>&1)
      s=$(printf '%s\n' "$h" | sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p')
      e=$(printf '%s\n' "$h" | sed -n 's/^x-edge: //Ip')
      echo "status ${s:-none}, body $b, x-edge ${e:-none}"
    expect: "status 200, body pong, x-edge envoy"
    within: 30
  - name: The active health check keeps app3 out
    run: |
      for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://shop.example.test:8580/ 2>&1; done | sort -u | tr '\n' ' '
    expect: app1 app2
    within: 60
  - name: A 2 second answer times out with 504
    run: |
      c=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://shop.example.test:8580/slow?s=2' 2>&1)
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null http://shop.example.test:8580/ 2>/dev/null; done
      echo "slow answer: $c"
    expect: "slow answer: 504"
    within: 30
  - name: A 503 is retried
    run: |
      r() { curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=upstream_rq_retry$' 2>/dev/null | awk -F': ' '/^cluster\./ { n += $2 } END { print n + 0 }'; }
      a=$(r)
      c=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test:8580/status/503 2>&1)
      b=$(r)
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null http://shop.example.test:8580/ 2>/dev/null; done
      if [ "$b" -gt "$a" ]; then echo "retried, answer $c"; else echo "not retried, answer $c"; fi
    expect: "retried, answer 503"
    within: 30
  - name: Outlier detection is on
    run: |
      n=$(curl -sS -m 10 http://127.0.0.1:8588/clusters 2>/dev/null | grep -c '::outlier::success_rate_average::')
      echo "clusters with outlier detection: $n"
    expect: "clusters with outlier detection: 1"
    within: 30
solution: |
  cat > ~/lab/envoy/shop.yaml <<'EOF'
  admin:
    address:
      socket_address: { address: 127.0.0.1, port_value: 8588 }
  static_resources:
    listeners:
    - name: web
      address:
        socket_address: { address: 0.0.0.0, port_value: 8580 }
      filter_chains:
      - filters:
        - name: envoy.filters.network.http_connection_manager
          typed_config:
            "@type": type.googleapis.com/envoy.extensions.filters.network.http_connection_manager.v3.HttpConnectionManager
            stat_prefix: web
            route_config:
              name: local
              ignore_port_in_host_matching: true
              virtual_hosts:
              - name: shop
                domains: ["shop.example.test"]
                response_headers_to_add:
                - header: { key: x-edge, value: envoy }
                routes:
                - match: { path: "/ping" }
                  direct_response:
                    status: 200
                    body: { inline_string: "pong\n" }
                - match: { prefix: "/" }
                  route:
                    cluster: shop
                    timeout: 1s
                    retry_policy:
                      retry_on: connect-failure,gateway-error
                      num_retries: 1
                      retry_host_predicate:
                      - name: envoy.retry_host_predicates.previous_hosts
                        typed_config:
                          "@type": type.googleapis.com/envoy.extensions.retry.host.previous_hosts.v3.PreviousHostsPredicate
                      host_selection_retry_max_attempts: 3
            http_filters:
            - name: envoy.filters.http.router
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
    clusters:
    - name: shop
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: shop
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
      health_checks:
      - timeout: 1s
        interval: 2s
        no_traffic_interval: 2s
        unhealthy_threshold: 2
        healthy_threshold: 2
        http_health_check: { path: "/health" }
      outlier_detection:
        consecutive_5xx: 3
        base_ejection_time: 30s
        max_ejection_percent: 50
  EOF
  ~/lab/envoy/apply ~/lab/envoy/shop.yaml
```

```task
id: sp-version-xff
title: Add the same two features to both proxies
goal: |
  The lesson's two proxies run: nginx with `/etc/nginx/conf.d/proxy.conf` on port 80, Envoy with `~/lab/envoy/proxy.yaml` on port 8580 (admin interface on 127.0.0.1:8588), both for `api.example.test` in front of app1 and app2.

  Add the same two features to **both**:

  1. **`/version`** answered by the proxy itself, not by a back end: status `200`, body `2.0`.
  2. The back ends receive the client's address in **`X-Forwarded-For`** (here `127.0.0.1`). labapp's `/` shows the headers it received.

  Apply each change: `sudo nginx -t` and `sudo nginx -s reload` for nginx, `~/lab/envoy/apply ~/lab/envoy/proxy.yaml` for Envoy.
hints:
  - "nginx: a `location = /version` with `return`, like `/healthz`; and `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;` in `location /`."
  - "Envoy: a route with `path: \"/version\"` and a `direct_response`, before the `prefix: \"/\"` route; and `use_remote_address: true` on the connection manager, next to `stat_prefix`."
  - "`curl -sS -m 10 http://api.example.test/ | jq .headers` shows what a back end received."
setup: |
  nlab backends 2 > /dev/null
  @include shared/nginx-proxy.sh
  @include shared/envoy-proxy.sh
checks:
  - name: nginx answers /version itself
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - http://api.example.test/version 2>&1 | tr -d '\r')
      b=$(curl -sS -m 10 http://api.example.test/version 2>&1)
      s=$(printf '%s\n' "$h" | sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p')
      a=no; printf '%s\n' "$h" | grep -qi '^x-app:' && a=yes
      echo "status ${s:-none}, body $b, from a back end: $a"
    expect: "status 200, body 2.0, from a back end: no"
    within: 30
  - name: Envoy answers /version itself
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - http://api.example.test:8580/version 2>&1 | tr -d '\r')
      b=$(curl -sS -m 10 http://api.example.test:8580/version 2>&1)
      s=$(printf '%s\n' "$h" | sed -n '1s/^HTTP[^ ]* \([0-9]*\).*/\1/p')
      a=no; printf '%s\n' "$h" | grep -qi '^x-app:' && a=yes
      echo "status ${s:-none}, body $b, from a back end: $a"
    expect: "status 200, body 2.0, from a back end: no"
    within: 30
  - name: Back ends behind nginx see X-Forwarded-For
    run: |
      curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r '.headers | with_entries(.key |= ascii_downcase) | ."x-forwarded-for" // "none"' 2>&1
    expect: 127.0.0.1
    within: 30
  - name: Back ends behind Envoy see X-Forwarded-For
    run: |
      curl -sS -m 10 http://api.example.test:8580/ 2>&1 | jq -r '.headers | with_entries(.key |= ascii_downcase) | ."x-forwarded-for" // "none"' 2>&1
    expect: 127.0.0.1
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
  upstream apps {
      zone apps 64k;
      server 127.0.0.1:8081 max_fails=3 fail_timeout=30s;
      server 127.0.0.1:8082 max_fails=3 fail_timeout=30s;
  }
  server {
      listen 80;
      server_name api.example.test;
      add_header X-Proxy nginx always;

      location = /healthz {
          default_type text/plain;
          return 200 "ok\n";
      }
      location = /version {
          default_type text/plain;
          return 200 "2.0\n";
      }
      location / {
          proxy_pass http://apps;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_connect_timeout 1s;
          proxy_read_timeout 2s;
          proxy_next_upstream error timeout http_502 http_503 http_504;
          proxy_next_upstream_tries 2;
          proxy_next_upstream_timeout 2s;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  sed -i 's/^          stat_prefix: web$/&\n          use_remote_address: true/' ~/lab/envoy/proxy.yaml
  sed -i 's|^              - match: { path: "/healthz" }$|              - match: { path: "/version" }\n                direct_response: { status: 200, body: { inline_string: "2.0\\n" } }\n&|' ~/lab/envoy/proxy.yaml
  ~/lab/envoy/apply ~/lab/envoy/proxy.yaml
```
