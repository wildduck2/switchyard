---
id: groups-weights-and-backups
title: "Upstream groups, weights and backups"
summary: "An upstream block names a group of back ends, and proxy_pass to the group spreads requests over them, in weighted round robin unless told otherwise. Watch the rotation on one connection, count a spread with sort and uniq, read every parameter a server line takes, weight servers and predict the smooth order nginx's weighted round robin produces, keep a server in reserve with backup and out of rotation with down, and read nginx's own load balancing guide."
minutes: 40
objectives:
  - "Define a group with `upstream` and `server`, and pass to it with `proxy_pass http://NAME/;`"
  - "Name the address forms of a server line and know that a name with several addresses is several servers"
  - "Read every parameter of a server line and say which lesson or module uses it"
  - "Watch round robin on one connection, and count a spread with `sort | uniq -c`"
  - "Weight servers with `weight=` and predict the smooth weighted order: `app1 app2 app1 app3 app1` for 3, 1, 1"
  - "Keep a server in reserve with `backup`, take one out with `down`, and read `$upstream_addr` and `$upstream_status`"
sources:
  - title: "nginx: Using nginx as HTTP load balancer"
    url: https://nginx.org/en/docs/http/load_balancing.html
  - title: "nginx: Module ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "nginx: upstream"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#upstream
  - title: "nginx: server in upstream, and its parameters"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: $upstream_addr and the other upstream variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "nginx source: the smooth weighted round robin in ngx_http_upstream_round_robin.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.c
  - title: "nginx: CHANGES (1.27.3 resolve, 1.29.6 route and drain, 1.31.0 least_time)"
    url: https://nginx.org/en/CHANGES
---

## A group of three

[[reverse-proxy-basics]] passed requests to one back end at a time. A site with more traffic than one copy of its application can take runs several, and nginx spreads requests over them: **load balancing**. The copies form a **group**, which nginx calls an **upstream**, and each copy in it is a **server**. Start three copies of labapp:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083

$ curl -sS -m 10 -D - -o /dev/null http://127.0.0.1:8082/ | tr -d '\r' | grep -i '^x-app'
X-App: app2
```
<!-- capture: the one line from nlab; X-App: app2 -->

**`nlab backends 3`** starts app1, app2 and app3 on 127.0.0.1:8081, 8082 and 8083, and waits until each answers. Every labapp response carries **`X-App`**, the name of the copy that answered, and that header is how this module sees where nginx sent each request. Now a group and a server that uses it:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream rr {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /rr/ {
        proxy_pass http://rr/;
    }
}
EOF
```

- **`upstream rr { ... }`** names a group, `rr`, at the `http` level, outside any `server`: the files in `conf.d` are included inside `http`.
- **`server 127.0.0.1:8081;`** inside it is one member. It is not the `server` block of a virtual server: the same word, another directive.
- **`proxy_pass http://rr/;`** names the group where an address would go. nginx looks the name up among its groups first, so no DNS is involved.
- **The trailing `/`** is the URI rule of [[reverse-proxy-basics]]: `/rr/` is replaced by `/`, so labapp sees `/slow`, `/count` and its other endpoints under the prefix. Every location in this module does the same.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/rr/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} ' 'http://example.test/rr/[1-9]'; echo
app1 app2 app3 app1 app2 app3 app1 app2 app3
```
<!-- capture: a strict rotation of the three apps; where it starts depends on what the wait loop sent -->

- **The loop** asks until a response carries an `X-App`, up to ten seconds: a reload returns at once, and the new workers take over a moment later.
- **`-w '%header{x-app} '`** makes curl print the response's `X-App` header after each transfer, and **`-o /dev/null`** throws the bodies away.
- **`'http://example.test/rr/[1-9]'`** is curl's URL globbing: nine URLs, `/rr/1` to `/rr/9`, sent one after the other **on one connection**. One connection means one nginx worker, and the next lesson shows why that matters.
- **The answer** is **round robin**: each request goes to the next server in turn. It is what a group does when nothing else is said.

To see how requests spread, send many and count:

```console runnable
$ for i in $(seq 30); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://example.test/rr/; done | sort | uniq -c
     10 app1
     10 app2
     10 app3
```
<!-- capture: about ten each; separate connections can reach different workers, so the counts may be off by a few -->

Each curl here is a connection of its own. **`sort | uniq -c`** sorts the thirty names and counts each run of equal lines: how many requests each app answered. This is how the rest of the module measures a method. The counts can come out 11, 10, 9 instead: separate connections reach different workers, and each worker keeps its own rotation until the group has a `zone`, which is the next lesson.

## upstream and server

| Syntax | Default | Context |
| --- | --- | --- |
| `upstream name { ... }` | none | `http` |
| `server address [parameters];` | none | `upstream` |

[`upstream`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#upstream) "Defines a group of servers. Servers can listen on different ports. In addition, servers listening on TCP and UNIX-domain sockets can be mixed." Its docs end: "By default, requests are distributed between the servers using a weighted round-robin balancing method", and when one fails, the request "will be passed to the next server" until all have been tried. A group is used by `proxy_pass` and by `fastcgi_pass`, `uwsgi_pass`, `scgi_pass`, `memcached_pass` and `grpc_pass` ([[fastcgi-uwsgi-and-scgi]], [[grpc-and-http2-backends]]); the stream module has groups of its own for TCP and UDP ([[stream-tcp-and-udp]]).

[`server`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server) takes an address in one of three forms:

- **An IP address with a port**, `127.0.0.1:8081` or `[::1]:8081`. With no port, port 80.
- **A name**, `backend1.example.com:8080`. It is resolved once, when nginx reads the configuration, by the system's resolver (`/etc/hosts`, then DNS), and "A domain name that resolves to several IP addresses defines multiple servers at once." The last lesson keeps the name resolving while nginx runs.
- **A Unix socket**, `unix:/run/app.sock`, for a back end on the same machine.

A `proxy_pass` with an address instead of a group name makes a group too, of one server per address the name resolves to: `proxy_pass http://127.0.0.1:8081;` is a group of one, with the same connection pool as any group ([[reverse-proxy-basics]]).

Each `server` line takes parameters after the address. All of them, and where this course uses each:

| Parameter | Default | What it does | Where |
| --- | --- | --- | --- |
| `weight=number` | 1 | the server's share of requests | this lesson |
| `max_conns=number` | 0, no limit | at most this many active connections to the server (1.11.5; NGINX Plus only before) | the next lesson |
| `max_fails=number` | 1 | failed attempts within `fail_timeout` that mark the server unavailable | [[health-failover-and-affinity]] |
| `fail_timeout=time` | 10s | the window for counting failures, and how long the server then stays unavailable | [[health-failover-and-affinity]] |
| `backup` | | used only while the primary servers are unavailable | this lesson |
| `down` | | "marks the server as permanently unavailable" | this lesson |
| `resolve` | | keeps resolving the name while nginx runs (open source since 1.27.3) | the last lesson |
| `service=name` | | finds the servers in DNS SRV records (open source since 1.27.3) | the last lesson |
| `route=string` | | the server's name for `sticky route` (open source since 1.29.6) | [[health-failover-and-affinity]] |
| `drain` | | only requests already bound to the server by `sticky` (open source since 1.29.6) | [[health-failover-and-affinity]] |
| `slow_start=time` | | raises a recovering server's weight from zero over this time; **NGINX Plus only** | [[health-failover-and-affinity]] |

One rule cuts across them: "If there is only a single server in a group, `max_fails`, `fail_timeout` and `slow_start` parameters are ignored, and such a server will never be considered unavailable." A group of one has nowhere else to send a request, so nginx keeps trying it.

## Weights

[`weight=`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server) "sets the weight of the server, by default, 1." The load balancing guide's example gives one server 3, and says: "every 5 new requests will be distributed across the application instances as the following: 3 requests will be directed to srv1, one request will go to srv2, and another one — to srv3." The same with labapp, in a file that replaces the first:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream weighted {
    server 127.0.0.1:8081 weight=3;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /weighted/ {
        proxy_pass http://weighted/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/weighted/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} ' 'http://example.test/weighted/[1-10]'; echo
app1 app2 app1 app3 app1 app1 app2 app1 app3 app1

$ for i in $(seq 50); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://example.test/weighted/; done | sort | uniq -c
     30 app1
     10 app2
     10 app3
```
<!-- capture: the pattern app1 app2 app1 app3 app1 repeating, possibly starting elsewhere in it; about 30, 10 and 10 -->

The wait loop polls `/weighted/`, a path only the new configuration answers with an `X-App`. Three of every five went to app1, as the guide says, and they did not come as `app1 app1 app1 app2 app3`. nginx spreads a heavy server's turns out, with **smooth weighted round robin**, which `ngx_http_upstream_get_peer` in [the source](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.c) does in three steps for every request:

1. Add each server's weight to its **current weight**, which starts at 0.
2. Choose the server with the highest current weight; on a tie, the first in the group.
3. Subtract the sum of all weights, 5 here, from the chosen one.

| Request | Current weights before | After adding 3, 1, 1 | Chosen | After subtracting 5 |
| --- | --- | --- | --- | --- |
| 1 | 0, 0, 0 | 3, 1, 1 | app1 | -2, 1, 1 |
| 2 | -2, 1, 1 | 1, 2, 2 | app2 | 1, -3, 2 |
| 3 | 1, -3, 2 | 4, -2, 3 | app1 | -1, -2, 3 |
| 4 | -1, -2, 3 | 2, -1, 4 | app3 | 2, -1, -1 |
| 5 | 2, -1, -1 | 5, 0, 0 | app1 | 0, 0, 0 |

After one full cycle every current weight is back at 0, and the order repeats: `app1 app2 app1 app3 app1`. The source adds one more weight per server, the **effective weight**, which starts at `weight`, drops when the server fails and climbs back by one per choice, so a server that just failed gets its turns back gradually ([[health-failover-and-affinity]]).

A weight must be at least 1. Zero is not "no traffic":

```console runnable
$ printf 'upstream zero {\n    server 127.0.0.1:8081 weight=0;\n}\n' | sudo tee /etc/nginx/conf.d/zero.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/zero.conf
nginx: [emerg] invalid parameter "weight=0" in /etc/nginx/conf.d/zero.conf:2
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: invalid parameter "weight=0", line 2 -->

`printf` writes a two-line group with `\n` for each newline, `nginx -t` refuses it, and `rm` removes it again; nginx parses a group even when nothing uses it. To send a server nothing, mark it `down`, two sections on.

Weights express capacity: a server with twice the CPUs gets `weight=2`. They count requests, not work: a server weighted 3 that gets the slow requests still gets three times as many of them. The methods of the third lesson look at load instead.

## Backup servers

`backup` "marks the server as a backup server. It will be passed requests when the primary servers are unavailable." The servers without it are the **primary** servers. To see what nginx tried for each request, the location adds two headers from the upstream variables:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream standby {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083 backup;
}

server {
    listen 80;
    server_name example.test;

    location /standby/ {
        proxy_pass http://standby/;
        add_header X-Upstream        $upstream_addr   always;
        add_header X-Upstream-Status $upstream_status always;
    }
}
EOF
```

- **[`$upstream_addr`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_addr)** "keeps the IP address and port, or the path to the UNIX-domain socket of the upstream server. If several servers were contacted during request processing, their addresses are separated by commas".
- **`$upstream_status`** keeps the status of each of those attempts, in the same order.
- **`always`** adds the headers to error responses too ([[headers-and-cors]]).

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/standby/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} ' 'http://example.test/standby/[1-6]'; echo
app1 app2 app1 app2 app1 app2
```
<!-- capture: only app1 and app2, alternating -->

app3 runs and gets nothing. Now stop both primaries, as if their machines had died, and send three requests on one connection:

```console runnable
$ nlab kill app1; nlab kill app2
app1 stopped
app2 stopped

$ curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}  tried %header{x-upstream}  got %header{x-upstream-status}\n' 'http://example.test/standby/[1-3]'
200 app3  tried 127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083  got 502, 502, 200
200 app3  tried 127.0.0.1:8083  got 200
200 app3  tried 127.0.0.1:8083  got 200
```
<!-- capture: the first request tries both primaries (in either order) and then the backup; the next two go straight to the backup -->

- **The first request** went to a primary, whose connection was refused (`502` is how a failed attempt is recorded), then to the other primary, refused too, and then, with every primary unavailable, to the backup, which answered. The client saw one `200` and none of it.
- **The next two** went straight to app3. Each refused connection marked its server unavailable for `fail_timeout`, 10 seconds by default, so nginx skipped both. The error log has a `connect() failed (111: Connection refused)` line for each refusal; [[health-failover-and-affinity]] reads them, and how the primaries come back.

Start them again:

```console runnable
$ nlab revive app1; nlab revive app2
app1 on http://127.0.0.1:8081
app2 on http://127.0.0.1:8082
```

Within about ten seconds the primaries get their turns again, and app3 goes quiet. Two limits: `backup` "cannot be used along with the hash, ip_hash, and random load balancing methods", which the fourth lesson shows; and an implicit group from a `proxy_pass` address has no backups.

## Down for maintenance

`down` "marks the server as permanently unavailable": nginx never sends it a request, alive or not. It is how you take a server out to upgrade it, and put it back by removing the word:

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream maint {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082 down;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /maint/ {
        proxy_pass http://maint/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/maint/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} ' 'http://example.test/maint/[1-6]'; echo
app1 app3 app1 app3 app1 app3
```
<!-- capture: app1 and app3 only -->

Three ways a server stops getting requests, and how they differ:

| | nginx tries it? | Comes back | Keeps a hash mapping? |
| --- | --- | --- | --- |
| The server dies | yes: each worker's first request to it fails and is retried elsewhere | by itself, after `fail_timeout`, when a request succeeds | yes |
| `down` | never | when you remove `down` and reload | yes, the fourth lesson's `ip_hash` example |
| The line removed | never | when you add it back and reload | no: every key may move |

A reload is graceful ([[reloads-and-upgrades]]): requests in progress finish on the old workers, so marking a server `down` loses nothing that already started. [[health-failover-and-affinity]] adds `drain` (1.29.6), which keeps the clients `sticky` bound to the server while new ones go elsewhere.

## nginx's load balancing guide

[Using nginx as HTTP load balancer](https://nginx.org/en/docs/http/load_balancing.html) is nginx's own short guide, and worth reading once against this module:

- **Its methods**: "round-robin", "least-connected" and "ip-hash", and a section on **least time**, whose `least_time` became open source in 1.31.0. It does not mention `hash`, `random` or `zone`, which the next lessons add.
- **Its defaults**: "When the load balancing method is not specifically configured, it defaults to round-robin", and the same groups work for HTTPS (`proxy_pass https://myapp1;`) and for FastCGI, uwsgi, SCGI, memcached and gRPC.
- **Session persistence** with `ip_hash`, the fourth lesson, and **weights**, with the three-of-five example above. "It is also possible to use weights with the least-connected and ip-hash load balancing in the recent versions of nginx."
- **Health checks**: "Reverse proxy implementation in nginx includes in-band (or passive) server health checks", `max_fails` and `fail_timeout`, which [[health-failover-and-affinity]] takes apart.
- **Further reading** names `proxy_next_upstream`, `backup`, `down` and `keepalive`, and says that "application load balancing, application health checks, activity monitoring and on-the-fly reconfiguration of server groups are available as part of our paid NGINX Plus subscriptions": the active checks of [[health-failover-and-affinity]] and the API of the next lesson.

```console runnable
$ sudo rm /etc/nginx/conf.d/lb.conf; sudo nginx -s reload
```

```mistakes
- **Reading `server` inside `upstream` as a virtual server.** It is one member of the group; `server { ... }` with braces is the other directive.
- **`weight=0` to stop traffic.** nginx refuses it; use `down`.
- **Expecting weights to balance load.** They count requests; a slow request counts as one.
- **A `backup` that is never tested.** It gets traffic only when the primaries fail; try it, as above, before you need it.
- **Removing a server's line for maintenance under `ip_hash` or `hash`.** The mapping changes for everyone; mark it `down` instead.
- **A name that resolves to several addresses, read as one server.** `proxy_pass http://localhost:8081;` on a machine whose `/etc/hosts` gives `localhost` both 127.0.0.1 and ::1 is a group of two, and one of them may refuse.
```

## Practice

```quiz
id: gw-order
question: "A group has `server a weight=3; server b; server c;`, and five requests arrive on one connection right after a reload. In what order are they sent?"
options:
  - "a a a b c"
  - text: "a b a c a"
    correct: true
  - "a b c a a"
  - "In a random order"
explain: "Smooth weighted round robin adds each weight to a current weight, picks the highest and subtracts the total, so the heavy server's turns are spread out."
```

```quiz
id: gw-backup
question: "When does a server marked `backup` get requests?"
options:
  - "Every tenth request"
  - "When the primaries are slow"
  - text: "When the primary servers are unavailable, failed or down"
    correct: true
  - "Only after a reload"
explain: "nginx tries the primaries first and moves to the backups only when none of them can be used."
```

```quiz
id: gw-down
question: "app2 is about to be upgraded. Which do you write so nginx sends it nothing, even before the upgrade stops it?"
options:
  - "`server 127.0.0.1:8082 weight=0;`"
  - text: "`server 127.0.0.1:8082 down;`, and a reload"
    correct: true
  - "`server 127.0.0.1:8082 backup;`"
  - "Nothing: nginx notices when it stops"
explain: "down marks it permanently unavailable; weight=0 is refused, and a stopped server still gets one failed attempt from each worker."
```

```quiz
id: gw-forms
question: "Which of these are valid server addresses in an upstream group? Choose all that apply."
options:
  - text: "`127.0.0.1:8081`"
    correct: true
  - text: "`unix:/run/app.sock`"
    correct: true
  - text: "`backend1.example.com`, meaning port 80"
    correct: true
  - "`http://127.0.0.1:8081/app`"
explain: "A server is an address: IP and port, a name and port, or a Unix socket. No scheme and no URI."
```

```quiz
id: gw-names
question: "`server app.example.test:8081;` and the name resolves to two addresses when nginx starts. What is the group?"
options:
  - "One server, the first address"
  - text: "Two servers, one per address"
    correct: true
  - "An error"
  - "One server, resolved again for each request"
explain: "A domain name that resolves to several IP addresses defines multiple servers at once, resolved once at start-up unless resolve is given."
```

```quiz
id: gw-glob
question: "Why does the lesson send `curl 'http://example.test/rr/[1-9]'` to see the order?"
options:
  - "Globbing sends the requests in parallel"
  - text: "The nine requests go on one connection, so one nginx worker answers them all"
    correct: true
  - "nginx balances only globbed URLs"
  - "It bypasses the keepalive pool"
explain: "Each worker keeps its own rotation until the group has a zone; one connection stays on one worker."
```

```task
id: gw-weights
title: Three to one to one
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083; app1 is a bigger machine. Write `/etc/nginx/conf.d/shop.conf`: a group named `shop` of the three, in which app1 gets three requests for every one that app2 and app3 each get, and a server for `shop.example.test` on port 80 that passes every request to it. Reload.
setup: |
  nlab backends 3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.conf /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "`upstream shop { server 127.0.0.1:8081 weight=3; ... }`"
  - "`proxy_pass http://shop;` in `location /`."
checks:
  - name: of 50 requests on one connection, app1 answers 25 to 35, app2 and app3 5 to 15 each
    run: |
      curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' 'http://shop.example.test/w/[1-50]' 2>&1 | sort | uniq -c | awk '{ n[$2] = $1 } END { a = n["app1"] + 0; b = n["app2"] + 0; c = n["app3"] + 0; printf "app1 %s, app2 %s, app3 %s\n", ((a >= 25 && a <= 35) ? "in range" : a), ((b >= 5 && b <= 15) ? "in range" : b), ((c >= 5 && c <= 15) ? "in range" : c) }'
    expect: app1 in range, app2 in range, app3 in range
    within: 30
  - name: the group is named shop
    run: |
      sudo nginx -T 2>/dev/null | grep -qE '^[[:space:]]*upstream[[:space:]]+shop[[:space:]]*[{]' && echo "upstream shop" || echo "no upstream shop block"
    expect: upstream shop
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  upstream shop {
      server 127.0.0.1:8081 weight=3;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
  }

  server {
      listen 80;
      server_name shop.example.test;

      location / {
          proxy_pass http://shop;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: gw-night-shift
title: The night shift
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. Write `/etc/nginx/conf.d/api.conf`: a group named `api` and a server for `api.example.test` on port 80 that passes to it, where

  - app1 serves every request;
  - app2 is in the group but out for maintenance: it gets nothing, though it runs;
  - app3 is a standby that answers only while app1 cannot.

  Reload. The checks start and stop app1 to test the standby.
setup: |
  nlab backends 3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/api.conf /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "`down` for app2, `backup` for app3."
  - "A stopped app1 is skipped for `fail_timeout` after it fails; the checks wait for that."
checks:
  - name: with all three running, only app1 answers
    run: |
      nlab revive app1 > /dev/null 2>&1; curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' 'http://api.example.test/r/[1-8]' 2>&1 | sort -u | paste -sd' ' -
    expect: app1
    within: 40
  - name: with app1 stopped, app3 answers and app2 still gets nothing
    run: |
      nlab kill app1 > /dev/null 2>&1; curl -sS -m 10 -o /dev/null -w '%{http_code} %header{x-app}\n' 'http://api.example.test/r/[1-8]' 2>&1 | sort -u | paste -sd' ' -
    expect: 200 app3
    within: 30
  - name: app2 is in the group, marked down
    run: |
      sudo nginx -T 2>/dev/null | grep -qE '^[[:space:]]*server[[:space:]]+127\.0\.0\.1:8082[^;]*[[:space:]]down([[:space:]][^;]*)?;' && echo "127.0.0.1:8082 is down" || echo "no server 127.0.0.1:8082 ... down; line"
    expect: 127.0.0.1:8082 is down
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082 down;
      server 127.0.0.1:8083 backup;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://api;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
