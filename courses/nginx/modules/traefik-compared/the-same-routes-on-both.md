---
id: the-same-routes-on-both
title: "The same routes on both, and when to pick Traefik"
summary: "One host built on both servers: plain HTTP redirected to HTTPS, /api/ rate limited and stripped on its way to two health-checked back ends, /admin behind basic auth from one htpasswd file, and everything else split 90/10 between the stable pair and a canary. Read the two configurations side by side, compare their behaviour with curl by status codes, headers, which back end answered and ratios in ranges, then name what Traefik leaves out (files, a cache, FastCGI) and what its Yaegi and Wasm plugins add, decide when Traefik is the better pick and when nginx is, and see how Apache httpd, HAProxy, Caddy and Envoy would build the same routes."
minutes: 45
objectives:
  - "Build the same HTTPS host with a redirect, a stripped and rate-limited API, basic auth and a 90/10 canary on nginx and on Traefik"
  - "Map each nginx directive of the build to the Traefik setting that does the same job"
  - "Compare the two by status codes, headers, which back end answered and ratios in ranges, and explain each difference"
  - "Name what Traefik does not do (static files, caching, FastCGI) and what plugins can add"
  - "Decide when to pick Traefik, when nginx, and when both, and say how Apache httpd, HAProxy, Caddy and Envoy would build the same routes"
sources:
  - title: "Traefik: entry points"
    url: https://doc.traefik.io/traefik/reference/install-configuration/entrypoints/
  - title: "Traefik: HTTP services"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Traefik: RateLimit"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ratelimit/
  - title: "Traefik: extend Traefik (plugins)"
    url: https://doc.traefik.io/traefik/extend/extend-traefik/
  - title: "Traefik Hub API Gateway: HTTP Cache middleware"
    url: https://doc.traefik.io/traefik-hub/api-gateway/reference/routing/http/middlewares/ref-httpcache
  - title: "nginx: ngx_http_split_clients_module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "Apache httpd: mod_proxy (BalancerMember parameters)"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
  - title: "HAProxy: basic authentication"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/security/authentication/basic-authentication/
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Envoy: basic auth filter"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/basic_auth_filter
---

## The routes

One host, `api.example.test`, with five rules:

1. Plain HTTP is redirected to HTTPS.
2. `/api/...` goes to `app1` and `app2` with `/api` removed, at most 5 requests a second per client with a burst of 10, and a sick server is left out.
3. `/admin` asks for a password from `~/lab/admin.htpasswd`.
4. Everything else goes 90 % to the pair and 10 % to a canary, `app3`.
5. HTTPS uses a lab-CA certificate.

nginx serves them on ports 80 and 443, Traefik on 8480 and 8443. Three back ends, the certificate and the password file first:

```sh runnable
nlab backends 3
nlab cert api.example.test
printf '%s\n' lab-pass | htpasswd -i -c ~/lab/admin.htpasswd admin
chmod 644 ~/lab/admin.htpasswd
```

## nginx

```sh runnable
@include shared/nginx-site.sh
```

Every part has been taught in its own module; here they meet:

- **`upstream api`** and **`upstream canary`**: the stable pair and the canary ([[upstreams-and-load-balancing]]).
- **`split_clients $request_id $site_pool { 10% canary; * api; }`**: in the `http` context, hash `$request_id`, a random value per request, with MurmurHash2 into percentages; 10 % of hashes set `$site_pool` to `canary`, the rest (`*`) to `api`. Hashing the client's address or a cookie instead would keep each client on one side.
- **`limit_req_zone $binary_remote_addr zone=perip:10m rate=5r/s;`**: a zone counting requests per client address at 5 a second ([[rate-and-connection-limits]]).
- **`return 301 https://$host$request_uri;`**: the whole port 80 server is a redirect.
- **`listen 443 ssl;`**, **`ssl_certificate`** and **`ssl_certificate_key`**: TLS with the lab certificate, read by the master as root at start.
- **`proxy_set_header`** at server level: every location inherits the three, since none sets its own. `Host $host` passes the client's host, and the two `X-Forwarded-` headers tell the back end the client and the scheme.
- **`location /api/`** with **`limit_req zone=perip burst=10 nodelay;`**, **`limit_req_status 429;`** and **`proxy_pass http://api/;`**: limit, then strip `/api` by replacing the matched `/api/` with `/`.
- **`location /admin`** with **`auth_basic`** and **`auth_basic_user_file`**: the password ([[access-control-and-auth]]).
- **`location /`** with **`proxy_pass http://$site_pool;`**: the variable names an `upstream` group, so nginx looks it up among its groups without a resolver.

Open-source nginx has no active health check, so the pair has none; passive `max_fails=1 fail_timeout=10s` applies by default.

## Traefik

The install configuration adds the redirect to the `web` entry point; it needs a restart, which `nlab start` does:

```sh runnable
@include shared/traefik-redirect.sh
```

- **`entryPoints.web.http.redirections.entryPoint`** with **`to: websecure`** and **`scheme: https`**: every request on `web` gets a redirect to the same URL on `websecure`'s port. `scheme: https` is the default, written out here to be read; `permanent` defaults to `true`. Traefik answers from a redirect router of its own on `web`, whose priority defaults to `MaxInt-1` (`9223372036854775806` on a 64-bit build), above any rule length, so no route on `web` is reached.

Then the routes:

```sh runnable
cat > ~/lab/traefik/dynamic/site.yml <<'EOF'
tls:
  certificates:
    - certFile: /home/learner/lab/certs/api.example.test.crt
      keyFile: /home/learner/lab/certs/api.example.test.key
http:
  routers:
    api:
      entryPoints: [websecure]
      rule: "Host(`api.example.test`) && PathPrefix(`/api/`)"
      middlewares: [api-limit, strip-api]
      service: api
      tls: {}
    admin:
      entryPoints: [websecure]
      rule: "Host(`api.example.test`) && PathPrefix(`/admin`)"
      middlewares: [admin-auth]
      service: api
      tls: {}
    site:
      entryPoints: [websecure]
      rule: "Host(`api.example.test`)"
      service: site
      tls: {}
  middlewares:
    api-limit:
      rateLimit:
        average: 5
        burst: 10
    strip-api:
      stripPrefix:
        prefixes: [/api]
    admin-auth:
      basicAuth:
        usersFile: /home/learner/lab/admin.htpasswd
        realm: admin
  services:
    api:
      loadBalancer:
        healthCheck:
          path: /health
          interval: 2s
          timeout: 1s
        servers:
          - url: "http://127.0.0.1:8081"
          - url: "http://127.0.0.1:8082"
    canary:
      loadBalancer:
        servers:
          - url: "http://127.0.0.1:8083"
    site:
      weighted:
        services:
          - name: api
            weight: 9
          - name: canary
            weight: 1
EOF
```

Three routers for one host: `api` (47 characters) and `admin` (48) are longer than `site` (24), so they are tried first and `site` takes the rest, as `location /` does in nginx. `rateLimit` has no `period`, so it is the default, one second. The rest you met in the earlier lessons.

Side by side, job by job:

| Job | nginx | Traefik |
| --- | --- | --- |
| HTTP to HTTPS | a port 80 `server` with `return 301` | `http.redirections` on the entry point (install configuration) |
| Certificate | `ssl_certificate` in the `server` | `tls.certificates` in the pool, `tls: {}` on each router |
| Pick the path | `location /api/`, `/admin`, `/` | three routers, ordered by rule length |
| Strip `/api` | the URI in `proxy_pass http://api/;` | StripPrefix |
| Rate limit | `limit_req_zone`, `limit_req`, `limit_req_status 429` | RateLimit |
| Password | `auth_basic`, `auth_basic_user_file` | BasicAuth, the same file |
| Health | passive only (`max_fails`, `fail_timeout`) | `healthCheck` on the service |
| 90/10 | `split_clients` and `proxy_pass http://$site_pool;` | a `weighted` service |
| Apply a change | `nginx -t`, then `nginx -s reload` | save the file; the provider applies it |

## Comparing behaviour

Wait for both, then check each rule.

```console runnable
$ i=0; until curl -sS -m 10 https://api.example.test:8443/api/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for u in http://api.example.test/x http://api.example.test:8480/x; do curl -sS -m 10 -o /dev/null -w "%{http_code} %{redirect_url}\n" "$u"; done
301 https://api.example.test/x
301 https://api.example.test:8443/x
```
<!-- capture: both redirect with 301; Traefik's target keeps websecure's port 8443 -->

**The redirect.** Both 301. Traefik took the port from the `websecure` entry point; nginx's `https://$host` has none, which is right for the real 443. A POST would get 301 from nginx's `return 301` and 308 from Traefik's redirection, which keeps the method.

```console runnable
$ for b in https://api.example.test https://api.example.test:8443; do printf '%-30s' "$b"; for i in 1 2 3 4; do curl -sS -m 10 "$b/api/users" | jq -r '"\(.app)\(.path)"'; done | tr '\n' ' '; echo; done
https://api.example.test      app1/users app2/users app1/users app2/users
https://api.example.test:8443 app1/users app2/users app1/users app2/users
$ for b in https://api.example.test https://api.example.test:8443; do curl -sS -m 10 "$b/api/users" | jq -c '.headers | {host: .Host, proto: .["X-Forwarded-Proto"], prefix: .["X-Forwarded-Prefix"]}'; done
{"host":"api.example.test","proto":"https","prefix":null}
{"host":"api.example.test:8443","proto":"https","prefix":"/api"}
```
<!-- capture: both alternate app1 and app2 and strip /api to /users; nginx sends Host without a port and no prefix header, Traefik keeps the port and adds X-Forwarded-Prefix -->

**The API.** Both balance and strip the same. The back ends see two differences: `Host` (nginx sends `$host`, the name alone; Traefik passes the client's header, port included) and `X-Forwarded-Prefix`, which only StripPrefix adds.

```console runnable
$ for b in https://api.example.test https://api.example.test:8443; do printf '%-30s' "$b"; curl -sS -m 10 -o /dev/null -w '%{http_code} ' "$b/admin"; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u admin:lab-pass "$b/admin"; done
https://api.example.test      401 200
https://api.example.test:8443 401 200
```
<!-- capture: 401 without a password and 200 with it, on both -->

**The password.** The same file, the same result.

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 -u admin:lab-pass https://api.example.test:8443/admin | jq -r .app; done | sort -u)" = app1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.5; done
$ for b in https://api.example.test https://api.example.test:8443; do printf '%-30s' "$b"; for i in 1 2 3 4 5 6; do curl -sS -m 10 -u admin:lab-pass "$b/admin" | jq -r .app; done | tr '\n' ' '; echo; done
https://api.example.test      app1 app2 app1 app2 app1 app2
https://api.example.test:8443 app1 app1 app1 app1 app1 app1
$ nlab well app2
app2: /health answers 200
```
<!-- capture: nginx keeps sending to app2; Traefik sends only to app1 -->

**Health.** `/admin` reaches the same `api` pair and has no rate limit, so it is the place to watch. Traefik's check took `app2` out; nginx, whose checks are passive, keeps sending, because `app2` still answers requests. With `app2` dead instead, both would avoid it, nginx after the first failed attempt.

```console runnable
$ for b in https://api.example.test https://api.example.test:8443; do printf '%-30s' "$b"; for i in $(seq 20); do curl -sS -m 10 --interface 127.0.0.3 -o /dev/null -w '%{http_code}\n' "$b/api/x"; done | sort | uniq -c | tr -s ' \n' ' '; echo; done
https://api.example.test       11 200 9 429
https://api.example.test:8443  12 200 8 429
```
<!-- capture: each lets 11 or a few more of 20 through and refuses the rest with 429; the counts vary with timing -->

**The rate limit.** Both let through the first request and the burst of 10, plus one for each fifth of a second the twenty requests took, then answer 429; the counts move a little from run to run. Only Traefik's 429 says `Retry-After`. Requests from 127.0.0.3 are a separate client to both, so the earlier requests from 127.0.0.1 do not count.

```console runnable
$ for b in https://api.example.test https://api.example.test:8443; do printf '%-30s' "$b"; for i in $(seq 200); do curl -sS -m 10 -o /dev/null -D - "$b/" | tr -d '\r' | sed -n 's/^x-app: //Ip'; done | sort | uniq -c | tr -s ' \n' ' '; echo; done
https://api.example.test       92 app1 89 app2 19 app3
https://api.example.test:8443  90 app1 90 app2 20 app3
```
<!-- capture: app3 answers about 20 of 200 on both (between 5 and 50; nginx's count varies more than Traefik's), and app1 and app2 share the rest -->

**The canary.** The `I` flag in `s/^x-app: //Ip` makes `sed` ignore case: Traefik answers HTTPS clients over HTTP/2 (its default ALPN offers `h2`), and HTTP/2 writes every header name in lower case, `x-app`; nginx's `listen 443 ssl` without `http2 on` stays on HTTP/1.1 and passes `X-App` as the back end wrote it. Both send about a tenth to `app3`. nginx draws a random hash per request, so its count wanders around 20 from run to run; Traefik's weighted round robin follows a fixed order and lands on 20 or very near it. A check of a canary therefore tests a range, never an exact count. To keep a user on one side, nginx hashes something stable (`split_clients "${remote_addr}"`, or a cookie), and Traefik's `weighted` service takes a `sticky.cookie`.

## What Traefik does not do

Traefik is a reverse proxy and load balancer, and nothing else. Jobs nginx does that it leaves to others:

- **Static files.** No `root`, `try_files`, `sendfile` or `gzip_static`: the only pages it serves itself are the dashboard and its own errors. A site's files need a web server behind it ([[serving-static-content]]).
- **A cache.** No `proxy_cache`: every request reaches a back end ([[proxy-caching]]). Community plugins add one, and the commercial Traefik Hub API Gateway has an [HTTP Cache middleware](https://doc.traefik.io/traefik-hub/api-gateway/reference/routing/http/middlewares/ref-httpcache); in nginx it is built in.
- **FastCGI, uwsgi and SCGI.** Traefik speaks HTTP (and gRPC, WebSocket, TCP and UDP) to back ends, never FastCGI, so PHP-FPM needs nginx or another web server in front of it ([[fastcgi-uwsgi-and-scgi]]).
- **Scripting in the request path.** No njs or Lua; the nearest is a plugin.

**Plugins** fill some of the gaps. The [plugin catalog](https://plugins.traefik.io/) lists community middlewares and providers, which run in one of two ways: Go source run by **Yaegi**, a Go interpreter inside Traefik, which "support both middleware and provider functionality", and **WebAssembly** modules built on http-wasm from any language that compiles to Wasm, which "Currently supports middleware only". A plugin is declared in the install configuration, so adding one means a restart, and then used like a built-in middleware:

```yaml
experimental:
  plugins:
    example:
      moduleName: github.com/example/traefik-plugin-example
      version: v0.1.0
```

The docs warn that plugins "can change the behavior of Traefik in unforeseen ways": they run inside the proxy, interpreted, with the proxy's privileges. nginx's equivalent is a module, compiled C loaded with `load_module` ([[modules-and-building-from-source]]), or njs ([[njs-scripting]]).

## When to pick each

Pick **Traefik** when the routes change with the platform. Its providers read Docker labels, Kubernetes Ingress, Gateway API and its own CRDs (and, through its `kubernetesIngressNGINX` provider, Ingresses written for the retired ingress-nginx controller with many of their annotations, [[nginx-and-kubernetes]]), so a new container or deployment is routed without anyone writing a file or reloading anything ([[nginx-in-containers]]). Certificates from ACME, metrics per service, a dashboard and active health checks come built in, and middlewares cover the usual edge jobs in configuration alone.

Pick **nginx** when the server does more than route: it serves files, caches, talks FastCGI to PHP, streams TCP and UDP with the full set of `stream` modules, runs njs, or needs a third-party module. Its configuration language reaches further (variables, `map`, `split_clients`, `try_files`), its behaviour under load is well known after two decades, and it runs everywhere Traefik runs and many places it does not. Before choosing on speed, measure your own traffic on both ([[performance-tuning]]): both are fast enough for most sites, and many published comparisons come from a vendor of one of the servers.

Many systems run **both**: Traefik at the edge of a container platform, routing to services, and nginx inside some of those services, serving files and talking to PHP-FPM. [[choosing-a-web-server-or-proxy]] weighs all the servers of this part together.

```mistakes
- **Comparing a canary by exact counts.** nginx's `split_clients` on `$request_id` is random; test a range.
- **Expecting the same `Host` at the back end.** nginx's `Host $host` drops the port; Traefik passes the client's header.
- **Watching health on a rate-limited path.** Polls trip the limit and look like failures; watch an unlimited route.
- **A redirect that drops the port in the lab.** `https://$host` is right on 443 and wrong on 8443.
- **Putting Traefik in front of PHP-FPM.** It does not speak FastCGI; keep a web server between them.
- **Installing a plugin as if it were configuration.** It is code that runs inside the proxy; review it, pin its version, and expect a restart.
```

## How others do it

The same five routes in the other servers of this part, one line each:

| Server | The same routes | Pick it when |
| --- | --- | --- |
| **Apache httpd** | a port 80 virtual host with `Redirect permanent`; `ProxyPass "/api/" "balancer://pair/"` strips the prefix; [`BalancerMember`](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html) lines with `loadfactor` 45, 45 and 10 make the canary and mod_proxy_hcheck's `hcmethod` and `hcuri` the active check; `AuthType Basic` reads the same htpasswd file; no request-rate limit in the box (mod_ratelimit limits bandwidth) | you need `.htaccess` or modules only it has ([[apache-httpd-compared]]) |
| **HAProxy** | `http-request redirect scheme https unless { ssl_fc }`; `http-request replace-path ^/api(/.*) \1`; `option httpchk GET /health` with `check` on each server; a `userlist` and [`http-request auth unless { http_auth(...) }`](https://www.haproxy.com/documentation/haproxy-configuration-tutorials/security/authentication/basic-authentication/); a stick table with `http_req_rate` and `http-request deny deny_status 429`; server `weight` 45, 45 and 10 | high request rates, TCP and HTTP, detailed health checks and stick tables ([[haproxy-compared]]) |
| **Caddy** | HTTPS and the redirect are automatic for a named site; `handle_path /api/*` strips the prefix; [`reverse_proxy`](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy) with `health_uri /health` and `lb_policy weighted_round_robin 45 45 10`; `basic_auth` with bcrypt hashes from `caddy hash-password`, not the apr1 file; no rate limit without a third-party module | automatic HTTPS and a short configuration matter most ([[caddy-compared]]) |
| **Envoy** | a route with `redirect: { https_redirect: true }` on the plain listener; `prefix_rewrite`, `weighted_clusters` 90/10 and cluster `health_checks`; the [`envoy.filters.http.basic_auth`](https://www.envoyproxy.io/docs/envoy/latest/configuration/http/http_filters/basic_auth_filter) filter, which reads SHA hashes only, and `envoy.filters.http.local_ratelimit`, which answers 429 | a service mesh or API gateway driven by a control plane ([[envoy-compared]]) |

Traefik's place among them: like Envoy and HAProxy it routes and serves no files, like Caddy it gets certificates by itself, and like Envoy under a control plane its routes usually come from the platform rather than from a file someone writes; unlike Envoy, it reads the platform itself, with no separate control plane to run.

## Practice

```quiz
id: sr-host
question: "Through the lesson's build, what does the back end see as Host for `https://api.example.test:8443/api/users` on Traefik and for `https://api.example.test/api/users` on nginx?"
options:
  - text: "Traefik: api.example.test:8443. nginx: api.example.test"
    correct: true
  - "api.example.test on both"
  - "Traefik: api. nginx: api.example.test"
  - "127.0.0.1:8081 on both"
explain: "Traefik passes the client's Host header (passHostHeader); nginx sends $host, which has no port."
```

```quiz
id: sr-canary-range
question: "A check sends 200 requests through nginx's `split_clients $request_id` with 10 % to the canary. What should it assert?"
options:
  - "Exactly 20 canary answers"
  - text: "A range around 20, such as 5 to 50"
    correct: true
  - "At least one canary answer in the first ten"
  - "That the canary answers every tenth request"
explain: "$request_id is random, so the count follows a binomial distribution; only a range is an invariant."
```

```quiz
id: sr-sick
question: "In the build, app2's /health starts answering 503 while its other pages still work. Who keeps sending /admin requests to app2?"
options:
  - "Both"
  - "Neither"
  - text: "nginx: it has only passive checks, and app2's answers succeed"
    correct: true
  - "Traefik: its health check only runs at start"
explain: "Traefik's healthCheck polls /health every 2 s and takes the server out of the api service."
```

```quiz
id: sr-lacks
question: "Which job can Traefik not do on its own?"
options:
  - "Redirect HTTP to HTTPS"
  - "Get certificates from an ACME CA"
  - text: "Pass PHP requests to PHP-FPM over FastCGI"
    correct: true
  - "Split traffic 90/10"
explain: "Traefik speaks HTTP, gRPC, WebSocket, TCP and UDP to back ends, not FastCGI. It also serves no static files and has no cache."
```

```quiz
id: sr-pick
question: "A team runs forty services on Kubernetes, adds and removes some every week, and wants each one routed with HTTPS as soon as it is deployed. Nothing serves static files at the edge. Which fits best?"
options:
  - text: "Traefik, reading the routes from Kubernetes resources"
    correct: true
  - "nginx with a configuration file edited by hand for each service"
  - "nginx with proxy_cache"
  - "Apache httpd with .htaccess"
explain: "Routes that follow the platform are Traefik's main strength. nginx fits here too through a controller, which generates its configuration from the same resources."
```

```task
id: sr-traefik-side
title: The Traefik side of the build
goal: |
  The setup built nginx's side exactly as in the lesson (`/etc/nginx/conf.d/site.conf`), three back ends with `app2` **sick**, the certificate `~/lab/certs/api.example.test.crt` with its key, and `~/lab/admin.htpasswd` (user `admin`, password `lab-pass`). Traefik runs with the lesson's install configuration (the redirect to `websecure` on 8443) and an empty routing folder.

  Write Traefik's routes for `api.example.test` on `websecure`, matching nginx's:

  - HTTPS with that certificate.
  - `/api/...` with `/api` stripped, at most 5 requests a second per client with a burst of 10 (429 above), to `app1` and `app2` with a health check on `/health` that leaves out the sick `app2`.
  - `/admin` behind basic auth from the htpasswd file, realm `admin`, to the same pair.
  - Everything else 90 % to the pair and 10 % to `app3`.
hints:
  - "One file with `tls.certificates`, three routers (`tls: {}` on each), three middlewares and three services, as in the lesson."
  - "The pair: `loadBalancer` with `healthCheck: {path: /health, interval: 2s}`. The split: a `weighted` service with the pair at 9 and `app3` at 1."
  - "Rule lengths decide: the `/api/` and `/admin` rules are longer than the Host-only one."
setup: |
  nlab backends 3 > /dev/null
  nlab sick app2 > /dev/null
  nlab cert api.example.test > /dev/null
  printf '%s\n' lab-pass | htpasswd -i -c /home/learner/lab/admin.htpasswd admin 2>/dev/null
  chmod 644 /home/learner/lab/admin.htpasswd
  @include shared/nginx-site.sh
  @include shared/traefik-redirect.sh
checks:
  - name: /api/users arrives as /users over HTTPS
    run: |
      r=$(curl -sS -m 10 https://api.example.test:8443/api/users 2>&1)
      printf '%s\n' "$r" | jq -r .path 2>/dev/null || printf '%s\n' "$r" | head -n 3
    expect: /users
    within: 30
  - name: The sick app2 gets no /api/ requests
    run: |
      for i in 1 2 3 4; do curl -sS -m 10 https://api.example.test:8443/api/x 2>&1 | jq -r .app 2>&1; done | sort -u | tr '\n' ' '
    expect: app1
    within: 60
  - name: /admin answers 401 with realm admin, then 200 with the password
    run: |
      h=$(curl -sS -m 10 -o /dev/null -D - https://api.example.test:8443/admin 2>&1 | tr -d '\r')
      { printf '%s\n' "$h" | head -n 1 | cut -d' ' -f2; printf '%s\n' "$h" | grep -i '^www-authenticate:' | cut -d' ' -f2-; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -u admin:lab-pass https://api.example.test:8443/admin 2>&1; } | tr '\n' ' '
    expect: '401 Basic realm="admin" 200'
    within: 30
  - name: 30 quick /api/ requests from one address get 200 and 429
    run: |
      for i in $(seq 30); do curl -sS -m 10 --interface 127.0.0.7 -o /dev/null -w '%{http_code}\n' https://api.example.test:8443/api/x 2>&1; done | sort -u | tr '\n' ' '
    expect: 200 429
    within: 30
  - name: About a tenth of / goes to app3
    run: |
      n=0; i=0; while [ $i -lt 100 ]; do a=$(curl -sS -m 10 -o /dev/null -D - https://api.example.test:8443/ 2>&1 | tr -d '\r' | sed -n 's/^x-app: //Ip'); [ "$a" = app3 ] && n=$((n+1)); i=$((i+1)); done
      if [ $n -ge 4 ] && [ $n -le 20 ]; then echo ok; else echo "app3 answered $n of 100"; fi
    expect: ok
    within: 30
solution: |
  cat > ~/lab/traefik/dynamic/site.yml <<'EOF'
  tls:
    certificates:
      - certFile: /home/learner/lab/certs/api.example.test.crt
        keyFile: /home/learner/lab/certs/api.example.test.key
  http:
    routers:
      api:
        entryPoints: [websecure]
        rule: "Host(`api.example.test`) && PathPrefix(`/api/`)"
        middlewares: [api-limit, strip-api]
        service: api
        tls: {}
      admin:
        entryPoints: [websecure]
        rule: "Host(`api.example.test`) && PathPrefix(`/admin`)"
        middlewares: [admin-auth]
        service: api
        tls: {}
      site:
        entryPoints: [websecure]
        rule: "Host(`api.example.test`)"
        service: site
        tls: {}
    middlewares:
      api-limit:
        rateLimit:
          average: 5
          burst: 10
      strip-api:
        stripPrefix:
          prefixes: [/api]
      admin-auth:
        basicAuth:
          usersFile: /home/learner/lab/admin.htpasswd
          realm: admin
    services:
      api:
        loadBalancer:
          healthCheck:
            path: /health
            interval: 2s
            timeout: 1s
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
      canary:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8083"
      site:
        weighted:
          services:
            - name: api
              weight: 9
            - name: canary
              weight: 1
  EOF
```

```task
id: sr-quarter-canary
title: A quarter to the canary, on both
goal: |
  The setup started three back ends and Traefik as in the first lesson (`web` on 8480, no redirect), with an empty routing folder.

  Send plain-HTTP requests for `shop.example.test` **25 %** to `app3` and the rest to `app1` and `app2`, on both servers:

  - nginx on port 80, in `/etc/nginx/conf.d/shop.conf`, choosing per request with `split_clients`.
  - Traefik on 8480, with a weighted service.
hints:
  - "nginx: `upstream shop_stable` (8081, 8082), `upstream shop_canary` (8083), `split_clients $request_id $shop_pool { 25% shop_canary; * shop_stable; }`, and `proxy_pass http://$shop_pool;` in the server for shop.example.test. The lesson's `site.conf` already has groups named `api` and `canary`, and two `upstream` blocks with one name fail `nginx -t`."
  - "Traefik: a `weighted` service with the pair at weight 3 and `app3` at weight 1."
  - "Count with `for i in $(seq 100); do curl -sS -m 10 -o /dev/null -D - http://shop.example.test/ | tr -d '\\r' | sed -n 's/^x-app: //Ip'; done | sort | uniq -c`."
setup: |
  nlab backends 3 > /dev/null
  @include shared/traefik-on-8480.sh
checks:
  - name: nginx sends 200 requests about 25 % to app3
    run: |
      n=0; o=0; i=0; while [ $i -lt 200 ]; do a=$(curl -sS -m 10 -o /dev/null -D - http://shop.example.test/ 2>&1 | tr -d '\r' | sed -n 's/^x-app: //Ip'); case "$a" in app3) n=$((n+1)) ;; app1|app2) ;; *) o=$((o+1)) ;; esac; i=$((i+1)); done
      if [ $o -eq 0 ] && [ $n -ge 25 ] && [ $n -le 80 ]; then echo ok; else echo "app3 answered $n of 200, $o answers came from no back end"; fi
    expect: ok
    within: 30
  - name: Traefik sends 100 requests about 25 % to app3
    run: |
      n=0; o=0; i=0; while [ $i -lt 100 ]; do a=$(curl -sS -m 10 -o /dev/null -D - http://shop.example.test:8480/ 2>&1 | tr -d '\r' | sed -n 's/^x-app: //Ip'); case "$a" in app3) n=$((n+1)) ;; app1|app2) ;; *) o=$((o+1)) ;; esac; i=$((i+1)); done
      if [ $o -eq 0 ] && [ $n -ge 15 ] && [ $n -le 35 ]; then echo ok; else echo "app3 answered $n of 100, $o answers came from no back end"; fi
    expect: ok
    within: 30
  - name: Each server uses app1, app2 and app3
    run: |
      for p in 80 8480; do printf '%s ' "$p"; for i in $(seq 40); do curl -sS -m 10 -o /dev/null -D - "http://shop.example.test:$p/" 2>&1 | tr -d '\r' | sed -n 's/^x-app: //Ip'; done | sort -u | tr '\n' ' '; done
    expect: 80 app1 app2 app3 8480 app1 app2 app3
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop_stable {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }
  upstream shop_canary {
      server 127.0.0.1:8083;
  }
  split_clients $request_id $shop_pool {
      25%     shop_canary;
      *       shop_stable;
  }
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://$shop_pool;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  cat > ~/lab/traefik/dynamic/shop.yml <<'EOF'
  http:
    routers:
      shop:
        entryPoints: [web]
        rule: "Host(`shop.example.test`)"
        service: shop
    services:
      shop:
        weighted:
          services:
            - name: stable
              weight: 3
            - name: canary
              weight: 1
      stable:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8081"
            - url: "http://127.0.0.1:8082"
      canary:
        loadBalancer:
          servers:
            - url: "http://127.0.0.1:8083"
  EOF
```
