---
id: listeners-routes-and-clusters
title: "Listeners, routes and clusters"
summary: "Follow a request through Envoy: a listener accepts it, a filter chain hands it to the HTTP connection manager, a virtual host is chosen by domain and a route by its match, in the order written, and the route's cluster picks an endpoint. Build routes by exact path, prefix, regular expression and header with rewrites, write the same routes in nginx and see where location matching differs, see why the port in the Host header matters to Envoy, compare what a back end receives, choose a load balancer from round robin, least request, random, ring hash and Maglev with the hash policy on the route, name the cluster types, log requests with format strings, and proxy raw TCP with tcp_proxy."
minutes: 40
objectives:
  - Trace a request from listener to filter chain, connection manager, virtual host, route, cluster and endpoint
  - "Match routes by `path`, `prefix`, `safe_regex` and headers, rewrite with `prefix_rewrite` and `regex_rewrite`, and explain why the order of routes matters where nginx's locations do not"
  - "Match virtual hosts by domain, with or without the port, and explain Envoy's 404 for an unknown host"
  - Compare the headers a back end receives from Envoy and from nginx
  - Choose a load balancing policy and put a hash policy on the route for ring hash or Maglev
  - Name the cluster types and the nginx feature each replaces, write an access log format, and proxy TCP with tcp_proxy
sources:
  - title: "Envoy API: route.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route.proto
  - title: "Envoy API: route_components.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto
  - title: "Envoy API: cluster.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/cluster/v3/cluster.proto
  - title: "Envoy: supported load balancers (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/intro/arch_overview/upstream/load_balancing/load_balancers.rst
  - title: "Envoy: access logs (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/observability/access_log/usage.rst
  - title: "Envoy: format strings (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/advanced/substitution_formatter.rst
  - title: "Envoy: router filter (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_filters/router_filter.rst
  - title: "Envoy API: http_connection_manager.proto (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/extensions/filters/network/http_connection_manager/v3/http_connection_manager.proto
  - title: "Envoy source: extensions and their status (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/source/extensions/extensions_metadata.yaml
  - title: "Envoy source: contrib extensions (v1.40.2)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/contrib/extensions_metadata.yaml
  - title: "nginx: ngx_http_core_module (location)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#location
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
---

## The path of a request

Every request through Envoy takes the same road, and each step is a piece of configuration:

1. A **listener** accepts the connection on its address. Listener filters may peek at it first (`tls_inspector` reads the SNI and ALPN of a TLS hello).
2. A **filter chain** is chosen by its `filter_chain_match`: the server name, ALPN, destination port, the client's address. One chain with no match takes everything. nginx chooses its `server` by `listen` and, for TLS, by SNI.
3. The chain's **network filters** run. For HTTP that is the **HTTP connection manager**, which parses requests (HTTP/1.1, HTTP/2 or HTTP/3) and runs its **HTTP filters** in order. For raw TCP it is `tcp_proxy`, at the end of this lesson.
4. The **router** filter looks the request up in the **route configuration**: a **virtual host** by the request's host, then the first **route** of that virtual host whose match fits.
5. The route's action sends the request to a **cluster**, answers it (`direct_response`) or redirects it (`redirect`).
6. The cluster's **load balancer** picks an **endpoint**, and a connection pool for that endpoint, owned by the worker thread, carries the request.

## Routes in the order written

Three back ends and a bootstrap with five routes:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
@include shared/envoy-apply.sh
cat > ~/lab/envoy/envoy.yaml <<'EOF'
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
          access_log:
          - name: envoy.access_loggers.file
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.access_loggers.file.v3.FileAccessLog
              path: /home/learner/lab/envoy/access.log
              log_format:
                text_format_source:
                  inline_string: "%REQ(:AUTHORITY)% \"%REQ(:METHOD)% %REQ(X-ENVOY-ORIGINAL-PATH?:PATH)%\" %RESPONSE_CODE% %RESPONSE_FLAGS% route=%ROUTE_NAME% upstream=%UPSTREAM_HOST% %DURATION%ms\n"
          route_config:
            name: local
            ignore_port_in_host_matching: true
            virtual_hosts:
            - name: api
              domains: ["api.example.test"]
              routes:
              - name: healthz
                match: { path: "/healthz" }
                direct_response: { status: 200, body: { inline_string: "ok\n" } }
              - name: user
                match: { safe_regex: { regex: "/users/[0-9]+" } }
                route:
                  cluster: apps
                  regex_rewrite:
                    pattern: { regex: "^/users/([0-9]+)$" }
                    substitution: '/profile/\1'
              - name: v1
                match: { prefix: "/v1/" }
                route: { cluster: apps, prefix_rewrite: "/" }
              - name: canary
                match:
                  prefix: "/"
                  headers:
                  - name: x-canary
                    string_match: { exact: "yes" }
                route: { cluster: canary }
              - name: default
                match: { prefix: "/" }
                route:
                  cluster: apps
                  hash_policy:
                  - header: { header_name: x-user }
          http_filters:
          - name: envoy.filters.http.router
            typed_config:
              "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
  clusters:
  - name: apps
    type: STATIC
    connect_timeout: 1s
    lb_policy: ROUND_ROBIN
    load_assignment:
      cluster_name: apps
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
  - name: canary
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: canary
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
EOF
~/lab/envoy/apply
```

The route table:

- **`ignore_port_in_host_matching: true`**: choose the virtual host by the host without its port. By default, the route configuration's reference says, "port in :authority header (if any) is used in host matching", so `api.example.test:8580`, what curl sends for that URL, would not match the domain `api.example.test`, and the request would get a 404. nginx's `server_name` never sees the port. Without this setting you would list `api.example.test:8580` as a second domain.
- **`domains: ["api.example.test"]`**: the virtual host's names. Envoy tries exact names first, then suffix wildcards (`*.example.test`), then prefix wildcards (`api.*`), then `*`, much as nginx tries exact names, then leading and trailing wildcards, then regular expressions. A host that matches no virtual host gets **404**: there is no default server unless a virtual host says `"*"`.
- **`routes`**: tried **in the order written**; the first match wins. Each has a **`name`**, which the access log can print.
- **`path: "/healthz"`**: the whole path, exactly, without the query string. nginx's `location = /healthz`.
- **`safe_regex: { regex: "/users/[0-9]+" }`**: a regular expression in Google's RE2 syntax, which must match the **whole** path, so it needs no `^` and `$`. RE2 has no backtracking, so no pattern can make it slow; "safe" refers to that.
- **`regex_rewrite`**: replace what **`pattern`** matches with **`substitution`**, `\1` being the first group. `/users/42` reaches the back end as `/profile/42`, as nginx's `rewrite ^/users/([0-9]+)$ /profile/$1 break;` would do.
- **`prefix: "/v1/"`** with **`prefix_rewrite: "/"`**: a plain string prefix; the matched prefix is replaced, so `/v1/orders` becomes `/orders`. nginx's `location /v1/ { proxy_pass http://apps/; }`. `/v1` without the slash does not match, and `prefix: "/v1"` would match `/v10` too; `path_separated_prefix: "/v1"` matches `/v1` and `/v1/...` but not `/v10`.
- **`headers`** in a match: every header matcher listed must fit too. `string_match: { exact: "yes" }` compares the value; `present_match: true` would only ask for the header. A header match in front of the plain `prefix: "/"` makes a canary.
- **`hash_policy`** on the default route: what a hashing load balancer should hash, here the `x-user` header. The cluster uses round robin for now, which ignores it; the load balancing section turns it on.

The clusters:

- **`type: STATIC`**: the endpoints are IP addresses written here.
- **`connect_timeout: 1s`**: the limit for opening a connection to an endpoint; the default is 5 s. nginx's `proxy_connect_timeout`, 60 s by default.
- **`lb_policy: ROUND_ROBIN`**: the default, written out.
- **`load_assignment`**: the endpoints, in `lb_endpoints` grouped by locality (zone and priority, for zone-aware balancing and failover). **`cluster_name`** must repeat the cluster's name.

Try them:

```console runnable
$ curl -sS -m 10 http://api.example.test:8580/healthz
ok
$ for u in /users/42 /v1/orders /v1 /about; do curl -sS -m 10 "http://api.example.test:8580$u" | jq -r '"\(.app) \(.path)"'; done
app1 /profile/42
app2 /orders
app1 /v1
app2 /about
$ curl -sS -m 10 -H 'x-canary: yes' http://api.example.test:8580/about | jq -r '"\(.app) \(.path)"'
app3 /about
$ curl -sS -m 10 -i http://www.example.test:8580/
HTTP/1.1 404 Not Found
date: Wed, 18 Nov 2026 10:21:40 GMT
server: envoy
content-length: 0

```
<!-- capture: the paths arrive rewritten as shown and the canary goes to app3; which of app1 and app2 answers each line varies; the unknown host gets 404 with an empty body -->

Now change the order in your head: with the `default` route first, every request, `/healthz` too, would go to `apps`, since `prefix: "/"` matches everything. Envoy never looks for a better match.

## The same routes in nginx

nginx has the same five rules, but picks among them by its own rules ([[servers-and-locations]]): an exact `=` location first, then the longest prefix, then regular expressions in file order, which win over the prefix unless it has `^~`. The order of prefix locations in the file does not matter. Headers are not part of the location search (the predicate locations of 1.31.5 can test a variable, after the regular expressions), so the canary is a `map` that picks the group:

```sh runnable
sudo tee /etc/nginx/conf.d/routes.conf > /dev/null <<'EOF'
upstream apps {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
upstream canary {
    server 127.0.0.1:8083;
}
map $http_x_canary $pool {
    yes      canary;
    default  apps;
}
server {
    listen 80;
    server_name api.example.test;

    location = /healthz {
        default_type text/plain;
        return 200 "ok\n";
    }
    location ~ ^/users/([0-9]+)$ {
        rewrite ^/users/([0-9]+)$ /profile/$1 break;
        proxy_pass http://apps;
    }
    location /v1/ {
        proxy_pass http://apps/;
    }
    location / {
        proxy_pass http://$pool;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Two differences show up in the routes themselves. Where Envoy tries the `/v1/` route before the canary, nginx's `map` decides only inside `location /`, so a canary request for `/v1/orders` goes to the stable pair on both: the same result by different roads. And nginx's regular expression needs `^` and `$`; without them it would match `/old/users/1` too.

What each sends to the back end:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/v1/orders 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 http://api.example.test/v1/orders | jq -c '.headers'
{"Host":"apps","User-Agent":"curl/8.18.0","Accept":"*/*"}
$ curl -sS -m 10 http://api.example.test:8580/v1/orders | jq -c '.headers'
{"host":"api.example.test:8580","user-agent":"curl/8.18.0","accept":"*/*","x-forwarded-proto":"http","x-request-id":"8f0d3c2e-5a8b-4f61-9d0e-2b7c1a4e6f90","x-envoy-original-path":"/v1/orders","x-envoy-expected-rq-timeout-ms":"15000"}
```
<!-- capture: nginx sends Host apps, no Connection header (1.29.7 and later) and the client's two other headers; Envoy passes the client's host with the port and adds x-forwarded-proto, x-request-id, x-envoy-original-path and x-envoy-expected-rq-timeout-ms (check their order and whether x-envoy-original-path is there); the request id varies -->

- **`host`**: Envoy passes the client's `Host` as it came, port included. nginx sends the name in `proxy_pass`, here the group's name `apps`, unless `proxy_set_header Host $host;` ([[reverse-proxy-basics]]).
- **`x-forwarded-proto`**: Envoy always sets it, to the scheme the client used.
- **`x-request-id`**: a UUID Envoy generates for every request (`generate_request_id` defaults to true) and passes on, so logs and traces of all hops can be joined. nginx has `$request_id`, sent only with `proxy_set_header X-Request-ID $request_id;`.
- **`x-envoy-original-path`**: the path before the rewrite.
- **`x-envoy-expected-rq-timeout-ms`**: the time the router will wait for this request, the route's `timeout`, 15 s by default, so a back end can give up in time.
- No **`x-forwarded-for`**: Envoy appends the client's address only when the connection manager has `use_remote_address: true`, the setting for an Envoy that faces clients directly; behind another proxy it trusts the existing header instead. nginx adds it with `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`.

The response side has its own additions: `server: envoy` over the back end's `Server`, and `x-envoy-upstream-service-time`, the milliseconds the back end took. `suppress_envoy_headers: true` on the router filter drops the `x-envoy-` headers it adds.

## Load balancing

A cluster's `lb_policy`, and the nginx method that comes closest ([[upstreams-and-load-balancing]]):

| `lb_policy` | How it picks | nginx |
| --- | --- | --- |
| `ROUND_ROBIN` (default) | in turn, by `load_balancing_weight` | the default weighted round robin |
| `LEAST_REQUEST` | with equal weights, two random hosts and the one with fewer active requests (`choice_count`, 2); with weights, weights scaled by active requests | `least_conn` (all servers, by connections); `random two least_conn` is the same two-choice idea |
| `RANDOM` | at random; the docs say it beats round robin when there are no health checks | `random` |
| `RING_HASH` | a consistent hash ring (at least 1,024 entries by default) | `hash KEY consistent` |
| `MAGLEV` | a fixed lookup table of 65,537 entries; faster to build and look up than a ring, but "not as stable as ring hash when upstream hosts change" | none |
| `CLUSTER_PROVIDED` | the cluster type chooses, as `ORIGINAL_DST` does | none |

Each worker thread balances on its own, as each nginx worker does without a `zone`, so round robin over several workers is only roughly in turn.

A hashing policy needs something to hash, and in Envoy that is the **route's** `hash_policy`, not the cluster's: one cluster can be reached by routes that hash on different things. The kinds are `header`, `cookie` (with a `ttl`, Envoy sets the cookie when it is missing), `connection_properties: { source_ip: true }` (nginx's `ip_hash`), `query_parameter` and `filter_state`. A request with nothing to hash goes to a random host.

The default route already hashes `x-user`. Switch the cluster to a ring:

```console runnable
$ sed -i 's/lb_policy: ROUND_ROBIN/lb_policy: RING_HASH/' ~/lab/envoy/envoy.yaml
$ ~/lab/envoy/apply
configuration '/home/learner/lab/envoy/envoy.yaml' OK
envoy runs /home/learner/lab/envoy/envoy.yaml, listening on 8580 8588
ready: LIVE
$ for u in alice bob carol; do printf '%s: ' $u; for i in 1 2 3 4; do curl -sS -m 10 -H "x-user: $u" -o /dev/null -D - http://api.example.test:8580/ | tr -d '\r' | sed -n 's/^x-app: //p' | tr '\n' ' '; done; echo; done
alice: app2 app2 app2 app2
bob: app1 app1 app1 app1
carol: app2 app2 app2 app2
```
<!-- capture: each user gets one back end four times; which user lands on which varies -->

Each user stays on one back end, and adding or removing a back end moves only about a share of the users, which is what "consistent" means. nginx writes it `hash $http_x_user consistent;` inside the `upstream`.

## Cluster types

How a cluster learns its endpoints:

| `type` | Endpoints come from | nginx |
| --- | --- | --- |
| `STATIC` | IP addresses in the configuration | `server 127.0.0.1:8081;` |
| `STRICT_DNS` | a name resolved again and again (every `dns_refresh_rate`, 5 s by default); every address returned becomes an endpoint | `server name resolve;`, open source since 1.27.3, with a `resolver` |
| `LOGICAL_DNS` | a name resolved again and again, using only the first address, for large web services behind changing addresses | `proxy_pass http://$name;` with a `resolver` |
| `EDS` | an xDS server or a file, the xDS lesson | NGINX Plus's API, or a reload |
| `ORIGINAL_DST` | the original destination of a redirected connection, for transparent proxying | none in open source |

## Access logs

The connection manager's **`access_log`** list writes one line per request. Send four different requests, the last to a host no virtual host takes, and read the log. Envoy writes it in batches, so the loop waits until the last request's line is there:

```console runnable
$ for u in /healthz /users/7 /v1/x; do curl -sS -m 10 -o /dev/null "http://api.example.test:8580$u"; done; curl -sS -m 10 -o /dev/null http://www.example.test:8580/log-me
$ i=0; until grep -q '/log-me' ~/lab/envoy/access.log 2>/dev/null || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done; tail -n 4 ~/lab/envoy/access.log
api.example.test:8580 "GET /healthz" 200 - route=healthz upstream=- 0ms
api.example.test:8580 "GET /users/7" 200 - route=user upstream=127.0.0.1:8082 2ms
api.example.test:8580 "GET /v1/x" 200 - route=v1 upstream=127.0.0.1:8081 1ms
www.example.test:8580 "GET /log-me" 404 NR route=- upstream=- 0ms
```
<!-- capture: the direct response has no upstream, the rewritten requests log their original paths and an endpoint, the unknown host gets 404 with NR; which endpoint (a random one, as these requests carry no x-user) and the durations vary; the loop may take up to ten seconds -->

- **`envoy.access_loggers.file`** with **`path`**: write to that file. Other loggers write to standard output (`envoy.access_loggers.stdout`), over gRPC to a log service, or to an OpenTelemetry collector.
- **`log_format.text_format_source.inline_string`**: the format, with **command operators** in `%...%`:
  - `%REQ(:AUTHORITY)%`: a request header; HTTP/2 names the host `:authority`, and Envoy uses that name for HTTP/1.1 too. `%REQ(X-ENVOY-ORIGINAL-PATH?:PATH)%` takes the first header that is set, the path before a rewrite or else the path, which is the default format's choice.
  - `%RESPONSE_CODE%`: the status sent; 0 when no response was sent.
  - `%RESPONSE_FLAGS%`: why a response is what it is, `-` when nothing went wrong: `NR` no route, `UH` no healthy upstream, `UF` upstream connection failure, `UO` upstream overflow (circuit breaking), `UT` upstream timeout, `URX` retry limit reached, `UAEX` refused by external authorization, and more.
  - `%ROUTE_NAME%`, `%UPSTREAM_HOST%` (the endpoint that answered), `%DURATION%` (milliseconds, start to end). An operator with nothing to say prints `-`: a direct response has no upstream host, and a request that matched no route has no route name.
- `json_format` instead of `text_format_source` writes JSON lines, as nginx's `log_format ... escape=json` does.

nginx's `log_format` and `access_log` ([[logging]]) write each line as it happens unless `access_log` has `buffer=`, and then they flush within `flush=`. Envoy always buffers: its file flusher thread writes every `--file-flush-interval-msec`, 10 s by default, or when the buffer fills. A check that reads an Envoy access log must wait for it.

## Raw TCP: tcp_proxy

Envoy is a TCP proxy underneath; HTTP is a filter on top. Echo servers, and a second bootstrap where the listener's only network filter is `tcp_proxy`:

```console runnable
$ nlab tcp
tcp1..tcp3 on tcp://127.0.0.1:9101-9103
```

```sh runnable
cat > ~/lab/envoy/tcp.yaml <<'EOF'
admin:
  address:
    socket_address: { address: 127.0.0.1, port_value: 8588 }
static_resources:
  listeners:
  - name: echo
    address:
      socket_address: { address: 0.0.0.0, port_value: 8580 }
    filter_chains:
    - filters:
      - name: envoy.filters.network.tcp_proxy
        typed_config:
          "@type": type.googleapis.com/envoy.extensions.filters.network.tcp_proxy.v3.TcpProxy
          stat_prefix: echo
          cluster: echo
  clusters:
  - name: echo
    type: STATIC
    connect_timeout: 1s
    load_assignment:
      cluster_name: echo
      endpoints:
      - lb_endpoints:
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 9101 } } }
        - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 9102 } } }
EOF
~/lab/envoy/apply ~/lab/envoy/tcp.yaml
```

```console runnable
$ for i in 1 2 3 4; do printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 8580; done
tcp1: hello
tcp2: hello
tcp1: hello
tcp2: hello
$ curl -sS -m 10 'http://127.0.0.1:8588/stats?filter=tcp.echo.downstream_cx_total'
tcp.echo.downstream_cx_total: 4
```
<!-- capture: the replies come from tcp1 and tcp2 (the order varies with the worker that took each connection); the counter is 4 -->

- **`envoy.filters.network.tcp_proxy`**: pass the bytes of each connection to an endpoint of **`cluster`** and back, with no idea of requests. **`stat_prefix`** names its statistics `tcp.echo.`.
- **`nc -q 1 -w 5`**: send the line, wait one second after the end of input, give up after five.

It is nginx's `stream { server { listen 8580; proxy_pass echo; } }` with an `upstream echo` in the `stream` context ([[stream-tcp-and-udp]]). Envoy also has network filters that understand some protocols on top of TCP: Redis, MongoDB, Thrift, Dubbo and ZooKeeper in the official build, MySQL, Postgres and Kafka in the separate `contrib` build. They add per-command statistics, and the Redis proxy routes and shards commands; nginx's `stream` modules stay at the TCP and TLS level.

Put the HTTP bootstrap back for the tasks:

```console runnable
$ ~/lab/envoy/apply
configuration '/home/learner/lab/envoy/envoy.yaml' OK
envoy runs /home/learner/lab/envoy/envoy.yaml, listening on 8580 8588
ready: LIVE
```

```mistakes
- **A catch-all route above the specific ones.** Envoy stops at the first match; put `prefix: "/"` last.
- **A domain without the port.** By default `api.example.test` does not match `api.example.test:8580`; add the port as a second domain or set `ignore_port_in_host_matching`.
- **`prefix: "/api"` for a folder.** It matches `/apiary` too; use `/api/` or `path_separated_prefix`.
- **Anchoring `safe_regex` and expecting a partial match.** The expression must match the whole path, anchors or not.
- **`hash_policy` on the cluster.** It belongs on the route; a cluster with `RING_HASH` and no route hash spreads requests at random.
- **Reading an Envoy access log right after a request.** Lines arrive every 10 s by default; poll for them.
```

## Practice

```quiz
id: lr-order
question: "A virtual host has, in this order, `prefix: \"/\"` to cluster web and `path: \"/healthz\"` with a direct response. What answers `/healthz`?"
options:
  - "The direct response: an exact path beats a prefix"
  - text: "Cluster web: routes are tried in order and the first match wins"
    correct: true
  - "Envoy refuses the configuration"
  - "Both, the direct response first"
explain: "Envoy keeps the order you wrote. nginx would pick location = /healthz wherever it stands in the file."
```

```quiz
id: lr-port
question: "A virtual host has `domains: [\"api.example.test\"]` and no other setting about ports. What does `curl http://api.example.test:8580/` get?"
options:
  - "The virtual host's routes, as the port is ignored"
  - text: "404, unless another virtual host matches: the port is part of the host Envoy matches"
    correct: true
  - "A redirect to port 80"
  - "400 Bad Request"
explain: "By default the port in :authority is used in host matching. List api.example.test:8580 too, or set ignore_port_in_host_matching on the route configuration."
```

```quiz
id: lr-prefix
question: "Which match takes `/v1` and `/v1/orders` but not `/v10`?"
options:
  - "`prefix: \"/v1\"`"
  - "`prefix: \"/v1/\"`"
  - text: "`path_separated_prefix: \"/v1\"`"
    correct: true
  - "`path: \"/v1\"`"
explain: "prefix is a plain string prefix, so /v1 takes /v10 and /v1/ misses /v1; path is exact. path_separated_prefix stops at a path segment."
```

```quiz
id: lr-hash
question: "Where does the key for Envoy's `RING_HASH` come from?"
options:
  - "The cluster's `hash_key` field"
  - text: "The route's `hash_policy`: a header, cookie, source address, query parameter or filter state"
    correct: true
  - "Always the client's address"
  - "The request id"
explain: "The cluster says how to hash; the route says what. nginx puts both in the upstream: hash $http_x_user consistent."
```

```quiz
id: lr-xff
question: "With the connection manager's defaults, which header does Envoy add to a request it sends to a back end?"
options:
  - "`X-Forwarded-For` with the client's address"
  - text: "`x-request-id`, a UUID for the request"
    correct: true
  - "`Via: envoy`"
  - "`X-Real-IP`"
explain: "Envoy generates x-request-id and sets x-forwarded-proto by default; it appends to x-forwarded-for only with use_remote_address: true."
```

```task
id: lr-shop
title: A shop with three routes and Envoy's 404
goal: |
  Three back ends run. Write `~/lab/envoy/shop.yaml` and run it with `~/lab/envoy/apply ~/lab/envoy/shop.yaml`, so that Envoy on port **8580** answers the host `shop.example.test` (whatever port the client wrote) like this:

  - `/version` exactly: **200** with the body `v1` and a newline, from Envoy itself;
  - `/api/...`: to a cluster `api` with `app1` and `app2`, with `/api` removed from the path, so `/api/items` arrives as `/items`;
  - every other path of that host: to a cluster `web` with `app3`.

  Any other host gets Envoy's own **404**. Keep the admin interface on 127.0.0.1:8588.
hints:
  - "Start from the lesson's bootstrap: one virtual host with `domains: [\"shop.example.test\"]` and `ignore_port_in_host_matching: true` on the route configuration."
  - "Three routes in this order: `path: \"/version\"` with a `direct_response`, `prefix: \"/api/\"` with `prefix_rewrite: \"/\"`, then `prefix: \"/\"`."
  - "With no virtual host for `*`, an unknown host gets 404 by itself."
setup: |
  nlab backends 3 > /dev/null
  @include shared/envoy-apply.sh
  nlab stop envoy > /dev/null 2>&1 || true
checks:
  - name: /version gets 200 v1 from Envoy
    run: |
      printf '%s %s\n' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test:8580/version 2>&1)" "$(curl -sS -m 10 http://shop.example.test:8580/version 2>&1)"
    expect: 200 v1
    within: 30
  - name: /api/items reaches app1 and app2 as /items
    run: |
      for i in 1 2 3 4 5 6; do r=$(curl -sS -m 10 http://shop.example.test:8580/api/items 2>&1); printf '%s\n' "$r" | jq -r '"\(.app) \(.path)"' 2>/dev/null || printf '%s\n' "$r" | head -n 1; done | sort -u | tr '\n' ' '
    expect: app1 /items app2 /items
    within: 30
  - name: /apiary and / go to app3 untouched
    run: |
      for u in /apiary /; do r=$(curl -sS -m 10 "http://shop.example.test:8580$u" 2>&1); printf '%s\n' "$r" | jq -r '"\(.app) \(.path)"' 2>/dev/null || printf '%s\n' "$r" | head -n 1; done | tr '\n' ' '
    expect: app3 /apiary app3 /
    within: 30
  - name: Another host gets 404
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test:8580/ 2>&1
    expect: "404"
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
                routes:
                - match: { path: "/version" }
                  direct_response: { status: 200, body: { inline_string: "v1\n" } }
                - match: { prefix: "/api/" }
                  route: { cluster: api, prefix_rewrite: "/" }
                - match: { prefix: "/" }
                  route: { cluster: web }
            http_filters:
            - name: envoy.filters.http.router
              typed_config:
                "@type": type.googleapis.com/envoy.extensions.filters.http.router.v3.Router
    clusters:
    - name: api
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: api
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8081 } } }
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8082 } } }
    - name: web
      type: STATIC
      connect_timeout: 1s
      load_assignment:
        cluster_name: web
        endpoints:
        - lb_endpoints:
          - endpoint: { address: { socket_address: { address: 127.0.0.1, port_value: 8083 } } }
  EOF
  ~/lab/envoy/apply ~/lab/envoy/shop.yaml
```

```task
id: lr-sticky
title: Keep each user on one back end
goal: |
  The setup started an Envoy (`~/lab/envoy/envoy.yaml`) that balances every request on 8580 over `app1`, `app2` and `app3` by round robin.

  Change it so that requests with the same `x-user` header always reach the same back end, users as a whole still spread over the three, and requests without the header are still answered. Apply it with `~/lab/envoy/apply`.
hints:
  - "Two changes: the cluster's `lb_policy` becomes `RING_HASH` (or `MAGLEV`), and the route gets a `hash_policy`."
  - "`hash_policy: [{ header: { header_name: x-user } }]` goes under `route:`, next to `cluster: apps`."
setup: |
  nlab backends 3 > /dev/null
  @include shared/envoy-three.sh
checks:
  - name: Each of four users gets one back end six times
    run: |
      for u in alice bob carol dave; do printf '%s:' "$u"; for i in 1 2 3 4 5 6; do curl -sS -m 10 -H "x-user: $u" -o /dev/null -D - http://api.example.test:8580/ 2>&1 | tr -d '\r' | sed -n 's/^x-app: //Ip'; done | sort -u | wc -l | tr -d ' '; printf ' '; done; echo
    expect: "alice:1 bob:1 carol:1 dave:1"
    within: 30
  - name: Twenty users use more than one back end, and a request without x-user is answered
    run: |
      n=$(for i in $(seq 20); do curl -sS -m 10 -H "x-user: user$i" -o /dev/null -D - http://api.example.test:8580/ 2>&1 | tr -d '\r' | sed -n 's/^x-app: //Ip'; done | sort -u | wc -l)
      c=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test:8580/ 2>&1)
      if [ "$n" -ge 2 ] && [ "$c" = 200 ]; then echo ok; else echo "$n back ends for 20 users, $c without x-user"; fi
    expect: ok
    within: 30
solution: |
  sed -i 's/lb_policy: ROUND_ROBIN/lb_policy: RING_HASH/' ~/lab/envoy/envoy.yaml
  sed -i 's/route: { cluster: apps }/route: { cluster: apps, hash_policy: [{ header: { header_name: x-user } }] }/' ~/lab/envoy/envoy.yaml
  ~/lab/envoy/apply
```
