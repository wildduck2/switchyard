---
id: the-same-balancer-on-both
title: "The same balancer, and when to pick HAProxy"
summary: "Build one load balancer twice, on nginx and on HAProxy: two back ends, failover, a per-client rate limit and X-Forwarded-For, with logs that name the server, its status and the timings. Send both the same requests and compare what the clients and the back ends see and what each log records, kill a back end, then drain one while slow requests are in flight, at run time on HAProxy and by a reload on nginx. Then decide when HAProxy is the better choice, when nginx is and when to run both, and see how Apache httpd, Caddy, Traefik and Envoy do the same job."
minutes: 45
objectives:
  - "Build the same balancer on nginx and HAProxy: two back ends, failover, a per-client rate limit, X-Forwarded-For and a log with the server and timings"
  - "Compare what clients and back ends see through each, including the Host and X-Forwarded-For headers"
  - "Kill a back end and read how each balancer handled it in its logs"
  - "Drain a back end with requests in flight, at run time on HAProxy and by a reload on nginx, and see the requests finish"
  - "Decide when to pick HAProxy, when nginx and when both, and how Apache httpd, Caddy, Traefik and Envoy do the same job"
sources:
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "Apache httpd: mod_proxy_balancer"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_balancer.html
  - title: "Apache httpd: mod_proxy"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy.html
  - title: "Apache httpd: mod_proxy_hcheck"
    url: https://httpd.apache.org/docs/2.4/mod/mod_proxy_hcheck.html
  - title: "Apache httpd: mod_ratelimit"
    url: https://httpd.apache.org/docs/2.4/mod/mod_ratelimit.html
  - title: "Caddy: reverse_proxy"
    url: https://caddyserver.com/docs/caddyfile/directives/reverse_proxy
  - title: "Traefik: services and load balancing"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/load-balancing/service/
  - title: "Traefik: the RateLimit middleware"
    url: https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/ratelimit/
  - title: "Envoy: health checking"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/intro/arch_overview/upstream/health_checking.rst
  - title: "Envoy: the local rate limit filter"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/docs/root/configuration/http/http_filters/local_rate_limit_filter.rst
  - title: "Envoy API: endpoint health status"
    url: https://raw.githubusercontent.com/envoyproxy/envoy/main/api/envoy/config/core/v3/health_check.proto
---

## The job

This lesson builds one load balancer on both servers, to the same specification, and sends both the same requests. The balancer for `lb.example.test`:

- spreads requests over `app1` and `app2` in turn;
- moves a request whose server refuses the connection to the other server, and stops using a dead server;
- lets each client address send 10 requests at once, then refuses the excess with **429**;
- tells the back ends the client's address in `X-Forwarded-For`, after any address the client claimed;
- logs, for every request, the server it went to, that server's status and the timings.

nginx answers on port 80, HAProxy on 8280. Each piece was taught on its own in the lessons before; here they meet.

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

## nginx

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
log_format lb '$remote_addr [$time_local] "$request" $status '
              'upstream=$upstream_addr ustatus=$upstream_status '
              'rt=$request_time urt=$upstream_response_time';

limit_req_zone $binary_remote_addr zone=lbper:10m rate=1r/s;

upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name lb.example.test;
    access_log /var/log/nginx/lb.log lb;

    location / {
        limit_req zone=lbper burst=9 nodelay;
        limit_req_status 429;
        proxy_pass http://apps;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
EOF
```

- **`log_format lb`** writes the client, the time, the request and its status, then **`$upstream_addr`** (every server tried, comma-separated), **`$upstream_status`** (each server's status, in the same order), **`$request_time`** (the whole request, in seconds) and **`$upstream_response_time`** (each server's part). **`access_log /var/log/nginx/lb.log lb`** gives this site its own log in that format ([[logging]]).
- **`limit_req_zone ... rate=1r/s`** with **`limit_req zone=lbper burst=9 nodelay`**: ten requests at once, then one a second, per client address; **`limit_req_status 429`** replaces the default 503 ([[rate-and-connection-limits]]).
- **`upstream apps`** with **`zone apps 64k`**: round robin over both servers, with their state, failures included, shared by all workers. Nothing here asks for failover: `proxy_next_upstream error timeout`, the default, passes a request to the next server when the connection fails, and `max_fails=1 fail_timeout=10s`, the defaults, take a server out for ten seconds after one failure ([[health-failover-and-affinity]]).
- **`proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for`** sends the client's `X-Forwarded-For`, if any, with the client's address appended ([[reverse-proxy-basics]]).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ -n "$(curl -sS -m 10 --interface 127.0.0.10 -o /dev/null -w '%header{x-app}' http://lb.example.test/ 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
```

The poll waits until the new configuration answers for `lb.example.test`. Every step in this lesson sends from its own loopback address with **`--interface`**, as in the stick tables lesson, so that the limit, which counts per address, never refuses a step's requests because of an earlier step.

## HAProxy

```sh runnable
mkdir -p ~/lab/hap
cat > ~/lab/hap/haproxy.cfg <<'EOF'
global
    nbthread 2
    stats socket /home/learner/lab/hap/admin.sock mode 600 level admin
    stats timeout 2m
    log stdout format raw local0

defaults
    mode http
    log global
    option httplog
    option dontlognull
    option forwardfor
    option redispatch 1
    retries 2
    timeout connect 2s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    stick-table type ip size 100k expire 30s store http_req_rate(10s)
    http-request track-sc0 src
    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }
    default_backend be_app

backend be_app
    balance roundrobin
    option httpchk GET /health
    http-check expect status 200
    default-server check inter 1s fall 2 rise 2
    server app1 127.0.0.1:8081
    server app2 127.0.0.1:8082
EOF
```

What is new against the earlier lessons' configuration:

- **`option forwardfor`** adds an `X-Forwarded-For` header with the client's address. It adds a header of its own and leaves any the client sent, so the back end receives both.
- **`option redispatch 1`** moves a request to another server on its first retry, and **`retries 2`** allows two retries ([[health-failover-and-affinity]]).
- **`timeout connect 2s`**: a server that does not accept a connection within two seconds counts as failed.
- The stick table and the `deny` rule refuse a client's requests above 10 in 10 seconds with 429. HAProxy counts the refused requests too, which nginx's leaky bucket does not, so a client that keeps sending stays refused longer (the stick tables lesson).
- **`option httpchk GET /health`**, **`http-check expect status 200`** and **`default-server check inter 1s fall 2 rise 2`**: an active check of each server every second, two failures to take it out, two passes to bring it back. `option httplog` is the log format of the last lesson, with its timers and termination state.

```console runnable
$ haproxy -c -V -f ~/lab/hap/haproxy.cfg
Configuration file is valid
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
```

`nlab start` returns once HAProxy listens, so it needs no poll.

## The same requests to both

The loops below send the same requests to nginx, then to HAProxy, one line of answers each. First the spreading:

```console runnable
$ for u in http://lb.example.test/ http://lb.example.test:8280/; do for k in 1 2 3 4; do curl -sS -m 10 --interface 127.0.0.11 -o /dev/null -w '%header{x-app} ' "$u"; done; echo; done
app1 app2 app1 app2
app1 app2 app1 app2
```
<!-- capture: each line alternates between app1 and app2; either may come first -->

Round robin on both. Now what a back end learns about the client. The request claims an `X-Forwarded-For` of its own, as a client behind another proxy would, or a client that lies:

```console runnable
$ curl -sS -m 10 --interface 127.0.0.12 -H 'X-Forwarded-For: 192.0.2.7' http://lb.example.test/ | jq -c '{client} + (.headers | {Host, "X-Forwarded-For"})'
{"client":"127.0.0.1:41822","Host":"lb.example.test","X-Forwarded-For":"192.0.2.7, 127.0.0.12"}
$ curl -sS -m 10 --interface 127.0.0.12 -H 'X-Forwarded-For: 192.0.2.7' http://lb.example.test:8280/ | jq -c '{client} + (.headers | {host, "x-forwarded-for"})'
{"client":"127.0.0.1:41830","host":"lb.example.test:8280","x-forwarded-for":"192.0.2.7, 127.0.0.12"}
```
<!-- capture: nginx sends Host without the port and X-Forwarded-For in its configured case, HAProxy sends both in lower case with the port in host; both end with the curl's address 127.0.0.12; the client ports vary -->

labapp echoes the request it received: **`client`** is the address that connected to it, the balancer on `127.0.0.1` in both cases, and **`headers`** are the request headers with their names as they arrived. Three differences and one likeness:

- **The case of the names.** nginx writes the headers it sets as its configuration spells them, `Host` and `X-Forwarded-For`; HAProxy sends every header name in lower case. Header names are case-insensitive in HTTP, and HTTP/2 requires lower case, so a back end that cares is wrong; the `jq` lines above ask for each spelling.
- **`Host`.** nginx sends **`$host`**, the name without the port; HAProxy passes the client's `Host` header as it came, `lb.example.test:8280`. nginx would do the same with `proxy_set_header Host $http_host;`.
- **`X-Forwarded-For`.** nginx's `$proxy_add_x_forwarded_for` joined the client's claim and its address in one header. HAProxy sent the client's header and added its own; labapp joins repeated headers with `, `, so both read **`192.0.2.7, 127.0.0.12`**.
- **The likeness.** Both kept `192.0.2.7`, which only the client says. A balancer that faces the internet should drop the claim and send only the address it saw: `proxy_set_header X-Forwarded-For $remote_addr;` on nginx, `http-request del-header X-Forwarded-For` in the frontend on HAProxy, before `option forwardfor` adds its own.

## A back end dies

Stop app2, then send four requests to each:

```console runnable
$ nlab kill app2
app2 stopped
$ for u in http://lb.example.test/ http://lb.example.test:8280/; do for k in 1 2 3 4; do curl -sS -m 10 --interface 127.0.0.13 -o /dev/null -w '%{http_code} %header{x-app}, ' "$u"; done; echo; done
200 app1, 200 app1, 200 app1, 200 app1,
200 app1, 200 app1, 200 app1, 200 app1,
```
<!-- capture: eight 200s from app1 -->

Every request succeeded on both. The logs tell how:

```console runnable
$ grep '^127\.0\.0\.13 ' /var/log/nginx/lb.log
127.0.0.13 [18/Nov/2026:11:20:03 +0000] "GET / HTTP/1.1" 200 upstream=127.0.0.1:8082, 127.0.0.1:8081 ustatus=502, 200 rt=0.002 urt=0.000, 0.001
127.0.0.13 [18/Nov/2026:11:20:03 +0000] "GET / HTTP/1.1" 200 upstream=127.0.0.1:8081 ustatus=200 rt=0.001 urt=0.001
127.0.0.13 [18/Nov/2026:11:20:03 +0000] "GET / HTTP/1.1" 200 upstream=127.0.0.1:8081 ustatus=200 rt=0.001 urt=0.001
127.0.0.13 [18/Nov/2026:11:20:03 +0000] "GET / HTTP/1.1" 200 upstream=127.0.0.1:8081 ustatus=200 rt=0.001 urt=0.001
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app2"{print $18}')" = DOWN ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ grep -v WARNING /var/lib/nlab/log/haproxy.log | grep -E '^127\.0\.0\.13:|app2 is DOWN'
127.0.0.13:40112 [18/Nov/2026:11:20:03.141] web be_app/app1 0/0/0/1/1 200 330 - - ---- 1/1/0/0/0 0/0 "GET / HTTP/1.1"
127.0.0.13:40114 [18/Nov/2026:11:20:03.152] web be_app/app1 0/0/0/1/1 200 330 - - ---- 1/1/0/0/+1 0/0 "GET / HTTP/1.1"
127.0.0.13:40116 [18/Nov/2026:11:20:03.160] web be_app/app1 0/0/0/1/1 200 330 - - ---- 1/1/0/0/0 0/0 "GET / HTTP/1.1"
127.0.0.13:40118 [18/Nov/2026:11:20:03.171] web be_app/app1 0/0/0/1/1 200 330 - - ---- 1/1/0/0/+1 0/0 "GET / HTTP/1.1"
Server be_app/app2 is DOWN, reason: Layer4 connection problem, info: "Connection refused", check duration: 0ms. 1 active and 0 backup servers left. 0 sessions active, 0 requeued, 0 remaining in queue.
```
<!-- capture: nginx's first request (or the first that tried app2) lists both servers with 502, 200 and the rest only 8081; HAProxy's requests that tried app2 end their counts with +1, and the DOWN line follows within about two seconds; which requests tried app2 depends on the round-robin position, and the times, ports and sizes vary -->

nginx's first line shows both tries: **`upstream=127.0.0.1:8082, 127.0.0.1:8081`** and **`ustatus=502, 200`**. The connection to app2 was refused, which nginx records as 502 for that try, and `proxy_next_upstream` passed the request to app1. That one failure reached `max_fails=1`, so the next requests skipped app2: for ten seconds (`fail_timeout`), after which nginx tries it again with a live request. Open-source nginx learns that a server is dead only from requests, and checks again the same way.

The poll before the HAProxy `grep` waits until the checks have marked app2 down, which takes up to two seconds. HAProxy's lines show **`+1`** at the end of the connection counts on the requests that round robin gave to app2: one retry, redispatched to app1. The next line is the active check at work: two failed connections a second apart, and app2 was **DOWN**, before any more requests had to try it. When app2 comes back, the checks bring it in after two passes; nginx waits for its ten seconds to pass and a request to succeed.

Neither log has a refused request: the client never saw the failure. nginx's error log has it, as `connect() failed (111: Connection refused) while connecting to upstream` ([[troubleshooting]]).

Bring app2 back, and wait until both balancers use it again:

```console runnable
$ nlab revive app2
app2 on http://127.0.0.1:8082
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app2"{print $18}')" = UP ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ i=0; until curl -sS -m 10 --interface 127.0.0.17 -o /dev/null -w '%header{x-app}' http://lb.example.test/ | grep -q app2 || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
```

The nginx poll sends one request a second, the rate its limit allows, until round robin reaches app2 again, up to the end of `fail_timeout`.

## The rate limit

Fifteen requests at once from one address, to each:

```console runnable
$ for u in http://lb.example.test/ http://lb.example.test:8280/; do for k in $(seq 15); do curl -sS -m 10 --interface 127.0.0.14 -o /dev/null -w '%{http_code}\n' "$u"; done | sort | uniq -c | xargs; done
10 200 5 429
10 200 5 429
```
<!-- capture: ten 200s and five 429s on both; if the fifteen requests take more than a second, nginx may let one more through -->

The same answers, and the same counts as in the stick tables lesson. The logs:

```console runnable
$ grep '^127\.0\.0\.14 ' /var/log/nginx/lb.log | tail -n 1
127.0.0.14 [18/Nov/2026:11:21:40 +0000] "GET / HTTP/1.1" 429 upstream=- ustatus=- rt=0.000 urt=-
$ grep 'limiting requests' /var/log/nginx/error.log | tail -n 1
2026/11/18 11:21:40 [error] 2304#2304: *118 limiting requests, excess: 9.960 by zone "lbper", client: 127.0.0.14, server: lb.example.test, request: "GET / HTTP/1.1", host: "lb.example.test"
$ grep '^127\.0\.0\.14:' /var/lib/nlab/log/haproxy.log | tail -n 1
127.0.0.14:40210 [18/Nov/2026:11:21:40.512] web web/<NOSRV> 0/-1/-1/-1/0 429 212 - - PR-- 1/1/0/0/0 0/0 "GET / HTTP/1.1"
```
<!-- capture: the 429 with no upstream in lb.log, the limiting requests line in the error log, and HAProxy's 429 with web/<NOSRV>, -1 timers and PR--; the times, PIDs, connection numbers, excess, ports and sizes vary -->

nginx's access log has the 429 and **`upstream=-`**: no server was tried, and a variable with no value logs as `-`. The reason is in the error log: **`limiting requests`**, the zone and the client. HAProxy's single line says it all: **`web/<NOSRV>`**, no server; **`0/-1/-1/-1/0`**, the request was read and nothing after it happened; **`PR--`**, the proxy refused it during the request phase.

## Draining during traffic

Draining takes a server out of rotation while the requests it is serving finish. Start four eight-second requests through each balancer in the background, check that two of HAProxy's are on app2, then drain app2 on both, HAProxy at run time and nginx by an edit and a reload. Run this block in one go, within the eight seconds:

```console runnable
$ for k in 1 2 3 4; do ( curl -sS -m 20 --interface 127.0.0.15 -o /dev/null -w 'nginx %{http_code} %header{x-app}\n' 'http://lb.example.test/slow?s=8' > ~/lab/slow-nginx-$k.txt & ); done
$ for k in 1 2 3 4; do ( curl -sS -m 20 --interface 127.0.0.15 -o /dev/null -w 'haproxy %{http_code} %header{x-app}\n' 'http://lb.example.test:8280/slow?s=8' > ~/lab/slow-haproxy-$k.txt & ); done
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app2"{print $5}')" = 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.1; done
$ echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,5,18
svname,scur,status
app1,2,UP
app2,2,UP
$ echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock
$ sudo sed -i 's/server 127.0.0.1:8082;/server 127.0.0.1:8082 drain;/' /etc/nginx/conf.d/lb.conf
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ "$(for k in 1 2; do curl -sS -m 10 --interface 127.0.0.16 -o /dev/null -w '%header{x-app}\n' http://lb.example.test/; done | sort -u)" = app1 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done
$ for u in http://lb.example.test/ http://lb.example.test:8280/; do for k in 1 2 3 4; do curl -sS -m 10 --interface 127.0.0.16 -o /dev/null -w '%header{x-app} ' "$u"; done; echo; done
app1 app1 app1 app1
app1 app1 app1 app1
```
<!-- capture: two slow requests on each HAProxy server before the drain (scur 2 and 2), then new requests only on app1 through both -->

- The parentheses with `&` start each curl in the background of a subshell; `-w` writes the balancer's name, the status and the answering app into a file per request when it ends.
- The first poll waits until HAProxy shows two current sessions (**`scur`**, field 5) on app2.
- **`set server be_app/app2 state drain`** took effect when it returned: no reload, so no poll. New requests skip app2; the two on it carry on.
- nginx's **`drain`** server parameter does the same for new requests: "only requests bound to the server will be proxied to it", and nothing binds requests to a server here. It is open source since 1.29.6. Changing it takes a reload, which nginx makes graceful: new workers take new requests under the new configuration, and the old workers finish the requests they hold, the two on app2 among them, then exit ([[reloads-and-upgrades]]). The poll waits for two app1 answers in a row, which the old configuration's round robin would not give.

Now wait for the slow requests:

```console runnable
$ i=0; until [ "$(cat ~/lab/slow-*.txt 2>/dev/null | wc -l)" -ge 8 ] || [ $i -ge 60 ]; do i=$((i+1)); sleep 0.25; done
$ cat ~/lab/slow-*.txt | sort | uniq -c
      2 haproxy 200 app1
      2 haproxy 200 app2
      2 nginx 200 app1
      2 nginx 200 app2
$ echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,5,18
svname,scur,status
app1,0,UP
app2,0,DRAIN
```
<!-- capture: all eight slow requests answered 200, two on app2 through each balancer; app2 is DRAIN with no current sessions -->

Every request finished, those on app2 included. On HAProxy, **`scur` 0** on a `DRAIN` server says it is safe to stop: nothing is in flight, and nothing new arrives. nginx has no such counter in open source; the sign there is that no `nginx: worker process is shutting down` remains in `ps`, which says the old workers, and the requests they held, are done.

The difference is in the procedure, not the result. HAProxy drained without touching its configuration, and a script or an operator could do it from the socket; the drain lasts until `state ready`, or until a reload, unless a server-state file keeps it (the runtime API lesson). nginx needed a file edit and a reload, which a deployment tool does just as well, and the drain lasts as long as the file says so. With persistence, `drain` matters more on both: clients bound by a cookie or a stick table still reach the draining server until their sessions end. To bring app2 back: `set server be_app/app2 state ready` on HAProxy, and the `drain` removed and a reload on nginx.

## When to pick HAProxy

What this module compared, side by side:

| | Open-source nginx | HAProxy |
| --- | --- | --- |
| Spreading requests | round robin, weights, `least_conn`, `hash`, `ip_hash`, `random`, `least_time` | the same and more: `first`, `uri`, `url_param`, `hdr`, with map-based or consistent hashing |
| A dead server | found by a failed request, retried with `proxy_next_upstream`, skipped for `fail_timeout` | found by active checks; a request that hits it first is redispatched |
| A sick server (`/health` 503) | keeps getting requests; active checks are NGINX Plus | taken out by `option httpchk` |
| Too many requests for a server | `max_conns` refuses with 502; a queue is NGINX Plus | `maxconn` queues them, `timeout queue` bounds the wait |
| Per-client limits | `limit_req`, `limit_conn` | stick tables, with the counters visible and editable at run time |
| Drain, weight, maintenance | an edit and a reload; `drain` open source since 1.29.6 | the runtime API, no reload |
| Statistics | `stub_status` totals; the rest from logs | per frontend, backend and server: `show stat`, the stats page, a Prometheus exporter |
| Logs | the variables you choose; the reason for a failure in the error log | one line with five timers and a termination state |
| Serving files, caching | yes, both on disk | no web server, a small memory cache |

**Pick HAProxy** when the job is load balancing, HTTP or TCP, and you want in open source what nginx keeps for NGINX Plus or does not have: active health checks, queues at a per-server limit, slow start, stick tables, run-time changes without a reload, per-server statistics and an exporter, and logs that say why each request ended. It does that job and little else.

**Pick nginx** when the same server also serves files or caches responses on disk, which HAProxy does not do, and passive failover is enough; or when NGINX Plus is already paid for, which brings active checks, queues, slow start and an API.

**Run both** when the system is large enough to have tiers. A common shape is HAProxy in front, spreading load over several nginx servers that serve files, cache and proxy to applications. nginx then sees HAProxy's address, not the client's: HAProxy's `send-proxy` on a `server` line sends the PROXY protocol, and nginx reads it with `listen 80 proxy_protocol;` and `set_real_ip_from` with `real_ip_header proxy_protocol;`. [[choosing-a-web-server-or-proxy]] weighs these choices across all the servers of this part.

```mistakes
- **Passing on the client's X-Forwarded-For at the edge.** Both balancers keep what the client claimed and append the real address; at the edge, send only `$remote_addr` on nginx, and delete the header before `option forwardfor` on HAProxy.
- **Expecting open-source nginx to take a sick server out.** It sees only failed connections, timeouts and the statuses `proxy_next_upstream` names; a server that answers 200 to traffic and 503 to `/health` keeps its share.
- **Stopping a drained server too early.** Wait for `scur` 0 on HAProxy, and for nginx's old workers to exit after the reload.
- **Comparing two rate limits by their numbers alone.** `rate=1r/s burst=9` and `gt 10` in ten seconds agree on a burst and disagree on a client that keeps sending: HAProxy counts the requests it refuses.
- **Forgetting that a reload undoes HAProxy's run-time drain.** Without a server-state file, the server is back in rotation after the next reload.
```

## How others do it

The same balancer, two back ends with checks, a per-client limit and a drain, in the other servers of this part, one line each:

| Server | The balancer | Pick it when |
| --- | --- | --- |
| **Apache httpd** | `mod_proxy_balancer` (by request count, traffic or busyness); active checks with `mod_proxy_hcheck`; no per-client request limit in the standard modules, `mod_ratelimit` limits bandwidth; drain is status `N` in the balancer-manager page, which only sticky sessions still reach | it already serves the site and its `.htaccess` files ([[apache-httpd-compared]]) |
| **Caddy** | `reverse_proxy` with `lb_policy`, `random` by default; active checks with `health_uri`, passive with `fail_duration`; retries are off unless `lb_try_duration` is set | a short configuration and automatic HTTPS matter most ([[caddy-compared]]) |
| **Traefik** | a service's load balancer, `wrr` by default or `p2c`; `healthCheck` and `passiveHealthCheck`; the `RateLimit` middleware with `average`, `period` and `burst`; servers come and go with the containers that carry their labels | routes and back ends change with containers ([[traefik-compared]]) |
| **Envoy** | a cluster with active health checks and outlier detection, which ejects hosts that fail live requests; the local rate limit filter answers 429; an endpoint its control plane marks `DRAINING` gets no new requests | a service mesh or a fleet of proxies configured over an API ([[envoy-compared]]) |

HAProxy's place among them: a balancer only, like Traefik and Envoy, with no file serving, and the one whose open-source program has the deepest health checks, queues, tables and run-time control of the lot.

## Practice

```quiz
id: sb-xff
question: "A client sends `X-Forwarded-For: 192.0.2.7` to both balancers of this lesson. What does each back end receive?"
options:
  - "Only the client's real address; both balancers replace the header"
  - text: "`192.0.2.7` followed by the client's real address: nginx in one header, HAProxy in a second header that the back end may join to the first"
    correct: true
  - "Only `192.0.2.7`; neither balancer adds anything when the header is present"
  - "nginx appends the address, HAProxy refuses the request"
explain: "`$proxy_add_x_forwarded_for` appends; `option forwardfor` adds its own header and leaves the client's. At the edge, replace the claim."
```

```quiz
id: sb-host
question: "A request for `http://lb.example.test:8280/` reaches the back end through HAProxy with `host: lb.example.test:8280`. The same request through nginx on port 80 with `proxy_set_header Host $host;` arrives with which Host?"
options:
  - text: "`lb.example.test`: `$host` is the name without the port"
    correct: true
  - "`127.0.0.1:8081`, the upstream server's address"
  - "`lb.example.test:80`"
  - "No Host header"
explain: "`$http_host` would pass the client's Host header with its port, as HAProxy does."
```

```quiz
id: sb-dead
question: "app2 has just died. Which statement about the next requests is right?"
options:
  - "Both balancers return 502 until an operator removes app2"
  - text: "nginx retries the first request that hits app2 on app1 and skips app2 for fail_timeout; HAProxy redispatches requests that hit it and its checks take it out within about two seconds"
    correct: true
  - "nginx's active checks take app2 out; HAProxy needs a reload"
  - "Only HAProxy keeps answering; nginx fails every second request"
explain: "nginx's ustatus shows `502, 200` for the try that failed; HAProxy's log shows `+1` retries, then the DOWN message."
```

```quiz
id: sb-drain-nginx
question: "How does open-source nginx 1.31.8 drain app2 while it serves slow requests?"
options:
  - "It cannot; draining is NGINX Plus only"
  - text: "Add `drain` to app2's `server` line and reload: new workers send it nothing new, and the old workers finish the requests they hold"
    correct: true
  - "Send `set server` to nginx's control socket"
  - "Set `max_conns=0` at run time"
explain: "`drain` is open source since 1.29.6; changing it needs a reload. The control API of 1.31.5 reloads and lists processes but does not change servers."
```

```quiz
id: sb-pick
question: "Which job points to HAProxy rather than open-source nginx?"
options:
  - "Serving a static site with a disk cache in front of a PHP application"
  - text: "Balancing a TCP and HTTP service over many servers with active checks, queues and drains done at run time, and per-server metrics"
    correct: true
  - "Hosting forty TLS sites with their own files"
  - "Serving large downloads from disk"
explain: "nginx serves files and caches on disk; HAProxy's open-source program has the balancing features nginx keeps for NGINX Plus."
```

```task
id: sb-match
title: Make both balancers do the same job
goal: |
  The setup started `app1` and `app2`, HAProxy from `/home/learner/lab/hap/haproxy.cfg` (frontend `web` on 8280, backend `be_app` with both servers, no checks), and an nginx server for `lb.example.test` in `/etc/nginx/conf.d/lb.conf` that proxies to both. `~/lab/hap/reload` checks and reloads HAProxy.

  Make them do the same job:

  - **HAProxy**: active checks of `GET /health` on both servers, expecting 200; a request whose server refuses the connection is retried on the other server (`option redispatch`); `X-Forwarded-For` carries the client's address; more than **10** requests in **10 seconds** from one address get **429**.
  - **nginx**: `X-Forwarded-For` carries the client's `X-Forwarded-For`, if any, with the client's address appended; one address may send **10** requests at once, then one a second; the rest get **429**.
hints:
  - "HAProxy, in `defaults`: `option forwardfor` and `option redispatch 1`. In `be_app`: `option httpchk GET /health`, `http-check expect status 200` and `check` on each server, or `default-server check`."
  - "HAProxy, in `web`: `stick-table type ip size 100k expire 30s store http_req_rate(10s)`, `http-request track-sc0 src` and `http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }`."
  - "nginx: `limit_req_zone $binary_remote_addr zone=lbper:10m rate=1r/s;` above the server, and in the location `limit_req zone=lbper burst=9 nodelay;`, `limit_req_status 429;` and `proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;`."
setup: |
  nlab backends 2 > /dev/null
  @include shared/hap-base.sh
  sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
  upstream apps {
      zone apps 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name lb.example.test;

      location / {
          proxy_pass http://apps;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The HAProxy configuration is valid and redispatches
    run: |
      haproxy -c -f /home/learner/lab/hap/haproxy.cfg > /dev/null 2>&1 && echo valid || haproxy -c -f /home/learner/lab/hap/haproxy.cfg 2>&1 | tail -n 3
      grep -Eq '^[[:space:]]*option[[:space:]]+redispatch' /home/learner/lab/hap/haproxy.cfg && echo redispatch || echo "no option redispatch in haproxy.cfg"
    expect: |
      valid
      redispatch
  - name: HAProxy checks both servers with GET /health
    run: |
      echo 'show stat be_app 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, 'NR > 1 && $2 != "" {c = $37; sub(/^\* /, "", c); printf "%s %s ", $2, c} END {print ""}'
    expect: app1 L7OK app2 L7OK
    within: 30
  - name: Both append the client's address to its X-Forwarded-For
    run: |
      r=$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')
      ip=127.4.$((r / 256 % 250 + 2)).$((r % 250 + 2))
      for u in http://lb.example.test/ http://lb.example.test:8280/; do
        curl -sS -m 10 --interface $ip -H 'X-Forwarded-For: 192.0.2.7' "$u" 2>&1 | jq -r '.headers | with_entries(.key |= ascii_downcase) | .["x-forwarded-for"] // "no X-Forwarded-For"' 2>&1 | sed "s/$ip/CLIENT/"
      done
    expect: |
      192.0.2.7, CLIENT
      192.0.2.7, CLIENT
    within: 30
  - name: Both let ten requests through from a fresh address and refuse the twelfth with 429
    run: |
      r=$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')
      n=5
      for u in http://lb.example.test/ http://lb.example.test:8280/; do
        ip=127.$n.$((r / 256 % 250 + 2)).$((r % 250 + 2)); n=6
        for k in 1 2 3 4 5 6 7 8 9 10 11 12; do curl -sS -m 10 --interface $ip -o /dev/null -w '%{http_code} ' "$u" 2>&1; done | awk '{t = ""; for (i = 1; i <= 10; i++) if ($i != "200") t = t " " $i; print "first ten:", (t == "" ? "all 200" : t), "| twelfth:", $12}'
      done
    expect: |
      first ten: all 200 | twelfth: 429
      first ten: all 200 | twelfth: 429
    within: 30
solution: |
  cat > ~/lab/hap/haproxy.cfg <<'EOF'
  global
      nbthread 2
      stats socket /home/learner/lab/hap/admin.sock mode 600 level admin
      stats timeout 2m
      log stdout format raw local0

  defaults
      mode http
      log global
      option httplog
      option dontlognull
      option forwardfor
      option redispatch 1
      retries 2
      timeout connect 2s
      timeout client 30s
      timeout server 30s

  frontend web
      bind :8280
      stick-table type ip size 100k expire 30s store http_req_rate(10s)
      http-request track-sc0 src
      http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }
      default_backend be_app

  backend be_app
      balance roundrobin
      option httpchk GET /health
      http-check expect status 200
      default-server check inter 1s fall 2 rise 2
      server app1 127.0.0.1:8081
      server app2 127.0.0.1:8082
  EOF
  ~/lab/hap/reload
  sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=lbper:10m rate=1r/s;

  upstream apps {
      zone apps 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name lb.example.test;

      location / {
          limit_req zone=lbper burst=9 nodelay;
          limit_req_status 429;
          proxy_pass http://apps;
          proxy_set_header Host $host;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: sb-drain-both
title: Drain app2 on both balancers
goal: |
  The setup started `app1` and `app2`, HAProxy from `/home/learner/lab/hap/haproxy.cfg` (backend `be_app`, stats socket `/home/learner/lab/hap/admin.sock`), and an nginx server for `lb.example.test` in `/etc/nginx/conf.d/lb.conf` that proxies to both.

  Drain `app2` on both, and leave it running:

  - **HAProxy**: at run time, through the stats socket, without editing the configuration or reloading.
  - **nginx**: with the `drain` parameter on app2's `server` line, and a reload.

  New requests through either balancer must then reach only app1.
hints:
  - "`echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock`"
  - "`sudo sed -i 's/server 127.0.0.1:8082;/server 127.0.0.1:8082 drain;/' /etc/nginx/conf.d/lb.conf`, then `sudo nginx -t && sudo nginx -s reload`."
setup: |
  nlab backends 2 > /dev/null
  @include shared/hap-base.sh
  sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
  upstream apps {
      zone apps 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name lb.example.test;

      location / {
          proxy_pass http://apps;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: HAProxy has app2 in forced drain at run time
    run: |
      echo 'show servers state be_app' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk '$4 == "app2" {print "app2 admin state", $7}'
    expect: app2 admin state 8
    within: 30
  - name: nginx's lb.conf drains app2
    run: |
      grep -Eq 'server[[:space:]]+127\.0\.0\.1:8082[^;]*[[:space:]]drain' /etc/nginx/conf.d/lb.conf && echo "app2 drains in lb.conf" || grep -E '127\.0\.0\.1:8082' /etc/nginx/conf.d/lb.conf
    expect: app2 drains in lb.conf
  - name: New requests reach only app1 through both
    run: |
      for u in http://lb.example.test/ http://lb.example.test:8280/; do for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "$u" 2>&1; done; echo; done
    expect: |
      app1 app1 app1 app1
      app1 app1 app1 app1
    within: 30
  - name: app2 still runs and is healthy
    run: |
      out=$(curl -sS -m 10 http://127.0.0.1:8082/health 2>&1)
      echo "$out" | jq -r '"\(.app) health \(.health)"' 2>/dev/null || echo "$out"
    expect: app2 health ok
solution: |
  echo 'set server be_app/app2 state drain' | nc -w 5 -U ~/lab/hap/admin.sock
  sudo sed -i 's/server 127.0.0.1:8082;/server 127.0.0.1:8082 drain;/' /etc/nginx/conf.d/lb.conf
  sudo nginx -t && sudo nginx -s reload
```
