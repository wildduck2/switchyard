---
id: the-same-proxy-on-both
title: "The same proxy, and when to pick Apache"
summary: "Build the same load-balanced proxy over two back ends on both servers: mod_proxy_balancer with BalancerMember lines on Apache, an upstream group on nginx. Compare what each sends the back end (Host, X-Forwarded-For, -Host, -Proto, -Server), then make one member sick and watch mod_proxy_hcheck take it out while open-source nginx keeps sending, and kill one to see both fail over. Put nginx in front of Apache with mod_remoteip so Apache sees the real client and not a forged one, then decide when to drop Apache, when to pick it, and how HAProxy, Caddy, Traefik and Envoy would do the same site and proxy."
minutes: 45
objectives:
  - "Write an Apache balancer with BalancerMember, ProxyPass and ProxyPassReverse, and the same upstream group in nginx"
  - "Compare the Host and X-Forwarded headers each server sends a back end by default"
  - "Add active health checks with mod_proxy_hcheck, and contrast them with open-source nginx's passive checks"
  - "Put nginx in front of Apache and make Apache see the client's address with mod_remoteip, trusting only nginx"
  - "Say when to drop Apache, when to keep or pick it, and how HAProxy, Caddy, Traefik and Envoy would do the same jobs"
sources:
  - title: "Apache HTTP Server: mod_proxy"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache HTTP Server: mod_proxy_balancer"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_balancer.html
  - title: "Apache HTTP Server: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
  - title: "Apache HTTP Server: mod_remoteip"
    url: https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html
  - title: "Apache HTTP Server: expressions"
    url: https://httpd.apache.org/docs/2.4/expr.html
  - title: "Apache HTTP Server: mod_log_config"
    url: https://httpd.apache.org/docs/2.4/mod/mod_log_config.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_realip_module"
    url: https://nginx.org/en/docs/http/ngx_http_realip_module.html
  - title: "HAProxy: add an X-Forwarded-For header"
    url: https://www.haproxy.com/documentation/haproxy-configuration-tutorials/proxying-essentials/client-ip-preservation/add-x-forward-for-header/
  - title: "HAProxy blog: serve dynamic custom error pages"
    url: https://www.haproxy.com/blog/serve-dynamic-custom-error-pages-with-haproxy
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Caddy: file_server"
    url: https://caddyserver.com/docs/caddyfile/directives/file_server
  - title: "Caddy: handle_errors"
    url: https://caddyserver.com/docs/caddyfile/directives/handle_errors
  - title: "Traefik: Headers middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/headers/
  - title: "Traefik: RedirectRegex middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/redirectregex/
  - title: "Traefik: Errors middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/errorpages/
  - title: "Envoy: route_components.proto (redirect, direct_response, response headers)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/route/v3/route_components.proto
---

## Two back ends, two balancers

Start Apache on the lab port, with every module this lesson uses, and two back ends:

```sh runnable
sudo sed -i 's/^Listen 80$/Listen 8180/' /etc/apache2/ports.conf
sudo sed -i 's/<VirtualHost \*:80>/<VirtualHost *:8180>/' /etc/apache2/sites-available/000-default.conf
echo 'ServerName localhost' | sudo tee /etc/apache2/conf-available/servername.conf > /dev/null
sudo a2enconf -q servername
sudo a2enmod -q proxy proxy_http proxy_balancer lbmethod_byrequests proxy_hcheck headers remoteip
nlab start apache /etc/apache2/apache2.conf
nlab backends 2
```

- **`proxy`** is mod_proxy, the framework; **`proxy_http`** speaks HTTP to back ends; **`proxy_balancer`** spreads requests over members, and `a2enmod` adds `slotmem_shm`, the shared memory where the children keep the members' state; **`lbmethod_byrequests`** is the scheduler, "Request Counting"; **`proxy_hcheck`** adds active health checks; **`headers`** and **`remoteip`** are for later in the lesson.
- **`nlab backends 2`** starts `app1` and `app2` on 127.0.0.1:8081 and 8082: labapp, which answers with JSON describing the request it got, headers included, and sets `X-App` to its name. `/health` answers 200, or 503 once `nlab sick` marks it.

The balancer on Apache, for `api.example.test`:

```sh runnable
sudo tee /etc/apache2/sites-available/api.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName api.example.test

    <Proxy "balancer://apps">
        BalancerMember "http://127.0.0.1:8081" hcmethod=GET hcuri=/health hcinterval=2
        BalancerMember "http://127.0.0.1:8082" hcmethod=GET hcuri=/health hcinterval=2
    </Proxy>
    ProxyPass "/" "balancer://apps/"
    ProxyPassReverse "/" "balancer://apps/"
    RequestHeader set X-Forwarded-Proto "http"
</VirtualHost>
EOF
sudo a2ensite -q api
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

- **`<Proxy "balancer://apps">`** defines a balancer named `apps`, the `upstream apps` block of nginx. Settings in a `<Proxy>` section apply to requests proxied to that URL.
- **`BalancerMember "http://127.0.0.1:8081"`**: a member, nginx's `server`. The words after it are [mod_proxy_hcheck](https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html)'s: **`hcmethod=GET`** sends a GET (over HTTP/1.0; `GET11` uses HTTP/1.1 since 2.4.55), **`hcuri=/health`** is "appended to the worker URL for the health check", **`hcinterval=2`** checks every 2 seconds instead of 30. With no `hcexpr`, "a 2xx or 3xx HTTP status will be interpreted as passing", and `hcfails` and `hcpasses`, both 1, take a member out after one failed check and back after one good one. The checks run "independently of the actual reverse proxy requests", from mod_watchdog's thread, which Debian compiles in.
- **`ProxyPass "/" "balancer://apps/"`**: send every path to the balancer: `location / { proxy_pass http://apps; }`. The [mod_proxy](https://httpd.apache.org/docs/2.4/mod/mod_proxy.html) rule on slashes: "If the first argument ends with a trailing /, the second argument should also end with a trailing /, and vice versa."
- **`ProxyPassReverse`** rewrites `Location` headers in the back ends' redirects from their address back to this server's, which nginx's `proxy_redirect default` does without being asked.
- **`RequestHeader set X-Forwarded-Proto "http"`** (mod_headers): mod_proxy adds three `X-Forwarded-*` headers on its own, but not this one.

The same on nginx:

```sh runnable
sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
upstream apps {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://apps;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

The `upstream` and `proxy_set_header` lines are those of [[reverse-proxy-basics]] and [[upstreams-and-load-balancing]]: round robin over two servers, the client's `Host` passed on, and the forwarding headers set explicitly.

## What the back ends see

Ask each server six times and list which member answered:

```console runnable
$ i=0; until curl -sS -m 10 http://api.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for b in http://api.example.test http://api.example.test:8180; do printf '%-29s' "$b"; for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -D - "$b/" | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo; done
http://api.example.test      app1 app2 app1 app2 app1 app2
http://api.example.test:8180 app1 app2 app1 app2 app1 app2
```
<!-- capture: both members answer on both servers; the order may differ -->

The first line waits until nginx's new site answers with labapp's JSON. `sed -n 's/^X-App: //p'` prints the value of the `X-App` header and nothing else. Both spread the load evenly. Now the headers each back end received, keeping only `Host` and the `X-Forwarded` ones:

```console runnable
$ for b in http://api.example.test http://api.example.test:8180; do curl -sS -m 10 "$b/" | jq -S -c '.headers | with_entries(select(.key | ascii_downcase | test("^(host|x-forwarded)")))'; done
{"Host":"api.example.test","X-Forwarded-For":"127.0.0.1","X-Forwarded-Host":"api.example.test","X-Forwarded-Proto":"http"}
{"Host":"127.0.0.1:8082","X-Forwarded-For":"127.0.0.1","X-Forwarded-Host":"api.example.test:8180","X-Forwarded-Proto":"http","X-Forwarded-Server":"api.example.test"}
```
<!-- capture: Apache's Host is the member's address (8081 or 8082); X-Forwarded-Host keeps the port 8180 -->

`with_entries(select(...))` keeps the header entries whose lower-cased name starts with `host` or `x-forwarded`; `-S` sorts the keys so the two lines line up. The differences:

| Header | nginx, as configured | Apache, by default |
| --- | --- | --- |
| `Host` | the client's, `$host` (without the line: `apps`, `$proxy_host`) | the member's address; `ProxyPreserveHost On` passes the client's |
| `X-Forwarded-For` | the client, appended to any it sent | "The IP address of the client", appended likewise |
| `X-Forwarded-Host` | `$host`, as set | "The original host requested by the client in the Host HTTP request header", port included |
| `X-Forwarded-Server` | not sent | "The hostname of the proxy server", its `ServerName` |
| `X-Forwarded-Proto` | `$scheme`, as set | not sent; `RequestHeader set` above |

nginx sends what you write, and nothing about the client unless told. Apache sends `X-Forwarded-For`, `-Host` and `-Server` unless `ProxyAddHeaders Off`, and keeps the member's own name in `Host`; its docs even say `ProxyPreserveHost` "should normally be turned Off". An application that builds links from `Host` sees `127.0.0.1:8082` behind Apache and needs `ProxyPreserveHost On`, or must read `X-Forwarded-Host`.

## A sick member

Make `app2` fail its health check. It still answers every other path:

```console runnable
$ nlab sick app2
app2: /health answers 503
$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8180/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u)" = app1 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
$ for b in http://api.example.test http://api.example.test:8180; do printf '%-29s' "$b"; for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -D - "$b/" | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo; done
http://api.example.test      app1 app2 app1 app2 app1 app2
http://api.example.test:8180 app1 app1 app1 app1 app1 app1
```
<!-- capture: Apache sends everything to app1 within a few seconds; nginx keeps using both -->

The loop waits, up to 30 seconds, until four Apache answers in a row come from `app1` only. Within a check interval or two, mod_proxy_hcheck's GET to `/health` got 503, and it set the member's `C` flag, the state "taken offline due to failures as determined by the health check module", which the balancer-manager page shows. nginx keeps sending to `app2`, and every answer is a 200, because open-source nginx never asks `/health`: its checks are passive, counting failed real requests against `max_fails` (1 by default) within `fail_timeout` (10 seconds). The [upstream module](https://nginx.org/en/docs/http/ngx_http_upstream_module.html) says active checks, "periodic health checks", are "available as part of our commercial subscription", NGINX Plus. A member that is wrong but still answering, a database it cannot reach behind a healthy front page, is exactly what an active check finds. This is one of the few jobs where stock Apache does more than stock nginx; [[health-failover-and-affinity]] showed how to get close on nginx.

Make it well again, and wait until Apache uses it:

```console runnable
$ nlab well app2
app2: /health answers 200
$ i=0; until [ -n "$(for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8180/ | tr -d '\r' | sed -n 's/^X-App: //p'; done | grep app2)" ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
```

## A dead member

Now stop `app1` altogether:

```console runnable
$ nlab kill app1
app1 stopped
$ for b in http://api.example.test http://api.example.test:8180; do printf '%-29s' "$b"; for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%{http_code}:' "$b/"; curl -sS -m 10 -o /dev/null -D - "$b/" | tr -d '\r' | sed -n 's/^X-App: //p'; done | tr '\n' ' '; echo; done
http://api.example.test      200:app2 200:app2 200:app2 200:app2 200:app2 200:app2
http://api.example.test:8180 200:app2 200:app2 200:app2 200:app2 200:app2 200:app2
$ nlab revive app1
app1 on http://127.0.0.1:8081
```
<!-- capture: every request answers 200 from app2 on both servers -->

Each pair of requests prints the status of one and the member of the next. Nobody saw an error. nginx's first request to `app1` failed to connect, `proxy_next_upstream error timeout` (the default) sent it to `app2`, and `app1` sat out `fail_timeout`. Apache's balancer did the same: the failed member went into its error state, the request was retried on the other ("maxattempts", by default "One less than the number of workers"), and the member stays out for `retry`, 60 seconds by default, besides failing its health checks. Failover on a dead member is the same on both; the difference is only in the sick-but-answering case.

## nginx in front of Apache

The commonest way to meet both servers is together: nginx at the edge, terminating TLS, serving files and buffering slow clients, and Apache behind it running the application it always ran. Apache then sees every request coming from nginx's address. Give the shop a site on Apache that reports what it sees:

```sh runnable
mkdir -p ~/lab/shop
echo 'Welcome to the shop' > ~/lab/shop/index.html
sudo tee /etc/apache2/sites-available/shop.conf > /dev/null <<'EOF'
<VirtualHost *:8180>
    ServerName shop.example.test
    DocumentRoot /home/learner/lab/shop
    <Directory /home/learner/lab/shop>
        Require all granted
    </Directory>
    Header always set X-Seen-Client "expr=%{REMOTE_ADDR}"
    Header always set X-Seen-Peer "expr=%{CONN_REMOTE_ADDR}"
</VirtualHost>
EOF
sudo a2ensite -q shop
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://127.0.0.1:8180;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
```

`Header always set X-Seen-Client "expr=%{REMOTE_ADDR}"` puts the result of an [expression](https://httpd.apache.org/docs/2.4/expr.html) in a response header (the `expr=` form since 2.4.10): `REMOTE_ADDR` is "The IP address of the remote host", the client as Apache understands it, and `CONN_REMOTE_ADDR` is "The peer IP address of the connection". nginx passes `Host`, so Apache picks the shop's site by name. Ask through nginx from another loopback address, 127.0.0.2, so that the client and nginx differ:

```console runnable
$ i=0; until curl -sS -m 10 http://shop.example.test/ 2>/dev/null | grep -q shop || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -D - http://shop.example.test/ | tr -d '\r' | grep -i '^x-seen'
X-Seen-Client: 127.0.0.1
X-Seen-Peer: 127.0.0.1
```

`--interface 127.0.0.2` makes curl connect from that address; all of 127.0.0.0/8 belongs to the loopback interface on Linux. Apache sees nginx, 127.0.0.1, as the client, and so do its access log, its `Require ip` rules and anything the application does with the address. [mod_remoteip](https://httpd.apache.org/docs/2.4/mod/mod_remoteip.html) fixes that: it "overrides the client IP address for the connection with the useragent IP address reported in the request header", but "It is critical to only enable this behavior from intermediate hosts (proxies, etc) which are trusted by this server". Add two lines to the site:

```sh runnable
sudo sed -i 's|^    Header always set X-Seen-Peer.*|&\n    RemoteIPHeader X-Forwarded-For\n    RemoteIPInternalProxy 127.0.0.1|' /etc/apache2/sites-available/shop.conf
sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

The `sed` appends the two lines after the `X-Seen-Peer` line (`&` is the matched line).

- **`RemoteIPHeader X-Forwarded-For`**: the header to take the client from. Alone, mod_remoteip "will trust all hosts presenting a RemoteIPHeader IP value", which lets any client claim any address.
- **`RemoteIPInternalProxy 127.0.0.1`**: trust only nginx's address. It has to be the internal kind here: addresses in the private and loopback blocks, 127/8 among them, "are only evaluated by mod_remoteip when RemoteIPInternalProxy internal (intranet) proxies are registered", while `RemoteIPTrustedProxy` is for proxies that report public addresses, and leaves private ones in the header.

```console runnable
$ i=0; until curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -D - http://shop.example.test/ 2>/dev/null | grep -qi '^x-seen-client: 127.0.0.2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -D - http://shop.example.test/ | tr -d '\r' | grep -i '^x-seen'
X-Seen-Client: 127.0.0.2
X-Seen-Peer: 127.0.0.1
$ tail -n 1 /var/lib/nlab/log/apache/other_vhosts_access.log
shop.example.test:8180 127.0.0.2 - - [18/Nov/2026:11:40:02 +0000] "GET / HTTP/1.1" 200 254 "-" "curl/8.18.0"
$ curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.66' -o /dev/null -D - http://shop.example.test/ | tr -d '\r' | grep -i '^x-seen-client'
X-Seen-Client: 127.0.0.2
$ curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.66' -o /dev/null -D - http://shop.example.test:8180/ | tr -d '\r' | grep -i '^x-seen-client'
X-Seen-Client: 127.0.0.2
```
<!-- capture: the client is 127.0.0.2 through nginx, the log line of that request starts with 127.0.0.2, and the forged 192.0.2.66 is never believed; the size, time, protocol and curl version vary -->

- Through nginx, Apache now sees the real client, 127.0.0.2, and still knows its peer was 127.0.0.1.
- The access log line of that request, written by Ubuntu's `vhost_combined` format into `other_vhosts_access.log` because the site names no log of its own, has the client too. Its second field is `%h`, which follows mod_remoteip; [mod_log_config](https://httpd.apache.org/docs/2.4/mod/mod_log_config.html)'s `%a` is the client IP "(see the mod_remoteip module)" and `%{c}a` the "Underlying peer IP address of the connection", for a format that wants both.
- A client that sends its own `X-Forwarded-For: 192.0.2.66` gains nothing. nginx appended the real address, making `192.0.2.66, 127.0.0.2`; mod_remoteip reads the list "in Right-to-Left order", trusts 127.0.0.1 to report 127.0.0.2, and stops there, because 127.0.0.2 is not a trusted proxy.
- Straight to Apache from 127.0.0.2, the forged header is ignored, as 127.0.0.2 is not trusted to send it.

This is what nginx's [realip](https://nginx.org/en/docs/http/ngx_http_realip_module.html) module does when nginx is the one behind a proxy: `set_real_ip_from` is `RemoteIPInternalProxy`, `real_ip_header X-Forwarded-For` is `RemoteIPHeader`, and `real_ip_recursive on` is the right-to-left walk, which mod_remoteip always does.

## When to drop Apache, and when to pick it

Drop it, or shrink it behind nginx, when:

- it only serves files and proxies to application servers: nginx, or any server in this part, does that with a fixed handful of processes;
- it runs PHP through mod_php on prefork: move PHP to PHP-FPM, after which the web server in front is a free choice;
- its `.htaccess` files are a few rewrites and a front controller, which convert to `try_files` and `return` as the fourth lesson did;
- the team runs nginx everywhere else, and one server type is less to know.

Keep it, or pick it, when:

- **people who cannot reload the server must change its rules**: shared hosting, and applications such as WordPress that write their own `.htaccess` files;
- **the application is an Apache module** or needs one with no nginx equivalent: mod_perl and mod_wsgi applications, Subversion over WebDAV (`mod_dav_svn`), enterprise sign-on modules for Kerberos or SAML;
- **active health checks without a commercial licence**, as mod_proxy_hcheck showed above;
- **the configuration already works**, the team knows it, and the event MPM keeps its memory in check: rewriting a stable Apache setup into nginx buys little.

And the common middle way stays sound: nginx in front for TLS, HTTP/2 and HTTP/3, static files, caching and slow clients, and Apache behind it with mod_remoteip, for what only it does. [[choosing-a-web-server-or-proxy]] puts this module beside the others in this part.

```mistakes
- **Expecting Apache to pass the client's Host.** `ProxyPreserveHost` is off by default; the back end sees the member's address.
- **Expecting `X-Forwarded-Proto` from mod_proxy.** It sends For, Host and Server; add Proto with `RequestHeader set`.
- **`ProxyPass "/" "balancer://apps"` without the trailing slash.** Keep the slashes paired on both arguments.
- **`RemoteIPHeader` without a trusted proxy.** Every client may then name its own address; list nginx with `RemoteIPInternalProxy`.
- **`RemoteIPTrustedProxy` for a proxy on a private address that reports private clients.** Those are left in the header; use `RemoteIPInternalProxy`.
- **Expecting open-source nginx to notice a member whose `/health` fails.** It only counts failed real requests; Apache's mod_proxy_hcheck asks.
```

## How others do it

The same two jobs, the static site with its 404 page, redirect and header, and the two-member proxy with health checks, in the other servers of this part, one line each:

| Server | The static site | The balanced proxy | Pick it when |
| --- | --- | --- | --- |
| **HAProxy** | Not a file server: it can answer a fixed page itself (`http-request return status 200 content-type text/html file ...`), so the site stays on a web server behind it | `balance roundrobin`, `server s1 ... check` for active checks, `option forwardfor` for the client's address | load balancing at high rates, TCP and HTTP, with detailed health checks and statistics ([[haproxy-compared]]) |
| **Caddy** | `file_server`; a `handle_errors` block with `rewrite /{err.status_code}.html` and `file_server` for the 404 page; `redir` and `header` | `reverse_proxy` with `lb_policy` and `health_uri`; it sets X-Forwarded-For, -Proto and -Host and passes `Host` unchanged by default | automatic HTTPS and a short configuration matter most ([[caddy-compared]]) |
| **Traefik** | Not a file server: a file server behind it, with the Headers, RedirectRegex and Errors middlewares, the last needing a `service` to serve the page | a service's load balancer over its servers, usually found from Docker labels or Kubernetes resources | routes come and go with containers ([[traefik-compared]]) |
| **Envoy** | Not a file server: a route's `direct_response` returns "an arbitrary HTTP response directly, without proxying", `redirect` and `response_headers_to_add` do the rest | a cluster with its endpoints and health checks; `X-Forwarded-For` only with `use_remote_address` | a service mesh or API gateway configured by a control plane ([[envoy-compared]]) |

Apache's place among them: a full web server and proxy in one, like nginx and Caddy, with per-directory configuration none of the others has, and, unlike open-source nginx, active health checks. HAProxy, Traefik and Envoy keep a web server behind them for the site.

## Practice

```quiz
id: pr-host
question: "Behind `ProxyPass \"/\" \"balancer://apps/\"` with Apache's defaults, what Host header does the back end at 127.0.0.1:8082 receive?"
options:
  - "The client's Host, api.example.test"
  - text: "Its own address, 127.0.0.1:8082"
    correct: true
  - "The balancer's name, apps"
  - "No Host header"
explain: "ProxyPreserveHost is Off by default. nginx without proxy_set_header Host sends $proxy_host, the upstream's name."
```

```quiz
id: pr-proto
question: "Which forwarding header does mod_proxy_http not add on its own?"
options:
  - "X-Forwarded-For"
  - "X-Forwarded-Host"
  - "X-Forwarded-Server"
  - text: "X-Forwarded-Proto"
    correct: true
explain: "Add it with RequestHeader set X-Forwarded-Proto. nginx sends none of them unless proxy_set_header says so."
```

```quiz
id: pr-hcheck
question: "A member still answers / with 200, but its /health answers 503. What do Apache with hcmethod=GET hcuri=/health and open-source nginx do?"
options:
  - "Both keep sending to it"
  - "Both take it out"
  - text: "Apache takes it out after the next check; nginx keeps sending, since it only counts failed real requests"
    correct: true
  - "nginx takes it out; Apache needs a restart"
explain: "Active checks are in NGINX Plus; mod_proxy_hcheck is part of open-source Apache."
```

```quiz
id: pr-remoteip-trust
question: "nginx at 127.0.0.1 proxies to Apache with X-Forwarded-For. Which Apache lines make the client address right and keep forged headers out?"
options:
  - "RemoteIPHeader X-Forwarded-For alone"
  - text: "RemoteIPHeader X-Forwarded-For and RemoteIPInternalProxy 127.0.0.1"
    correct: true
  - "RemoteIPHeader X-Forwarded-For and RemoteIPTrustedProxy 0.0.0.0/0"
  - "ProxyPreserveHost On"
explain: "Alone, RemoteIPHeader trusts every host; and loopback and private addresses are only evaluated when an internal proxy is registered."
```

```quiz
id: pr-pick
question: "Which of these is a reason to keep Apache rather than move to nginx?"
options:
  - "It serves only static files"
  - text: "Customers of a shared host change their own rules in .htaccess files without access to the server's configuration"
    correct: true
  - "It runs PHP through PHP-FPM"
  - "It terminates TLS"
explain: "Per-directory configuration exists only in Apache; the rest any server here does."
```

```task
id: pr-balancer
title: A balancer that checks its members
goal: |
  The setup started Apache on 8180 with the proxy modules on, and two back ends, `app1` and `app2` on 127.0.0.1:8081 and 8082. `app2` is **sick**: its `/health` answers 503, though it still answers every other path.

  Write `/etc/apache2/sites-available/api.conf` for `api.example.test` on port 8180: a balancer with **both** back ends as members, with an active health check of `/health` on each, so that Apache sends nothing to `app2` while it is sick. The back ends must also receive `X-Forwarded-Proto: http`.
hints:
  - "`BalancerMember \"http://127.0.0.1:8081\" hcmethod=GET hcuri=/health hcinterval=2` inside `<Proxy \"balancer://apps\">`, one per member."
  - "`ProxyPass \"/\" \"balancer://apps/\"`, `ProxyPassReverse \"/\" \"balancer://apps/\"` and `RequestHeader set X-Forwarded-Proto \"http\"`."
  - "Enable the site with `sudo a2ensite api`, then `sudo apache2ctl configtest && kill -USR1 \"$(cat /var/lib/nlab/run/apache/apache2.pid)\"`."
setup: |
  nlab backends 2 > /dev/null
  nlab sick app2 > /dev/null
  sudo a2enmod -q proxy proxy_http proxy_balancer lbmethod_byrequests proxy_hcheck headers > /dev/null
  @include shared/apache-on-8180.sh
checks:
  - name: Both back ends are members of a balancer
    run: |
      grep -cE '^[[:space:]]*BalancerMember[[:space:]]+"?http://(127\.0\.0\.1|localhost):808[12]' /etc/apache2/sites-available/api.conf 2>&1
    expect: "2"
  - name: Apache sends nothing to the sick app2
    run: |
      for i in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -D - http://api.example.test:8180/ 2>&1 | tr -d '\r' | sed -n 's/^X-App: //p'; done | sort -u | tr '\n' ' '
    expect: app1
    within: 30
  - name: The back end receives X-Forwarded-Proto
    run: |
      curl -sS -m 10 http://api.example.test:8180/ 2>&1 | jq -r '.headers | to_entries[] | select(.key | ascii_downcase == "x-forwarded-proto") | .value' 2>&1
    expect: http
    within: 30
solution: |
  sudo tee /etc/apache2/sites-available/api.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName api.example.test
      <Proxy "balancer://apps">
          BalancerMember "http://127.0.0.1:8081" hcmethod=GET hcuri=/health hcinterval=2
          BalancerMember "http://127.0.0.1:8082" hcmethod=GET hcuri=/health hcinterval=2
      </Proxy>
      ProxyPass "/" "balancer://apps/"
      ProxyPassReverse "/" "balancer://apps/"
      RequestHeader set X-Forwarded-Proto "http"
  </VirtualHost>
  EOF
  sudo a2ensite api
  sudo apache2ctl configtest && kill -USR1 "$(cat /var/lib/nlab/run/apache/apache2.pid)"
```

```task
id: pr-front
title: nginx in front, Apache sees the client
goal: |
  The setup left Apache on 8180 serving `/home/learner/lab/shop` for `shop.example.test`, in `/etc/apache2/sites-available/shop.conf`, with a response header `X-Seen-Client` that shows the client address Apache believes.

  - Put nginx in front: on port 80, `shop.example.test` proxies to Apache on 127.0.0.1:8180, passing the client's `Host` and `X-Forwarded-For` (in `/etc/nginx/conf.d/shop.conf`).
  - Make Apache take the client's address from `X-Forwarded-For`, trusting **only** nginx at 127.0.0.1, so that a client at 127.0.0.2 shows as 127.0.0.2 through nginx, and a forged `X-Forwarded-For` is never believed, through nginx or straight to Apache.
hints:
  - "nginx: `proxy_pass http://127.0.0.1:8180;`, `proxy_set_header Host $host;` and `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`."
  - "Apache, in the site: `RemoteIPHeader X-Forwarded-For` and `RemoteIPInternalProxy 127.0.0.1`. mod_remoteip is a new module: `sudo a2enmod remoteip`, then `nlab start apache /etc/apache2/apache2.conf`."
  - "Test with `curl -sS -m 10 --interface 127.0.0.2 -D - -o /dev/null http://shop.example.test/`."
setup: |
  mkdir -p /home/learner/lab/shop
  echo 'Welcome to the shop' > /home/learner/lab/shop/index.html
  sudo tee /etc/apache2/sites-available/shop.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName shop.example.test
      DocumentRoot /home/learner/lab/shop
      <Directory /home/learner/lab/shop>
          Require all granted
      </Directory>
      Header always set X-Seen-Client "expr=%{REMOTE_ADDR}"
  </VirtualHost>
  EOF
  sudo a2ensite -q shop > /dev/null
  sudo a2enmod -q headers > /dev/null
  @include shared/apache-on-8180.sh
checks:
  - name: nginx serves the shop from Apache
    run: curl -sS -m 10 http://shop.example.test/ 2>&1
    expect: Welcome to the shop
    within: 30
  - name: Through nginx, Apache sees the client at 127.0.0.2
    run: |
      curl -sS -m 10 --interface 127.0.0.2 -o /dev/null -D - http://shop.example.test/ 2>&1 | tr -d '\r' | sed -n 's/^X-Seen-Client: //p'
    expect: 127.0.0.2
    within: 30
  - name: A forged X-Forwarded-For is believed neither through nginx nor straight to Apache
    run: |
      for u in http://shop.example.test/ http://shop.example.test:8180/; do curl -sS -m 10 --interface 127.0.0.2 -H 'X-Forwarded-For: 192.0.2.66' -o /dev/null -D - "$u" 2>&1 | tr -d '\r' | sed -n 's/^X-Seen-Client: //p'; done | tr '\n' ' '
    expect: 127.0.0.2 127.0.0.2
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://127.0.0.1:8180;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
          proxy_set_header X-Forwarded-Proto $scheme;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  sudo tee /etc/apache2/sites-available/shop.conf > /dev/null <<'EOF'
  <VirtualHost *:8180>
      ServerName shop.example.test
      DocumentRoot /home/learner/lab/shop
      <Directory /home/learner/lab/shop>
          Require all granted
      </Directory>
      Header always set X-Seen-Client "expr=%{REMOTE_ADDR}"
      RemoteIPHeader X-Forwarded-For
      RemoteIPInternalProxy 127.0.0.1
  </VirtualHost>
  EOF
  sudo a2enmod remoteip
  sudo apache2ctl configtest && nlab start apache /etc/apache2/apache2.conf
```
