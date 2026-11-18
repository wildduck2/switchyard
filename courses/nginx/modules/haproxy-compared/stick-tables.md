---
id: stick-tables
title: "Stick tables, rate limits and persistence"
summary: "A stick table is HAProxy's in-memory database of counters per key. Track each client's request rate and requests in flight, deny the excess with 429 and compare with nginx's limit_req and limit_conn, including the one difference that changes who gets through: HAProxy counts the requests it denies, nginx's leaky bucket does not. Read and clear entries on the runtime API, which nginx cannot show, pin clients to a server with stick on src and with an inserted cookie, and compare with nginx's hash and sticky, open source since 1.29.6. Then see how peers share and keep tables where nginx needs NGINX Plus's zone_sync."
minutes: 40
objectives:
  - "Declare a stick table with type, size, expire and store, and track clients into it with http-request track-sc0"
  - "Deny clients above a request rate or a number of requests in flight with 429, and compare with limit_req and limit_conn"
  - "Explain why a client over the limit stays blocked on HAProxy and gets the configured rate through on nginx"
  - "Read and clear a table with show table and clear table"
  - "Pin clients to a server with stick on src and with cookie insert, and compare with nginx's ip_hash, hash and sticky"
  - "Say how peers replicate tables and keep them across a reload, and what nginx needs for the same"
sources:
  - title: "HAProxy 3.2 configuration manual"
    url: https://docs.haproxy.org/3.2/configuration.html
  - title: "HAProxy 3.2 management guide"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy blog: four examples of HAProxy rate limiting"
    url: https://www.haproxy.com/blog/four-examples-of-haproxy-rate-limiting
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx: ngx_http_limit_conn_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html
  - title: "nginx: ngx_http_upstream_module, sticky"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#sticky
---

## A table of counters

nginx keeps per-client state for one purpose at a time: a `limit_req_zone` holds request rates, a `limit_conn_zone` connection counts, a `sticky learn` zone sessions ([[rate-and-connection-limits]], [[health-failover-and-affinity]]). HAProxy has one general structure for all of it, the **stick table**: a table in memory with a key per row, a client address, a cookie value, an API key, and a set of counters per row that you choose. Rate limits, connection limits, abuse detection and persistence are all rules that read and write it.

Start two back ends, and write a configuration whose frontend tracks every client:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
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
    stick-table type ip size 100k expire 30s store http_req_rate(10s),conn_cur
    http-request track-sc0 src
    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }
    default_backend be_app

backend be_app
    balance roundrobin
    server app1 127.0.0.1:8081
    server app2 127.0.0.1:8082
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

The three new lines in `frontend web`:

- **`stick-table type ip size 100k expire 30s store http_req_rate(10s),conn_cur`** declares the table. A proxy holds at most one, and it takes the proxy's name, `web`. **`type ip`** makes the keys IPv4 addresses; the other types are `ipv6`, `integer`, `string len N` and `binary len N`. **`size 100k`** is the most rows, 102400; when it is full, the oldest rows are dropped. **`expire 30s`** removes a row 30 seconds after it was last touched. **`store`** lists the counters: **`http_req_rate(10s)`**, HTTP requests over a sliding ten-second period, and **`conn_cur`**, how many streams track the row right now. Others include `http_req_cnt` (a total), `conn_rate(PERIOD)`, `http_err_rate(PERIOD)`, `bytes_in_rate(PERIOD)` and general-purpose counters, `gpc` and `gpt`, that rules set themselves.
- **`http-request track-sc0 src`** looks up the client's source address in the table, creates the row if needed, and attaches it to this request as *sticky counter 0*. Three sticky counters exist by default, `sc0` to `sc2`, so one request can be tracked in three tables by three keys; `table NAME` tracks in another proxy's table.
- **`http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }`** reads the rate from sticky counter 0 and refuses the request with 429 when it is above 10. `deny` answers 403 unless `deny_status` says otherwise. `http-request` rules run in the order written, so the tracking line must come first.

And nginx, with the closest equivalent: one request per second with a burst of nine, so ten pass at once:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
limit_req_zone $binary_remote_addr zone=perip:10m rate=1r/s;

upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name api.example.test;

    location / {
        limit_req zone=perip burst=9 nodelay;
        limit_req_status 429;
        proxy_pass http://apps;
        proxy_set_header Host $host;
    }
}
EOF
```

## Fifteen requests at once

```console runnable
$ nlab start haproxy ~/lab/hap/haproxy.cfg
haproxy runs /home/learner/lab/hap/haproxy.cfg, listening on 8280
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ -n "$(curl -sS -m 10 --interface 127.0.0.9 -o /dev/null -w '%header{x-app}' http://api.example.test/ 2>/dev/null)" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
$ for u in http://api.example.test/ http://api.example.test:8280/; do echo "$u"; for k in $(seq 15); do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' "$u"; done | sort | uniq -c; done
http://api.example.test/
     10 200
      5 429
http://api.example.test:8280/
     10 200
      5 429
```
<!-- capture: ten 200s and five 429s on both; if the fifteen requests take more than a second, nginx may let one more through -->

The poll sends its requests from **`--interface 127.0.0.9`**: curl binds that source address, and every `127.x.y.z` address belongs to the loopback interface on Linux, so the poll's requests count against a different client than the test. Both balancers passed ten and refused five, with 429 because of `limit_req_status 429` and `deny_status 429`; both default to 503 and 403. They counted differently to get there. nginx's leaky bucket leaks one request per second and holds nine above that; HAProxy counted fifteen requests in the last ten seconds and refused everything above ten.

Now keep going at one request per second, well within the rate both claim to allow:

```console runnable
$ echo 'nginx haproxy'; for k in 1 2 3 4 5; do sleep 1; echo "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test/) $(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://api.example.test:8280/)"; done
nginx haproxy
200 429
200 429
200 429
200 429
200 429
```
<!-- capture: nginx answers 200 every second; HAProxy keeps refusing until the ten-second rate falls to ten -->

nginx lets the client through at the configured rate: its bucket leaked one request each second, and **refused requests are not added to it**. HAProxy keeps refusing: `track-sc0` counted every request, **denied ones included**, so a client that keeps knocking stays above ten per ten seconds and stays blocked until it slows down. For an abuser that is usually what you want; for a well-behaved client that bursts once, it is harsher than nginx. To count only accepted requests in HAProxy, rules increment a general-purpose counter after the deny rule and the limit reads its rate, as HAProxy's [rate-limiting examples](https://www.haproxy.com/blog/four-examples-of-haproxy-rate-limiting) show.

## Reading the table

The runtime API shows each row, something open-source nginx has no way to do for its zones:

```console runnable
$ echo 'show table web' | nc -w 5 -U ~/lab/hap/admin.sock
# table: web, type: ip, size:102400, used:1
0x7f3a1c02a0c8: key=127.0.0.1 use=0 exp=29204 shard=0 conn_cur=0 http_req_rate(10000)=20
```
<!-- capture: one row for 127.0.0.1 with a rate of about 20; the poll's 127.0.0.9 asked only nginx; the address, exp and shard vary -->

- **`# table: web, type: ip, size:102400, used:1`**: the table's name, key type, capacity and rows in use.
- **`0x7f3a1c02a0c8:`**: where the row lives in memory, which only matters for debugging.
- **`key=127.0.0.1`**: the client. **`use=0`**: how many requests are tracking the row right now. **`exp=29204`**: milliseconds until the row expires, reset to 30 s each time the row is touched. **`shard=0`**: tables are split into shards so that threads rarely wait for each other.
- **`conn_cur=0`** and **`http_req_rate(10000)=20`**: the stored counters, the period in milliseconds: fifteen requests, then five more, all within ten seconds.

`show table web data.http_req_rate gt 10` prints only rows above 10, and `key 127.0.0.1` one row. **`clear table web key 127.0.0.1`** deletes a row, which unblocks that client at once:

```console runnable
$ echo 'clear table web key 127.0.0.1' | nc -w 5 -U ~/lab/hap/admin.sock
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test:8280/
200
```

`set table web key 127.0.0.1 data.gpt0 1` writes a value instead, which rules can read, for example to block a client by hand. In nginx, a client limited by `limit_req` waits until the bucket has leaked, or nginx restarts; there is no per-key view or command without NGINX Plus's API, and even that shows zone totals and key-value stores, not the `limit_req` keys.

## Requests in flight

Rates are one limit; the other is how many requests one client has open at once, nginx's `limit_conn`. The table already stores `conn_cur`. Add a second deny rule after the first:

```console runnable
$ sed -i 's/^    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }$/&\n    http-request deny deny_status 429 if { sc_conn_cur(0) gt 2 }/' ~/lab/hap/haproxy.cfg
$ grep 'http-request' ~/lab/hap/haproxy.cfg
    http-request track-sc0 src
    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 10 }
    http-request deny deny_status 429 if { sc_conn_cur(0) gt 2 }
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
```

`&` in a `sed` replacement is the matched text, so the line is kept and the new one follows it. **`sc_conn_cur(0)`** counts the streams tracking this client's row, this one included. Tracking with `http-request` starts when a request arrives and stops when it is done, so here it is the number of the client's requests in flight. The nginx side needs a zone and a limit:

```sh runnable
sudo sed -i 's/^limit_req_zone .*$/&\nlimit_conn_zone $binary_remote_addr zone=perconn:10m;/' /etc/nginx/conf.d/lb.conf
sudo sed -i 's/^        limit_req_status 429;$/&\n        limit_conn perconn 2;\n        limit_conn_status 429;/' /etc/nginx/conf.d/lb.conf
```

**`limit_conn_zone $binary_remote_addr zone=perconn:10m`** keys a zone by client address, **`limit_conn perconn 2`** allows two at once, and **`limit_conn_status 429`** replaces the default 503. In HTTP/1.1, nginx counts a connection only while it has a request being processed, so it too counts requests in flight; in HTTP/2 and HTTP/3, each concurrent request counts separately.

Send four slow requests at once from a fresh address, so the rate limit stays out of it:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
$ i=0; until [ "$(seq 4 | xargs -P 4 -I{} curl -sS -m 10 --interface 127.0.0.8 -o /dev/null -w '%{http_code}\n' 'http://api.example.test/slow?s=1' | grep -c 429)" -gt 0 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
$ for u in http://api.example.test http://api.example.test:8280; do echo "$u"; seq 4 | xargs -P 4 -I{} curl -sS -m 10 --interface 127.0.0.3 -o /dev/null -w '%{http_code}\n' "$u/slow?s=2" | sort | uniq -c; done
http://api.example.test
      2 200
      2 429
http://api.example.test:8280
      2 200
      2 429
```
<!-- capture: two of the four pass on each, the other two get 429 at once -->

The poll waits, from yet another address, until nginx's new limit refuses something. Then both let two through and refused the other two at once.

## Pinning a client to a server

The same tables remember which server a client used. In a backend, **`stick on src`** looks the client's address up in the backend's table: if a row exists, the request goes to the server stored there; if not, the balancer picks one and the choice is stored. Replace the backend:

```sh runnable
sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
cat >> ~/lab/hap/haproxy.cfg <<'EOF'
backend be_app
    balance roundrobin
    stick-table type ip size 100k expire 30m
    stick on src
    server app1 127.0.0.1:8081
    server app2 127.0.0.1:8082
EOF
```

`stick on src` is short for two rules, `stick match src` (route by the table) and `stick store-request src` (record the choice). The table stores the server, so it needs no `store` list.

```console runnable
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ for ip in 127.0.0.4 127.0.0.5; do printf '%s ' "$ip"; for k in 1 2 3 4; do curl -sS -m 10 --interface $ip -o /dev/null -w '%header{x-app} ' http://api.example.test:8280/; done; echo; done
127.0.0.4 app1 app1 app1 app1
127.0.0.5 app2 app2 app2 app2
$ echo 'show table be_app' | nc -w 5 -U ~/lab/hap/admin.sock
# table: be_app, type: ip, size:102400, used:2
0x7f3a1c02b210: key=127.0.0.4 use=0 exp=1799411 shard=0 server_id=1 server_key=app1
0x7f3a1c02b2b8: key=127.0.0.5 use=0 exp=1799620 shard=0 server_id=2 server_key=app2
```
<!-- capture: each address keeps one app; the rows store server_id and server_key -->

Round robin chose the first time; the table decided every time after. **`server_id`** is the server's numeric id, its position unless `id` sets it, and **`server_key`** its name. nginx's nearest equivalents are `ip_hash` and `hash $remote_addr consistent`, which compute the server from the address every time and keep nothing. The difference shows when servers change: when a server is added, a hash sends some clients to the new one, while a table keeps every known client where it was until its row expires. When the stored server is down, HAProxy ignores the row and balances the client to a server that is up.

Persistence by address is coarse: many clients behind one NAT share an address. The usual HTTP way is a cookie the balancer sets. Replace the backend again:

```sh runnable
sed -i '/^backend be_app$/,$d' ~/lab/hap/haproxy.cfg
cat >> ~/lab/hap/haproxy.cfg <<'EOF'
backend be_app
    balance roundrobin
    cookie SERVERID insert indirect nocache
    server app1 127.0.0.1:8081 cookie a1
    server app2 127.0.0.1:8082 cookie a2
EOF
```

- **`cookie SERVERID insert`**: HAProxy adds `Set-Cookie: SERVERID=VALUE` to the response of a client that has no valid one, and routes clients that send it to that server. **`indirect`** removes the cookie from requests before they reach the server, so the application never sees it, and sends no new `Set-Cookie` to a client whose cookie is already right. **`nocache`** marks responses that set the cookie as not cacheable, so a shared cache does not hand one cookie to everyone.
- **`cookie a1`** on a server line is the value that names it.

```console runnable
$ ~/lab/hap/reload
[NOTICE]   (4120) : Loading success.
$ curl -sS -m 10 -o /dev/null -D - http://api.example.test:8280/ | grep -iE '^(x-app|set-cookie|cache-control):'
x-app: app1
set-cookie: SERVERID=a1; path=/
cache-control: private
$ for k in 1 2 3; do curl -sS -m 10 -b SERVERID=a2 -o /dev/null -w '%header{x-app} ' http://api.example.test:8280/; done; echo
app2 app2 app2
$ curl -sS -m 10 -b 'SERVERID=a2; theme=dark' http://api.example.test:8280/ | jq -r .headers.cookie
theme=dark
```
<!-- capture: the Set-Cookie and Cache-Control headers; the app does not see SERVERID -->

The cookie has no `expires`, so it lasts until the browser closes, and `path=/`. `-b` sends a cookie; with `SERVERID=a2`, every request reaches app2. labapp echoed the `Cookie` header it received: `indirect` took `SERVERID` out and left `theme`.

Open-source nginx has had the same since 1.29.6, the `sticky` directive of [[health-failover-and-affinity]]:

```nginx
upstream apps {
    zone apps 64k;
    sticky cookie srv_id path=/;
    server 127.0.0.1:8081 route=a1;
    server 127.0.0.1:8082 route=a2;
}
```

`route=` sets the cookie's value, as `cookie a1` does in HAProxy; without it nginx uses an MD5 hash of the server's address. One difference: nginx leaves its cookie in the request it passes on, where `indirect` removes HAProxy's. `sticky learn`, which follows a cookie the application sets, is HAProxy's `cookie NAME prefix` or `stick on req.cookie(NAME)` with `stick store-response res.cook(NAME)`.

## Sharing and keeping tables: peers

Two things happen to a stick table that nginx handles differently.

- **A reload.** The new worker starts with empty tables: every rate, every pinned client is forgotten. nginx keeps its `limit_req`, `limit_conn` and `sticky learn` zones across a reload, because the master keeps the shared memory when a zone's name and size do not change.
- **Several balancers.** Two HAProxy servers behind one address each count on their own, so a client spread over both gets twice the limit.

HAProxy solves both with a **`peers`** section: the listed HAProxy processes push table updates to each other over TCP, and on a reload the old worker pushes its tables to the new one through the local peer.

```
global
    localpeer lb1

peers lab
    peer lb1 127.0.0.1:10001
    peer lb2 192.0.2.12:10001

frontend web
    stick-table type ip size 100k expire 30s store http_req_rate(10s) peers lab
```

**`localpeer lb1`** names this process (it defaults to the host name), **`peer NAME ADDRESS:PORT`** lists every member, this one included, and **`peers lab`** on the table replicates it. Open-source nginx cannot share a zone between servers; NGINX Plus does it with the `zone_sync` module and the `sync` parameter of `limit_req_zone` (1.15.3) and `sticky learn`, both NGINX Plus only.

```mistakes
- **Putting `track-sc0` after the rule that reads it.** `http-request` rules run in order; `sc_http_req_rate(0)` on an untracked counter returns nothing and never matches.
- **Expecting a blocked client to get the rate through, as with nginx.** HAProxy counts denied requests too; the client stays blocked until it slows down.
- **Two `stick-table` lines in one proxy.** A proxy holds one table; a second table lives in a backend of its own, often an empty one used only for its table, or in a `peers` section.
- **Forgetting `deny_status`.** `http-request deny` answers 403, and nginx's limits answer 503, unless told otherwise.
- **Expecting stick tables to survive a reload.** Without a `peers` section with the local peer, a reload empties them.
```

## Practice

```quiz
id: st-track
question: "What does `http-request track-sc0 src` do?"
options:
  - "It denies clients whose address is in the table"
  - text: "It finds or creates the client address's row in the proxy's stick table and attaches it to the request as sticky counter 0, updating its counters"
    correct: true
  - "It logs the source address"
  - "It routes the client to the server stored in the table"
explain: "Rules then read the counters with sc_http_req_rate(0), sc_conn_cur(0) and similar fetches."
```

```quiz
id: st-blocked
question: "A client sent 15 requests at once and was limited, then keeps sending one request per second. HAProxy denies above 10 in 10 seconds; nginx has rate=1r/s burst=9 nodelay. What does the client get?"
options:
  - "429 from both until it stops for ten seconds"
  - text: "200 from nginx every second; 429 from HAProxy, because HAProxy counts the requests it denies"
    correct: true
  - "200 from both"
  - "429 from nginx, 200 from HAProxy"
explain: "nginx's leaky bucket adds only accepted requests; HAProxy's tracked rate includes every request."
```

```quiz
id: st-view
question: "How do you see which clients HAProxy is limiting, and unblock one?"
options:
  - "Read the error log and restart HAProxy"
  - text: "`show table web` on the stats socket, and `clear table web key ADDRESS`"
    correct: true
  - "`haproxy -c -V`"
  - "It cannot be done without HAProxy Enterprise"
explain: "Open-source nginx has no per-key view of its limit_req zones."
```

```quiz
id: st-cookie
question: "With `cookie SERVERID insert indirect nocache`, what does the back end see when a client sends `Cookie: SERVERID=a2; theme=dark`?"
options:
  - text: "`Cookie: theme=dark`; indirect removes the persistence cookie"
    correct: true
  - "Both cookies"
  - "No Cookie header at all"
  - "`SERVERID=a2` only"
explain: "nginx's sticky cookie, by contrast, passes its own cookie on to the back end."
```

```quiz
id: st-reload
question: "What happens to a stick table on a HAProxy reload without a peers section?"
options:
  - "The old worker copies it to the new one"
  - text: "The new worker starts with an empty table"
    correct: true
  - "It is written to disk and read back"
  - "The reload is refused while the table has rows"
explain: "A peers section with the local peer makes the old worker push its tables to the new one; nginx keeps its zones across a reload by itself."
```

```task
id: st-limit-both
title: Limit each client to five requests on both
goal: |
  The setup started `app1` and `app2`, HAProxy from `/home/learner/lab/hap/haproxy.cfg` (frontend `web` on 8280, backend `be_app`, no limits), and an nginx server for `api.example.test` in `/etc/nginx/conf.d/lb.conf` that proxies to both. `~/lab/hap/reload` checks and reloads HAProxy.

  Limit each client address on both balancers:

  - **HAProxy**: more than **5** requests in **10 seconds** from one address get **429**. Use a stick table in `web`.
  - **nginx**: a client may send **5** requests at once without delay, then one every two seconds (`30r/m`); the rest get **429**.

  The check sends eight requests at once from a fresh address to each, and expects five 200s, then three 429s.
hints:
  - "HAProxy: `stick-table type ip size 100k expire 30s store http_req_rate(10s)`, `http-request track-sc0 src`, then `http-request deny deny_status 429 if { sc_http_req_rate(0) gt 5 }`."
  - "nginx: `limit_req_zone $binary_remote_addr zone=perip:10m rate=30r/m;` at the top of lb.conf, and in the location `limit_req zone=perip burst=4 nodelay;` and `limit_req_status 429;`."
  - "`curl --interface 127.0.0.7 ...` sends from another address, a fresh client for both."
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
      server_name api.example.test;

      location / {
          proxy_pass http://apps;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: The HAProxy configuration is valid
    run: |
      haproxy -c -f /home/learner/lab/hap/haproxy.cfg > /dev/null 2>&1 && echo valid || haproxy -c -f /home/learner/lab/hap/haproxy.cfg 2>&1 | tail -n 3
    expect: valid
  - name: HAProxy lets five through from a fresh address and refuses the rest with 429
    run: |
      r=$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')
      ip=127.1.$((r / 256 % 250 + 2)).$((r % 250 + 2))
      for k in 1 2 3 4 5 6 7 8; do curl -sS -m 10 --interface $ip -o /dev/null -w '%{http_code} ' http://example.test:8280/ 2>&1; done; echo
    expect: 200 200 200 200 200 429 429 429
    within: 30
  - name: nginx lets five through from a fresh address and refuses the rest with 429
    run: |
      r=$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')
      ip=127.2.$((r / 256 % 250 + 2)).$((r % 250 + 2))
      for k in 1 2 3 4 5 6 7 8; do curl -sS -m 10 --interface $ip -o /dev/null -w '%{http_code} ' http://api.example.test/ 2>&1; done; echo
    expect: 200 200 200 200 200 429 429 429
    within: 30
  - name: The HAProxy table holds the clients
    run: |
      echo 'show table web' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | head -n 1 | sed 's/, size:.*//'
    expect: "# table: web, type: ip"
solution: |
  sed -i 's/^    bind :8280$/&\n    stick-table type ip size 100k expire 30s store http_req_rate(10s)\n    http-request track-sc0 src\n    http-request deny deny_status 429 if { sc_http_req_rate(0) gt 5 }/' ~/lab/hap/haproxy.cfg
  ~/lab/hap/reload
  sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=perip:10m rate=30r/m;

  upstream apps {
      zone apps 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          limit_req zone=perip burst=4 nodelay;
          limit_req_status 429;
          proxy_pass http://apps;
          proxy_set_header Host $host;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: st-stick-src
title: Pin each client address to one server
optional: true
goal: |
  The setup started `app1` and `app2` and HAProxy from `/home/learner/lab/hap/haproxy.cfg`, whose backend `be_app` balances them round robin. `~/lab/hap/reload` checks and reloads it.

  Make `be_app` remember, for **30 minutes**, which server each client address was sent to, and send the address there again. Do it with a stick table, not with a hash.
hints:
  - "In `be_app`: `stick-table type ip size 100k expire 30m` and `stick on src`."
  - "`curl --interface 127.0.0.4 ...` sends from another address; `echo 'show table be_app' | nc -U ~/lab/hap/admin.sock` shows the rows."
setup: |
  nlab backends 2 > /dev/null
  @include shared/hap-base.sh
checks:
  - name: The configuration is valid and keeps round robin
    run: |
      c=/home/learner/lab/hap/haproxy.cfg
      haproxy -c -f $c > /dev/null 2>&1 || { haproxy -c -f $c 2>&1 | tail -n 3; exit 0; }
      grep -Eq '^[[:space:]]*balance[[:space:]]+(source|uri|hash|url_param|hdr)' $c && echo "be_app uses a hash, not a table" || echo valid
    expect: valid
  - name: Each address keeps its server
    run: |
      r=$(od -An -N2 -tu2 /dev/urandom | tr -d ' ')
      for n in 1 2 3; do
        ip=127.3.$((r % 250 + 2)).$((n + 10))
        s=$(for k in 1 2 3 4; do curl -sS -m 10 --interface $ip -o /dev/null -w '%header{x-app}\n' http://example.test:8280/ 2>&1; done | sort -u | xargs)
        case "$s" in app1|app2) echo kept ;; *) echo "$ip got: $s" ;; esac
      done
    expect: |
      kept
      kept
      kept
    within: 30
  - name: The table stores the server for 30 minutes
    run: |
      echo 'show table be_app' | nc -w 5 -U /home/learner/lab/hap/admin.sock 2>&1 | grep -q 'server_id=' && echo stored || echo "no server_id in table be_app"
      grep -Eq 'expire[[:space:]]+(30m|1800s|1800000)([[:space:]]|$)' /home/learner/lab/hap/haproxy.cfg && echo thirty-minutes || echo "no expire 30m in haproxy.cfg"
    expect: |
      stored
      thirty-minutes
    within: 30
solution: |
  sed -i 's/^    balance roundrobin$/&\n    stick-table type ip size 100k expire 30m\n    stick on src/' ~/lab/hap/haproxy.cfg
  ~/lab/hap/reload
```
