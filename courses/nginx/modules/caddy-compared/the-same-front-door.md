---
id: the-same-front-door
title: "The same front door on both"
summary: "One front door, built twice: a static site, an API over two back ends with health checks, HTTPS from Pebble with a redirect, compression and a security header, on nginx 1.31.8 and on Caddy 2.11.9 side by side. Compare the two configurations line by line, then their behaviour with curl: the certificates, the redirect, compression, headers, what the API sees, and a sick back end that only one of them notices. Take small, honest measurements of memory and speed and read what published benchmarks do and do not show. Then decide when to pick Caddy, when to pick nginx, and how Apache httpd, HAProxy, Traefik and Envoy would build the same door."
minutes: 45
objectives:
  - "Build the same HTTPS front door, static files, a balanced API with health checks, compression and a security header, on nginx and on Caddy"
  - "Compare the two configurations line by line and say what each server does by default that the other needs written"
  - "Compare their behaviour with curl: issuer, redirect, compression, headers, Host and forwarded headers, a sick back end"
  - "Measure memory and speed on the lab honestly, and read published benchmarks for what they are"
  - "Decide when to pick Caddy and when to pick nginx, and how Apache httpd, HAProxy, Traefik and Envoy would do the same"
sources:
  - title: "Caddy: Automatic HTTPS"
    url: https://caddyserver.com/docs/automatic-https
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Caddy: encode"
    url: https://caddyserver.com/docs/caddyfile/directives/encode
  - title: "nginx-acme (ngx_http_acme_module)"
    url: https://github.com/nginx/nginx-acme
  - title: "Reverse Proxy Hot Dog Eating Contest: Caddy vs Nginx (tjll.net, 2022, an independent blog)"
    url: https://blog.tjll.net/reverse-proxy-hot-dog-eating-contest-caddy-vs-nginx/
  - title: "Tako vs Envoy, Caddy, HAProxy, nginx: HTTPS proxy benchmarks (tako.sh, 2026, by the makers of a competing proxy)"
    url: https://tako.sh/blog/tako-vs-envoy-caddy-haproxy-nginx-https-proxy-benchmarks/
  - title: "HAProxy 3.2 announcement (experimental ACME)"
    url: https://www.haproxy.com/blog/announcing-haproxy-3-2
---

## The door

Both servers will answer for `www.example.test`, nginx on 443 and Caddy on 8380, with the same requirements:

- HTTPS with a certificate from the lab's ACME CA, Pebble, and plain HTTP redirected to HTTPS;
- the files in `~/lab/site` (a 582-byte `index.html` and a stylesheet);
- `/api/` passed to app1 and app2 in turn, with the prefix removed, a retry when one cannot be reached, and a back end left out when it fails;
- compressed responses and the security header `X-Content-Type-Options: nosniff` on every response.

The parts both need, the site, the two back ends and Pebble:

```sh runnable
@include shared/front-site.sh
nlab backends 2
nlab acme
curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o ~/lab/pebble-root.pem https://localhost:15000/roots/0
```

The last line saves Pebble's root, which signs the certificates it issues, for curl's `--cacert`; the system does not trust it.

## nginx's side

The ACME module is installed but not loaded; load it first, as [[certificates-and-acme]] did:

```console runnable
$ sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
$ head -n 1 /etc/nginx/nginx.conf
load_module modules/ngx_http_acme_module.so;
```

Then the front door, every part of it taught in an earlier module:

```sh runnable
sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    profile                 default;
    accept_terms_of_service;
}

acme_shared_zone zone=ngx_acme_shared:1M;

upstream api {
    zone api 64k;
    server 127.0.0.1:8081 max_fails=1 fail_timeout=10s;
    server 127.0.0.1:8082 max_fails=1 fail_timeout=10s;
}

server {
    listen 80;
    server_name www.example.test;

    location /.well-known/acme-challenge/ {
        proxy_pass http://127.0.0.1:8381;
        proxy_set_header Host $host;
    }

    location / {
        return 308 https://$host$request_uri;
    }
}

server {
    listen 443 ssl;
    http2 on;
    server_name www.example.test;

    acme_certificate pebble;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    ssl_certificate_cache max=2;

    gzip on;
    gzip_types text/css application/javascript application/json image/svg+xml;
    add_header X-Content-Type-Options nosniff always;

    root /home/learner/lab/site;

    location /api/ {
        proxy_pass http://api/;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_next_upstream error timeout http_502 http_503;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

- **`resolver`, `acme_issuer`, `acme_shared_zone`, `acme_certificate` and the three `ssl_certificate` lines** are the ACME module of [[certificates-and-acme]]: an issuer at Pebble's directory, trusting Pebble's API root, asking for the 90-day profile, and the certificate served through variables.
- **The port 80 server** redirects everything to HTTPS with a 308 ([[rewrites-and-redirects]]). The module answers Pebble's challenges for its own tokens before any location runs.
- **`location /.well-known/acme-challenge/`** exists only because Caddy wants a certificate for the same name in this lab: challenge requests the module does not recognise, Caddy's, go on to Caddy's HTTP port, as in [the automatic HTTPS lesson](automatic-https). A server on its own would not have it.
- **`upstream api`**: the two back ends in a shared `zone`; `max_fails=1 fail_timeout=10s` are the defaults, written out to compare.
- **`http2 on`**, **`gzip`** with **`gzip_types`** (HTML is always included), **`add_header ... always`** (on error responses too), and **`root`**: [[http2-and-http3]], [[compression-and-response-filters]], [[headers-and-cors]] and [[serving-static-content]].
- **`location /api/`** with **`proxy_pass http://api/;`**: the trailing `/` replaces the matched `/api/` with `/`. The `Host`, `X-Forwarded-For` and `X-Forwarded-Proto` lines are what nginx does not send by default ([[reverse-proxy-basics]]); `proxy_next_upstream` also retries on a 502 or 503 from a back end.

Wait for the certificate, with a bound:

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null --cacert ~/lab/pebble-root.pem https://www.example.test/ 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test/ | grep '<h1>'
<h1>The front door</h1>
```

## Caddy's side

```sh runnable
tee ~/lab/Caddyfile > /dev/null <<'EOF'
{
    http_port 8381
    skip_install_trust
    acme_ca https://localhost:14000/dir
    acme_ca_root /etc/nlab/pebble/pebble.minica.pem
}

www.example.test:8380 {
    tls {
        issuer acme {
            disable_tlsalpn_challenge
            profile default
        }
    }
    encode
    header X-Content-Type-Options nosniff
    root * /home/learner/lab/site

    handle_path /api/* {
        reverse_proxy 127.0.0.1:8081 127.0.0.1:8082 {
            lb_policy round_robin
            lb_try_duration 5s
            fail_duration 10s
            health_uri /health
            health_interval 2s
        }
    }
    handle {
        file_server
    }
}
EOF
nlab start caddy ~/lab/Caddyfile
```

- **The global block and the `tls` block** are the lab's: Caddy's HTTP port is 8381 because nginx holds 80, the CA is Pebble with its API root, TLS-ALPN-01 is off because nginx holds 443, and `profile default` asks for 90 days ([the automatic HTTPS lesson](automatic-https)). On a server of its own, with a public name on 80 and 443 and Let's Encrypt, **none of these lines would be there**: the site address alone turns on certificates, renewal, HTTP/2, HTTP/3 and the redirect.
- **`encode`** with no formats compresses with zstd or gzip, whichever the client prefers, for responses of at least 512 bytes in the usual text types.
- **`header X-Content-Type-Options nosniff`** sets it on the site's responses, the proxied ones included, since it sits outside the `handle` blocks.
- **`root *`**, then **`handle_path /api/*`** for the API with its prefix stripped and **`handle`** with `file_server` for the rest: the exclusive blocks of [the Caddyfile lesson](the-caddyfile).
- **`reverse_proxy`** with both back ends, round robin, retries, passive checks remembered for 10 s like nginx's `fail_timeout`, and active checks on `/health` every 2 s ([the reverse proxy lesson](reverse-proxy-in-caddy)). `Host` and the `X-Forwarded-*` headers need no lines.

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null --cacert ~/lab/pebble-root.pem https://www.example.test:8380/ 2>/dev/null || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test:8380/ | grep '<h1>'
<h1>The front door</h1>
```

## Line by line

| Job | nginx | Caddy |
| --- | --- | --- |
| Load ACME support | `load_module` in `nginx.conf` | built in |
| Name the CA | `resolver`; `acme_issuer { uri; ssl_trusted_certificate; profile; accept_terms_of_service; }`; `acme_shared_zone` | Let's Encrypt and ZeroSSL by default; here `acme_ca`, `acme_ca_root` and `profile` |
| Get and serve the certificate | `acme_certificate`; `ssl_certificate $acme_certificate`; `ssl_certificate_key`; `ssl_certificate_cache` | the site's address |
| Listen on HTTPS, HTTP/2 | `listen 443 ssl;` `http2 on;` | the address; HTTP/2 and HTTP/3 by default |
| Redirect HTTP to HTTPS | a port 80 server with `return 308` | automatic |
| Static files | `root` (and the default `index`) | `root *` and `file_server` |
| API, prefix removed | `location /api/ { proxy_pass http://api/; }` | `handle_path /api/* { reverse_proxy ... }` |
| Back ends, balancing | `upstream { zone; server; server; }`, round robin by default | the addresses; `lb_policy round_robin` (random by default) |
| Host and forwarded headers | three `proxy_set_header` lines | by default |
| Retry another back end | `proxy_next_upstream` (on by default for errors and timeouts) | `lb_try_duration` (off by default) |
| Passive checks | `max_fails`, `fail_timeout` (on by default) | `fail_duration` (off by default) |
| Active checks | NGINX Plus only (`health_check`) | `health_uri`, `health_interval` |
| Compression | `gzip on;` `gzip_types` | `encode` |
| Security header | `add_header ... always;` | `header` |
| Lab only | the challenge `location` forwarded to Caddy | `http_port`, `skip_install_trust`, `disable_tlsalpn_challenge` |

```console runnable
$ grep -cvE '^[[:space:]]*$' /etc/nginx/conf.d/front.conf ~/lab/Caddyfile
/etc/nginx/conf.d/front.conf:44
/home/learner/lab/Caddyfile:29
```
<!-- capture: the two counts of non-empty lines -->

`grep -c` counts lines, `-v` the ones that do not match, and `^[[:space:]]*$` matches empty ones. Forty-four lines against twenty-nine, plus nginx's `load_module`; take away the twelve lab lines of the global and `tls` blocks and Caddy's file is seventeen. The shape of the difference matters more than the count: Caddy's defaults are a front door's defaults (HTTPS, forwarded headers, a configuration that says what it serves), and nginx's are a general toolkit's (retries and failure tracking on, everything about HTTPS spelled out). Where Caddy needed lines, they turned on its retries and checks; where nginx needed them, they described TLS and headers.

## Behaviour with curl

**The certificates.** Both from Pebble, each with its own ACME account and order:

```console runnable
$ for p in 443 8380; do echo | timeout 10 openssl s_client -connect 127.0.0.1:$p -servername www.example.test 2>/dev/null | openssl x509 -noout -issuer; done
issuer=CN=Pebble Intermediate CA 3f1c27
issuer=CN=Pebble Intermediate CA 3f1c27
```
<!-- capture: the same Pebble intermediate for both -->

**The redirects.** nginx's on port 80, from its `return`; Caddy's own on its HTTP port, which nobody would reach in this lab since port 80 is nginx's:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://www.example.test/shop
308 https://www.example.test/shop
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}\n' http://www.example.test:8381/shop
308 https://www.example.test:8380/shop
```
<!-- capture: Caddy's redirect keeps the :8380 port, nginx's has none -->

**The static page, compressed, with the header:**

```console runnable
$ for u in https://www.example.test/ https://www.example.test:8380/; do echo "== $u"; curl -sS -m 10 --cacert ~/lab/pebble-root.pem -H 'Accept-Encoding: gzip' -D - -o /dev/null $u | tr -d '\r' | grep -iE '^(HTTP|server|content-encoding|x-content-type-options|alt-svc):?'; done
== https://www.example.test/
HTTP/2 200
server: nginx/1.31.8
content-encoding: gzip
x-content-type-options: nosniff
== https://www.example.test:8380/
HTTP/2 200
alt-svc: h3=":8380"; ma=2592000
content-encoding: gzip
server: Caddy
x-content-type-options: nosniff
```
<!-- capture: both lists, their order, and Caddy's Alt-Svc value -->

- Both speak **HTTP/2** (curl negotiated it by ALPN; HTTP/2 header names are lower case) and both compressed the 582-byte page with **gzip**, the one encoding this request accepts.
- Caddy adds **`alt-svc: h3=":8380"`**: it serves HTTP/3 on UDP 8380 too, by default, and tells the client so. nginx would need `listen 443 quic;` and its own `Alt-Svc` header ([[http2-and-http3]]); the node's curl has no HTTP/3 to try either.
- nginx names its version in `server`; Caddy says only `Caddy`. `server_tokens off` hides nginx's version ([[hardening-nginx]]).

**A missing file:**

```console runnable
$ for u in https://www.example.test/nothing https://www.example.test:8380/nothing; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null -w "%{http_code} %{size_download} bytes\n" $u; done
404 153 bytes
404 0 bytes
```
<!-- capture: nginx's page size (it carries the version), and Caddy's empty body -->

nginx answers with its small HTML error page, Caddy with an empty body. Both servers let you choose: `error_page` in nginx, a `handle_errors` block in Caddy.

**What the API sees:**

```console runnable
$ for u in https://www.example.test/api/orders https://www.example.test:8380/api/orders; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem $u | jq -c '{path, host: .headers.Host, xff: .headers["X-Forwarded-For"], proto: .headers["X-Forwarded-Proto"], via: .headers.Via}'; done
{"path":"/orders","host":"www.example.test","xff":"127.0.0.1","proto":"https","via":null}
{"path":"/orders","host":"www.example.test:8380","xff":"127.0.0.1","proto":"https","via":"2.0 Caddy"}
```
<!-- capture: the two objects; Caddy's Via carries the client's HTTP version, 2.0 here -->

The same path and forwarded headers, two differences. nginx's `$host` is the name without the port, while Caddy passes the client's `Host` as it came, port included: an application that builds absolute links from `Host` sees `:8380`. And Caddy's `Via` names the client's protocol, HTTP/2 here, although the request to labapp was HTTP/1.1.

**A sick back end.** app2's health page starts answering 503; its API still works:

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until [ "$(for j in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem https://www.example.test:8380/api/ | jq -r .app; done | grep -c app2)" = 0 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done
$ for u in https://www.example.test/api/ https://www.example.test:8380/api/; do echo "$u $(for j in 1 2 3 4; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem $u | jq -r .app; done | sort | uniq -c | awk '{print $2 "x" $1}' | paste -sd ' ' -)"; done
https://www.example.test/api/ app1x2 app2x2
https://www.example.test:8380/api/ app1x4
$ nlab well app2
app2: /health answers 200
```
<!-- capture: Caddy's four answers all from app1, nginx's split two and two -->

Caddy took app2 out within one check interval; open source nginx cannot see `/health` and keeps sending app2 half the requests. If app2 refused connections, both would route around it: nginx with `proxy_next_upstream` and `max_fails`, Caddy with `lb_try_duration` and `fail_duration`. If it answered 502 or 503 instead, nginx's `proxy_next_upstream ... http_502 http_503` would retry on app1, while Caddy would pass the 503 on: it retries only when a back end cannot be reached or a request fails, and counts a status as a failure only with `unhealthy_status`.

## Memory and speed, honestly

Memory first, at rest:

```console runnable
$ ps -C nginx,caddy -o rss=,nlwp=,args=
  4120   1 nginx: master process /usr/sbin/nginx -c /etc/nginx/nginx.conf
  6312   1 nginx: worker process
  6288   1 nginx: worker process
 52840  12 caddy run --config /home/learner/lab/Caddyfile --adapter caddyfile
```
<!-- capture: one worker line per CPU the host has; the RSS of each and Caddy's thread count -->

- **`rss`** is the resident memory in KiB, **`nlwp`** the number of threads.
- nginx is a master and one single-threaded worker per CPU, a few MiB each; part of each worker's RSS is shared with the others, so adding the lines overstates the total.
- Caddy is one process with a dozen threads and tens of MiB: the Go runtime and its garbage-collected heap, every module compiled in, and the certificate cache. Each nginx process is a fraction of that; how the totals compare depends on how many workers the host gives nginx, and on counting shared pages once.

Then speed, with `h2load` against the static page, 5,000 requests over 10 connections. h2load does not check certificates, so Pebble's root is not needed:

```console runnable
$ for u in https://www.example.test/ https://www.example.test:8380/; do echo "== $u"; h2load -n 5000 -c 10 $u 2>&1 | grep -E '^(finished in|requests:|status codes:)'; done
== https://www.example.test/
finished in 402.18ms, 12432.24 req/s, 8.01MB/s
requests: 5000 total, 5000 started, 5000 done, 5000 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 5000 2xx, 0 3xx, 0 4xx, 0 5xx
== https://www.example.test:8380/
finished in 711.52ms, 7027.17 req/s, 4.61MB/s
requests: 5000 total, 5000 started, 5000 done, 5000 succeeded, 0 failed, 0 errored, 0 timeout
status codes: 5000 2xx, 0 3xx, 0 4xx, 0 5xx
```
<!-- capture: the two runs; the numbers vary with the host and from run to run -->

Run it two or three times and the numbers move: the client and both servers share the same few CPUs, on a machine that is doing other work. Read such a run for its order of magnitude and its errors, never as a ranking, and never put a speed in a check. The API path would measure labapp, a small Python server, more than either proxy. [[performance-tuning]] is how to measure nginx properly.

Published comparisons say little more, and each needs its context:

- **tjll.net, 2022**, an independent blog: Caddy 2.5.2 against nginx on two 4-core cloud machines. As a reverse proxy at 200 clients, tuned nginx served about 19,300 requests a second against Caddy's 15,000, and default nginx less than both, since its `worker_processes` was 1. At 1,000 clients default nginx failed 72.59% of requests, and at 10,000 even tuned nginx failed 98.55%, while Caddy failed none but slowed to a median of 1.2 seconds. The author's summary: "Nginx will fail by refusing or dropping connections, Caddy will fail by slowing everything down", and "Caddy's default configuration is good." Old versions, one workload.
- **tako.sh, 2026**, by the makers of a competing proxy: HTTPS on 2 vCPUs shared by the load generator, the proxy and the app, nginx 1.24.0 against Caddy 2.11.3. At 20,000 connections nginx served 10,991 requests a second at 262 MiB peak memory, Caddy 1,271 at 1,534 MiB with 7.51% client errors. A saturated machine, an old nginx, and a vendor with a stake.

Taken together: nginx uses less memory and holds more throughput at the extremes; Caddy's defaults are good and its overload behaviour differs. For most sites, both are far faster than the application behind them.

## When to pick which

Pick **Caddy** when:

- HTTPS should take no work: many names, certificates that renew themselves, internal services on the local CA, and **on-demand TLS** for names you do not know in advance, such as customers' own domains on a SaaS platform;
- programs change the configuration: a platform or a development environment that adds sites and upstreams through the **admin API**;
- active health checks and a short, readable configuration matter more than fine control, and you do not want NGINX Plus;
- memory-safe code at the edge is a requirement.

Pick **nginx** when:

- you need what Caddy has only as plugins: a **proxy cache**, **TCP and UDP proxying**, mature **rate limiting**, or a module such as njs;
- traffic is very high or memory is tight, and you want a server that is small per connection and fails fast under overload;
- the configuration lives in files reviewed in Git, tested with `nginx -t` and applied by reload, with the knobs (buffers, timeouts, retries) spelled out;
- the ecosystem counts: people who know it, Kubernetes ingress controllers, distributions, commercial support and NGINX Plus.

They also work together: Caddy terminating TLS for customers' domains in front of an nginx cache, or nginx in front with Caddy serving one service that wants on-demand certificates. [[choosing-a-web-server-or-proxy]] weighs all the servers of this part together.

```mistakes
- **Comparing configurations by line count alone.** Caddy's short file relies on defaults; know them, as you know nginx's, or a missing retry surprises you.
- **Expecting the same `Host` at the back end.** nginx's `$host` drops the port; Caddy passes the client's `Host` with it.
- **Believing a benchmark from a laptop or a vendor.** Note versions, hardware, who ran it and what they sell; run your own on your traffic.
- **Assuming nginx sees `/health`.** Only NGINX Plus has active checks.
```

## Practice

```quiz
id: fd-defaults
question: "Which of these did the Caddy front door get without a line, and the nginx one only with lines?"
options:
  - "Retries and passive health checks"
  - text: "The HTTP to HTTPS redirect, and the Host and X-Forwarded-* headers to the back end"
    correct: true
  - "A proxy cache"
  - "Round robin balancing"
explain: "nginx has retries and passive checks on by default, Caddy off; Caddy redirects and forwards headers by default, nginx needs them written."
```

```quiz
id: fd-host
question: "A client asks for `https://www.example.test:8380/api/orders`. What Host does the back end behind Caddy see?"
options:
  - "www.example.test"
  - text: "www.example.test:8380, the client's Host as it came"
    correct: true
  - "127.0.0.1:8081"
  - "api"
explain: "nginx's proxy_set_header Host $host sends the name without the port."
```

```quiz
id: fd-sick
question: "app2's /health answers 503 while its API pages answer 200. What do the two front doors do?"
options:
  - "Both leave app2 out"
  - "Both keep sending to app2"
  - text: "Caddy leaves it out after an active check; open source nginx keeps sending it half the requests"
    correct: true
  - "nginx leaves it out after max_fails"
explain: "max_fails counts failed requests, and none failed. Active checks are NGINX Plus only."
```

```quiz
id: fd-memory
question: "Which statement about memory and speed is fair?"
options:
  - "Caddy is faster than nginx, because Go is compiled"
  - "nginx is always faster, by about ten times"
  - text: "nginx uses less memory and holds more at extreme load; for most sites both are much faster than the application behind them"
    correct: true
  - "They are identical, since both use epoll"
explain: "Published runs differ with versions, tuning and hardware; one independent run found nginx failing by refusing connections and Caddy by slowing down."
```

```quiz
id: fd-pick
question: "A SaaS lets each customer point their own domain at it, and must serve HTTPS for names it learns only when the first request arrives. Which server fits that part best?"
options:
  - text: "Caddy, with on-demand TLS behind an ask endpoint"
    correct: true
  - "nginx, with acme_certificate listing every domain"
  - "nginx with proxy_cache"
  - "Either; both get certificates during the handshake by default"
explain: "nginx's ACME module issues for names in its configuration; Caddy's on-demand TLS issues during the first handshake, if the ask endpoint allows it."
```

```task
id: fd-shop
title: Match a Caddy front door to nginx's
goal: |
  The setup replaced nginx's front door with one for `shop.example.test`, in `/etc/nginx/conf.d/front.conf`: Pebble's certificate on 443, the redirect from 80, the files in `/home/learner/lab/site`, `/v1/` passed to app1 and app2 with `least_conn` and the prefix removed, gzip, and the header `Referrer-Policy: no-referrer`. nginx also passes Caddy's ACME challenges for that name to `127.0.0.1:8381`. Read it.

  Write `/home/learner/lab/Caddyfile` for **`shop.example.test:8380`** that matches it, and start Caddy with it:

  - a certificate from Pebble (directory `https://localhost:14000/dir`, API root `/etc/nlab/pebble/pebble.minica.pem`), over HTTP-01 through nginx's port 80;
  - the same page at `/` as nginx, compressed when the client accepts gzip;
  - `Referrer-Policy: no-referrer` on the pages and on the API's answers;
  - `/v1/` passed to app1 and app2 with the prefix removed and the `least_conn` policy;
  - and, which this nginx cannot do, active checks on `/health`.
hints:
  - "Start from this lesson's Caddyfile: the same global block and `tls` block, with the new site address."
  - "`header Referrer-Policy no-referrer`, `encode`, `root * /home/learner/lab/site`."
  - "`handle_path /v1/* { reverse_proxy 127.0.0.1:8081 127.0.0.1:8082 { lb_policy least_conn; health_uri /health } }`, written on separate lines, and `handle { file_server }`."
setup: |
  @include shared/front-site.sh
  nlab backends 2 > /dev/null
  @include shared/pebble-up.sh
  @include shared/acme-module.sh
  sudo tee /etc/nginx/conf.d/front.conf > /dev/null <<'EOF'
  resolver 127.0.0.1:8053;

  acme_issuer pebble {
      uri                     https://localhost:14000/dir;
      ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
      profile                 default;
      accept_terms_of_service;
  }

  acme_shared_zone zone=ngx_acme_shared:1M;

  upstream shop_api {
      zone shop_api 64k;
      least_conn;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location /.well-known/acme-challenge/ {
          proxy_pass http://127.0.0.1:8381;
          proxy_set_header Host $host;
      }

      location / {
          return 308 https://$host$request_uri;
      }
  }

  server {
      listen 443 ssl;
      http2 on;
      server_name shop.example.test;

      acme_certificate pebble;
      ssl_certificate       $acme_certificate;
      ssl_certificate_key   $acme_certificate_key;
      ssl_certificate_cache max=2;

      gzip on;
      add_header Referrer-Policy no-referrer always;

      root /home/learner/lab/site;

      location /v1/ {
          proxy_pass http://shop_api/;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
      }
  }
  EOF
  sudo nginx -t > /dev/null 2>&1 && sudo nginx -s reload
checks:
  - name: Caddy's certificate is issued by Pebble's intermediate
    run: |
      p=$(curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem https://localhost:15000/intermediates/0 2>&1 | openssl x509 -noout -subject 2>&1 | sed -n 's/.*CN *= *//p')
      s=$(echo | timeout 10 openssl s_client -connect 127.0.0.1:8380 -servername shop.example.test 2>/dev/null | openssl x509 -noout -issuer 2>&1 | sed -n 's/.*CN *= *//p')
      if [ -n "$p" ] && [ "$s" = "$p" ]; then echo "issued by Pebble"; else echo "served issuer: ${s:-none}; Pebble's intermediate: ${p:-unknown}"; fi
    expect: issued by Pebble
    within: 90
  - name: The same page as nginx at /
    run: |
      r=$(mktemp); curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o "$r" https://localhost:15000/roots/0 2>&1
      a=$(curl -sS -m 10 --cacert "$r" https://shop.example.test/ 2>&1 | md5sum); b=$(curl -sS -m 10 --cacert "$r" https://shop.example.test:8380/ 2>&1 | md5sum); rm -f "$r"
      if [ "$a" = "$b" ]; then echo same page; else echo "the pages differ"; fi
    expect: same page
    within: 90
  - name: The page is compressed for a client that accepts gzip
    run: |
      curl -sS -m 10 -k -H 'Accept-Encoding: gzip' -D - -o /dev/null https://shop.example.test:8380/ 2>&1 | tr -d '\r' | grep -i '^content-encoding' | tr 'A-Z' 'a-z'
    expect: "content-encoding: gzip"
    within: 30
  - name: Referrer-Policy on a page and on a proxied answer
    run: |
      for p in / /v1/x; do curl -sS -m 10 -k -D - -o /dev/null https://shop.example.test:8380$p 2>&1 | tr -d '\r' | grep -ci '^referrer-policy: no-referrer$'; done | paste -sd ' ' -
    expect: 1 1
    within: 30
  - name: /v1/orders reaches the back ends as /orders, least_conn, with active checks on /health
    run: |
      path=$(curl -sS -m 10 -k https://shop.example.test:8380/v1/orders 2>&1 | jq -r '.path' 2>&1)
      conf=$(curl -sS -m 10 localhost:2019/config/ 2>&1 | jq -r '[.. | objects | select(.handler? == "reverse_proxy")] | if length == 0 then "no reverse_proxy" else .[0] | "\(.load_balancing.selection_policy.policy // "random") \(.health_checks.active.uri // .health_checks.active.path // "no-active-checks")" end' 2>&1)
      echo "$path $conf"
    expect: /orders least_conn /health
    within: 30
  - name: app1 and app2 both answer /v1/
    run: |
      for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -k https://shop.example.test:8380/v1/ 2>&1 | jq -r '.app' 2>&1; done | sort -u | paste -sd ' ' -
    expect: app1 app2
    within: 30
solution: |
  tee ~/lab/Caddyfile > /dev/null <<'EOF'
  {
      http_port 8381
      skip_install_trust
      acme_ca https://localhost:14000/dir
      acme_ca_root /etc/nlab/pebble/pebble.minica.pem
  }

  shop.example.test:8380 {
      tls {
          issuer acme {
              disable_tlsalpn_challenge
              profile default
          }
      }
      encode
      header Referrer-Policy no-referrer
      root * /home/learner/lab/site

      handle_path /v1/* {
          reverse_proxy 127.0.0.1:8081 127.0.0.1:8082 {
              lb_policy least_conn
              health_uri /health
          }
      }
      handle {
          file_server
      }
  }
  EOF
  nlab start caddy ~/lab/Caddyfile
```

## How others do it

The same front door, static files, a balanced API with health checks, HTTPS from an ACME CA, compression and a security header, in the other servers of this part, one line each:

| Server | The same front door | Pick it when |
| --- | --- | --- |
| **Apache httpd** | `mod_md` (`MDomain`) for ACME certificates, `DocumentRoot` for the files, `ProxyPass "/api/" "balancer://api/"` with `mod_proxy_balancer` and active checks from `mod_proxy_hcheck`, `mod_deflate`, and `Header always set X-Content-Type-Options nosniff` | per-directory configuration, `.htaccess` or modules such as mod_php matter ([[apache-httpd-compared]]) |
| **HAProxy** | Not a file server, so the site stays on a web server behind it; `balance roundrobin` with `check` on each `server` for active checks, `compression` and `http-response set-header`; certificates from an outside ACME client, or the experimental `acme` section of 3.2 and later (HTTP-01 only) | load balancing at high rates, TCP and HTTP, with detailed health checks and statistics ([[haproxy-compared]]) |
| **Traefik** | Not a file server either; a router with an ACME certificate resolver, a service whose load balancer has a `healthCheck`, and the `compress` and `headers` middlewares | routes come and go with containers, found from Docker labels or Kubernetes resources ([[traefik-compared]]) |
| **Envoy** | Not a file server, and no ACME client: certificates arrive as files or through SDS from a tool such as cert-manager; a cluster with health checks and outlier detection, the compressor filter, and `response_headers_to_add` | a service mesh or API gateway driven by a control plane ([[envoy-compared]]) |

Caddy's place among them: like nginx and Apache httpd, a web server and a proxy in one; unlike open source nginx, active health checks and certificates with no configuration; unlike all of them, automatic HTTPS as the default rather than an option. [[forks-and-relatives]] and [[cdns-and-cloud-load-balancers]] cover the rest of the field, and [[choosing-a-web-server-or-proxy]] puts it together.
