---
id: reverse-proxy-in-caddy
title: "Caddy as a reverse proxy"
summary: "Put three back ends behind Caddy and behind nginx and break one. Caddy's reverse_proxy starts with random choice, no retries and no health checks, so a dead back end costs every third request a 502 where nginx's defaults retry; lb_try_duration, fail_duration and max_fails turn the same behaviour on. Then the part where Caddy gives more: active health checks, which drop a back end whose /health says 503 while nginx keeps sending to it unless it is NGINX Plus. Read the upstreams through the admin API, map Caddy's load balancing policies to nginx's, compare the headers each sends a back end, know HTTP/2 and h2c upstreams, and name what Caddy needs plugins for: a proxy cache, TCP and UDP proxying, and rate limiting."
minutes: 40
objectives:
  - "Predict reverse_proxy's defaults (random choice, no retries, no health checks) and see them cost 502s where nginx retries"
  - "Turn on retries with lb_try_duration or lb_retries, and passive health checks with fail_duration and max_fails"
  - "Drop a back end with active health checks (health_uri, health_interval), and know that nginx has them only in NGINX Plus"
  - "Read /reverse_proxy/upstreams, and map Caddy's lb_policy values to nginx's balancing methods"
  - "Compare the Host, X-Forwarded-* and Via headers Caddy and nginx send a back end, and what trusted_proxies changes"
  - "Proxy to HTTP/2 and h2c back ends, and name what Caddy lacks without plugins: a proxy cache, a stream module and rate limiting"
sources:
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Caddy: API (/reverse_proxy/upstreams)"
    url: https://caddyserver.com/docs/api
  - title: "Caddy: Global options (servers, trusted_proxies)"
    url: https://caddyserver.com/docs/caddyfile/options
  - title: "Caddy source: reverseproxy.go (retries, X-Forwarded-*, Via)"
    url: https://github.com/caddyserver/caddy/blob/v2.11.9/modules/caddyhttp/reverseproxy/reverseproxy.go
  - title: "Caddy: Build from source (xcaddy, plugins)"
    url: https://caddyserver.com/docs/build
---

## Three back ends on both servers

Three copies of labapp, Caddy in front of them with nothing but the addresses, and nginx in front of them with nothing but an upstream group:

```sh runnable
nlab backends 3
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    reverse_proxy 127.0.0.1:8081-8083
}
EOF
nlab start caddy ~/lab/Caddyfile
sudo tee /etc/nginx/conf.d/three.conf > /dev/null <<'EOF'
upstream three {
    zone three 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}
server {
    listen 80;
    server_name api.example.test;
    location / {
        proxy_pass http://three;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`127.0.0.1:8081-8083`** is a port range, "a shortcut, which expands to multiple upstreams with the same host": three upstreams.
- The nginx side is the plain group of [[upstreams-and-load-balancing]], on port 80 for `api.example.test`. **`zone three 64k`** puts the group's state in shared memory, so all of nginx's workers share one round robin and one count of failures, as Caddy's single process does; without it, each worker keeps its own.

```console runnable
$ i=0; until curl -sS -m 10 -D - -o /dev/null http://api.example.test/ 2>/dev/null | grep -qi '^x-app' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
$ for i in $(seq 1 30); do curl -sS -m 10 http://127.0.0.1:8380/ | jq -r .app; done | sort | uniq -c
      8 app1
     12 app2
     10 app3
$ for i in $(seq 1 30); do curl -sS -m 10 http://api.example.test/ | jq -r .app; done | sort | uniq -c
     10 app1
     10 app2
     10 app3
```
<!-- capture: Caddy's counts vary from run to run; nginx's are 10 each -->

The first line waits, with a bound, until nginx's new server answers with labapp's `X-App` header. Then the two defaults show: Caddy's policy is **`random`**, nginx's is round robin. Over many requests both spread evenly; over thirty, random is uneven.

## A dead back end

Stop app3 and send thirty requests to each:

```console runnable
$ nlab kill app3
app3 stopped
$ for i in $(seq 1 30); do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8380/; done | sort | uniq -c
     21 200
      9 502
$ for i in $(seq 1 30); do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/; done | sort | uniq -c
     30 200
```
<!-- capture: Caddy's 502 count varies, about a third; nginx's is 30 times 200 -->

Every request Caddy's random choice sends to app3 fails to connect and goes back to the client as **`502 Bad Gateway`**. Out of the box, Caddy has no retries ("By default, retries are disabled") and no health checks of either kind, so it learns nothing and keeps choosing app3.

nginx answered every request because its defaults do both jobs ([[health-failover-and-affinity]]): `proxy_next_upstream error timeout` passes a request that could not connect to the next server, and each `server` has `max_fails=1 fail_timeout=10s`, so after one failure app3 is left out for ten seconds.

Caddy has the same two mechanisms; they are off until you set them:

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    reverse_proxy 127.0.0.1:8081-8083 {
        lb_policy round_robin
        lb_try_duration 5s
        fail_duration 30s
    }
}
EOF
caddy reload --config ~/lab/Caddyfile 2>/dev/null
```

- **`lb_policy round_robin`** "iterates each upstream in turn", as nginx does.
- **`lb_try_duration 5s`**: when an upstream is down, keep choosing another "for each request" for up to five seconds, waiting `lb_try_interval` (250 ms) between tries. **`lb_retries N`** counts tries instead of time. nginx's `proxy_next_upstream_timeout` and `proxy_next_upstream_tries` are the same two limits, both unlimited by default.
- **`fail_duration 30s`** turns on **passive health checks**: Caddy remembers each failed request for 30 seconds, and an upstream with **`max_fails`** (default 1) remembered failures is left out. nginx's `fail_timeout` and `max_fails`, with the difference that nginx's are on by default.

```console runnable
$ i=0; until curl -sS -m 10 localhost:2019/config/ | grep -q round_robin || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
$ for i in $(seq 1 30); do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8380/; done | sort | uniq -c
     30 200
$ curl -sS -m 10 localhost:2019/reverse_proxy/upstreams | jq -c 'sort_by(.address)[]'
{"address":"127.0.0.1:8081","num_requests":0,"fails":0}
{"address":"127.0.0.1:8082","num_requests":0,"fails":0}
{"address":"127.0.0.1:8083","num_requests":0,"fails":1}
```
<!-- capture: 30 times 200, and app3's fails (1, or more if the first failure expired during the run) -->

- The first line waits until the running configuration has the new policy.
- Every request is a 200 now: the one that met app3 was retried on another upstream, and after that app3 was left out.
- **`/reverse_proxy/upstreams`** is the admin API's view: **`address`** is the upstream's dial address, **`num_requests`** "the amount of active requests currently being handled", and **`fails`** "the current number of failed requests remembered, as configured by passive health checks". The list comes in no fixed order, hence `sort_by`.

Which requests are retried is the same idea in both servers. Caddy: "If the connection to the upstream failed, a retry is always allowed", but after a request reached the back end "only `GET` requests are retried", unless `lb_retry_match` says otherwise. nginx: a request that could not connect goes to the next server whatever its method, but `POST`, `LOCK` and `PATCH` "are not passed to the next server if a request has been sent to an upstream server" (1.9.13), unless `proxy_next_upstream ... non_idempotent`. Neither repeats an order without being told to.

## Active health checks

A passive check learns from requests that already failed. An **active** check asks each back end on its own schedule, so a back end that says it is unwell is taken out before a client pays for it. In nginx, `health_check` is **NGINX Plus only**; open source nginx has no active checks. In Caddy they are part of `reverse_proxy`:

```sh runnable
nlab revive app3
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    reverse_proxy 127.0.0.1:8081-8083 {
        lb_policy round_robin
        lb_try_duration 5s
        fail_duration 30s
        health_uri /health
        health_interval 2s
    }
}
EOF
caddy reload --config ~/lab/Caddyfile 2>/dev/null
```

- **`health_uri /health`** turns active checks on ("`health_uri` or `health_port` are required"): a `GET /health` to each upstream.
- **`health_interval 2s`**: every two seconds. The default is 30 s.
- The rest keep their defaults: a check fails on a status other than 2xx (`health_status`) or no answer within `health_timeout` (5 s), one failure takes the upstream out (`health_fails` 1) and one success brings it back (`health_passes` 1). `health_body` can also demand text in the answer.

Now make app2's health page answer 503, while its other pages still work:

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until [ "$(for j in 1 2 3 4 5 6; do curl -sS -m 10 http://127.0.0.1:8380/ | jq -r .app; done | grep -c app2)" = 0 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done
$ for j in $(seq 1 12); do curl -sS -m 10 http://127.0.0.1:8380/ | jq -r .app; done | sort | uniq -c
      6 app1
      6 app3
$ for j in $(seq 1 12); do curl -sS -m 10 http://api.example.test/ | jq -r .app; done | sort | uniq -c
      4 app1
      4 app2
      4 app3
$ jq -rR 'fromjson? | select((.logger // "") | contains("health_checker")) | "\(.msg) \(.host)"' /var/lib/nlab/log/caddy.log | sort | uniq -c
      1 host is down 127.0.0.1:8082
      3 status code out of tolerances 127.0.0.1:8082
```
<!-- capture: Caddy 6 and 6 without app2; nginx 4, 4, 4; the health checker's messages, and their counts, which grow with time -->

- The loop waits, with a bound, until six requests in a row miss app2: the next check after the reload finds the 503.
- **Caddy** sends nothing to app2 any more. **nginx** keeps giving app2 a third of the traffic: app2 answers `/` with 200, so nothing nginx sees has failed, and `/health` means nothing to it.
- Caddy's log, read with `jq -rR` as in [the first lesson](caddy-the-model), has the health checker's lines: each failed check, and the moment the host was marked down.

```console runnable
$ nlab well app2
app2: /health answers 200
$ i=0; until [ "$(for j in 1 2 3 4 5 6; do curl -sS -m 10 http://127.0.0.1:8380/ | jq -r .app; done | grep -c app2)" -gt 0 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done; for j in $(seq 1 12); do curl -sS -m 10 http://127.0.0.1:8380/ | jq -r .app; done | sort | uniq -c
      4 app1
      4 app2
      4 app3
```

One good check later, app2 is back. To do the same with open source nginx, something outside it must watch `/health` and change the configuration, or the application must fail real requests. [[health-failover-and-affinity]] built both ways.

## Choosing a policy

| Caddy `lb_policy` | Chooses | nginx |
| --- | --- | --- |
| `random` (default) | at random | `random` (1.15.1) |
| `random_choose 2` | two at random, then the less busy | `random two least_conn` |
| `round_robin` | each in turn | the default |
| `weighted_round_robin 3 1` | in turn, by weight | `weight=3` on `server` |
| `least_conn` | "fewest number of current requests" | `least_conn` |
| `first` | the first available, in the written order | `backup` servers, roughly |
| `ip_hash`, `client_ip_hash` | by the peer's or the client's address | `ip_hash` (first three octets of IPv4), `hash $remote_addr` |
| `uri_hash`, `query KEY`, `header NAME` | by the URI, a query value, a header | `hash $request_uri`, `hash $arg_KEY`, `hash $http_NAME`, with `consistent` |
| `cookie` | sets a cookie on the first response; later requests follow it | `sticky cookie` (open source since 1.29.6) |

The hashing policies in Caddy are rendezvous hashing, so adding or removing an upstream moves only that upstream's share, as nginx's `hash ... consistent` does. One difference counts in production: Caddy's policies all skip upstreams its health checks marked down, and its active checks run without NGINX Plus.

## What the back end receives

Send one request through each, with a forged `X-Forwarded-For`, and look at labapp's echo of the request headers:

```console runnable
$ curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.66' http://127.0.0.1:8380/ | jq -c '.headers | with_entries(select(.key | test("^(Host|Via|X-Forwarded|Accept-Encoding)")))'
{"Host":"127.0.0.1:8380","Via":"1.1 Caddy","X-Forwarded-For":"127.0.0.1","X-Forwarded-Host":"127.0.0.1:8380","X-Forwarded-Proto":"http","Accept-Encoding":"gzip"}
$ curl -sS -m 10 -H 'X-Forwarded-For: 192.0.2.66' http://api.example.test/ | jq -c '.headers | with_entries(select(.key | test("^(Host|Via|X-Forwarded|Accept-Encoding)")))'
{"Host":"three","X-Forwarded-For":"192.0.2.66"}
```
<!-- capture: the headers each back end saw, and their order; whether Caddy's transport adds Accept-Encoding: gzip -->

**Caddy** passes the client's `Host` through unchanged, adds **`Via: 1.1 Caddy`** (the client's HTTP version, then `Caddy`), and sets the three **`X-Forwarded-*`** headers. The forged `192.0.2.66` is gone: "By default, no proxies are trusted, so existing values will be ignored", and `X-Forwarded-For` is the address of whoever connected. The `Accept-Encoding: gzip` comes from Go's HTTP client, which asks for compression when the client did not and undoes it on the way back.

**nginx** sends the `upstream` group's name as `Host` and passes the client's headers on as they came, the forged one included, and adds no forwarding headers at all until you set them ([[reverse-proxy-basics]]). With `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;` it would append the address: `192.0.2.66, 127.0.0.1`, a list whose first entry anyone can write.

To make each behave like the other:

- In Caddy, **`trusted_proxies 192.0.2.0/24`** (or `private_ranges`), in `reverse_proxy` or in the global `servers` option, keeps and appends to the incoming values when the request came from one of those addresses, as nginx's `real_ip` module decides whom to believe. **`header_up Host {upstream_hostport}`** sends the upstream's address as `Host`, like nginx's default; for HTTPS upstreams Caddy does it on its own since 2.11.0. `header_up` and `header_down` set, add or delete headers on the way to and from the back end.
- In nginx, `proxy_set_header Host $host;` and the `X-Forwarded-*` lines bring it close to Caddy's defaults.

On the way back, as [the Caddyfile lesson](the-caddyfile) saw, Caddy drops its own `Server` header, keeps the back end's, and adds `Via`; nginx puts its own `Server` in place of the back end's.

## HTTP/2 and h2c upstreams

labapp speaks HTTP/1.1 only, so this part is reading. Caddy's HTTP transport chooses the protocol from the upstream address and `versions`:

- **`https://`** upstreams (or `transport http { tls }`) default to **`versions 1.1 2`**: HTTP/2 when the back end offers `h2` by ALPN, HTTP/1.1 otherwise.
- **`h2c://127.0.0.1:50051`** is cleartext HTTP/2, which gRPC servers speak: "the default is `h2c 2`". A plain `http://` upstream gets HTTP/1.1.
- `transport http { versions 2 }` refuses to fall back.

nginx speaks HTTP/1.1 to back ends by default since 1.29.7, uses `grpc_pass` for gRPC, and since 1.29.4 `proxy_http_version 2` gives `proxy_pass` HTTP/2, by prior knowledge in cleartext or by ALPN over TLS, with no way back to HTTP/1.1 ([[grpc-and-http2-backends]]).

## What Caddy needs plugins for

Three things nginx has in its open source core are not in Caddy's standard build:

| Job | nginx | Caddy |
| --- | --- | --- |
| A proxy cache | `proxy_cache` and its family ([[proxy-caching]]) | none; the `cache-handler` plugin |
| TCP and UDP proxying | the `stream` module ([[stream-tcp-and-udp]]) | none; the `caddy-l4` plugin (the `layer4` app) |
| Rate limiting | `limit_req` and `limit_conn` ([[rate-and-connection-limits]]) | none; the `caddy-ratelimit` plugin (`rate_limit`) |

```console runnable
$ caddy list-modules | grep -cE '^(http\.handlers\.cache|http\.handlers\.rate_limit|layer4)'
0
```

None of the three is in this build. Each is a Go module that `xcaddy build --with github.com/...` compiles into a new binary ([the first lesson](caddy-the-model), [[modules-and-building-from-source]]), so adding one means building and shipping your own Caddy, and trusting a project that is maintained apart from Caddy itself. If a site needs a cache, TCP proxying or strict limits, that weighs in nginx's favour.

```mistakes
- **Trusting Caddy's defaults with several upstreams.** No retries and no health checks: a dead upstream costs its share of requests 502s. Add `lb_try_duration` (or `lb_retries`) and `fail_duration`.
- **Setting `health_interval` without `health_uri` or `health_port`.** Active checks start only with one of those.
- **Reading `X-Forwarded-For` from Caddy behind another proxy.** Without `trusted_proxies`, Caddy replaces it with the proxy's address.
- **Expecting nginx to drop a back end whose `/health` fails.** Only NGINX Plus's `health_check` looks; open source nginx sees only failed requests.
- **Looking for a cache directive.** Caddy has none without a plugin; neither TCP proxying nor rate limiting.
```

## Practice

```quiz
id: rp-defaults
question: "Caddy has `reverse_proxy a b c` and nothing else, and c is down. What happens to requests?"
options:
  - "All succeed; Caddy retries on a, then b"
  - text: "Those that random choice sends to c get 502; there are no retries and no health checks by default"
    correct: true
  - "c is skipped after its first failure for 10 s"
  - "All of them get 502 until c is back"
explain: "lb_try_duration or lb_retries turn on retries, fail_duration turns on passive checks. nginx's defaults would retry and leave c out for 10 s."
```

```quiz
id: rp-passive
question: "Which Caddy setting turns on passive health checks?"
options:
  - "health_uri"
  - "lb_try_duration"
  - text: "fail_duration, a duration greater than zero"
    correct: true
  - "max_fails alone"
explain: "max_fails sets the threshold (default 1), but nothing is remembered while fail_duration is 0."
```

```quiz
id: rp-active-nginx
question: "A back end's /health answers 503 but its other pages answer 200. Which server stops sending it traffic?"
options:
  - "Open source nginx, with max_fails"
  - text: "Caddy with health_uri /health; open source nginx keeps sending, since only NGINX Plus has active checks"
    correct: true
  - "Both, by default"
  - "Neither can"
explain: "Passive checks see only failed requests, and this back end fails none."
```

```quiz
id: rp-xff
question: "A client sends `X-Forwarded-For: 192.0.2.66` straight to Caddy, which trusts no proxies. What does the back end receive?"
options:
  - "192.0.2.66"
  - "192.0.2.66, 127.0.0.1"
  - text: "Only the address of the client that connected; the forged value is ignored"
    correct: true
  - "No X-Forwarded-For header"
explain: "trusted_proxies would make Caddy keep and append to it, for requests from those addresses."
```

```quiz
id: rp-post
question: "A POST reached a Caddy upstream, which then closed the connection without an answer. Does Caddy retry it on another upstream, with lb_try_duration set?"
options:
  - "Yes, every failure is retried"
  - text: "No; after the request reached the back end, only GET is retried unless lb_retry_match allows more"
    correct: true
  - "Yes, if fail_duration is set"
  - "Only if the body was smaller than 1 MB"
explain: "A failure to connect is always retried. nginx has the same rule for POST, LOCK and PATCH."
```

```quiz
id: rp-plugins
question: "Which of these needs a plugin compiled into Caddy?"
options:
  - "Active health checks"
  - "Cookie affinity"
  - text: "A proxy cache, TCP proxying, or rate limiting"
    correct: true
  - "HTTP/2 to back ends"
explain: "cache-handler, caddy-l4 and caddy-ratelimit, built in with xcaddy."
```

```task
id: rp-failover
title: Health checks and retries in Caddy
goal: |
  app1, app2 and app3 run, but the setup broke two of them: app2's `/health` answers 503 (its other pages still work) and app3 is stopped.

  Write `/home/learner/lab/Caddyfile` and start Caddy with it, so that a site on `:8380`:

  - proxies to all three, `127.0.0.1:8081`, `8082` and `8083`, in turn (round robin);
  - retries another upstream when one refuses the connection;
  - checks `/health` on each upstream itself and sends nothing to one that does not answer 200.

  Every request should then get a 200, and only app1 should answer.
hints:
  - "`reverse_proxy 127.0.0.1:8081-8083 { ... }` takes the options in a block."
  - "`lb_policy round_robin` and `lb_try_duration 5s`."
  - "`health_uri /health` with `health_interval 2s`; the default interval is 30 s."
setup: |
  nlab backends 3 > /dev/null
  nlab sick app2 > /dev/null
  nlab kill app3 > /dev/null
checks:
  - name: All three upstreams are configured
    run: |
      curl -sS -m 10 localhost:2019/reverse_proxy/upstreams 2>&1 | jq -r '[.[].address] | sort | unique | join(" ")' 2>&1
    expect: 127.0.0.1:8081 127.0.0.1:8082 127.0.0.1:8083
    within: 30
  - name: Round robin, with retries
    run: |
      curl -sS -m 10 localhost:2019/config/ 2>&1 | jq -r '[.. | objects | select(.handler? == "reverse_proxy") | .load_balancing // {}] | if length == 0 then "no reverse_proxy" else .[0] | "\(.selection_policy.policy // "random") \(if (.try_duration or .retries) then "with retries" else "without retries" end)" end' 2>&1
    expect: round_robin with retries
    within: 30
  - name: Every request gets a 200
    run: |
      for i in $(seq 1 20); do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8380/ 2>&1; done | sort | uniq -c | awk '{print $2 "x" $1}' | paste -sd ' ' -
    expect: 200x20
    within: 60
  - name: Only app1 answers, so the sick app2 is out
    run: |
      for i in $(seq 1 12); do curl -sS -m 10 http://127.0.0.1:8380/ 2>&1 | jq -r '.app' 2>&1; done | sort -u | paste -sd ' ' -
    expect: app1
    within: 60
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  :8380 {
      reverse_proxy 127.0.0.1:8081-8083 {
          lb_policy round_robin
          lb_try_duration 5s
          health_uri /health
          health_interval 2s
      }
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
```
