---
id: migrating-and-running-two
title: "Migrating and running two side by side"
summary: "A decision is only worth something once traffic moves. Plan three migrations: Apache httpd to nginx with nginx in front first, ingress-nginx to the Gateway API in stages, and nginx to Caddy, and back. Then run an old and a new server side by side behind nginx: split_clients on the request ID first, which scatters a user over both, then on a uid cookie with the client's address as the fallback, so each user stays on one side. Log which side answered, raise the share without moving anyone back, watch the new side fail, and roll back with one reload. The module ends with a decision table for every job and how the other servers, the CDNs and the cloud load balancers split traffic."
minutes: 45
objectives:
  - "Plan a migration from Apache httpd to nginx, from ingress-nginx to the Gateway API, and from nginx to Caddy or back, one reversible step at a time"
  - "Send a share of users to a new server with split_clients and proxy_pass to an upstream group named by a variable"
  - "Key the split on a cookie with the client's address as the fallback, so each user stays on one side, and explain why the request ID does not"
  - "Raise the share without moving anyone back, read the log per side, and roll back with one reload"
  - "Choose a server or proxy for each job from the decision table, and say how the other servers, CDNs and cloud load balancers split traffic and keep a user on one side"
sources:
  - title: "nginx: ngx_http_split_clients_module"
    url: https://nginx.org/en/docs/http/ngx_http_split_clients_module.html
  - title: "nginx: proxy_pass (variables and server groups)"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass
  - title: "nginx: ngx_http_mirror_module"
    url: https://nginx.org/en/docs/http/ngx_http_mirror_module.html
  - title: "AWS: Application Load Balancer action types (weighted target groups)"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/application/rule-action-types.html
  - title: "AWS: Listeners for your Network Load Balancers"
    url: https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-listeners.html
  - title: "AWS: How CloudFront continuous deployment works"
    url: https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/understanding-continuous-deployment.html
  - title: "Cloudflare Load Balancing: standard steering options"
    url: https://developers.cloudflare.com/load-balancing/understand-basics/traffic-steering/steering-policies/standard-options/
  - title: "Cloudflare Load Balancing: session affinity"
    url: https://developers.cloudflare.com/load-balancing/understand-basics/session-affinity/
  - title: "Google Cloud: Traffic management for global external Application Load Balancers"
    url: https://docs.cloud.google.com/load-balancing/docs/https/traffic-management-global
  - title: "Azure Front Door: traffic routing methods"
    url: https://learn.microsoft.com/en-us/azure/frontdoor/routing-methods
  - title: "Azure Application Gateway for Containers: traffic splitting with the Gateway API"
    url: https://learn.microsoft.com/en-us/azure/application-gateway/for-containers/how-to-traffic-splitting-gateway-api
  - title: "Traefik: HTTP services (weighted round robin, sticky cookies)"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Envoy v1.40.2: traffic splitting"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/docs/root/configuration/http/http_conn_man/traffic_splitting.rst
resources:
  - title: "Caddy: reverse_proxy (lb_policy weighted_round_robin and cookie)"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
    kind: reference
  - title: "Envoy v1.40.2: route_components.proto (weighted_clusters, use_hash_policy)"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/v1.40.2/api/envoy/config/route/v3/route_components.proto
    kind: reference
  - title: "HAProxy 3.2 configuration manual (weight, cookie)"
    url: https://docs.haproxy.org/3.2/configuration.html
    kind: reference
---

The earlier lessons chose. This one moves traffic. Migrating from one web server to another goes wrong in the same way every time: someone switches everything at once, something nobody tested breaks, and there is no quick way back. The way that works is to run the old and the new server side by side, send a small share of users to the new one, watch, raise the share, and keep the old one ready to take everything back with one reload.

## Three migrations

### Apache httpd to nginx

The most common migration of the last fifteen years, and the one [[apache-httpd-compared]] prepared:

1. **Put nginx in front first.** Apache moves to another port behind nginx, and nginx takes over port 80, 443 and the certificates. Nothing else changes for users. Apache needs `mod_remoteip` so its logs and its `Require ip` rules still see the client's address, as [[apache-httpd-compared]] set up.
2. **Take inventory.** `apachectl -S` lists the virtual hosts, `apachectl -M` the loaded modules, and `find /var/www -name .htaccess` the per-folder files. Each module in use needs an answer on nginx, or a reason to keep Apache for that site.
3. **Translate, site by site.** `<VirtualHost>` becomes `server`, `DocumentRoot` becomes `root`, `Redirect` and `RewriteRule ... [R]` become `return`, and front-controller rules become `try_files` ([[rewrites-and-redirects]]). `.htaccess` files have no counterpart: nginx reads its configuration only at start and reload, so their rules move into the server's configuration, and whoever edited them now needs another way to ask for changes. `mod_php` becomes PHP-FPM behind `fastcgi_pass` ([[fastcgi-uwsgi-and-scgi]]). Password files made with Apache's `htpasswd` usually work with `auth_basic_user_file`, if their hash format is one nginx's page lists ([[access-control-and-auth]]).
4. **Move one piece at a time.** Static files first, served by nginx straight from disk; then one application path or one site after another, each sent to its new back end in a `location`, with Apache still answering the rest. The split later in this lesson can move users gradually for a piece that is risky.
5. **Remove Apache** when its access log has been quiet for long enough to cover monthly jobs and rare pages.

### ingress-nginx to the Gateway API

ingress-nginx was retired and its repository archived in March 2026, and [[nginx-and-kubernetes]] went through the move in detail. In short, in stages:

1. **Inventory** the Ingresses, their annotations, snippets and the hosts in regex mode.
2. **Convert** with ingress2gateway 1.0 and read every warning: the warnings list what did not convert.
3. **Install** the Gateway API implementation beside ingress-nginx, on its own address.
4. **Test** the new address before any DNS change, with `curl --resolve`, and test the five ingress-nginx behaviours that a converted route does not keep: case-insensitive regex prefixes, `use-regex` spreading across a host, `rewrite-target` implying regex, the added trailing-slash redirect, and normalised paths.
5. **Move** traffic gradually, by DNS or with weights at the cloud load balancer in front (the table at the end of this lesson), and remove ingress-nginx last.

Inside the Gateway API, a canary is two `backendRefs` with weights in an HTTPRoute, the same idea as the split below.

### nginx to Caddy, and back

Teams move a site from nginx to Caddy for automatic HTTPS and a shorter configuration ([[caddy-compared]]). Before the move, list what does not come along: a proxy cache, TCP and UDP proxying and rate limits need third-party plugins (`cache-handler`, `caddy-l4`, `caddy-ratelimit`) built in with xcaddy; njs code has no counterpart; `auth_request` becomes `forward_auth`.

Certificates need a plan of their own. Caddy gets a certificate for a name only when it can answer the ACME challenge for it. While nginx still holds port 80, nginx can forward the name, or only `/.well-known/acme-challenge/`, to Caddy's HTTP port, as [[caddy-compared]] did with Pebble. Once Caddy holds 443, it answers TLS-ALPN challenges itself.

Teams also move back: they need the cache, a stream proxy, a module, or a configuration that nginx's `map` and `split_clients` express more easily, or the people who run it know nginx. The way back is the same split in reverse. nginx needs its own certificates before it takes the names back, from its ACME module or certbot ([[certificates-and-acme]]).

**The rule for all three:** one reversible step at a time, each tested before the next, and the old server kept ready until the new one has carried the full load for a while.

## Two servers side by side

The node plays a migration: the old server is app1, reached through an `upstream` group in nginx; the new one is Caddy on 8380 in front of app2. nginx stays in front and decides who goes where.

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
mkdir -p ~/lab
tee ~/lab/Caddyfile > /dev/null <<'EOF'
:8380 {
    reverse_proxy 127.0.0.1:8082
}
EOF
```

```console runnable
$ nlab start caddy ~/lab/Caddyfile
caddy runs /home/learner/lab/Caddyfile, listening on 2019 8380
```

Each change in this lesson is followed by a reload, and each test must wait until the new workers answer. A small script does both: it tests the configuration, reloads, and waits until every old worker has stopped taking requests. An old worker that has been told to quit renames itself `worker process is shutting down` and closes its listening sockets, so the script waits until no old PID still shows plain `worker process`:

```sh runnable
tee ~/lab/reload > /dev/null <<'EOF'
# sh ~/lab/reload: test the configuration, reload, and wait (10 s at most) until the old workers take no new requests
master=$(cat /run/nginx.pid)
old=$(pgrep -P "$master")
sudo nginx -t -q || exit 1
sudo nginx -s reload
i=0
for p in $old; do
    while ps -o args= -p "$p" 2>/dev/null | grep -q 'worker process$' && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
done
if [ $i -ge 40 ]; then echo "old workers still answer: read the error log"; else echo reloaded; fi
EOF
```

`pgrep -P` lists the master's children, the cache processes among them; only the workers end in `worker process`.

### A share by request

The first attempt splits on `$request_id`, which is random for every request:

```sh runnable
sudo tee /etc/nginx/conf.d/move.conf > /dev/null <<'EOF'
upstream old_pool {
    server 127.0.0.1:8081;
}

upstream new_pool {
    server 127.0.0.1:8380;
}

split_clients $request_id $pool {
    30%  new_pool;
    *    old_pool;
}

server {
    listen 80;
    server_name shop.example.test;

    location / {
        proxy_pass http://$pool;
        proxy_set_header Host $host;
    }
}
EOF
```

- **`split_clients $request_id $pool`** hashes the string with MurmurHash2 and sets `$pool` by the range the hash falls in, as [[variables-and-maps]] measured: the first 30% of the range gives `new_pool`, the rest `old_pool`.
- **`proxy_pass http://$pool;`**: with a variable in it, "if an address is specified as a domain name, the name is searched among the described server groups, and, if not found, is determined using a resolver" ([`proxy_pass`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_pass)). `new_pool` and `old_pool` are groups, so no resolver is needed, and each keeps its idle connections to its servers ([[upstreams-and-load-balancing]]).
- **`proxy_set_header Host $host;`**: with a variable in `proxy_pass`, the default `Host` would be the group's name. Real applications care about `Host`, so the client's is passed on.

```console runnable
$ sh ~/lab/reload
reloaded

$ for n in $(seq 20); do curl -sS -m 10 -o /dev/null -b uid=42 -w '%header{x-app} ' http://shop.example.test/; done; echo
app1 app1 app2 app1 app1 app1 app2 app1 app1 app1 app1 app2 app1 app2 app1 app1 app1 app1 app2 app1
```
<!-- capture: a mix of app1 and app2 for the same uid; the order and the count vary on every run -->

About 3 in 10 requests reached the new server, which is the share. But they were all the same user, `uid=42`, and that user went back and forth between the old and the new version. For a stateless API that may be acceptable; for a user who logs in, fills a cart, or sees a new page design, it is not. [[traefik-compared]] split the same way for its canary, and noted the same limit.

### A share by user

The key must be something that stays the same for one user. A cookie with a user ID is the usual choice, and nginx's own `userid` module sets one named `uid` by default ([[variables-and-maps]]). Not every request carries it, the first one from a new visitor among them, so a `map` falls back on the client's address:

```sh runnable
sudo tee /etc/nginx/conf.d/move.conf > /dev/null <<'EOF'
upstream old_pool {
    server 127.0.0.1:8081;
}

upstream new_pool {
    server 127.0.0.1:8380;
}

map $cookie_uid $split_key {
    ""       $remote_addr;
    default  $cookie_uid;
}

split_clients "${split_key}move-1" $pool {
    30%  new_pool;
    *    old_pool;
}

log_format move '$pool $status $upstream_addr uid=$cookie_uid $remote_addr';

server {
    listen 80;
    server_name shop.example.test;
    access_log /var/log/nginx/move.log move;

    location / {
        proxy_pass http://$pool;
        proxy_set_header Host $host;
    }
}
EOF
```

- **`map $cookie_uid $split_key`**: an empty cookie (`""`) gives the client's address, and any other value gives the cookie itself.
- **`"${split_key}move-1"`**: the key followed by a salt. The same user always hashes to the same place, and a new salt, `move-2`, reshuffles everyone for the next migration, so that the same unlucky 30% are not always first.
- **`log_format move`** puts the side first and the status second, so that the log can be counted per side.

```console runnable
$ sh ~/lab/reload
reloaded

$ for n in $(seq 20); do curl -sS -m 10 -o /dev/null -b uid=42 -w '%header{x-app} ' http://shop.example.test/; done; echo
app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1 app1
```
<!-- capture: twenty times the same app for uid=42; which one depends on the hash -->

The same user lands on the same side every time. Over 300 users:

```console runnable
$ for i in $(seq 300); do curl -sS -m 10 -o /dev/null -b "uid=$i" -w '%header{x-app}\n' http://shop.example.test/; done > ~/lab/at30.txt; sort ~/lab/at30.txt | uniq -c
    209 app1
     91 app2
```
<!-- capture: the two counts add up to 300 and app2's is near 90 (30%); the exact counts come from the hash -->

Close to 30%, and every user's side is fixed by the hash. Requests without the cookie are keyed by address; curl's `--interface` sends from other loopback addresses:

```console runnable
$ for a in 2 3 4 5 6 7; do printf '127.0.0.%s: ' $a; for n in 1 2 3; do curl -sS -m 10 -o /dev/null --interface 127.0.0.$a -w '%header{x-app} ' http://shop.example.test/; done; echo; done
127.0.0.2: app1 app1 app1
127.0.0.3: app2 app2 app2
127.0.0.4: app1 app1 app1
127.0.0.5: app1 app1 app1
127.0.0.6: app1 app1 app1
127.0.0.7: app2 app2 app2
```
<!-- capture: each address gets the same app three times; which addresses go to app2 depends on the hash -->

The fallback has limits. Everyone behind one office's NAT shares an address and a side, and a user who gets the cookie later may change sides once, since the key changes from the address to the ID. Behind a CDN or load balancer, `$remote_addr` is the edge's address unless the real client's address is restored first ([[reverse-proxy-basics]]).

### Watching both sides

The log says which side answered each request, and with which status:

```console runnable
$ tail -n 2 /var/log/nginx/move.log
old_pool 200 127.0.0.1:8081 uid=- 127.0.0.6
new_pool 200 127.0.0.1:8380 uid=- 127.0.0.7

$ awk '{print $1, $2}' /var/log/nginx/move.log | sort | uniq -c
     97 new_pool 200
    241 old_pool 200
```
<!-- capture: the last two lines are the 127.0.0.6 and .7 requests; the counts add up to 338 (20 + 300 + 18 requests since the log was added) and depend on the hash -->

A migration is watched this way, per side: the error rate, the response time ([[observability]]), and what users report. The new side should look like the old one before its share goes up.

### Raising the share

Change 30% to 60%:

```console runnable
$ sudo sed -i 's/30%  new_pool;/60%  new_pool;/' /etc/nginx/conf.d/move.conf; sh ~/lab/reload
reloaded

$ for i in $(seq 300); do curl -sS -m 10 -o /dev/null -b "uid=$i" -w '%header{x-app}\n' http://shop.example.test/; done > ~/lab/at60.txt; sort ~/lab/at60.txt | uniq -c; paste -d ' ' ~/lab/at30.txt ~/lab/at60.txt | sort | uniq -c
    122 app1
    178 app2
    122 app1 app1
     87 app1 app2
     91 app2 app2
```
<!-- capture: app2 near 180 (60%); the paste counts must show no "app2 app1" line, which is the point of the paragraph below -->

`paste` puts each user's side at 30% and at 60% on one line. There are users who moved from the old side to the new one, and users who stayed, but **nobody moved back**. That follows from how split_clients cuts the range: "hash values from 0 to 21474835 (0.5%) correspond to the value ".one"", and the next percentage continues from there ([split_clients](https://nginx.org/en/docs/http/ngx_http_split_clients_module.html)). The new side is listed first, so it always owns the bottom of the range: 0 to 30%, then 0 to 60%, a range that contains the old one. Listed second, it would own the top, and every change of the share would move some users back and forth. Keep the salt during one migration, too: a new salt is a new shuffle.

### When the new side fails

Make the new server fail, as new servers do, and send twenty users:

```console runnable
$ nlab stop caddy > /dev/null; for i in $(seq 20); do curl -sS -m 10 -o /dev/null -b "uid=$i" -w '%{http_code} ' http://shop.example.test/; done; echo; tail -n 20 /var/log/nginx/move.log | awk '{print $1, $2}' | sort | uniq -c
200 502 502 200 502 200 200 502 502 502 200 502 502 200 502 502 200 200 200 502
     11 new_pool 502
      9 old_pool 200
```
<!-- capture: every new_pool request is 502 and every old_pool one 200; the counts depend on the hash -->

Every user on the new side gets `502 Bad Gateway`; the others notice nothing. The per-side count shows it at once.

### Rolling back

Rolling back is one line and one reload: send everyone to the old group.

```console runnable
$ sudo sed -i 's|proxy_pass http://$pool;|proxy_pass http://old_pool;|' /etc/nginx/conf.d/move.conf; sh ~/lab/reload
reloaded

$ for i in $(seq 20); do curl -sS -m 10 -o /dev/null -b "uid=$i" -w '%header{x-app}:%{http_code} ' http://shop.example.test/; done; echo
app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200 app1:200
```

The reload lets requests already running on the old workers finish ([[reloads-and-upgrades]]), so a rollback drops nothing. The `split_clients` block can stay: an unused variable costs nothing, and the next attempt changes one line back.

### Before any user: a mirror

There is a step before the first share: send the new server a **copy** of the traffic and throw its answers away. The mirror module "implements mirroring of an original request by creating background mirror subrequests. Responses to mirror subrequests are ignored" ([mirror](https://nginx.org/en/docs/http/ngx_http_mirror_module.html)):

```nginx
location / {
    mirror /shadow;
    proxy_pass http://old_pool;
}

location = /shadow {
    internal;
    proxy_pass http://new_pool$request_uri;
}
```

The new server sees real requests, and its errors show in its own logs, while users only ever get the old server's answers. [[websockets-and-streaming]] showed the catch: a slow mirror delays the next request on the same keep-alive connection, so the mirror location needs short timeouts. And requests that change data, such as orders, must not be mirrored to a server that acts on them.

```mistakes
- **Splitting on `$request_id` for anything with sessions.** Each request is a new draw; a user goes back and forth.
- **Listing the new side second.** It then owns the top of the hash range, and raising its share moves some users back to the old side.
- **Changing the salt during a migration.** A new salt reshuffles every user.
- **No log per side.** Without `$pool` or `$upstream_addr` in the log, the new side's errors drown in the total.
- **A `proxy_pass` with a variable and no `Host`.** The back end receives the group's name as the host.
- **Keying on the address behind a CDN.** Every user then has the edge's address; restore the real one first.
- **Switching everything at once.** One reversible step at a time, with the old server kept ready.
```

## The decision, job by job

The whole module in one table. "Usually" is the pick of the [first lesson](the-decision-by-job); "Instead, when" are the cases that change it.

| Job | Usually | Instead, when |
| --- | --- | --- |
| Static files and sites | nginx | Caddy for a small site that mainly wants HTTPS without effort; Apache httpd when site owners need `.htaccess`; a CDN in front for heavy or distant traffic |
| Reverse proxy for applications | nginx | Caddy when the team is small and certificates are the chore; Traefik when containers come and go |
| Load balancing, layer 4 and 7 | HAProxy | nginx when the balancer also serves files, caches or ends TLS and passive checks are enough; Envoy under a control plane; the cloud's ALB or NLB in front |
| API gateway | a gateway product (Envoy-, OpenResty- or nginx-based) | nginx with `auth_request`, `limit_req` and `map` for a few services and rules |
| Caching | nginx's proxy cache | Varnish (Vinyl Cache) when caching is the whole job; a CDN for users around the world |
| TLS with automatic certificates | Caddy | nginx with its ACME module when nginx is there already; the edge's managed certificates behind a CDN |
| Kubernetes ingress and gateways | a Gateway API implementation | NGINX Gateway Fabric for nginx teams; Envoy Gateway or the mesh's gateway when Envoy is there; Traefik for a small cluster |
| Service-mesh data plane | the mesh's proxy (Envoy, Linkerd's) | none: nginx is not a mesh data plane |
| The edge | a CDN or cloud load balancer | your own servers on anycast addresses, at very large scale |

The deciding factors of [the second lesson](what-decides) cut across every row: whether the feature you need is open source in the product, who runs it and what they know, its security record, and who stands behind it. The measurements of the third lesson and the usage figures of the fourth are evidence for those factors, never the decision by themselves.

## How others do it

Every server and service in this module can split traffic between an old and a new side. They differ in how the share is set, and in how a user is kept on one side.

| Product | A share of traffic | One user on one side |
| --- | --- | --- |
| nginx | `split_clients` on a key, and `proxy_pass http://$pool;` to a group; or weights in one group | the key itself (a cookie, the address); `sticky cookie` in a group |
| NGINX Plus | the same, and weights changed through its API without a reload | the same |
| Angie | `split_clients`, as nginx | `sticky`, with `drain` to empty a server ([[forks-and-relatives]]) |
| OpenResty | `split_clients`, or Lua code in `balancer_by_lua` that picks the server for each request | whatever the code decides |
| Apache httpd | `loadfactor` on each `BalancerMember` | `stickysession` names the cookie ([[apache-httpd-compared]]) |
| HAProxy | `weight` on each `server`, changeable at runtime | `cookie`, which inserts the server's name ([[haproxy-compared]]) |
| Caddy | `lb_policy weighted_round_robin`; a weight of 0 stops new requests | `lb_policy cookie`, with a cookie named `lb` |
| Traefik | a `weighted` service over two services | `sticky.cookie` on the weighted service |
| Envoy | `weighted_clusters` on a route, picked at random for each request | a header (`header_name`) or the route's hash policy (`use_hash_policy: true`) makes the pick consistent |
| Cloudflare | pools with weights under random steering | session affinity with the `__cflb` cookie, 23 hours by default |
| AWS CloudFront | continuous deployment: a staging distribution gets a share of requests (weight-based) or the requests with an `aws-cf-cd-` header (header-based) | session stickiness by cookie, idle 300 to 3,600 seconds; the two distributions do not share a cache |
| ALB | weighted target groups, 0 to 999, in a rule's forward action | target group stickiness, cookie `AWSALBTG` |
| NLB | weighted target groups, 0 to 999, in the default action | target group stickiness by source address; not on TLS listeners |
| Google Cloud Load Balancing | `weightedBackendServices`, 0 to 1,000, in the URL map | none: "Don't configure session affinity if you're using weighted traffic splitting" |
| Azure Front Door | weighted routing, 1 to 1,000 (default 50) | session affinity cookies `ASLBSA` and `ASLBSACORS` |
| Azure Application Gateway | Application Gateway for Containers: Gateway API HTTPRoute `backendRefs` with weights | none in the weights: each request is drawn by weight |

Three details change how a migration behind them works:

- **ALB does not fail over between weighted groups.** "If you configure a rule to distribute traffic between weighted target groups and one of the target groups is empty or has only unhealthy targets, the load balancer does not automatically fail over to a target group with healthy targets" ([AWS](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/rule-action-types.html)). Its share fails, as Caddy's did above.
- **NLB weights move connections, not requests,** and a weight of 0 empties a group: "after a short period of time, it receives no new connections and existing connections are closed" ([AWS](https://docs.aws.amazon.com/elasticloadbalancing/latest/network/load-balancer-listeners.html)).
- **Azure Front Door's weights only apply among origins of equal latency** by default: "By default, the latency sensitivity property is set to 0 ms. With this setting, requests are always forwarded to the fastest available origins" ([Microsoft](https://learn.microsoft.com/en-us/azure/frontdoor/routing-methods)). Raise the latency sensitivity for a weighted migration between regions.

Where a CDN or cloud load balancer is in front, the migration can happen there, between two origins, or behind it, in nginx, as in this lesson. Behind it is where you can see and change everything with one reload.

## Practice

```quiz
id: mr-request-id
question: "nginx splits with `split_clients $request_id $pool { 30% new_pool; * old_pool; }`. What happens to one logged-in user?"
options:
  - text: "Each request is a new draw, so the user goes back and forth between the old and the new server"
    correct: true
  - "The user stays on one side, since `$request_id` is set once per session"
  - "30% of users get the new server for good"
  - "nginx refuses `$request_id` as a key"
explain: "`$request_id` is random for every request. Key on something stable for the user, such as a cookie."
```

```quiz
id: mr-ramp
question: "With `split_clients \"${split_key}move-1\" $pool { 30% new_pool; * old_pool; }` the share is raised to 60%. Which users change sides?"
options:
  - text: "Only users moving from the old side to the new one; nobody moves back"
    correct: true
  - "About half of all users, in both directions"
  - "Nobody, until the salt is changed"
  - "Every user, since the hash changes"
explain: "The first line owns the bottom of the hash range: 0 to 30% becomes 0 to 60%, which contains the old range."
```

```quiz
id: mr-fallback
question: "Why does the lesson's `map` give `$remote_addr` when the `uid` cookie is empty?"
options:
  - "split_clients refuses an empty key"
  - text: "A first visit has no cookie yet; the address still puts that client on one side, where an empty key would put every such client on the same side"
    correct: true
  - "The address is more stable than a cookie"
  - "To log the address"
explain: "An empty key hashes the salt alone, so every request without a cookie would land together. The address spreads them, with the NAT and CDN caveats."
```

```quiz
id: mr-group-name
question: "Why does `proxy_pass http://$pool;` work without a `resolver`, when `$pool` is `new_pool`?"
options:
  - text: "With a variable, nginx first looks the name up among the defined upstream groups, and only then uses a resolver"
    correct: true
  - "nginx resolves `new_pool` through /etc/hosts at start"
  - "Variables in `proxy_pass` never need a resolver"
  - "split_clients registers the names with the resolver"
explain: "A value that is not a group name, such as a host name, would need a `resolver`."
```

```quiz
id: mr-apache-first
question: "What is the safe first step of a move from Apache httpd to nginx?"
options:
  - "Convert every .htaccess file, then switch DNS"
  - text: "Put nginx in front of Apache, with Apache on another port and mod_remoteip, so nothing changes for users; then move pieces one at a time"
    correct: true
  - "Run both on port 80"
  - "Install PHP-FPM and remove mod_php first"
explain: "nginx in front takes over the ports and the certificates; each later step can then be tested and undone on its own."
```

```quiz
id: mr-alb
question: "An ALB rule sends weight 90 to the old target group and 10 to the new one. Every target in the new group fails its health checks. What do its users get?"
options:
  - "The ALB sends them to the old group"
  - text: "Errors: the ALB does not fail over automatically between weighted target groups"
    correct: true
  - "The weight drops to 0 by itself"
  - "Cached answers"
explain: "The same as the new side in this lesson after `nlab stop caddy`: the share fails. Watch it and set the weight back."
```

```task
id: mr-canary
title: Send 30% of users to the new side
goal: |
  The setup started app1, app2 and app3 on 127.0.0.1:8081-8083, and HAProxy on 127.0.0.1:8280 as the **new** side: it balances app2 and app3 and adds `X-Side: new` to every answer. The **old** side is app1.

  In `/etc/nginx/conf.d/move.conf`, make nginx answer `shop.example.test` on port 80 and split its users:

  - 30% of users go to the new side, HAProxy on 127.0.0.1:8280; the rest to an `upstream` group with app1 alone;
  - a user is the value of the `uid` cookie; a request without the cookie is keyed by the client's address;
  - the same user always lands on the same side.
hints:
  - "Two upstream groups, `old_pool` with `server 127.0.0.1:8081;` and `new_pool` with `server 127.0.0.1:8280;`, and `proxy_pass http://$pool;` with `proxy_set_header Host $host;`."
  - "`map $cookie_uid $split_key { \"\" $remote_addr; default $cookie_uid; }`, then `split_clients \"${split_key}move-1\" $pool { 30% new_pool; * old_pool; }`."
  - "Test with `curl -sS -m 10 -o /dev/null -b uid=7 -w '%header{x-app} %header{x-side}\\n' http://shop.example.test/`."
setup: |
  nlab backends 3 > /dev/null
  @include shared/hap-new.sh
  sudo rm -f /etc/nginx/conf.d/move.conf
  sudo nginx -s reload
checks:
  - name: nginx's configuration is valid
    run: sudo nginx -t -q > /dev/null 2>&1 && echo valid || sudo nginx -t 2>&1 | tail -n 3
    expect: valid
  - name: Users 1 to 50 reach both sides, the new one only through HAProxy
    run: |
      old=0 new=0 bad=""
      for i in $(seq 50); do
        r=$(curl -sS -m 5 -o /dev/null -b "uid=$i" -w '%header{x-app}/%header{x-side}' http://shop.example.test/ 2>/dev/null)
        case "$r" in
          app1/) old=$((old + 1)) ;;
          app2/new|app3/new) new=$((new + 1)) ;;
          *) bad="$bad uid=$i:[$r]" ;;
        esac
      done
      if [ -z "$bad" ] && [ $old -gt 0 ] && [ $new -gt 0 ]; then echo "both sides answer"; else echo "old $old, new $new, unexpected:$bad"; fi
    expect: both sides answer
    within: 60
  - name: Each user stays on one side
    run: |
      pass() { for i in $(seq 50); do curl -sS -m 5 -o /dev/null -b "uid=$i" -w 'side=%header{x-side}\n' http://shop.example.test/ 2>/dev/null | sed 's/^side=new$/N/; s/^side=$/o/'; done | tr -d '\n'; }
      a=$(pass); b=$(pass)
      if [ "$a" = "$b" ]; then echo "the same side on both passes"; else echo "first pass $a"; echo "second pass $b"; fi
    expect: the same side on both passes
    within: 60
  - name: About 30% of users go to the new side
    run: |
      n=0
      for i in $(seq 300); do
        [ "$(curl -sS -m 5 -o /dev/null -b "uid=$i" -w '%header{x-side}' http://shop.example.test/ 2>/dev/null)" = new ] && n=$((n + 1))
      done
      if [ $n -ge 45 ] && [ $n -le 135 ]; then echo "share near 30%"; else echo "$n of 300 users on the new side"; fi
    expect: share near 30%
    within: 60
  - name: Without a cookie, each address stays on one side, and addresses reach both
    run: |
      sides="" mixed=""
      for a in $(seq 2 31); do
        s=""
        for n in 1 2 3; do s="$s$(curl -sS -m 5 -o /dev/null --interface 127.0.0.$a -w 'side=%header{x-side}\n' http://shop.example.test/ 2>/dev/null | sed 's/^side=new$/N/; s/^side=$/o/')"; done
        case "$s" in NNN|ooo) sides="$sides${s%??}" ;; *) mixed="$mixed 127.0.0.$a:$s" ;; esac
      done
      case "$sides" in *N*o*|*o*N*) both=yes ;; *) both=no ;; esac
      if [ -z "$mixed" ] && [ $both = yes ]; then echo "keyed by address"; else echo "sides $sides; both sides: $both; mixed:$mixed"; fi
    expect: keyed by address
    within: 60
solution: |
  sudo tee /etc/nginx/conf.d/move.conf > /dev/null <<'EOF'
  upstream old_pool {
      server 127.0.0.1:8081;
  }

  upstream new_pool {
      server 127.0.0.1:8280;
  }

  map $cookie_uid $split_key {
      ""       $remote_addr;
      default  $cookie_uid;
  }

  split_clients "${split_key}move-1" $pool {
      30%  new_pool;
      *    old_pool;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://$pool;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
  i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://shop.example.test/)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
```
