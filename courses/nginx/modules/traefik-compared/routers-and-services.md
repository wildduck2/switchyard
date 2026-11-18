---
id: routers-and-services
title: "Routers, rules and services"
summary: "A Traefik router matches requests with a rule built from Host, Path, PathPrefix, Header, Method, Query, ClientIP and their regular-expression forms, and among the routers that match, the one with the longest rule wins unless a priority says otherwise, which is not how nginx picks a server_name or a location. Route by header, watch a longer prefix rule beat an exact path, fix it with priority, then turn to services: weighted round robin and the other strategies, a sticky cookie, an active health check that takes a sick server out where open-source nginx keeps sending, a dead server that gets 502s without a retry, mirroring, and a 90/10 canary with a weighted service."
minutes: 40
objectives:
  - "Write router rules with Host, HostRegexp, Path, PathPrefix, Header, Method, Query and ClientIP, joined with &&, || and !"
  - "Predict which router wins by rule length, and set priority where the length picks wrong"
  - "Compare rule priority with nginx's server_name order and location matching"
  - "Configure a load balancer's strategy, weights and sticky cookie, and map them to nginx's upstream methods"
  - "Add an active health check, and see the difference from nginx's passive checks for a sick and for a dead server"
  - "Mirror a share of requests and split traffic 90/10 with a weighted service"
sources:
  - title: "Traefik: rules and priority"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/rules-and-priority/
  - title: "Traefik: HTTP router"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/router/
  - title: "Traefik: HTTP services"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "nginx: server names"
    url: https://nginx.org/en/docs/http/server_names.html
  - title: "nginx: ngx_http_core_module (location)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_mirror_module"
    url: https://nginx.org/en/docs/http/ngx_http_mirror_module.html
  - title: "nginx: ngx_http_split_clients_module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
---

## Traefik and three back ends

This block writes the first lesson's install configuration, with one more entry point, `websecure` on 8443, that the fifth lesson uses, empties the routing folder and starts Traefik; then three back ends:

```sh runnable
@include shared/traefik-on-8480.sh
nlab backends 3
```

## Rules

A router's `rule` is a small expression. The matchers, from Traefik's [rules and priority](https://doc.traefik.io/traefik/reference/routing-configuration/http/routing/rules-and-priority/) page:

| Matcher | Matches when | Example |
| --- | --- | --- |
| `Host` | the host is that name; a leading `*.` "matches exactly one subdomain label" | ``Host(`api.example.test`)`` |
| `HostRegexp` | the host matches a Go regular expression | ``HostRegexp(`^.+\.example\.test$`)`` |
| `Path` | the path is exactly that | ``Path(`/status`)`` |
| `PathPrefix` | the path starts with that | ``PathPrefix(`/api/`)`` |
| `PathRegexp` | the path matches a regular expression | ``PathRegexp(`^/item/[0-9]+$`)`` |
| `Header`, `HeaderRegexp` | a header has that value, or matches | ``Header(`X-Beta`, `1`)`` |
| `Method` | the method | ``Method(`POST`)`` |
| `Query`, `QueryRegexp` | a query parameter has that value, or matches | ``Query(`mobile`, `true`)`` |
| `ClientIP` | the client's address is in an address or CIDR range | ``ClientIP(`192.0.2.0/24`)`` |

`&&` and `||` join matchers "with the expected precedence rules", parentheses group them, and `!` negates one. Hosts are compared in lower case, so `API.Example.Test` matches. Values go in backticks, which is why rules in YAML sit inside double quotes; a rule with a backslash, such as a regular expression with `\.`, goes in **single** quotes, because in a double-quoted YAML string `\.` is an escape YAML does not know (the docs: "any escaped character needs to be escaped twice" there).

Traefik 3 changed the language from 2.x: `Headers` became `Header`, `HeadersRegexp` became `HeaderRegexp`, `Query` takes a key and a value, `HostRegexp` takes a plain Go regular expression instead of `{name:pattern}` pieces, and `HostHeader` is gone. A router can still ask for the old syntax with `ruleSyntax: v2`, which "is deprecated and will be removed in the next major version".

nginx splits the same job in two places. `server_name` picks the virtual server by host, with exact names, wildcards and regular expressions; `location` picks the path. Anything else, a header, the method, a query parameter, the client's address, cannot choose a `location` at all: it goes through `map` into a variable, then `proxy_pass http://$pool;` or an `if`. In Traefik every one of those is a matcher in the same rule.

Route by a header: requests to `api.example.test` go to `app1` and `app2`, except those that carry `X-Beta: 1`, which go to `app3`:

```sh runnable
cat > ~/lab/traefik/dynamic/rules.yml <<'EOF'
http:
  routers:
    api:
      entryPoints: [web]
      rule: "Host(`api.example.test`)"
      service: pair
    beta:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && Header(`X-Beta`, `1`)"
      service: app3
  services:
    pair:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
    app3:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8083"
EOF
```

`[web]` is YAML's inline list, the same as a `- web` line. Both routers match a request with the header; the next section says why `beta` wins.

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for h in 'X-Beta: 0' 'X-Beta: 1'; do printf '%-10s' "$h"; for i in 1 2 3 4; do curl -sS -m 10 -H "$h" -o /dev/null -D - http://api.example.test:8480/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo; done
X-Beta: 0 app1 app2 app1 app2
X-Beta: 1 app3 app3 app3 app3
```
<!-- capture: without the header value 1 the pair answers, with it app3 only -->

The same on nginx needs a `map` in the `http` context and a variable in `proxy_pass`:

```nginx
map $http_x_beta $pool {
    1       beta;
    default pair;
}
# upstream pair { ... }  upstream beta { ... }
server {
    listen 80;
    server_name api.example.test;
    location / {
        proxy_pass http://$pool;
    }
}
```

A variable in `proxy_pass` that names an `upstream` group needs no resolver; nginx looks the name up among its groups first ([[variables-and-maps]]).

## Which router wins

Several routers often match one request. Traefik sorts them "in descending order using rules length": "The priority is directly equal to the length of the rule, and so the longest length has the highest priority." `beta`'s rule is longer than `api`'s, so it is tried first, and it matches only with the header.

Length is a stand-in for "more specific", and it can be wrong. Add an exact path and a shorter prefix that also covers it:

```sh runnable
cat > ~/lab/traefik/dynamic/paths.yml <<'EOF'
http:
  routers:
    status-exact:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && Path(`/status`)"
      service: app3
    stat-prefix:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && PathPrefix(`/stat`)"
      service: app1
  services:
    app1:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8081"
EOF
```

`app3` is the service from `rules.yml`: all files of one provider make one configuration, so a router may use a service from another file.

```console runnable
$ i=0; until curl -sS -m 10 http://127.0.0.1:8488/api/http/routers 2>/dev/null | grep -q 'stat-prefix@file' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in /status /stats /statistics; do printf '%-12s' $p; curl -sS -m 10 -o /dev/null -D - "http://api.example.test:8480$p" | tr -d '\r' | sed -n 's/^X-App: //p'; done
/status     app1
/stats      app1
/statistics app1
$ for r in 'Host(`api.example.test`) && Path(`/status`)' 'Host(`api.example.test`) && PathPrefix(`/stat`)'; do printf '%s ' "$r"; printf '%s' "$r" | wc -c; done
Host(`api.example.test`) && Path(`/status`) 43
Host(`api.example.test`) && PathPrefix(`/stat`) 47
```
<!-- capture: all three paths go to app1; the lengths are 43 and 47 -->

`/status` matches both routers, and the prefix rule is 47 characters against 43, so it wins, and the exact path never answers. In nginx, `location = /status` would win whatever else exists: "If an exact match is found, the search terminates." Note too that `PathPrefix(`/stat`)` matched `/statistics`: prefixes in Traefik are plain string prefixes with no segment boundary, as the docs' own example says of `/products` and `/products-for-sale`. nginx's `location /stat` does exactly the same; the cure in both is a trailing slash, ``PathPrefix(`/stat/`)`` and `location /stat/`.

Set the priority by hand:

```console runnable
$ sed -i 's|rule: "Host(`api.example.test`) && Path(`/status`)"|&\n      priority: 100|' ~/lab/traefik/dynamic/paths.yml
$ i=0; until curl -sS -m 10 -o /dev/null -D - http://api.example.test:8480/status 2>/dev/null | grep -q 'X-App: app3' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in /status /stats; do printf '%-12s' $p; curl -sS -m 10 -o /dev/null -D - "http://api.example.test:8480$p" | tr -d '\r' | sed -n 's/^X-App: //p'; done
/status     app3
/stats      app1
```
<!-- capture: /status now goes to app3, /stats still to app1 -->

The `sed` appends a `priority: 100` line after the rule (`&` is the matched text). An explicit **`priority`** replaces the length: 100 beats 47. `priority: 0` means "use the length", negative values are allowed, and the largest a user may set is 9223372036854774807 on 64-bit, because Traefik keeps the range above it for its own routers (the ACME challenge router and the API sit at the very top). Mixing explicit priorities and lengths works but is easy to get wrong: a priority of 30 loses to a 47-character rule. Teams that set priorities usually set them on every overlapping router.

How the two pick, side by side:

| Request part | nginx | Traefik |
| --- | --- | --- |
| Host | `server_name`: exact name, then the longest wildcard starting with `*`, then the longest ending with `*`, then the first matching regular expression in file order | all routers that match compete, `Host` and `HostRegexp` alike |
| Path | `location`: `=` exact match ends the search; otherwise the longest prefix, then regular expressions in file order unless the prefix has `^~` | part of the same rule |
| Tie-breaker | the kind of match, then length or file order | the rule's length, or `priority` |
| Header, method, query, client | not in location matching: `map`, `if`, `allow`/`deny` | matchers in the rule |

Under nginx's order an exact host always beats a regular expression. Under Traefik's, ``HostRegexp(`^.+\.example\.test$`)`` (33 characters) beats ``Host(`api.example.test`)`` (24), the trap the task at the end sets.

## Services and their strategies

A `loadBalancer` service sends each request to one of its `servers`. Its `strategy`:

| Traefik `strategy` | What it does | nginx |
| --- | --- | --- |
| `wrr` (default) | weighted round robin, each server's `weight` its share | round robin, `server ... weight=N` (1 by default) |
| `p2c` | "Selects two servers at random and routes the request to the one with the fewest active connections" | `random two least_conn` |
| `hrw` | "consistent hashing (Rendezvous Hashing) based on the client's IP address" | `hash $remote_addr consistent`, or `ip_hash` |
| `leasttime` | "the lowest average response time (Time To First Byte - TTFB)", with the fewest active connections | `least_time`, NGINX Plus only; open source has `least_conn` |

Other service settings worth knowing: `passHostHeader` (true), `serversTransport` (`default@internal`, the timeouts, TLS and connection reuse towards servers, nginx's `proxy_*_timeout` and `proxy_ssl_*`), and `responseForwarding.flushInterval` (100 ms; "A negative value means to flush immediately after each write to the client", nginx's `proxy_buffering off`).

### A sticky cookie

```sh runnable
cat > ~/lab/traefik/dynamic/sticky.yml <<'EOF'
http:
  routers:
    shop:
      entryPoints: [web]
      rule: "Host(`shop.example.test`)"
      service: shop
  services:
    shop:
      loadBalancer:
        sticky:
          cookie:
            name: lb
            httpOnly: true
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
EOF
```

- **`sticky.cookie.name: lb`**: the cookie that records the server. Without a name Traefik makes one from a hash, such as `_1d52e`.
- **`httpOnly: true`**: scripts in the page cannot read it. `secure`, `sameSite`, `maxAge` (0, a session cookie, by default) and `domain` are the other settings.

```console runnable
$ i=0; until curl -sS -m 10 http://shop.example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 -c ~/lab/jar -o /dev/null -D - http://shop.example.test:8480/ | tr -d '\r' | grep -i -E '^(x-app|set-cookie):'
X-App: app1
Set-Cookie: lb=8f1d2a0c5b7e3f46; Path=/; HttpOnly
$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -b ~/lab/jar -o /dev/null -D - http://shop.example.test:8480/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo
app1 app1 app1 app1 app1 app1
```
<!-- capture: the first answer sets the lb cookie with Path=/ and HttpOnly; every later request with the cookie reaches the same app; the cookie's value and which app vary -->

`-c ~/lab/jar` saves the cookies of the answer, `-b ~/lab/jar` sends them back. The value names the server in a form only Traefik reads. "If the server specified in the cookie becomes unhealthy, the request will be forwarded to a new server", and the cookie is rewritten. nginx has the same as `sticky cookie lb httponly;` in the `upstream` block, open source since 1.29.6 ([[health-failover-and-affinity]]); before that it was NGINX Plus only, and open-source setups used `hash` on a cookie.

### A dead server and a sick one

Now compare failures with nginx. The same pair on nginx:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream pair {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://pair;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

Stop `app1` and print six status codes from each:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ nlab kill app1
app1 stopped
$ for b in http://api.example.test http://api.example.test:8480; do printf '%-29s' $b; for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' "$b/"; done; echo; done
http://api.example.test      200 200 200 200 200 200
http://api.example.test:8480 502 200 502 200 502 200
```
<!-- capture: nginx answers 200 every time; Traefik answers 502 for about every other request; the order may differ -->

nginx's first request to `app1` failed to connect, and `proxy_next_upstream error timeout`, the default, sent it on to `app2`; then `max_fails=1` and `fail_timeout=10s`, the defaults, kept `app1` out for ten seconds at a time. The client never saw the failure. Traefik's load balancer, with no health check and no retry, sent every other request to the dead server and returned **502 Bad Gateway** for each. Traefik does not retry on its own: that is the Retry middleware's job, in the fourth lesson, and `passiveHealthCheck` (a `failureWindow` of 10 s and `maxFailedAttempts` of 1, nginx's defaults in other words) counts failed real requests the way nginx does.

Give the service an active health check instead:

```sh runnable
cat > ~/lab/traefik/dynamic/rules.yml <<'EOF'
http:
  routers:
    api:
      entryPoints: [web]
      rule: "Host(`api.example.test`)"
      service: pair
    beta:
      entryPoints: [web]
      rule: "Host(`api.example.test`) && Header(`X-Beta`, `1`)"
      service: app3
  services:
    pair:
      loadBalancer:
        healthCheck:
          path: /health
          interval: 2s
          timeout: 1s
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
    app3:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8083"
EOF
```

- **`healthCheck.path: /health`**: Traefik sends `GET /health` to each server on its own schedule, whatever the traffic. A 2xx or 3xx answer is healthy (`status` can name one code instead); `followRedirects` is true; `method`, `scheme`, `hostname`, `port` and `headers` change what the check sends; `mode: grpc` uses the gRPC health protocol.
- **`interval: 2s`**: how often, 30 s by default; `unhealthyInterval` can check a down server at another pace.
- **`timeout: 1s`**: how long to wait for the answer, 5 s by default.

```console runnable
$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://api.example.test:8480/; done)" = '200 200 200 200 ' ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.5; done
$ curl -sS -m 10 http://127.0.0.1:8488/api/http/services/pair@file | jq -c .serverStatus
{"http://127.0.0.1:8081":"DOWN","http://127.0.0.1:8082":"UP"}
$ nlab revive app1
app1 on http://127.0.0.1:8081
```
<!-- capture: Traefik answers 200 four times in a row, and the API marks 8081 DOWN and 8082 UP -->

The failed check took `app1` out, and the 502s stopped. Now the case where the two servers differ in the other direction: a server that answers requests but reports itself sick.

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8480/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u)" = app1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.5; done
$ for b in http://api.example.test http://api.example.test:8480; do printf '%-29s' $b; for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -D - "$b/" | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo; done
http://api.example.test      app1 app2 app1 app2 app1 app2
http://api.example.test:8480 app1 app1 app1 app1 app1 app1
$ nlab well app2
app2: /health answers 200
```
<!-- capture: nginx keeps using both; Traefik sends everything to app1 -->

`app1` came back by itself once its check passed again. `app2`'s `/health` said 503, so Traefik took it out, though `/` still worked. Open-source nginx never asks `/health`: its checks are passive, and every real request to `app2` succeeded. Active checks in nginx are NGINX Plus's `health_check`; [[health-failover-and-affinity]] built the open-source substitute. On this one point Traefik, like Apache's mod_proxy_hcheck, does more out of the box than nginx, and on the dead server above nginx did more out of the box than Traefik.

## Mirroring and canaries

Services can also be made of other services. A **mirroring** service sends each request to its main service and a copy of some of them to mirrors, whose answers are thrown away:

```sh runnable
cat > ~/lab/traefik/dynamic/mirror.yml <<'EOF'
http:
  routers:
    mirrored:
      entryPoints: [web]
      rule: "Host(`static.example.test`)"
      service: mirrored
  services:
    mirrored:
      mirroring:
        service: pair
        mirrors:
          - name: app3
            percent: 50
EOF
```

- **`service: pair`**: the main service, whose answer the client gets.
- **`mirrors`**: each with a `name` and a `percent`, 0 by default, "which means no traffic will be sent to the mirror". `mirrorBody` (true) and `maxBodySize` (-1, no limit) decide whether request bodies are copied.

Count what `app3` received, through its `/count`, which counts every request but `/count` and `/health`:

```console runnable
$ i=0; until curl -sS -m 10 http://static.example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ before=$(curl -sS -m 10 http://127.0.0.1:8083/count | jq .count)
$ for i in $(seq 20); do curl -sS -m 10 -o /dev/null -D - http://static.example.test:8480/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort | uniq -c
     10 app1
     10 app2
$ i=0; until [ $(( $(curl -sS -m 10 http://127.0.0.1:8083/count | jq .count) - before )) -ge 8 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
$ echo "app3 received $(( $(curl -sS -m 10 http://127.0.0.1:8083/count | jq .count) - before )) copies"
app3 received 10 copies
```
<!-- capture: the client's answers come from app1 and app2 only; app3 received about half of the 20 (the mirror is sent in the background, so the count may arrive a moment later) -->

The clients never saw `app3`, yet it served about half the traffic, the way a new version is tried against real requests. nginx's [mirror module](https://nginx.org/en/docs/http/ngx_http_mirror_module.html) (1.13.4) does the same with `mirror /mirror;` and an `internal` location that proxies to the test back end; it copies every request, and a share needs a `split_clients` variable and a condition in front of it.

A **weighted** service splits requests between services by weight, the shape of a canary release:

```sh runnable
cat > ~/lab/traefik/dynamic/canary.yml <<'EOF'
http:
  routers:
    www:
      entryPoints: [web]
      rule: "Host(`www.example.test`)"
      service: site
  services:
    site:
      weighted:
        services:
          - name: pair
            weight: 9
          - name: app3
            weight: 1
EOF
```

```console runnable
$ i=0; until curl -sS -m 10 http://www.example.test:8480/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for i in $(seq 100); do curl -sS -m 10 -o /dev/null -D - http://www.example.test:8480/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort | uniq -c
     45 app1
     45 app2
     10 app3
```
<!-- capture: app3 answers about 10 of 100 and app1 and app2 share the rest; the exact counts may differ by a few -->

The weights apply between the two services, and `pair` then shares its 90 % over its own servers. Traefik's weighted round robin follows a fixed order, so the split is close to exact; checks still take it as a range. A weighted service can carry its own `sticky.cookie`, to keep each visitor on one side of the canary, and `healthCheck: {}`, to pass the health of its children upward (file provider only). The third composite, **failover**, sends to `fallback` when the main `service` is down or, with `errors.status`, answers with a listed status.

On nginx the canary is `split_clients` choosing between two `upstream` groups (the last lesson of this module builds it): it hashes a string with MurmurHash2 into percentages, so hashing `$request_id` splits requests at random, and hashing a client's cookie or address keeps each client on one side. Weights inside one `upstream` (`server app3 weight=2;` beside two of weight 9) would also give 10 %, but only when every server sits in the same group.

```mistakes
- **Trusting rule length to mean "more specific".** A longer prefix or regex rule beats an exact path or host; set `priority` on overlapping routers.
- **A priority smaller than the competing rule's length.** `priority: 30` loses to a 47-character rule; pick numbers above every rule length, or set them all.
- **`PathPrefix(`/api`)` for an API.** It also matches `/apiary`; use `/api/` as nginx's `location /api/` would.
- **A regular expression in a double-quoted YAML string.** `\.` is not a YAML escape; use single quotes.
- **Expecting Traefik to retry a dead server.** Without a health check, `passiveHealthCheck` or the Retry middleware, every request sent to it gets 502.
- **Expecting open-source nginx to notice a failing `/health`.** It only counts failed real requests.
```

## Practice

```quiz
id: rs-length
question: "Two routers match `GET /status` on api.example.test: ``Host(`api.example.test`) && Path(`/status`)`` and ``Host(`api.example.test`) && PathPrefix(`/stat`)``. Neither sets a priority. Which one answers?"
options:
  - "The Path one, because an exact match always wins, as with location ="
  - text: "The PathPrefix one, because its rule is longer"
    correct: true
  - "Whichever file Traefik read first"
  - "Neither: Traefik answers 409 for a conflict"
explain: "Priority defaults to the rule's length, 47 against 43. nginx stops at an exact location; Traefik needs priority on the Path router."
```

```quiz
id: rs-regex-host
question: "Router A has ``HostRegexp(`^.+\\.example\\.test$`)`` and router B ``Host(`api.example.test`)``, with no priorities. Where does a request for api.example.test go, and where would nginx send it with the same two names in server_name?"
options:
  - text: "Traefik to A, the longer rule; nginx to B, because an exact name beats a regular expression"
    correct: true
  - "Both to B"
  - "Both to A"
  - "Traefik to B; nginx to A"
explain: "nginx searches exact names first, then wildcards, then regular expressions in file order. Traefik compares lengths, 33 against 24."
```

```quiz
id: rs-dead
question: "A Traefik load balancer has two servers, no health check, no passiveHealthCheck and no Retry middleware. One server's process dies. What do clients see?"
options:
  - "Nothing: Traefik retries on the other server, like proxy_next_upstream"
  - text: "502 Bad Gateway for the requests sent to the dead server, about half of them"
    correct: true
  - "503 for every request"
  - "Traefik stops routing the host"
explain: "nginx retries a failed connection on the next server by default. Traefik needs a health check to take the server out, or Retry to try again."
```

```quiz
id: rs-sick
question: "A server still answers `/` with 200 but its `/health` returns 503. Traefik has `healthCheck.path: /health`; nginx has an open-source `upstream`. What happens?"
options:
  - text: "Traefik stops sending to it after a failed check; nginx keeps sending, since real requests succeed"
    correct: true
  - "Both keep sending"
  - "Both stop sending"
  - "nginx stops sending; Traefik needs passiveHealthCheck"
explain: "Active checks are NGINX Plus's health_check; open-source nginx's max_fails counts failed real requests."
```

```quiz
id: rs-weighted
question: "Which Traefik service sends about 10 % of requests to a new version and the rest to the current one?"
options:
  - "A mirroring service with percent: 10"
  - text: "A weighted service with the current service at weight 9 and the new one at weight 1"
    correct: true
  - "A failover service"
  - "A loadBalancer with strategy hrw"
explain: "A mirror's answers are thrown away: the client always gets the main service's answer. hrw hashes the client's address."
```

```task
id: rs-priority
title: An exact host under a regular expression
goal: |
  The setup started Traefik (as in the lesson) and three back ends, and wrote `~/lab/traefik/dynamic/sites.yml`: a router `site` with the rule ``HostRegexp(`^.+\.example\.test$`)`` to `app1`, and a router `api` with ``Host(`api.example.test`)`` to `app2`. Requests for `api.example.test` reach `app1`, because the longer rule wins.

  Make `api.example.test` reach `app2` while every other `.example.test` host still reaches `app1`. Keep both rules exactly as they are.
hints:
  - "Rule lengths: 33 for the HostRegexp rule, 24 for the Host rule. `priority` replaces the length."
  - "Add `priority: 100` under the `api` router, and leave `site` alone (or give it a lower one)."
  - "Rewrite the file with `cat > ~/lab/traefik/dynamic/sites.yml <<'EOF'`, then poll until api.example.test answers from app2."
setup: |
  nlab backends 3 > /dev/null
  @include shared/traefik-on-8480.sh
  cat > /home/learner/lab/traefik/dynamic/sites.yml <<'EOF'
  http:
    routers:
      site:
        entryPoints: [web]
        rule: 'HostRegexp(`^.+\.example\.test$`)'
        service: one
      api:
        entryPoints: [web]
        rule: "Host(`api.example.test`)"
        service: two
    services:
      one:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
      two:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8082"
  EOF
checks:
  - name: api.example.test reaches app2 only
    run: |
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8480/ 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u | tr '\n' ' '
    expect: app2
    within: 30
  - name: Other hosts still reach app1
    run: |
      for h in www shop static; do curl -sS -m 10 -o /dev/null -D - "http://$h.example.test:8480/" 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '
    expect: app1 app1 app1
    within: 30
  - name: Both rules are unchanged
    run: |
      curl -sS -m 10 http://127.0.0.1:8488/api/http/routers 2>&1 | jq -r '.[] | select(.provider == "file") | .rule' 2>&1 | LC_ALL=C sort | tr '\n' ' '
    expect: 'Host(`api.example.test`) HostRegexp(`^.+\.example\.test$`)'
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/sites.yml <<'EOF'
  http:
    routers:
      site:
        entryPoints: [web]
        rule: 'HostRegexp(`^.+\.example\.test$`)'
        service: one
      api:
        entryPoints: [web]
        rule: "Host(`api.example.test`)"
        priority: 100
        service: two
    services:
      one:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
      two:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8082"
  EOF
```

```task
id: rs-canary
title: A health-checked canary
goal: |
  The setup started Traefik and three back ends, `app1` to `app3`, with `app2` **sick**: its `/health` answers 503, though `/` works.

  Route `shop.example.test` on the `web` entry point to a weighted service that sends about **a quarter** of requests to a service holding `app3` alone, and the rest to a service holding `app1` and `app2` with an active health check of `/health` every 2 seconds, so that the sick `app2` gets nothing.
hints:
  - "Three services: `stable` (a `loadBalancer` with `healthCheck: {path: /health, interval: 2s}` and the two servers), `canary` (app3), and a `weighted` one with `stable` at weight 3 and `canary` at weight 1."
  - "The router's `service` is the weighted one."
  - "`curl -sS -m 10 http://127.0.0.1:8488/api/http/services | jq -c '.[] | {name, serverStatus}'` shows 8082 DOWN once the check runs."
setup: |
  nlab backends 3 > /dev/null
  nlab sick app2 > /dev/null
  @include shared/traefik-on-8480.sh
checks:
  - name: The health check marks app2 down
    run: |
      curl -sS -m 10 http://127.0.0.1:8488/api/http/services 2>&1 | jq -r '[.[] | .serverStatus // {} | to_entries[] | select(.key | test(":8082")) | .value] | unique | join(" ")' 2>&1
    expect: DOWN
    within: 30
  - name: app1 and app3 answer, app2 never does
    run: |
      for i in 1 2 3 4 5 6 7 8 9 10 11 12; do curl -sS -m 10 -o /dev/null -D - http://shop.example.test:8480/ 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u | tr '\n' ' '
    expect: app1 app3
    within: 30
  - name: app3 answers about a quarter of 40 requests
    run: |
      n=0; i=0; while [ $i -lt 40 ]; do a=$(curl -sS -m 10 -o /dev/null -D - http://shop.example.test:8480/ 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'); [ "$a" = app3 ] && n=$((n+1)); i=$((i+1)); done
      if [ $n -ge 4 ] && [ $n -le 18 ]; then echo ok; else echo "app3 answered $n of 40"; fi
    expect: ok
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/canary.yml <<'EOF'
  http:
    routers:
      shop:
        entryPoints: [web]
        rule: "Host(`shop.example.test`)"
        service: site
    services:
      site:
        weighted:
          services:
            - name: stable
              weight: 3
            - name: canary
              weight: 1
      stable:
        loadBalancer:
          healthCheck:
            path: /health
            interval: 2s
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
      canary:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8083"
  EOF
```
