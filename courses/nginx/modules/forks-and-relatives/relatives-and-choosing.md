---
id: relatives-and-choosing
title: "Relatives, and choosing within the family"
summary: "Outside the nginx family are servers that solve the same problems with different code: Pingora, the Rust library Cloudflare wrote to replace nginx and why it did, the Rust proxies built on it, lighttpd, H2O and OpenLiteSpeed. Meet each in a paragraph, then choose within the family: nginx, NGINX Plus, Angie, Angie PRO, freenginx, OpenResty or Tengine, and what leaving the mainstream costs in packages, modules, documentation and security fixes. Try a fork the safe way, on a slice of traffic behind nginx chosen by a cookie, and see how Apache httpd, HAProxy, Caddy, Traefik and Envoy cover what Angie adds."
minutes: 35
objectives:
  - "Say what Pingora is, why Cloudflare replaced nginx with it, and what it would take to use it"
  - "Place River and the other Rust proxies, lighttpd, H2O and OpenLiteSpeed in a sentence each"
  - "Choose between nginx, NGINX Plus, Angie, Angie PRO, freenginx, OpenResty and Tengine for a given need"
  - "List what leaving mainstream nginx costs: packages, modules built for a version, documentation, security advisories, tools"
  - "Send a slice of traffic to a fork behind nginx with `map` on a cookie, and know `split_clients` and `mirror` for the same job"
  - "Say how Apache httpd, HAProxy, Caddy, Traefik and Envoy cover a status API, active health checks and ACME"
sources:
  - title: "Pingora on GitHub"
    url: https://github.com/cloudflare/pingora
  - title: "Cloudflare: How we built Pingora, the proxy that connects Cloudflare to the Internet (2022)"
    url: https://blog.cloudflare.com/how-we-built-pingora-the-proxy-that-connects-cloudflare-to-the-internet/
  - title: "River on GitHub"
    url: https://github.com/memorysafety/river
  - title: "lighttpd"
    url: https://www.lighttpd.net/
  - title: "H2O"
    url: https://h2o.examp1e.net/
  - title: "OpenLiteSpeed"
    url: https://openlitespeed.org/
  - title: "W3Techs: usage statistics of web servers"
    url: https://w3techs.com/technologies/overview/web_server
  - title: "nginx: ngx_http_map_module"
    url: https://nginx.org/en/docs/http/ngx_http_map_module.html
  - title: "nginx: ngx_http_split_clients_module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
  - title: "nginx: ngx_http_mirror_module"
    url: https://nginx.org/en/docs/http/ngx_http_mirror_module.html
  - title: "nginx: proxy_pass"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "Apache httpd: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
  - title: "HAProxy 3.2: configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "Caddy: admin API"
    url: https://caddyserver.com/docs/api
  - title: "Traefik: API and dashboard"
    url: https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/
  - title: "Envoy: administration interface"
    url: https://www.envoyproxy.io/docs/envoy/latest/operations/admin
---

## Outside the family

The first five lessons stayed with nginx's code: nginx itself and the projects built from it. Other servers do the same jobs with code of their own. The five this part compared at length, Apache httpd, HAProxy, Caddy, Traefik and Envoy, have their own modules; this lesson covers the rest in a paragraph each, then comes back to the family to choose.

## Pingora, and why Cloudflare left nginx

For years Cloudflare's network ran on nginx, much of it extended with Lua. In 2022 the company [described](https://blog.cloudflare.com/how-we-built-pingora-the-proxy-that-connects-cloudflare-to-the-internet/) replacing it, for its traffic to origin servers, with **Pingora**, a proxy written from scratch in Rust. Its reasons, in short:

- **The worker model.** Each nginx request is handled by one worker for its whole life ([[performance-tuning]]). At Cloudflare's scale this left some CPU cores overloaded while others idled, because the work of long and short requests did not even out.
- **Connection reuse.** Each worker keeps its own pool of connections to back ends, so a request in one worker cannot use an idle connection held by another. With many workers, the share of reused connections fell, and every new connection to an origin cost a TCP and TLS handshake.
- **Extending it.** Features Cloudflare needed were hard to add to nginx without changing its core, and keeping a fork of nginx's core in step with upstream was its own cost.
- **Safety.** nginx is C; mistakes with memory become crashes or vulnerabilities. Its Lua code, meanwhile, was slower than compiled code and had no type checking.

Pingora runs requests on a pool of threads that share one set of connections. Cloudflare reported that it used about 70% less CPU and 67% less memory than the old service for the same traffic; those are the vendor's own numbers, for its own workload. It was open-sourced in 2024 under the Apache 2.0 licence. Its [README](https://github.com/cloudflare/pingora) calls it "A library for building fast, reliable and evolvable network services", and says it has been "serving more than 40 million Internet requests per second". It proxies HTTP/1 and HTTP/2 end to end, gRPC and WebSocket, with TLS from OpenSSL, BoringSSL, s2n-tls or, experimentally, rustls, and reloads without dropping connections.

The word that matters is **library**. Pingora has no configuration file: you write a Rust program that implements its callbacks, for choosing an upstream, changing a request or a response, logging, and build it. That suits a company that would otherwise maintain a C fork, and not someone who wants to edit a `server` block. The change shows in the statistics: on [W3Techs](https://w3techs.com/technologies/overview/web_server) in November 2026, "Cloudflare Server" is the most common server name on websites, 34.5% against nginx's 29.8%, because every site behind Cloudflare answers with Cloudflare's name.

## River and the other Rust proxies

**River** was meant to be the configuration-file server that Pingora is not: a reverse proxy built on Pingora, started by Prossimo, the memory-safety project of ISRG, the organisation behind Let's Encrypt. Its [repository](https://github.com/memorysafety/river) now says "development is currently paused while we focus resources on other projects", and its last release, 0.2.1, is from June 2024. Community projects such as pingap also build configurable proxies on Pingora; none is a mainstream choice yet. If memory safety in the proxy is your reason, the mature options today are written in Go (Caddy, Traefik) or are C++ with heavy fuzzing (Envoy).

## lighttpd, H2O and OpenLiteSpeed

- **[lighttpd](https://www.lighttpd.net/)** ("lighty") is "a secure, fast, compliant, and very flexible web server", from the same era as nginx and with the same event-driven design, under the revised BSD licence. It is still maintained, at 1.4.85 since July 2026. Its small footprint suits small machines, where static files and FastCGI are all that is needed.
- **[H2O](https://h2o.examp1e.net/)** calls itself "the optimized HTTP/1.x, HTTP/2, HTTP/3 server". It started at DeNA, a Japanese company, and follows new protocol work closely: its site lists HTTP/3 with Extensible Priorities (RFC 9218), for example. It is scripted with mruby, an embedded Ruby, and can fetch certificates over ACME.
- **[OpenLiteSpeed](https://openlitespeed.org/)** is "the Open Source edition of LiteSpeed Web Server Enterprise", under GPLv3, from LiteSpeed Technologies. It reads Apache-style rewrite rules ("mod_rewrite compatible") and runs PHP through its own LiteSpeed SAPI, so it is aimed at PHP hosting. Its configuration is neither nginx's nor Apache's.

And the five with modules of their own: [[apache-httpd-compared]] (modules, `.htaccess`, the process models), [[haproxy-compared]] (the load balancer: health checks, stick tables, the runtime API), [[caddy-compared]] (automatic HTTPS, a short configuration), [[traefik-compared]] (routes discovered from Docker and Kubernetes) and [[envoy-compared]] (a proxy configured by a control plane over xDS).

## Choosing within the family

When the configuration language is nginx's, the choice is between these:

| | Who makes it | What you get beyond nginx | Pick it when |
| --- | --- | --- | --- |
| **nginx** (nginx.org) | F5, open source | the reference: packages for every distribution, every third-party module built for it, the documentation and advisories everyone else follows; since 1.27 `resolve`, `sticky`, `least_time`, HTTP/2 to back ends, an ACME module | by default, and whenever nothing below is needed |
| **NGINX Plus** | F5, commercial | the JSON API with writes, active `health_check`, `slow_start`, a dashboard, the key-value store, JWT authentication, support | you want those features with a vendor's support, and the budget per instance |
| **Angie** | Web Server LLC, open source | a JSON status API with Prometheus output, ACME with DNS challenges and wildcards, `slow_start`, sticky sessions, HTTP/3 to back ends, upstreams from Docker | you want visibility and those features without paying, and can live a few nginx releases behind (Angie 1.12.4 carries nginx 1.31.2, nginx is at 1.31.8) |
| **Angie PRO** | Web Server LLC, commercial | active `upstream_probe`, a configuration API, a console that can edit upstreams, support | as NGINX Plus, from Angie's vendor |
| **freenginx** | its own developers, open source | nginx developed by a long-time core developer outside any company, with its own fixes | you value its development model and can build from source and follow its advisories |
| **OpenResty** | OpenResty Inc., open source | Lua in every request phase, with libraries for databases and HTTP; the base of Kong and APISIX | the logic you need is code (a gateway, custom authentication) and njs ([[njs-scripting]]) is not enough |
| **Tengine** | Alibaba, open source | Alibaba's additions; about 0.1% of websites | you already run it |

For most sites the answer is nginx from nginx.org: since 1.27 it has closed much of the gap that made the forks attractive. Angie's case is strongest for monitoring (its API and metrics have no open-source nginx equivalent) and for wildcard certificates; OpenResty's for code in the request path.

### What leaving the mainstream costs

- **Packages.** A fork's packages follow its own schedule. Angie lists Ubuntu 26.04; OpenResty's packages stopped at 24.04 when this was written. A distribution upgrade can wait on a vendor.
- **Modules.** A dynamic module is built against one version of one product ([[modules-and-building-from-source]]): the angie-beside-nginx lesson saw Angie refuse nginx's njs module. Third-party modules published for nginx must be rebuilt for the fork, or the fork must ship them, as Angie does for its own list.
- **Documentation and answers.** Most of what is written about nginx, from blog posts to answers on forums, is about nginx.org's build. Angie's documentation is good and in English; for the rest, you translate.
- **Security fixes.** Each project publishes its own advisories, on its own schedule, under its own version numbers. An nginx advisory's "fixed in 1.31.x" says nothing about Angie 1.12 or freenginx 1.31.x; OpenResty 1.31.8.1 shipped twelve nginx CVE fixes at once, months after nginx did. Someone must watch every project you run.
- **Tools.** Anything that calls the binary, reads its paths or parses its logs must be told: certbot's `--nginx` plugin, monitoring agents, configuration management.

## Trying a fork on a slice of traffic

The safe way to try a fork is behind the nginx you already have: nginx keeps port 80 and decides, per request, who answers. Here a cookie decides, so a tester opts in and nobody else notices. Angie serves the same back ends, and marks its answers:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab/angie/http.d
rm -f ~/lab/angie/http.d/*.conf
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
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 8680;
    server_name shop.example.test;
    add_header X-Served-By angie always;

    location / {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
    }
}
EOF
angie -t -q -c ~/lab/angie/angie.conf && nlab start angie ~/lab/angie/angie.conf
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
upstream nginx_shop {
    zone nginx_shop 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

upstream angie_shop {
    server 127.0.0.1:8680;
}

map $cookie_try $shop_pool {
    angie   angie_shop;
    default nginx_shop;
}

server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://$shop_pool;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`add_header X-Served-By angie always;`** on Angie's server, so that a response says which path it took.
- **`upstream angie_shop`**: Angie, as one more back end of nginx.
- **`map $cookie_try $shop_pool`**: `$cookie_try` is the value of the request's cookie `try` ([[variables-and-maps]]). `angie` maps to the group `angie_shop`; anything else, or no cookie, to `nginx_shop`.
- **`proxy_pass http://$shop_pool;`**: with a variable, nginx looks the name up among the `upstream` groups first: "the server name is searched among the described server groups, and, if not found, is determined using a resolver". Both names are groups, so no resolver is needed.
- **`proxy_set_header Host $host;`**: Angie chooses its server by the name, as nginx does.

```console runnable
$ i=0; until curl -sS -m 10 -b try=angie -D - -o /dev/null http://shop.example.test/ 2>/dev/null | grep -qi '^x-served-by: angie' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for c in '' 'try=angie' 'try=other'; do curl -sS -m 10 -b "$c" -o /dev/null -w "[$c] served-by=%header{x-served-by} app=%header{x-app}\n" http://shop.example.test/; done
[] served-by= app=app1
[try=angie] served-by=angie app=app2
[try=other] served-by= app=app2
```
<!-- capture: only the request with try=angie carries X-Served-By angie; every request reaches app1 or app2 (which varies) -->

The first loop waits for nginx's reload, until a request with the cookie comes back marked by Angie. In the second, `-b ''` sends no cookie. Only the opted-in request went through Angie, and Angie's access log shows it, arriving from nginx at 127.0.0.1:

```console runnable
$ tail -n 1 /var/log/angie/access.log
127.0.0.1 - - [18/Nov/2026:10:00:02 +0000] "GET / HTTP/1.1" 200 412 "-" "curl/8.18.0"
```
<!-- capture: one line for the request nginx passed on, from 127.0.0.1 (time, size and curl version vary) -->

Other ways to choose the slice:

- **[`split_clients`](https://nginx.org/en/docs/http/ngx_http_split_clients_module.html)** sends a percentage, chosen by a hash of a key such as `"${remote_addr}${http_user_agent}"`, so the same client stays on the same side: `5% angie_shop; * nginx_shop;` in place of the `map`.
- **[`mirror`](https://nginx.org/en/docs/http/ngx_http_mirror_module.html)** sends a copy of each request to a location that proxies to the fork and throws its answer away. Clients see only nginx's answers, and you compare the fork's logs and status codes. Beware requests that change data: a mirrored `POST` happens twice.

When the slice has run long enough, compare the two sides' status codes, latencies and error logs; in Angie's case its status API has them per back end.

## How others do it

What Angie adds to open-source nginx, in the other servers of this part:

| Server | Status API | Active health checks | Built-in ACME | Pick it when |
| --- | --- | --- | --- | --- |
| **Apache httpd** | `mod_status` at `/server-status`, `?auto` for machines; the balancer manager for `mod_proxy_balancer` | [`mod_proxy_hcheck`](https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html), with `hcmethod` and `hcuri` on each `BalancerMember` | `mod_md` (`MDomain`), with http-01, tls-alpn-01 and dns-01 through a command | you need `.htaccess` or modules only it has ([[apache-httpd-compared]]) |
| **HAProxy** | the stats page and the runtime API on its socket, and a built-in Prometheus exporter (`http-request use-service prometheus-exporter`) | `check` on each server, with `option httpchk` for HTTP | `acme` sections, experimental in 3.2 | load balancing at high rates, TCP and HTTP, stick tables ([[haproxy-compared]]) |
| **Caddy** | the [admin API](https://caddyserver.com/docs/api) on localhost:2019, with the configuration and the upstreams' state, and Prometheus metrics | `health_uri` and the other `health_*` options of `reverse_proxy` | yes, on by default for every named site | automatic HTTPS and a short configuration matter most ([[caddy-compared]]) |
| **Traefik** | the [API and dashboard](https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/), and Prometheus metrics | `healthCheck` on a service's load balancer | certificate resolvers with HTTP, TLS and DNS challenges | routes come from Docker or Kubernetes labels ([[traefik-compared]]) |
| **Envoy** | the [admin interface](https://www.envoyproxy.io/docs/envoy/latest/operations/admin): `/clusters`, `/stats`, `/stats/prometheus` | `health_checks` on a cluster: HTTP, gRPC or TCP | no; certificates come over SDS, from cert-manager or another agent | a service mesh or a gateway driven by a control plane ([[envoy-compared]]) |

The pattern: every one of them gives away at least two of the three, which is the gap Angie's open-source build closes for nginx's configuration language. The CDNs and cloud load balancers of [[cdns-and-cloud-load-balancers]] offer most of this as a service, and [[choosing-a-web-server-or-proxy]] weighs all of them together.

```mistakes
- **Taking Pingora for a server to install.** It is a Rust library; you write and build the proxy.
- **Comparing versions across forks.** freenginx 1.31.5, Angie 1.12.4, OpenResty 1.31.8.1 and nginx 1.31.8 are four different code bases.
- **Assuming a fork has nginx's latest security fix.** Read that project's own advisories.
- **Switching all traffic to a fork at once.** Put it behind nginx and send it a slice first.
- **Mirroring requests that change data.** A mirrored POST runs twice against the back end.
- **Treating vendor benchmarks as yours.** Pingora's savings are Cloudflare's numbers for Cloudflare's traffic.
```

## Practice

```quiz
id: rc-pingora
question: "What is Pingora?"
options:
  - "A fork of nginx in Rust, configured like nginx"
  - text: "A Rust library from Cloudflare for building proxies, which you program rather than configure"
    correct: true
  - "Cloudflare's version of OpenResty"
  - "A Rust module for nginx"
explain: "Cloudflare replaced nginx with a proxy built on it; River was to be the configurable server on top, and is paused."
```

```quiz
id: rc-why-cloudflare
question: "Which of these was one of Cloudflare's reasons for leaving nginx?"
options:
  - "nginx could not serve HTTP/2"
  - text: "Each worker kept its own pool of connections to origins, so connections were reused less across many workers"
    correct: true
  - "nginx's licence did not allow changes"
  - "nginx had no Lua"
explain: "The others it gave: requests stuck to one worker unevenly, features were hard to add, and C is not memory-safe."
```

```quiz
id: rc-choose
question: "A team wants per-back-end status as JSON and Prometheus metrics, and wildcard certificates, keeps nginx's configuration language and will not pay for licences. Which fits?"
options:
  - "NGINX Plus"
  - text: "Angie"
    correct: true
  - "freenginx"
  - "Tengine"
explain: "Open-source Angie has the status API, Prometheus output and ACME with DNS challenges; Plus would cost money and its ACME is nginx's module, without dns-01."
```

```quiz
id: rc-cost
question: "nginx publishes an advisory fixed in 1.31.8. What does it tell you about Angie 1.12.4?"
options:
  - "It is fixed, because Angie carries nginx 1.31.2 or later"
  - "It is not affected, because Angie is a fork"
  - text: "Nothing by itself: read Angie's own advisories and changelog"
    correct: true
  - "Angie 1.12.4 equals nginx 1.31.8"
explain: "Every project publishes fixes on its own schedule and under its own numbers."
```

```quiz
id: rc-slice
question: "Behind nginx, which sends a fixed percentage of clients to a fork, the same clients each time?"
options:
  - "`mirror`"
  - text: "`split_clients` on a key such as the client's address and user agent"
    correct: true
  - "`map` on `$request_id`"
  - "`proxy_next_upstream`"
explain: "mirror sends copies and discards the fork's answers; a map on a cookie lets testers opt in."
```

```task
id: rc-try-angie
title: Send opted-in clients to Angie
goal: |
  nginx serves `shop.example.test` on port 80 from `/etc/nginx/conf.d/shop.conf`, proxying to the upstream `nginx_shop` (`app1` and `app2`). Angie serves the same site on port 8680 and adds `X-Served-By: angie` to its answers.

  Change nginx so that requests with the cookie `try=angie` are proxied to Angie on 127.0.0.1:8680, and every other request, with another value or no cookie, still goes straight to `nginx_shop`. Keep the `Host` header. Reload nginx.
hints:
  - "An `upstream angie_shop { server 127.0.0.1:8680; }`, and `map $cookie_try $shop_pool { angie angie_shop; default nginx_shop; }` at http level."
  - "`proxy_pass http://$shop_pool;` uses the group the map chose, with no resolver."
setup: |
  nlab backends 2 > /dev/null
  @include shared/angie-main.sh
  rm -f /home/learner/lab/angie/http.d/*.conf
  cat > /home/learner/lab/angie/http.d/shop.conf <<'EOF'
  upstream shop_app {
      zone shop_app 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 8680;
      server_name shop.example.test;
      add_header X-Served-By angie always;

      location / {
          proxy_pass http://shop_app;
          proxy_set_header Host $host;
      }
  }
  EOF
  nlab start angie /home/learner/lab/angie/angie.conf > /dev/null
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream nginx_shop {
      zone nginx_shop 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://nginx_shop;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: nginx's configuration is valid
    run: sudo nginx -t -q > /dev/null 2>&1 && echo valid || sudo nginx -t 2>&1 | tail -n 3
    expect: valid
  - name: With try=angie, Angie answers through nginx
    run: |
      for i in 1 2 3; do curl -sS -m 10 -b try=angie -o /dev/null -w '%{http_code} %header{x-served-by} %header{x-app}\n' http://shop.example.test/ 2>&1; done | sed 's/app[0-9]*$/appN/' | sort -u
    expect: 200 angie appN
    within: 30
  - name: Without the cookie, nginx's own group answers
    run: |
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} [%header{x-served-by}] %header{x-app}\n' http://shop.example.test/ 2>&1; done | sed 's/app[0-9]*$/appN/' | sort -u
    expect: 200 [] appN
    within: 30
  - name: Another value of try is not Angie
    run: |
      for i in 1 2 3; do curl -sS -m 10 -b try=nginx -o /dev/null -w '%{http_code} [%header{x-served-by}] %header{x-app}\n' http://shop.example.test/ 2>&1; done | sed 's/app[0-9]*$/appN/' | sort -u
    expect: 200 [] appN
    within: 30
  - name: Angie sees the host name nginx passed
    run: |
      curl -sS -m 10 -b try=angie http://shop.example.test/ 2>&1 | jq -r '.headers.Host' 2>&1
    expect: shop.example.test
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream nginx_shop {
      zone nginx_shop 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  upstream angie_shop {
      server 127.0.0.1:8680;
  }

  map $cookie_try $shop_pool {
      angie   angie_shop;
      default nginx_shop;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://$shop_pool;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
