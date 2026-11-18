---
id: status-api-and-health
title: "Status API, metrics and upstream health"
summary: "Open-source nginx tells you seven numbers about itself and nothing about its back ends; NGINX Plus sells a JSON API for the rest. Open-source Angie has one built in. Serve it, walk its tree from the server's version to each upstream peer, kill a back end and watch the peer go unavailable and come back, then make a back end sick and see that neither open-source server notices, what Angie PRO's upstream_probe and NGINX Plus's health_check would do, and how far a probe through the proxy gets you. Last, export the same tree to Prometheus without an exporter."
minutes: 40
objectives:
  - "Serve Angie's status API with `api` in a location kept to 127.0.0.1, and collect per-server numbers with `status_zone`"
  - "Read `/status/angie`, `/status/connections`, a server zone and an upstream peer, field by field"
  - "Watch a peer become `unavailable` after a failed request and return to `up`, with `fails`, `unavailable`, `downstart` and `downtime`"
  - "Show that a sick back end stays `up` without active checks, and say what Angie PRO's `upstream_probe` and NGINX Plus's `health_check` add"
  - "Export the API tree to Prometheus with `prometheus_all.conf` and the `prometheus` directive, and read the peer state metric"
  - "Compare with nginx's `stub_status`, its exporter and NGINX Plus's `api`"
sources:
  - title: "Angie: http_api"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_api/
  - title: "Angie: http_prometheus"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_prometheus/
  - title: "Angie: http_upstream"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_upstream/
  - title: "Angie: http_upstream_probe (PRO)"
    url: https://en.angie.software/angie/docs/configuration/modules/http/http_upstream_probe/
  - title: "nginx: ngx_http_upstream_module (max_fails, fail_timeout)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: proxy_next_upstream"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream
  - title: "nginx: ngx_http_api_module (commercial)"
    url: https://nginx.org/en/docs/http/ngx_http_api_module.html
  - title: "nginx: ngx_http_upstream_hc_module (commercial)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html
  - title: "nginx: ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
---

## What each server tells you

[[observability]] met the limits of open-source nginx: `stub_status` gives seven numbers for the whole server, and nothing at all about back ends. Which upstream server is failing, how often each one is picked, how long they take to answer: open source leaves that to the access log, and NGINX Plus sells it as the JSON [`api`](https://nginx.org/en/docs/http/ngx_http_api_module.html) ("This module is available as part of our commercial subscription").

Angie puts a similar API in its open-source build. This lesson serves it, reads it, and uses it to watch what passive health checks do to a back end, and what they miss.

## The lab, with an API

Two back ends, the lab's main configuration from the last lesson, a proxy for `shop.example.test` and a second server that serves the API:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab/angie/http.d
cat > ~/lab/angie/angie.conf <<'EOF'
worker_processes 2;
error_log /var/log/angie/error.log notice;

events {
    worker_connections 1024;
}

http {
    include /etc/angie/mime.types;
    default_type application/octet-stream;
    access_log /var/log/angie/access.log;
    sendfile on;
    keepalive_timeout 65;

    include /home/learner/lab/angie/http.d/*.conf;
}
EOF
cat > ~/lab/angie/http.d/shop.conf <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081 max_fails=1 fail_timeout=5s;
    server 127.0.0.1:8082 max_fails=1 fail_timeout=5s;
}

server {
    listen 8680;
    server_name shop.example.test;
    status_zone shop;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
    }
}
EOF
cat > ~/lab/angie/http.d/status.conf <<'EOF'
server {
    listen 8680 default_server;

    location /status/ {
        api /status/;
        allow 127.0.0.1;
        deny all;
    }

    location / {
        return 404;
    }
}
EOF
angie -t -c ~/lab/angie/angie.conf && nlab start angie ~/lab/angie/angie.conf
```

What is new:

- **`zone shop_app 64k;`**: the upstream's state in shared memory, as in nginx ([[upstreams-and-load-balancing]]). The API lists only upstreams with a zone: the docs describe the path as `/status/http/upstreams/<upstream>`, "where <upstream> is the name of any upstream specified with the zone directive".
- **`max_fails=1 fail_timeout=5s`**: nginx's passive checks, unchanged ([[health-failover-and-affinity]]). One failed attempt makes the server unavailable for 5 seconds; the default is 1 failure and 10 seconds.
- **`status_zone shop;`**: collect numbers for this server under the name `shop`. "To collect the server metrics, set the status_zone directive in the server context"; it also works in a `location`, for numbers per location.
- **`listen 8680 default_server;`**: a second server on the same port. Requests to `shop.example.test:8680` still reach the shop server by name; a request to `127.0.0.1:8680` matches no name and lands here.
- **`api /status/;`**: serve the API in this location. Its argument is the part of the API tree to show, and it maps like `alias`: a request for `/status/angie` gets the tree's `/status/angie`. `api /status/http/upstreams/;` would show the upstreams and nothing else.
- **`allow 127.0.0.1; deny all;`**: the API tells anyone how your servers are doing, so keep it to this machine. `api` is a content handler, so the access phase runs first and the rule holds.

## Reading the tree

The API answers `GET` (and `HEAD`) with JSON, indented by default ("By default, the API formats JSON responses with indentation and line breaks"; `?pretty=off` gives one line). The top of the tree:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8680/status/ | jq -c keys
["angie","connections","http","resolvers","slabs"]

$ curl -sS -m 10 http://127.0.0.1:8680/status/angie
{
    "version": "1.12.4",
    "build_time": "2026-10-16T16:05:43.805Z",
    "address": "127.0.0.1",
    "generation": 1,
    "load_time": "2026-11-18T10:00:00.120Z"
}
```
<!-- capture: the top-level keys; the angie object with version, build time, the address, generation 1 and the load time (times vary) -->

- **`version`** and **`build_time`**: the binary.
- **`address`**: the address of the server block that answered the API request.
- **`generation`**: how many times the configuration has been loaded since Angie started; each reload adds one. That makes it the thing to poll after `angie -s reload`.
- **`load_time`**: when the running configuration was loaded. Dates are ISO 8601 unless you ask `?date=epoch`.
- With **`api_config_files on;`** the object also lists every configuration file and its contents. It is off by default "because configuration files may contain particularly sensitive, confidential information".

Connections, and the server zone after a few requests:

```console runnable
$ for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null http://shop.example.test:8680/; done
$ curl -sS -m 10 http://127.0.0.1:8680/status/connections
{
    "accepted": 7,
    "dropped": 0,
    "active": 1,
    "idle": 0
}

$ curl -sS -m 10 http://127.0.0.1:8680/status/http/server_zones/shop
{
    "requests": {
        "total": 4,
        "processing": 0,
        "discarded": 0
    },
    "responses": {
        "200": 4
    },
    "data": {
        "received": 352,
        "sent": 1964
    }
}
```
<!-- capture: connection counters (the numbers vary); the shop zone with 4 requests, 4 answers of 200, bytes received and sent (sizes vary) -->

- **`connections`**: `accepted` and `dropped` count since start, `active` is open now (this request), `idle` are keep-alive connections waiting. They are `stub_status`'s numbers as JSON.
- **`server_zones/shop`**: only the shop server's traffic. `requests.total` counts requests, `processing` those in progress, `discarded` those that ended without a response. `responses` counts answers by status code, `data` bytes in and out.

And the upstream, where open-source nginx shows nothing:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq '.peers["127.0.0.1:8082"]'
{
  "server": "127.0.0.1:8082",
  "service": "",
  "backup": false,
  "weight": 1,
  "state": "up",
  "selected": {
    "current": 0,
    "total": 2,
    "last": "2026-11-18T10:00:05Z"
  },
  "max_conns": 0,
  "responses": {
    "200": 2
  },
  "data": {
    "sent": 284,
    "received": 1250
  },
  "health": {
    "fails": 0,
    "unavailable": 0,
    "downtime": 0,
    "header_time": 2,
    "response_time": 2
  }
}
```
<!-- capture: the peer object for 127.0.0.1:8082 with every field; the counts, times and sizes vary, and fields Angie leaves out at their defaults may be missing -->

- **`peers`** is keyed by address. **`server`** is the address as written in the configuration, a name for `resolve` servers; **`service`** the DNS SRV service name, if any; **`backup`** and **`weight`** as configured; **`max_conns`** the limit, 0 for none.
- **`state`**: `up`, or one of `down` (marked `down`), `draining` (the next lesson), `busy` (at `max_conns`), `recovering` (coming back under `slow_start`, the next lesson) and `unavailable`, which the docs define as "reached the max_fails limit, only trial client requests are sent at intervals defined by fail_timeout". Angie PRO adds `checking` and `unhealthy` for its probes.
- **`selected`**: `current` requests in progress to this peer, `total` times it was chosen, `last` when.
- **`responses`** by status code and **`data`** bytes, as for a server zone, but per back end.
- **`health`**: `fails`, the failed attempts counted; `unavailable`, how many times the peer went unavailable; `downtime`, the time it spent so in milliseconds; `downstart`, present while it is unavailable, when that began; and `header_time` and `response_time`, the average time to the response's header and to its end, in milliseconds.

## A peer goes down and comes back

Stop app2 and send traffic:

```console runnable
$ nlab kill app2
app2 stopped

$ for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://shop.example.test:8680/; done
200 app1
200 app1
200 app1
200 app1

$ curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq '.peers["127.0.0.1:8082"] | {state, health}'
{
  "state": "unavailable",
  "health": {
    "fails": 1,
    "unavailable": 1,
    "downtime": 0,
    "downstart": "2026-11-18T10:01:02.344Z",
    "header_time": 2,
    "response_time": 2
  }
}
```
<!-- capture: every request answered by app1 with 200; the peer unavailable after one fail, with a downstart time (times vary) -->

Round robin chose app2 for one of the four requests. The connection was refused, a refused connection is always a failure (`error` in [`proxy_next_upstream`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream)), so the request went on to app1 and the peer reached `max_fails=1`. The client saw nothing; the API saw everything. nginx does the same thing at that moment, and records it only as a warning in its error log, `upstream server temporarily disabled`.

Start app2 again. A peer that is unavailable gets a trial request once `fail_timeout` has passed, and a success brings it back. The loop sends a request every half second and stops when the API says `up`:

```console runnable
$ nlab revive app2
app2 on http://127.0.0.1:8082

$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8082"].state')" = up ] || [ $i -ge 40 ]; do curl -sS -m 10 -o /dev/null http://shop.example.test:8680/; i=$((i+1)); sleep 0.5; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -c '.peers["127.0.0.1:8082"] | {state, fails: .health.fails, unavailable: .health.unavailable, downtime: .health.downtime}'
{"state":"up","fails":1,"unavailable":1,"downtime":5512}
```
<!-- capture: back to up after about fail_timeout; fails and unavailable keep their totals; downtime in milliseconds, about five seconds (it varies) -->

`downtime` now holds the outage, a little over the 5 seconds of `fail_timeout`. Those two fields are what you would alert on.

## The sick back end that nobody notices

Passive checks only learn from requests that fail. A back end can be broken and still answer `/`: here, `nlab sick` makes app2's `/health` answer 503 while everything else answers 200.

```console runnable
$ nlab sick app2
app2: /health answers 503

$ for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' http://shop.example.test:8680/; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8082"].state'
200 app1
200 app2
200 app1
200 app2
up
```
<!-- capture: traffic still reaches app2, and the API says up -->

Open-source Angie, like open-source nginx, keeps sending app2 its share. Nothing asked it about its health.

**Active checks** do ask. Both commercial editions have them, with nearly the same parameters:

```nginx
# Angie PRO
location / {
    proxy_pass http://shop_app;
    upstream_probe shop_health uri=/health interval=2s fails=2 passes=1;
}

# NGINX Plus
location / {
    proxy_pass http://shop_app;
    health_check uri=/health interval=2s fails=2 passes=1;
}
```

- **[`upstream_probe`](https://en.angie.software/angie/docs/configuration/modules/http/http_upstream_probe/)** is marked PRO in Angie's documentation. It takes a name (`shop_health`, which the API shows), the `uri` to ask, an `interval` (5 seconds by default), how many failed probes in a row make a peer unhealthy (`fails`, default 1) and how many passing ones make it healthy again (`passes`, default 1), and more: `port=`, `method=`, `test=` for a condition on the answer, `mode=` to probe always, only when idle, or only after a failure. It goes in the `location` that proxies to the group, and the group needs a `zone`. A failing peer shows `unhealthy` in the API.
- **[`health_check`](https://nginx.org/en/docs/http/ngx_http_upstream_hc_module.html)** is NGINX Plus's, "available as part of our commercial subscription", with the same `uri`, `interval`, `fails` and `passes` ([[health-failover-and-affinity]] read it in full).

The lab's Angie is the open-source package, so neither runs here. What open source can do is let the health URL travel through the proxy, and count its 503 as a failure. A location for it:

```sh runnable
cat >> ~/lab/angie/http.d/shop.conf <<'EOF'

server {
    listen 8680;
    server_name probe.example.test;

    location = /health {
        proxy_pass http://shop_app;
        proxy_next_upstream error timeout http_503;
    }
}
EOF
```

- **A server of its own**, `probe.example.test`, so that clients of the shop never see it. The name needs no DNS entry: the requests below send it in `Host` with curl's `-H`.
- **`proxy_next_upstream error timeout http_503;`**: treat a 503 as a failed attempt and try the next server. A 503 counts against `max_fails` only when it is listed here; `error` and `timeout` always count.

Reload and poll on `generation`, then play the part of a prober: four requests to `/health`, and the API:

```console runnable
$ g=$(curl -sS -m 10 http://127.0.0.1:8680/status/angie | jq .generation); angie -t -q -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf; i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/angie | jq .generation)" -gt "$g" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8680/status/angie | jq .generation
2

$ for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' -H 'Host: probe.example.test' http://127.0.0.1:8680/health; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -c '.peers | to_entries[] | {peer: .key, state: .value.state}'
200 app1
200 app1
200 app1
200 app1
{"peer":"127.0.0.1:8081","state":"up"}
{"peer":"127.0.0.1:8082","state":"unavailable"}
```
<!-- capture: generation goes from 1 to 2; every probe answered 200 by app1, and app2's peer is unavailable -->

- **`g=$(...)`** keeps the generation before the reload; **`-q`** keeps `angie -t` quiet unless something is wrong; the loop waits until the generation is higher.
- **The probes** that round robin gave to app2 got a 503, which counted as a failure and went on to app1, so the prober saw 200 every time and app2 is now `unavailable`, also for the shop's own traffic, which uses the same upstream group.

Make app2 well and keep probing, and it comes back on a trial:

```console runnable
$ nlab well app2
app2: /health answers 200

$ i=0; until [ "$(curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8082"].state')" = up ] || [ $i -ge 40 ]; do curl -sS -m 10 -o /dev/null -H 'Host: probe.example.test' http://127.0.0.1:8680/health; i=$((i+1)); sleep 0.5; done; curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/ | jq -r '.peers["127.0.0.1:8082"].state'
up
```
<!-- capture: up again after the fail_timeout and one successful trial -->

That is a sick back end taken out and brought back, with open-source parts. It is not an active check: it needs something outside, a cron job or a monitoring system, to send the probes; the back end stays out only `fail_timeout` at a time, so the probes must come more often than that; and while it is sick, a real client's request may still be the one that finds out. The same trick works on open-source nginx, with nothing to show the state but the error log. Real active checks are what NGINX Plus and Angie PRO are paid for, and what HAProxy, Caddy, Traefik and Envoy give away ([[health-failover-and-affinity]]).

## Prometheus without an exporter

nginx's way to Prometheus is an exporter that scrapes `stub_status` ([[observability]]): the same seven numbers, nothing per back end. Angie's [`prometheus`](https://en.angie.software/angie/docs/configuration/modules/http/http_prometheus/) directive turns the API tree into Prometheus metrics itself, through templates. The package ships one with every metric, `prometheus_all.conf`, whose template is named `all`:

```sh runnable
echo 'include /etc/angie/prometheus_all.conf;' > ~/lab/angie/http.d/prometheus.conf
sed -i 's|^    location / {$|    location = /metrics {\n        prometheus all;\n        allow 127.0.0.1;\n        deny all;\n    }\n\n    location / {|' ~/lab/angie/http.d/status.conf
cat ~/lab/angie/http.d/status.conf
angie -t -q -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
```

- **`include /etc/angie/prometheus_all.conf;`**, in a file of `http.d`, so at `http` level: the template file, with an absolute path for the reason the last lesson gave.
- **The `sed` command** puts a new location before `location / {` in `status.conf`; `cat` shows the result.
- **`location = /metrics { prometheus all; }`**: serve the metrics of template `all` here, kept to 127.0.0.1 like the API. The docs' own example uses `/p8s`; `/metrics` is what Prometheus asks for by default.

```console runnable
$ i=0; until curl -sS -m 10 http://127.0.0.1:8680/metrics 2>/dev/null | grep -q '^angie_' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8680/metrics | grep -E '^angie_(connections_accepted|http_server_zones_requests_total|http_upstreams_peers_(state|selected_total))'
angie_connections_accepted 42
angie_http_server_zones_requests_total{zone="shop"} 16
angie_http_upstreams_peers_state{upstream="shop_app",peer="127.0.0.1:8081"} 1
angie_http_upstreams_peers_state{upstream="shop_app",peer="127.0.0.1:8082"} 1
angie_http_upstreams_peers_selected_total{upstream="shop_app",peer="127.0.0.1:8081"} 18
angie_http_upstreams_peers_selected_total{upstream="shop_app",peer="127.0.0.1:8082"} 6
```
<!-- capture: the four metric families, the zone and peer labels, state 1 for both peers; the counts vary -->

Each line is a metric name, labels in braces and a value. Where they come from shows in the template; the entry for the peer state is:

```nginx
'angie_http_upstreams_peers_state{upstream="$1",peer="$2"}' $p8st_all_ups_state
    path=~^/http/upstreams/([^/]+)/peers/([^/]+)/state$
    type=gauge
```

- **`path=~REGEX`** is matched against every node of the API tree under `/status`; each match makes one line, and `$1` and `$2` are the regular expression's captures, the upstream and the peer.
- **The value** comes from a variable. For numbers it is `$p8s_value`, the node itself; the state is a word, so a `map` turns it into a number: `up` 1, `down` 2, `unavailable` 3, `recovering` 4, `draining` 7, `busy` 8 (PRO's `unhealthy` and `checking` are 5 and 6).
- **`type=gauge`** or `counter` is the Prometheus type. `prometheus_template NAME { ... }` in `http` defines a template of your own, with the metrics you want.

So an alert such as "any peer whose state is not 1" needs no exporter, no log parsing and no NGINX Plus.

## Side by side

| | open-source nginx | NGINX Plus | open-source Angie | Angie PRO |
| --- | --- | --- | --- | --- |
| Status | `stub_status`: seven numbers, plain text | `api`: JSON per server zone, location zone, cache, upstream peer | `api`: JSON per server zone, location zone, cache, limit, upstream peer | the same |
| Prometheus | an exporter reading `stub_status` | an exporter reading the API | built in: `prometheus` and templates | built in |
| Peer states | none visible; a warning in the error log | in the API | in the API and the metrics | in the API, with `unhealthy` |
| Passive checks | `max_fails`, `fail_timeout` | the same | the same | the same |
| Active checks | none | `health_check` | none | `upstream_probe` |
| Changing upstreams at run time | reload | through the API | reload | through the API |

```mistakes
- **Expecting an upstream in the API without `zone`.** Only groups in shared memory appear.
- **Expecting a server zone without `status_zone`.** Servers are counted only when they name a zone.
- **Leaving the API open.** It shows every back end and its health; keep it to 127.0.0.1 or an internal network, with `allow` and `deny`.
- **Turning on `api_config_files` casually.** It publishes every configuration file, secrets included.
- **Taking `up` for healthy.** Without active checks, `up` only means no request has failed lately.
- **Copying `upstream_probe` from Angie's docs into open-source Angie.** It is marked PRO, as `health_check` is NGINX Plus only.
- **A relative path to `prometheus_all.conf`.** With `-c`, it resolves against the configuration file's folder.
```

## Practice

```quiz
id: sa-generation
question: "Which field of Angie's API changes with every successful reload, and so is the one to poll after `angie -s reload`?"
options:
  - "`/status/angie/version`"
  - text: "`/status/angie/generation`"
    correct: true
  - "`/status/connections/accepted`"
  - "`/status/angie/build_time`"
explain: "generation counts configuration loads since start; load_time changes with it."
```

```quiz
id: sa-unavailable
question: "A peer shows `\"state\": \"unavailable\"` in Angie's API. What has happened?"
options:
  - "An active probe failed"
  - text: "It reached max_fails failed attempts within fail_timeout, and gets only trial requests until one succeeds"
    correct: true
  - "Someone marked it down in the configuration"
  - "It is at max_conns"
explain: "That is passive checking. `down` is configured, `busy` is max_conns, and `unhealthy` comes from Angie PRO's probes."
```

```quiz
id: sa-sick
question: "app2's /health answers 503 but / answers 200. Which of these takes app2 out by itself, with no outside help?"
options:
  - "Open-source nginx with max_fails=1"
  - "Open-source Angie with max_fails=1"
  - text: "Angie PRO with upstream_probe uri=/health, or NGINX Plus with health_check uri=/health"
    correct: true
  - "Any of them, once the API is turned on"
explain: "Passive checks only learn from requests that fail; active checks ask /health themselves."
```

```quiz
id: sa-http503
question: "Why does the lesson's probe location set `proxy_next_upstream error timeout http_503;`?"
options:
  - "To answer 503 to the prober"
  - text: "Because a 503 from the back end counts as a failed attempt only when http_503 is listed"
    correct: true
  - "Because Angie ignores 503 otherwise"
  - "To turn the location into an active health check"
explain: "error and timeout always count; http_500, http_502, http_503, http_504 and http_429 only when listed."
```

```quiz
id: sa-prometheus
question: "What does Angie's `prometheus all;` need to produce metrics?"
options:
  - "prometheus-nginx-exporter running beside it"
  - "Angie PRO"
  - text: "The template `all`, from the included prometheus_all.conf, whose metrics are read from the API tree"
    correct: true
  - "A stub_status location"
explain: "Each template entry matches API paths and turns their values into metrics."
```

```task
id: sa-api-health
title: An API that shows a sick back end
goal: |
  Angie runs from `~/lab/angie/angie.conf` with `~/lab/angie/http.d/shop.conf`: the upstream `shop_app` (app1 and app2, `max_fails=1 fail_timeout=5s`, in a zone), the server `shop.example.test` on 8680, and the server `probe.example.test` on 8680 that passes `/health` to the group and counts 503 as a failure. `app2` is sick.

  Add a file `~/lab/angie/http.d/status.conf` with a default server on 8680 that serves the status API at `/status/`, answering 127.0.0.1 only and 403 to any other address. Put the shop server in the status zone `shop`. Reload Angie. The checks send probes to `probe.example.test` themselves and expect the API to show `app2` unavailable.
hints:
  - "`listen 8680 default_server;` and `location /status/ { api /status/; allow 127.0.0.1; deny all; }`"
  - "`status_zone shop;` in the shop server, then `angie -t -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf`."
setup: |
  nlab backends 2 > /dev/null
  nlab sick app2 > /dev/null
  @include shared/angie-main.sh
  rm -f /home/learner/lab/angie/http.d/*.conf
  cat > /home/learner/lab/angie/http.d/shop.conf <<'EOF'
  upstream shop_app {
      zone shop_app 64k;
      server 127.0.0.1:8081 max_fails=1 fail_timeout=5s;
      server 127.0.0.1:8082 max_fails=1 fail_timeout=5s;
  }

  server {
      listen 8680;
      server_name shop.example.test;

      location / {
          proxy_pass http://shop_app;
          proxy_set_header Host $host;
      }
  }

  server {
      listen 8680;
      server_name probe.example.test;

      location = /health {
          proxy_pass http://shop_app;
          proxy_next_upstream error timeout http_503;
      }
  }
  EOF
  nlab start angie /home/learner/lab/angie/angie.conf > /dev/null
checks:
  - name: Angie's configuration is valid
    run: |
      c=/home/learner/lab/angie/angie.conf
      angie -t -q -c $c > /dev/null 2>&1 && echo valid || angie -t -c $c 2>&1 | tail -n 3
    expect: valid
  - name: The API answers on 127.0.0.1:8680/status/
    run: curl -sS -m 10 http://127.0.0.1:8680/status/angie 2>&1 | jq -r 'has("generation")' 2>&1
    expect: "true"
    within: 30
  - name: The API refuses another address with 403
    run: curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8680/status/angie 2>&1
    expect: "403"
    within: 30
  - name: The shop server is counted in the zone shop
    run: |
      curl -sS -m 10 -o /dev/null http://shop.example.test:8680/ 2>&1
      curl -sS -m 10 http://127.0.0.1:8680/status/http/server_zones/ 2>&1 | jq -r 'has("shop")' 2>&1
    expect: "true"
    within: 30
  - name: After probes, the API shows app1 up and app2 unavailable
    run: |
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -H 'Host: probe.example.test' http://127.0.0.1:8680/health 2>&1; done
      curl -sS -m 10 http://127.0.0.1:8680/status/http/upstreams/shop_app/peers 2>&1 | jq -r 'to_entries[] | "\(.key) \(.value.state)"' 2>&1 | sort
    expect: |
      127.0.0.1:8081 up
      127.0.0.1:8082 unavailable
    within: 30
solution: |
  cat > ~/lab/angie/http.d/status.conf <<'EOF'
  server {
      listen 8680 default_server;

      location /status/ {
          api /status/;
          allow 127.0.0.1;
          deny all;
      }

      location / {
          return 404;
      }
  }
  EOF
  sed -i '0,/server_name shop.example.test;/s//server_name shop.example.test;\n    status_zone shop;/' ~/lab/angie/http.d/shop.conf
  angie -t -c ~/lab/angie/angie.conf && angie -s reload -c ~/lab/angie/angie.conf
```
