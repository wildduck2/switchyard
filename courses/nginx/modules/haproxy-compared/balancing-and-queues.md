---
id: balancing-and-queues
title: "Balancing, slow start and queues"
summary: "Map HAProxy's balance algorithms to nginx's methods, split traffic by weight on both, and hash URLs to servers: HAProxy's default map-based hashing moves most URLs when a server leaves, while hash-type consistent and nginx's hash ... consistent move only that server's. Watch slowstart raise a returning server's weight step by step where nginx needs NGINX Plus's slow_start, then cap each server at one request: HAProxy's maxconn queues the rest and answers 503 only after timeout queue, open-source nginx's max_conns refuses them with 502, and only NGINX Plus's queue directive waits."
minutes: 40
objectives:
  - "Map roundrobin, static-rr, leastconn, first, source, uri, url_param, hdr, hash and random to nginx's balancing methods"
  - "Split traffic by weight on HAProxy and on nginx"
  - "Keep each URL on one server with balance uri and hash-type consistent, and compare with map-based hashing and with nginx's hash $request_uri consistent"
  - "Bring a returning server up gradually with slowstart, and say what nginx needs for the same"
  - "Queue requests at a per-server maxconn with timeout queue, and compare with nginx's max_conns and NGINX Plus's queue"
sources:
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 configuration manual: balance"
    url: https://docs.haproxy.org/3.2/configuration.html#4.2-balance
  - title: "HAProxy 3.2 configuration manual: server and default-server options"
    url: https://docs.haproxy.org/3.2/configuration.html#5.2
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: upstream server parameters, max_conns"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: the queue directive (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#queue
---

## Three back ends on both

[[upstreams-and-load-balancing]] taught nginx's balancing methods. This lesson puts HAProxy's next to them, then looks at the two things HAProxy does that open-source nginx does not: bringing a server back slowly, and queueing requests when servers are full.

Start three back ends, and write HAProxy's configuration with the health checks of the last lesson and three servers:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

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
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    default_backend be_app

backend be_app
    balance roundrobin
    option httpchk GET /health
    http-check expect status 200
    default-server check inter 1s fall 2 rise 2
    server app1 127.0.0.1:8081 weight 2
    server app2 127.0.0.1:8082
    server app3 127.0.0.1:8083
EOF
cat > ~/lab/hap/reload <<'EOF'
#!/bin/sh
# Check ~/lab/hap/haproxy.cfg, reload nlab's HAProxy, and wait until the master reports the result
log=/var/lib/nlab/log/haproxy.log
n=$(grep -cE 'Loading success|Failed to load worker' "$log")
haproxy -c -f /home/learner/lab/hap/haproxy.cfg || exit 1
kill -USR2 "$(cat /var/lib/nlab/run/haproxy.pid)"
i=0
until [ "$(grep -cE 'Loading success|Failed to load worker' "$log")" -gt "$n" ] || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done
grep -E 'Loading success|Failed to load worker' "$log" | tail -n 1
EOF
chmod +x ~/lab/hap/reload
```

And nginx, with the same three servers and the same weights, for `api.example.test`:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081 weight=2;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://apps;
        proxy_set_header Host $host;
    }
}
EOF
```

```console runnable
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ -n "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test/ 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for u in http://api.example.test/ http://api.example.test:8280/; do echo "$u"; for k in 1 2 3 4 5 6 7 8; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' "$u"; done | sort | uniq -c; done
http://api.example.test/
      4 app1
      2 app2
      2 app3
http://api.example.test:8280/
      4 app1
      2 app2
      2 app3
```
<!-- capture: on both, app1 gets twice the share of app2 and app3 -->

`sort | uniq -c` counts how many answers came from each app. **`weight 2`** on a HAProxy `server` line and **`weight=2`** in nginx mean the same: twice the share. HAProxy's weights go from 0 to 256, default 1; a weight of 0 takes a server out of balancing while leaving it up.

## The algorithms side by side

| HAProxy `balance` | What it does | nginx |
| --- | --- | --- |
| `roundrobin` (default) | In turn, by weight. Weights can change at run time; at most 4095 active servers per backend | The default, weighted round robin |
| `static-rr` | In turn, by weight; weights cannot change at run time, no server limit | (the default) |
| `leastconn` | Fewest connections, round robin among equals; counts queued requests too | `least_conn` |
| `first` | The first server, by id, that has a free slot under its `maxconn`; fills servers in order so that spare ones can be turned off | none |
| `source` | Hash of the client's IP address | `ip_hash` (the first three octets of an IPv4 address) or `hash $remote_addr` |
| `uri` | Hash of the path, or of path and query with `whole`; `len` and `depth` hash only the start | `hash $request_uri` (always path and query) |
| `url_param NAME` | Hash of one query parameter | `hash $arg_NAME` |
| `hdr(NAME)` | Hash of one request header | `hash $http_NAME` |
| `hash EXPR` | Hash of any sample expression, such as `hash req.cookie(user)` | `hash` with any variables |
| `random` or `random(N)` | Random by weight; with N draws (default 2), the least loaded of N picks | `random`, `random two least_conn` (1.15.1) |
| none | Shortest response time | `least_time` (open source since 1.31.0) |

HAProxy's manual recommends `leastconn` for long sessions (databases, LDAP, WebSockets) rather than short HTTP requests, where round robin spreads well; nginx's `least_conn` is common for HTTP because nginx counts per server across workers only with a `zone`. HAProxy's `random` uses the consistent-hash tree with a random key, so it handles servers being added and removed well.

## Hashing URLs to servers

Hashing sends the same key to the same server, which matters for caches: a URL always served by one cache server is cached once. Switch both balancers to hashing by URL. HAProxy first, with **`balance uri whole`**: `uri` alone hashes only the path, the part before `?`; `whole` adds the query, as nginx's `$request_uri` does.

```console runnable
$ sed -i -e 's/^    balance roundrobin$/    balance uri whole/' -e 's/ weight 2$//' ~/lab/hap/haproxy.cfg
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ sudo sed -i -e 's/zone apps 64k;/zone apps 64k;\n    hash $request_uri consistent;/' -e 's/ weight=2;/;/' /etc/nginx/conf.d/lb.conf
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

`sed -e` gives several edits: the balance line changes and the weight goes, so all servers weigh the same. nginx's upstream now starts with `zone apps 64k;` and **`hash $request_uri consistent;`**. Wait until nginx answers four requests for one URL from one server, which round robin never does, then print which server each balancer picks for ten URLs, HAProxy first:

```console runnable
$ i=0; until [ "$(for k in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test/p/x; done | sort -u | wc -l)" -eq 1 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in a b c d e f g h i j; do printf '/p/%s  haproxy %s  nginx %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test:8280/p/$p)" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test/p/$p)"; done | tee ~/lab/before.txt
/p/a  haproxy app2  nginx app3
/p/b  haproxy app3  nginx app1
/p/c  haproxy app1  nginx app1
/p/d  haproxy app2  nginx app2
/p/e  haproxy app3  nginx app3
/p/f  haproxy app1  nginx app2
/p/g  haproxy app2  nginx app1
/p/h  haproxy app3  nginx app3
/p/i  haproxy app1  nginx app2
/p/j  haproxy app2  nginx app1
```
<!-- capture: each balancer spreads the ten URLs over the three apps; the two hash functions differ, so they pick different apps for the same URL -->

Each balancer keeps each URL on one server; the two disagree because they hash differently. `tee` also saves the table. Now stop app3. HAProxy's checks take it out within two seconds; nginx takes it out when a request to it fails:

```console runnable
$ nlab kill app3
app3 stopped
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app3"{print $18}')" = DOWN ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in a b c d e f g h i j; do printf '/p/%s  haproxy %s  nginx %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test:8280/p/$p)" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test/p/$p)"; done > ~/lab/after.txt
$ diff ~/lab/before.txt ~/lab/after.txt
2,3c2,3
< /p/b  haproxy app3  nginx app1
< /p/c  haproxy app1  nginx app1
---
> /p/b  haproxy app1  nginx app1
> /p/c  haproxy app2  nginx app1
...
```
<!-- capture: on nginx only the URLs that were on app3 moved; on HAProxy several URLs that were on app1 or app2 moved too -->

Read the `nginx` column: only the URLs that were on app3 changed, because **`consistent`** makes nginx use *ketama* hashing, where each server owns many points on a ring of hash values and a key goes to the next point; a server that leaves gives its points' keys to its neighbours, and nothing else moves. Read the `haproxy` column: URLs that were on app1 and app2 moved too. HAProxy's default **`hash-type map-based`** puts the servers in an array and picks `hash mod number-of-servers`: smooth, but when the number of servers changes, most keys change server. That is the hashing nginx uses for `hash` without `consistent`.

Give HAProxy the same ring with **`hash-type consistent`**, bring app3 back, and repeat:

```console runnable
$ sed -i 's/^    balance uri whole$/    balance uri whole\n    hash-type consistent/' ~/lab/hap/haproxy.cfg
$ nlab revive app3
app3 on http://127.0.0.1:8083
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ for p in a b c d e f g h i j; do printf '/p/%s  haproxy %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test:8280/p/$p)"; done > ~/lab/before.txt
$ nlab kill app3
app3 stopped
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app3"{print $18}')" = DOWN ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for p in a b c d e f g h i j; do printf '/p/%s  haproxy %s\n' "$p" "$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://api.example.test:8280/p/$p)"; done > ~/lab/after.txt
$ diff ~/lab/before.txt ~/lab/after.txt
1c1
< /p/a  haproxy app3
---
> /p/a  haproxy app2
4c4
< /p/e  haproxy app3
---
> /p/e  haproxy app1
```
<!-- capture: only the lines that were app3 change -->

Only app3's URLs moved. **`hash-type consistent`** builds a tree with many entries per server, by weight, and picks the closest one; without a function named it hashes with `sdbm` and the `avalanche` modifier, which mixes the bits so that similar keys, such as `/p/a` and `/p/b`, land far apart. The other functions, `djb2`, `wt6`, `crc32` and `none`, are named after the method. Consistent hashing is less even than map-based, as the manual warns; HAProxy's **`hash-balance-factor 150`** caps any server at 1.5 times the average load and sends the overflow to the next server on the ring, a bounded-load variant nginx does not have. Consistent hashing also lets weights change while servers run, which the next section needs.

## Slow start

A server that has just come back may need a warm-up: empty caches, cold JIT, connection pools not yet filled. Sending it a full share at once can knock it over again. HAProxy's server parameter **`slowstart`** raises a returning server's weight from almost nothing to full over the time given. Use weight 100 so the steps are visible, and give the servers twenty seconds:

```console runnable
$ sed -i 's/^    default-server check inter 1s fall 2 rise 2$/    default-server check inter 1s fall 2 rise 2 weight 100 slowstart 20s/' ~/lab/hap/haproxy.cfg
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app3"{print $18}')" = DOWN ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ nlab revive app3
app3 on http://127.0.0.1:8083
$ i=0; until [ "$(echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | awk -F, '$2=="app3"{print $18}')" = UP ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,18,19,30
svname,status,weight,throttle
app1,UP,100,
app2,UP,100,
app3,UP,10,10
$ sleep 10; echo 'show stat be_app 4 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f2,18,19,30
svname,status,weight,throttle
app1,UP,100,
app2,UP,100,
app3,UP,60,60
```
<!-- capture: app3's weight and throttle grow between the two readings and are below 100; the exact numbers depend on timing -->

A reload starts every server as UP, so the first poll waits until the new worker's checks have marked the stopped app3 DOWN; revived after that, app3 comes back as a *returning* server. The fields: **`weight`** (field 19) is the effective weight now; **`throttle`** (field 30) is the percentage of slow start reached, empty when the server is not in slow start. The weight is recomputed at each health check, which is why the manual asks for an `inter` much shorter than `slowstart`. The same ramp applies to the server's `maxconn`, if it has one. Slow start never applies when HAProxy starts, which would hold back every server at once, and needs an algorithm whose weights can change: `roundrobin`, `leastconn`, `random`, or hashing with `hash-type consistent`, as here.

nginx's server parameter **`slow_start=30s`** does the same, and is NGINX Plus only; it also cannot be used with `hash`, `ip_hash` or `random`. Open-source nginx brings a server back at full weight. The open-source workaround is to bring it back by hand with a low `weight=` and raise it over a few reloads.

## Full servers: queue or refuse

The last difference is the most important under load. Cap each server at one request at a time, and send four slow requests at once. HAProxy first, with a simpler backend of two servers and no checks:

```sh runnable
sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
cat >> ~/lab/hap/haproxy.cfg <<'EOF'
backend be_app
    balance roundrobin
    timeout queue 10s
    server app1 127.0.0.1:8081 maxconn 1
    server app2 127.0.0.1:8082 maxconn 1
EOF
```

- **`maxconn 1`** on a server: at most one request in flight to it. In HTTP mode this counts requests, not connections. Requests above the limit **wait in a queue** instead of being refused.
- **`timeout queue 10s`**: how long a request may wait in the queue before HAProxy gives up with a 503. If it is not set, `timeout connect` is used.

```console runnable
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ seq 4 | xargs -P 4 -I{} curl -sS -m 10 -o /dev/null -w '{} %{http_code} %header{x-app}\n' 'http://api.example.test:8280/slow?s=2' | sort
1 200 app1
2 200 app2
3 200 app1
4 200 app2
```
<!-- capture: all four answer 200, two from each app; the request numbers and their order vary -->

`xargs -P 4` runs four `curl`s at once and waits for all of them, replacing `{}` with the number from `seq`; the URL is quoted because of the `?`. All four got a 200: two were served at once, two waited about two seconds in the queue for a free slot. The log shows the wait:

```console runnable
$ grep 'slow?s=2' /var/lib/nlab/log/haproxy.log | tail -n 4
127.0.0.1:41020 [18/Nov/2026:10:41:02.114] web be_app/app1 0/0/0/2003/2003 200 333 - - ---- 4/4/3/1/0 0/0 "GET /slow?s=2 HTTP/1.1"
127.0.0.1:41022 [18/Nov/2026:10:41:02.114] web be_app/app2 0/0/0/2002/2002 200 333 - - ---- 4/4/2/1/0 0/0 "GET /slow?s=2 HTTP/1.1"
127.0.0.1:41024 [18/Nov/2026:10:41:02.115] web be_app/app1 0/2004/0/2002/4006 200 333 - - ---- 2/2/1/1/0 0/1 "GET /slow?s=2 HTTP/1.1"
127.0.0.1:41026 [18/Nov/2026:10:41:02.115] web be_app/app2 0/2003/1/2002/4006 200 333 - - ---- 2/2/0/1/0 0/1 "GET /slow?s=2 HTTP/1.1"
```
<!-- capture: two lines with a second timer near 0 and two near 2000; the times, ports and counts vary -->

The second timer, **`Tw`**, is the time spent waiting in the queue: about 2000 ms for the two that queued, and their total, the last timer, about 4000 ms. The field after the counts, **`0/1`**, is how many requests were ahead of this one in the server's queue and in the backend's. The runtime API keeps the peak:

```console runnable
$ echo 'show stat be_app 2 -1' | nc -w 5 -U ~/lab/hap/admin.sock | cut -d, -f1-4
# pxname,svname,qcur,qmax
be_app,BACKEND,0,2
```
<!-- capture: qmax is 2 -->

`show stat be_app 2 -1` asks for the backend's own line (type 2). **`qcur`** is requests queued now and **`qmax`** the most there have been. A request that has no server yet waits in the **backend's queue**, served by whichever server frees first; one bound to a server, by a cookie for example, waits in that **server's queue**, which **`maxqueue`** can limit, sending the excess to other servers. Now make the queue impatient:

```console runnable
$ sed -i 's/^    timeout queue 10s$/    timeout queue 1s/' ~/lab/hap/haproxy.cfg
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ seq 4 | xargs -P 4 -I{} curl -sS -m 10 -o /dev/null -w '{} %{http_code} %header{x-app}\n' 'http://api.example.test:8280/slow?s=2' | sort -k2
1 200 app1
3 200 app2
2 503 
4 503 
$ grep ' 503 ' /var/lib/nlab/log/haproxy.log | tail -n 1
127.0.0.1:41120 [18/Nov/2026:10:42:10.517] web be_app/<NOSRV> 0/1001/-1/-1/1001 503 217 - - sQ-- 4/4/3/0/0 0/1 "GET /slow?s=2 HTTP/1.1"
```
<!-- capture: two 200s and two 503s; the 503 lines show a queue wait of about 1000 ms and termination state sQ-- -->

`sort -k2` sorts by the second field, the status. The two that waited more than a second got a 503. **`<NOSRV>`**: no server was ever assigned; **`sQ--`**: a server-side timeout (`s`) while in the queue (`Q`).

Now nginx. Open-source nginx has a per-server limit since 1.11.5, **`max_conns`**, but no queue:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081 max_conns=1;
    server 127.0.0.1:8082 max_conns=1;
}

server {
    listen 80;
    server_name api.example.test;

    location / {
        proxy_pass http://apps;
        proxy_set_header Host $host;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ "$(seq 4 | xargs -P 4 -I{} curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://api.example.test/slow?s=1' | grep -c 502)" -gt 0 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
$ seq 4 | xargs -P 4 -I{} curl -sS -m 10 -o /dev/null -w '{} %{http_code} %header{x-app}\n' 'http://api.example.test/slow?s=2' | sort -k2
1 200 app1
2 200 app2
3 502 
4 502 
$ grep 'no live upstreams' /var/log/nginx/error.log | tail -n 1
2026/11/18 10:43:31 [error] 54#54: *88 no live upstreams while connecting to upstream, client: 127.0.0.1, server: api.example.test, request: "GET /slow?s=2 HTTP/1.1", upstream: "http://apps/slow?s=2", host: "api.example.test"
```
<!-- capture: two 200s and two 502s at once, and a "no live upstreams" error -->

The poll waits until the new limit refuses something. With both servers at their limit, nginx finds no server it may use and answers **502** at once, logging **`no live upstreams`**. `max_conns` needs the `zone` to count across workers; without one, each worker counts on its own, so the real limit is `max_conns` times the number of workers. Waiting instead of refusing is NGINX Plus's **`queue`** directive:

```nginx
upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081 max_conns=1;
    server 127.0.0.1:8082 max_conns=1;
    queue 100 timeout=10s;   # NGINX Plus only
}
```

`queue 100` holds up to 100 requests, `timeout=10s` is the wait (default 60 s), and a request that overflows or times out gets a 502, where HAProxy sends a 503. On open-source nginx, the way to protect a fragile back end without refusing is to put HAProxy, or another balancer with queues, between nginx and it, or to limit clients before they arrive with `limit_req` and `limit_conn`, as the next lesson compares.

```mistakes
- **Using `balance uri` and expecting the query to count.** Without `whole`, only the part before `?` is hashed; `/item?id=1` and `/item?id=2` go to the same server.
- **Hashing for a cache with the default `hash-type`.** map-based moves most keys when a server goes down or comes back; use `hash-type consistent`, like nginx's `consistent`.
- **Expecting `slowstart` after a restart of HAProxy.** It applies only to a server returning from DOWN, and only with an algorithm whose weights can change.
- **Setting `maxconn` and forgetting the queue timeout.** Without `timeout queue`, queued requests wait `timeout connect`, often a few seconds, and then get a 503.
- **Expecting `max_conns` in open-source nginx to queue.** It refuses with 502; the `queue` directive is NGINX Plus only.
```

## Practice

```quiz
id: bq-map-based
question: "A backend uses `balance uri` with the default hash-type. One of four servers goes down. What happens to the URL-to-server mapping?"
options:
  - "Only the URLs of the server that went down move"
  - text: "Most URLs move, because the server is picked by the hash modulo the number of servers"
    correct: true
  - "Nothing moves until a reload"
  - "Every URL goes to the first server"
explain: "map-based is smooth but static; hash-type consistent, like nginx's hash ... consistent, moves only the keys of the server that changed."
```

```quiz
id: bq-uri-whole
question: "Which HAProxy line hashes the same key as nginx's `hash $request_uri consistent`, path and query?"
options:
  - "`balance uri`"
  - text: "`balance uri whole` with `hash-type consistent`"
    correct: true
  - "`balance url_param uri`"
  - "`balance source`"
explain: "balance uri hashes only the part before the question mark unless whole is given."
```

```quiz
id: bq-slowstart
question: "A server with `slowstart 30s` comes back after failing its checks. What does HAProxy do?"
options:
  - "It keeps it out for 30 seconds"
  - text: "It raises the server's weight, and its maxconn if set, linearly to full over 30 seconds"
    correct: true
  - "It sends it one request every 30 seconds"
  - "Nothing; slowstart applies only when HAProxy starts"
explain: "The throttle column of show stat shows the percentage reached. nginx's slow_start is NGINX Plus only."
```

```quiz
id: bq-queue
question: "Each server has `maxconn 1`, `timeout queue` is 10s, and four requests of two seconds arrive at once on two servers. What do the clients get?"
options:
  - "Two 200s and two 503s"
  - text: "Four 200s; two of them wait about two seconds in the queue"
    correct: true
  - "Two 200s and two 502s"
  - "Four 503s"
explain: "Requests above maxconn queue until a slot frees or timeout queue expires; open-source nginx's max_conns would refuse the extra two with 502."
```

```quiz
id: bq-nosrv
question: "A HAProxy log line shows `be_app/<NOSRV>`, a second timer of 1001, status 503 and termination state `sQ--`. What happened?"
options:
  - "The server refused the connection"
  - text: "The request waited in the queue until timeout queue expired and never got a server"
    correct: true
  - "The client closed the connection while queued"
  - "A deny rule rejected it"
explain: "s is a server-side timeout, Q the queue phase; the second timer, Tw, is the time spent in the queue."
```

```task
id: bq-consistent
title: Keep every URL on one server, on both
goal: |
  The setup started `app1`, `app2` and `app3`, and HAProxy from `/home/learner/lab/hap/haproxy.cfg` with backend `be_app` (round robin over app1 and app2). `~/lab/hap/reload` checks and reloads it.

  1. Change `be_app` to hash the **whole URI**, path and query, with **consistent** hashing, over the three servers `app1`, `app2` and `app3` (127.0.0.1:8081 to 8083), and reload.
  2. Write `/etc/nginx/conf.d/lb.conf`: a server for `api.example.test` on port 80 that proxies to an `upstream` over the same three servers, with a `zone` and consistent hashing of `$request_uri`. Test and reload nginx.

  On both, the same URL must always reach the same server.
hints:
  - "HAProxy: `balance uri whole` and `hash-type consistent` in the backend, and a third `server` line."
  - "nginx: `upstream apps { zone apps 64k; hash $request_uri consistent; server 127.0.0.1:8081; ... }` and `proxy_pass http://apps;`."
  - "`sudo nginx -t && sudo nginx -s reload`; `~/lab/hap/reload`."
setup: |
  nlab backends 3 > /dev/null
  @include shared/hap-base.sh
  sudo rm -f /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
checks:
  - name: HAProxy hashes the whole URI with consistent hashing over three servers
    run: |
      c=/home/learner/lab/hap/haproxy.cfg
      haproxy -c -f $c > /dev/null 2>&1 || { haproxy -c -f $c 2>&1 | tail -n 3; exit 0; }
      grep -Eq '^[[:space:]]*balance[[:space:]]+uri([[:space:]].*)?[[:space:]]whole' $c && echo uri-whole || echo "no balance uri whole"
      grep -Eq '^[[:space:]]*hash-type[[:space:]]+consistent' $c && echo consistent || echo "no hash-type consistent"
      echo 'show stat be_app 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, '$1=="be_app"{print $2}' | sort | xargs
    expect: |
      uri-whole
      consistent
      app1 app2 app3
    within: 30
  - name: nginx hashes $request_uri consistently
    run: |
      grep -hEq '^[[:space:]]*hash[[:space:]]+\$request_uri[[:space:]]+consistent[[:space:]]*;' /etc/nginx/conf.d/*.conf && echo consistent || echo "no hash \$request_uri consistent in conf.d"
    expect: consistent
  - name: The same URL reaches the same server, on HAProxy and on nginx
    run: |
      for base in http://api.example.test:8280 http://api.example.test; do
        r=""
        for p in /a /b/c /d?x=1 /d?x=2 /e /f/g; do
          one=$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "$base$p" 2>&1)
          two=$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "$base$p" 2>&1)
          three=$(curl -sS -m 10 -o /dev/null -w '%header{x-app}' "$base$p" 2>&1)
          if [ -n "$one" ] && [ "$one" = "$two" ] && [ "$two" = "$three" ]; then r="$r same"; else r="$r $p:$one/$two/$three"; fi
        done
        echo "$base$r"
      done
    expect: |
      http://api.example.test:8280 same same same same same same
      http://api.example.test same same same same same same
    within: 30
solution: |
  sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
  cat >> ~/lab/hap/haproxy.cfg <<'EOF'
  backend be_app
      balance uri whole
      hash-type consistent
      server app1 127.0.0.1:8081
      server app2 127.0.0.1:8082
      server app3 127.0.0.1:8083
  EOF
  ~/lab/hap/reload
  sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
  upstream apps {
      zone apps 64k;
      hash $request_uri consistent;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://apps;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: bq-queue-not-refuse
title: Queue requests instead of refusing them
goal: |
  The setup started `app1` and `app2` and HAProxy from `/home/learner/lab/hap/haproxy.cfg`, with backend `be_app` over both. `~/lab/hap/reload` checks and reloads it.

  Protect the back ends: each server may handle **at most one** request at a time. Requests above that must **wait** rather than fail, for up to **10 seconds**. Four requests to `/slow?s=1` sent at once must then all get a 200.
hints:
  - "`maxconn 1` on each `server` line, or once on a `default-server` line before them."
  - "`timeout queue 10s` in the backend (or in `defaults`)."
  - "`seq 4 | xargs -P 4 -I{} curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' 'http://example.test:8280/slow?s=1'` sends four at once."
setup: |
  nlab backends 2 > /dev/null
  @include shared/hap-base.sh
checks:
  - name: The configuration is valid
    run: |
      haproxy -c -f /home/learner/lab/hap/haproxy.cfg > /dev/null 2>&1 && echo valid || haproxy -c -f /home/learner/lab/hap/haproxy.cfg 2>&1 | tail -n 3
    expect: valid
  - name: Each server is limited to one request
    run: |
      echo 'show stat be_app 4 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, '$2=="app1"||$2=="app2"{print $2, "slim", $7}'
    expect: |
      app1 slim 1
      app2 slim 1
    within: 30
  - name: The queue waits up to 10 seconds
    run: |
      grep -Eq '^[[:space:]]*timeout[[:space:]]+queue[[:space:]]+(10s|10000)([[:space:]]|$)' /home/learner/lab/hap/haproxy.cfg && echo ten-seconds || echo "no timeout queue 10s in haproxy.cfg"
    expect: ten-seconds
  - name: Four requests at once all get 200
    run: |
      seq 4 | xargs -P 4 -I{} curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://example.test:8280/slow?s=1' 2>&1 | sort | xargs
    expect: 200 200 200 200
    within: 30
  - name: Some of them waited in the queue
    run: |
      q=$(echo 'show stat be_app 2 -1' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | awk -F, '$2=="BACKEND"{print $4}')
      if [ -n "$q" ] && [ "$q" -gt 0 ] 2>/dev/null; then echo queued; else echo "backend qmax is '$q'"; fi
    expect: queued
solution: |
  sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
  cat >> ~/lab/hap/haproxy.cfg <<'EOF'
  backend be_app
      balance roundrobin
      timeout queue 10s
      server app1 127.0.0.1:8081 maxconn 1
      server app2 127.0.0.1:8082 maxconn 1
  EOF
  ~/lab/hap/reload
```
