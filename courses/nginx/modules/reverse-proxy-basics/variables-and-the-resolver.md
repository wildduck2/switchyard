---
id: variables-and-the-resolver
title: "Variables in proxy_pass and the resolver"
summary: "A variable in proxy_pass makes nginx work the address out per request. That buys two things, a back end chosen by a map and a name looked up while nginx runs, and costs two: the URI rule changes, so a trailing slash sends every request to `/` and a URI part drops the query string, and a name now needs a `resolver`, because nginx's own resolver asks a DNS server and never reads /etc/hosts. Choose upstream groups by name with no DNS at all, see a 502 for a name with no resolver, fix it with nlab dns, and watch nginx follow a DNS change."
minutes: 35
objectives:
  - "Say what changes when `proxy_pass` contains a variable, and when nothing does"
  - "Predict the URI sent: `$request_uri`, a URI part (as is, no query), `$is_args$args`, and the trailing slash that sends `/`"
  - "Pick an upstream group per request with a `map` and a variable, with no DNS"
  - "Explain the 502 and `no resolver defined to resolve` for a name looked up at run time"
  - "Configure `resolver` with `valid=` and `ipv6=off`, and `resolver_timeout`, and watch nginx follow a DNS change"
  - "Choose between a plain name, a variable with a resolver, and the 1.27.3 `resolve` parameter"
sources:
  - title: "nginx: proxy_pass (variables)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx: resolver"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver
  - title: "nginx: resolver_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver_timeout
  - title: "nginx: $proxy_host and the other proxy variables"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#variables
  - title: "nginx: upstream, the resolve parameter and resolver (1.27.3)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#resolve
  - title: "nginx: CHANGES (1.27.3: resolve and resolver in upstream)"
    url: https://nginx.org/en/CHANGES
---

## What a variable changes

The docs give variables one sentence: "Parameter value can contain variables. In this case, if an address is specified as a domain name, the name is searched among the described server groups, and, if not found, is determined using a resolver." Three things follow, one per section of this lesson: the URI rule changes, a name can pick an `upstream` block, and any other name is looked up in DNS while nginx runs.

An address that is an IP is never looked up, so variables with `127.0.0.1` need nothing more. Start the back end and a server with five variants:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name example.test;
    set $app 127.0.0.1:8081;

    location /whole/ {
        proxy_pass http://127.0.0.1:8081$request_uri;
    }
    location ~ ^/u/(\d+)$ {
        proxy_pass http://127.0.0.1:8081/users/$1;
    }
    location ~ ^/k/(\d+)$ {
        proxy_pass http://127.0.0.1:8081/users/$1$is_args$args;
    }
    location /slash/ {
        proxy_pass http://$app/;
    }
    location /bare/ {
        proxy_pass http://$app;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/bare/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /whole/a /u/42 /k/42 /slash/users /bare/users; do curl -sS -m 10 -o /dev/null "http://example.test$p?id=7"; printf '%-13s %s\n' "$p" "$(tail -n 1 /var/lib/nlab/log/app1.log | cut -d'"' -f2)"; done
/whole/a      GET /whole/a?id=7 HTTP/1.1
/u/42         GET /users/42 HTTP/1.1
/k/42         GET /users/42?id=7 HTTP/1.1
/slash/users  GET / HTTP/1.1
/bare/users   GET /bare/users?id=7 HTTP/1.1
```
<!-- capture: the five request lines; the query is missing for /u/ and everything is / for /slash/ -->

`set $app 127.0.0.1:8081;` at server level gives every location the variable ([[variables-and-maps]]). The rule for variables, from the docs: "if URI is specified in the directive, it is passed to the server as is, replacing the original request URI."

- **`/whole/`**: `$request_uri` is the client's whole original URI, query included, so the back end got exactly what was asked. This is the usual form when only the host needs a variable.
- **`/u/42`**: the regex location put its capture in the address, which the last lesson's rule refused as a plain URI part but allows with a variable. The URI part `/users/42` replaced everything, **the query string too**: `?id=7` is gone.
- **`/k/42`**: `$is_args` is `?` when there is a query and empty when not, and `$args` is the query, so `$is_args$args` puts it back. Add it whenever a variable URI part must keep the query.
- **`/slash/users`**: the URI part is `/`, and "as is" means every request becomes **`GET /`**, path and query gone. Without variables the same slash only stripped a prefix; here it throws the path away. This is the trailing slash that catches people who move a host into a variable.
- **`/bare/users`**: no URI part, so the client's URI went as it was sent, exactly as without variables.

So a variable host with no URI part behaves as before, and a variable host with a URI part needs the URI built in full. A regex location that captured the rest of the path writes `proxy_pass http://$app/v2/$1$is_args$args;`.

## Choosing an upstream group per request

"The name is searched among the described server groups": a variable whose value is the name of an `upstream` block picks that block, no DNS involved. Two copies of the back end and two groups of one server each:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
upstream stable {
    server 127.0.0.1:8081;
}
upstream canary {
    server 127.0.0.1:8082;
}

map $http_x_canary $pool {
    default  stable;
    1        canary;
}

server {
    listen 80;
    server_name example.test;

    location / {
        proxy_pass http://$pool;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -H 'X-Canary: 1' http://example.test/ 2>/dev/null | grep -q '"app2"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/ | jq -r '"\(.app) Host: \(.headers.Host)"'; curl -sS -m 10 -H 'X-Canary: 1' http://example.test/ | jq -r '"\(.app) Host: \(.headers.Host)"'
app1 Host: stable
app2 Host: canary
```
<!-- capture: app1 by default, app2 with the header; Host is the group's name -->

- **`upstream stable { server 127.0.0.1:8081; }`** names a group of back ends; with one server it is just a name for an address. [[upstreams-and-load-balancing]] fills groups with several servers and chooses among them.
- **`map $http_x_canary $pool`** sets `$pool` from the request's `X-Canary` header: `canary` for `1`, `stable` otherwise ([[variables-and-maps]]).
- **`proxy_pass http://$pool;`** has no port and no URI part. nginx compares the value with the group names; a group can only match an address without a port.
- **`Host: stable`**: the default `Host` nginx sends is `$proxy_host`, "name and port of a proxied server as specified in the proxy_pass directive", here the group's name. An application that checks its `Host` may not like that; the next lesson chooses it.

This is the clean way to route per request: every possible back end is written in the configuration, checked by `nginx -t`, and nothing is looked up at run time. A value that names no group is another matter.

## A name at run time needs a resolver

The lab's names are in `/etc/hosts`, and a plain `proxy_pass http://api.example.test:8081;` works, because nginx resolves names in a plain address once, when it reads the configuration, with the system's resolver, which reads `/etc/hosts`. Put the same name in a variable:

```sh runnable
sudo tee /etc/nginx/conf.d/dyn.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name www.example.test;

    location / {
        set $target api.example.test;
        proxy_pass http://$target:8081;
    }
}
EOF
```

```console runnable
$ getent hosts api.example.test
127.0.0.1       api.example.test

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/ 2>/dev/null | grep -qx 502 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test/; tail -n 1 /var/log/nginx/error.log
502
2026/11/16 10:12:30 [error] 2214#2214: *31 no resolver defined to resolve api.example.test, client: 127.0.0.1, server: www.example.test, request: "GET / HTTP/1.1", host: "www.example.test"
```
<!-- capture: 502, and the error log's "no resolver defined to resolve api.example.test" -->

- **`getent hosts`** asks the system's resolver, the one every program uses: `/etc/hosts` has the name.
- **`nginx -t` passed**: nothing is resolved while the configuration is read, since the address is not known until a request sets `$target`.
- **502 Bad Gateway**: nginx could not reach a back end. The error log says why: **`no resolver defined to resolve api.example.test`**. At run time a worker cannot call the system's resolver, which would block it, the event loop and every other connection with it ([[what-nginx-is]]). It has a DNS client of its own, which sends queries to the servers `resolver` names, does not block, and **never reads `/etc/hosts`**. No `resolver`, no lookup.

| Syntax | Default | Context |
| --- | --- | --- |
| `resolver address ... [valid=time] [ipv4=on\|off] [ipv6=on\|off] [status_zone=zone];` | none | `http`, `server`, `location` |
| `resolver_timeout time;` | `resolver_timeout 30s;` | `http`, `server`, `location` |

[`resolver`](https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver) "Configures name servers used to resolve names of upstream servers into addresses". The address takes a port, 53 by default, and several servers are "queried in a round-robin fashion".

- **`valid=`**: "By default, nginx caches answers using the TTL value of a response. An optional valid parameter allows overriding it."
- **`ipv4=off`** and **`ipv6=off`**: "By default, nginx will look up both IPv4 and IPv6 addresses while resolving." Turn off the family you do not use.
- **`status_zone=`** collects statistics for the NGINX Plus API, and is Plus only.
- [`resolver_timeout`](https://nginx.org/en/docs/http/ngx_http_core_module.html#resolver_timeout) is how long nginx waits for an answer before the request fails, with a 502, and `could not be resolved` in the error log.

The docs add: "To prevent DNS spoofing, it is recommended configuring DNS servers in a properly secured trusted local network." A forged answer sends your traffic, cookies and all, wherever the forger likes.

The lab has a DNS server for this, `nlab dns`, which answers `127.0.0.1` for every name and has no IPv6 answers at all:

```console runnable
$ nlab dns
challtestsrv: DNS on 127.0.0.1:8053 answers 127.0.0.1 for every name, its API on http://127.0.0.1:8055

$ sudo sed -i 's|^    server_name www.example.test;|&\n    resolver 127.0.0.1:8053 valid=5s ipv6=off;|' /etc/nginx/conf.d/dyn.conf; sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/ | jq -r '"\(.app) Host: \(.headers.Host)"'
app1 Host: api.example.test:8081
```
<!-- capture: app1, and Host is the name and port from the variable -->

- **`sed ... 's|...|&\n    resolver ...|'`** adds the line after `server_name`: `&` is the matched line itself.
- **`resolver 127.0.0.1:8053`**: the lab's DNS, on port 8053 rather than 53. **`valid=5s`** re-asks every five seconds whatever the TTL said, for the next demonstration. **`ipv6=off`** saves a query this DNS cannot answer.
- **`Host: api.example.test:8081`**: `$proxy_host` is the evaluated address, name and port.

## nginx follows DNS

The reason to resolve at run time is that addresses change: a container restarted with a new IP, a cloud load balancer whose addresses move. With a plain name nginx keeps the address it found at start-up until the next reload. With the resolver, it asks again once the answer is older than `valid`. The lab's DNS has an API that changes an answer; point `api.example.test` at 127.0.0.2, where nothing listens on 8081, while `/etc/hosts` still says 127.0.0.1:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"api.example.test","addresses":["127.0.0.2"]}' http://127.0.0.1:8055/add-a
200

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/ 2>/dev/null | grep -qx 502 || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://www.example.test/; tail -n 1 /var/log/nginx/error.log; getent hosts api.example.test
502
2026/11/16 10:13:02 [error] 2214#2214: *40 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: www.example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.2:8081/", host: "www.example.test"
127.0.0.1       api.example.test
```
<!-- capture: 502 within a few seconds; upstream "http://127.0.0.2:8081/" in the log; /etc/hosts unchanged -->

- **`-d '{...}' .../add-a`** posts the new A record to the lab DNS's API; `-d` makes curl send a POST.
- **The loop** waits up to fifteen seconds for the 502; with `valid=5s` it comes within about five.
- **`upstream: "http://127.0.0.2:8081/"`**: nginx asked the DNS again and connected to the new address. Connection refused, since labapp listens on 127.0.0.1 only, so 502 ([[buffering-timeouts-and-errors]] reads every such line).
- **`getent hosts`** still says 127.0.0.1. nginx never looked at `/etc/hosts`.

Put the answer back, and nginx follows again:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -d '{"host":"api.example.test"}' http://127.0.0.1:8055/clear-a
200

$ i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://www.example.test/ | jq -r .app
app1
```
<!-- capture: app1 again once the default answer is back -->

**`/clear-a`** removes the record the API added, and the DNS answers its default, 127.0.0.1, again.

## Which way to name a back end

| Way | Resolved | When the name does not resolve | Notes |
| --- | --- | --- | --- |
| `proxy_pass http://api.example.test:8081;` | Once, at start and on reload, by the system (`/etc/hosts`, DNS) | `nginx -t` and the start fail: `host not found in upstream` | Simple; a changed address needs a reload |
| `proxy_pass http://$name:8081;` with `resolver` | Per request, cached for the TTL or `valid` | That request gets a 502; `nginx -t` passes | The URI rule changes; `proxy_redirect default` does not work (lesson five); a typo shows up only at run time |
| `server api.example.test:8081 resolve;` in an `upstream` with a `zone` | In the background, for the TTL | The server is left out until it resolves | Since 1.27.3 in open source, before that NGINX Plus only; keeps balancing and the connection cache; [[upstreams-and-load-balancing]] |

The first fails loudly and early, which is worth a lot:

```console runnable
$ printf 'server {\n    listen 80;\n    server_name static.example.test;\n    location / {\n        proxy_pass http://nothere.example.test:8081;\n    }\n}\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/bad.conf
nginx: [emerg] host not found in upstream "nothere.example.test:8081" in /etc/nginx/conf.d/bad.conf:5
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: host not found in upstream, line 5; the system resolver may take a moment to give up on the name -->

`printf` writes the file with `\n` for each newline, and the last command removes it again. A plain name that does not resolve stops nginx from starting, at boot as well, which is why some configurations move every name into a variable. With 1.27.3 the `resolve` parameter is the better answer: the group can start with the name unresolved, and nginx keeps resolving it.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf /etc/nginx/conf.d/dyn.conf; sudo nginx -s reload
```

```mistakes
- **A variable name with no `resolver`.** Every request is a 502: `no resolver defined to resolve`.
- **Expecting the resolver to read `/etc/hosts`.** It asks DNS only; a name only `/etc/hosts` knows fails at run time.
- **`proxy_pass http://$host_var/;`.** The slash is "as is": every request becomes `/`.
- **A variable URI part without `$is_args$args`.** The query string is lost.
- **A public or untrusted DNS server in `resolver`.** Forged answers redirect your traffic; use a trusted local resolver.
- **A map value that names no `upstream` block, by a typo.** It is treated as a DNS name, at run time.
```

## Practice

```quiz
id: vr-slash
question: "`set $b 127.0.0.1:8081;` and `location /api/ { proxy_pass http://$b/; }`. What does `/api/orders?page=2` send?"
options:
  - "`/orders?page=2`"
  - "`/api/orders?page=2`"
  - text: "`/`"
    correct: true
  - "`/orders`"
explain: "With variables, a URI part is passed as is and replaces the whole request URI, query included."
```

```quiz
id: vr-args
question: "`location ~ ^/p/(\\d+)$ { proxy_pass http://127.0.0.1:8081/products/$1; }`. What reaches the back end for `/p/5?color=red`?"
options:
  - "`/products/5?color=red`"
  - text: "`/products/5`"
    correct: true
  - "`/p/5?color=red`"
  - "`nginx -t` refuses it"
explain: "A URI part with variables replaces the URI and adds no query; append `$is_args$args`."
```

```quiz
id: vr-group
question: "`proxy_pass http://$pool;` and `$pool` is `stable`, the name of an `upstream` block. What does nginx do?"
options:
  - "Asks the resolver for stable"
  - text: "Uses the upstream group named stable, with no DNS lookup"
    correct: true
  - "Fails: groups cannot be named by variables"
  - "Reads /etc/hosts"
explain: "The name is searched among the described server groups first, and only then resolved."
```

```quiz
id: vr-hosts
question: "`/etc/hosts` maps `api.example.test` to 127.0.0.1, and `proxy_pass http://$target:8081;` sets `$target` to that name. There is a `resolver`, but the DNS server it names does not know the name. What happens?"
options:
  - "nginx falls back to /etc/hosts"
  - text: "The request fails with 502: nginx's own resolver never reads /etc/hosts"
    correct: true
  - "nginx -t fails"
  - "nginx connects to 127.0.0.1 anyway"
explain: "Only names in plain addresses are resolved by the system, once, when the configuration is read."
```

```quiz
id: vr-valid
question: "What does `valid=5s` in `resolver 127.0.0.1:8053 valid=5s;` do?"
options:
  - "Waits at most 5 s for an answer"
  - text: "Caches each answer for 5 s, whatever TTL it came with"
    correct: true
  - "Retries a failed lookup every 5 s"
  - "Checks the DNS server's certificate"
explain: "How long to wait is resolver_timeout, 30 s by default."
```

```quiz
id: vr-why
question: "Why does nginx not use the system's resolver for names it looks up while running?"
options:
  - "The system resolver cannot read /etc/hosts"
  - text: "It blocks, and a blocked worker would stall every connection it serves"
    correct: true
  - "It is slower than DNS over UDP"
  - "It cannot resolve IPv6"
explain: "Workers run one event loop each; nginx's own DNS client sends queries without waiting for them."
```

```task
id: vr-canary
title: A beta cookie picks the back end
goal: |
  `app1` and `app2` run on 127.0.0.1:8081 and 8082 (the setup starts them). Write `/etc/nginx/conf.d/shop.conf` with two `upstream` groups, `stable` with app1 and `beta` with app2, and a server for `shop.example.test` on port 80 that proxies every request to `beta` when the request has the cookie `beta=1`, and to `stable` otherwise. Use a `map` and a variable in `proxy_pass`; no DNS is needed. Reload.
setup: |
  nlab backends 2 > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.conf
  sudo nginx -s reload
hints:
  - "`$cookie_beta` is the value of the cookie `beta`."
  - "`map $cookie_beta $pool { default stable; 1 beta; }`, then `proxy_pass http://$pool;`."
checks:
  - name: the cookie beta=1 reaches app2
    run: curl -sS -m 10 -b 'beta=1' http://shop.example.test/ 2>&1 | jq -r .app 2>&1
    expect: app2
    within: 30
  - name: no cookie reaches app1
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .app 2>&1
    expect: app1
  - name: another value of the cookie reaches app1
    run: curl -sS -m 10 -b 'beta=0' http://shop.example.test/ 2>&1 | jq -r .app 2>&1
    expect: app1
  - name: proxy_pass takes the group from a variable
    run: |
      sudo nginx -T 2>/dev/null | grep -Eq '^[[:space:]]*proxy_pass[[:space:]]+http://\$[A-Za-z_0-9]+;' && echo "proxy_pass with a variable" || echo "no proxy_pass http://\$variable; line"
    expect: proxy_pass with a variable
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream stable {
      server 127.0.0.1:8081;
  }
  upstream beta {
      server 127.0.0.1:8082;
  }

  map $cookie_beta $pool {
      default  stable;
      1        beta;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://$pool;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: vr-resolve
title: A name only DNS knows
goal: |
  `app1` runs on 127.0.0.1:8081 and the lab DNS on 127.0.0.1:8053 (the setup starts both). The name `backend.example.test` is not in `/etc/hosts`, so `proxy_pass http://backend.example.test:8081;` makes `nginx -t` fail. Write `/etc/nginx/conf.d/api.conf`, a server for `api.example.test` on port 80 that proxies every request to `backend.example.test` on port 8081, with the name looked up by nginx at run time through the lab DNS. Reload.
setup: |
  nlab backends 1 > /dev/null
  nlab dns > /dev/null
  sudo rm -f /etc/nginx/conf.d/api.conf
  sudo nginx -s reload
hints:
  - "Put the name in a variable with `set`, and use the variable in `proxy_pass`."
  - "`resolver 127.0.0.1:8053 ipv6=off;` in the server."
checks:
  - name: api.example.test answers from app1
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1
    expect: app1
    within: 30
  - name: app1 was reached by the name backend.example.test
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .headers.Host 2>&1
    expect: backend.example.test:8081
  - name: the configuration names the lab DNS as resolver
    run: |
      sudo nginx -T 2>/dev/null | grep -Eq '^[[:space:]]*resolver[[:space:]]+127\.0\.0\.1:8053' && echo "resolver 127.0.0.1:8053" || echo "no resolver line for 127.0.0.1:8053"
    expect: resolver 127.0.0.1:8053
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      resolver 127.0.0.1:8053 ipv6=off;

      location / {
          set $backend backend.example.test;
          proxy_pass http://$backend:8081;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
