---
id: keepalive-pools
title: "Keepalive pools to the back ends"
summary: "Since 1.29.7 every upstream group keeps idle connections to its servers, up to 32 per worker and per location: keepalive 32 local. See the pool from the back end's side, recycle connections with keepalive_requests, end them by age with keepalive_time and by idleness with keepalive_timeout, let locations share them by writing keepalive without local, and size the pool against what each idle connection costs the back end, a thread in labapp's case, read from /proc."
minutes: 35
objectives:
  - "State the 1.29.7 default, `keepalive 32 local`, and what writing `keepalive N` without `local` changes"
  - "Know the pool is per worker and per group, caps only idle connections, and comes after the balancing decision"
  - "Recycle connections with `keepalive_requests` and see it in the back end's client ports"
  - "End connections by age with `keepalive_time` and by idleness with `keepalive_timeout`, paced with `curl --rate`"
  - "Size the pool from what an idle connection costs the back end, and set nginx's idle timeout below the back end's"
  - "Tell the upstream `keepalive_*` directives from the client-side ones of the same names"
sources:
  - title: "nginx: keepalive"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive
  - title: "nginx: keepalive_requests"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_requests
  - title: "nginx: keepalive_time"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_time
  - title: "nginx: keepalive_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_timeout
  - title: "nginx: CHANGES (1.29.7: keepalive on by default, the local parameter)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx: fastcgi_keep_conn"
    url: https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_keep_conn
  - title: "nginx source: ngx_http_upstream_keepalive_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_keepalive_module.c
  - title: "curl: --rate"
    url: https://curl.se/docs/manpage.html#--rate
resources:
  - title: "Node.js: server.keepAliveTimeout"
    url: https://nodejs.org/api/http.html#serverkeepalivetimeout
    kind: reference
    note: "A common back end whose idle timeout, 5 seconds by default, is shorter than nginx's 60."
---

## The pool every group has

[[reverse-proxy-basics]] showed the 1.29.7 change: nginx speaks HTTP/1.1 to back ends, sends no `Connection` header, and keeps connections open after a request so the next one can use them. Where they are kept is the group's **keepalive pool**, set by four directives of the upstream block:

| Syntax | Default | Context |
| --- | --- | --- |
| `keepalive connections [local];` | `keepalive 32 local;` | `upstream` |
| `keepalive_requests number;` | `keepalive_requests 1000;` | `upstream` |
| `keepalive_time time;` | `keepalive_time 1h;` | `upstream` |
| `keepalive_timeout timeout;` | `keepalive_timeout 60s;` | `upstream` |

[`keepalive`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive) (1.1.4) "Activates the cache for connections to upstream servers. The `connections` parameter sets the maximum number of idle keepalive connections to upstream servers that are preserved in the cache of each worker process. When this number is exceeded, the least recently used connections are closed." What follows from that sentence:

- **Idle connections only.** "It should be particularly noted that the keepalive directive does not limit the total number of connections to upstream servers that an nginx worker process can open." Under load a worker opens as many as it needs; afterwards it keeps 32 and closes the rest.
- **Per worker, and per group.** Each worker has its own pool for each group, since an open socket belongs to a process; a `zone` does not change that. Four workers can keep 128 idle connections to one group.
- **After the balancing.** The method picks a server first; the pool is then searched for an idle connection to that server's address, and a new one is opened if there is none. The pool never decides where a request goes.
- **`local`** (1.29.7), part of the default, "disables sharing of cached keepalive connections across different locations even if the upstream server address matches. If the `local` parameter is not specified, any matching cached connection to the same upstream server can be reused regardless of a location." That matters when locations set up their connections differently, with their own `proxy_ssl_*` settings for example.
- **`keepalive 0`** turns the pool off: a new connection for every request.

Writing `keepalive 16;` replaces the whole default, `local` included: the pool is then shared between locations. Write `keepalive 16 local;` to keep it per location.

## Seeing the pool

labapp's `client` field is the address and port nginx connected from; one port means one connection. A file with a group per experiment, all to app1, and one to app2 for the last section:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
# the defaults: keepalive 32 local
upstream plain {
    server 127.0.0.1:8081;
}
upstream recycled {
    server 127.0.0.1:8081;
    keepalive_requests 3;
}
# keepalive without local: one pool for every location
upstream shared {
    server 127.0.0.1:8081;
    keepalive 32;
}
upstream idle {
    server 127.0.0.1:8081;
    keepalive_timeout 2s;
}
upstream aged {
    server 127.0.0.1:8081;
    keepalive_time 2s;
}
upstream small {
    server 127.0.0.1:8082;
    keepalive 4;
}

server {
    listen 80;
    server_name example.test;

    location /plain/    { proxy_pass http://plain/; }
    location /plain2/   { proxy_pass http://plain/; }
    location /recycled/ { proxy_pass http://recycled/; }
    location /shared/   { proxy_pass http://shared/; }
    location /shared2/  { proxy_pass http://shared/; }
    location /idle/     { proxy_pass http://idle/; }
    location /aged/     { proxy_pass http://aged/; }
    location /small/    { proxy_pass http://small/; }
}
EOF
```

Each location fits on one line here, braces and all; nginx does not care about the layout. Every curl below sends its requests on one client connection, so one worker and one worker's pools answer them:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/small/ 2>/dev/null | grep -q '"app2"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 'http://example.test/plain/[1-5]' | jq -r .client | paste -sd' ' -
127.0.0.1:43120 127.0.0.1:43120 127.0.0.1:43120 127.0.0.1:43120 127.0.0.1:43120

$ curl -sS -m 10 'http://example.test/recycled/[1-7]' | jq -r .client | cut -d: -f2 | paste -sd' ' -
43122 43122 43122 43124 43124 43124 43126
```
<!-- capture: one port five times for /plain/; for /recycled/ a new port every three requests (the first run of three can be shorter if the pool already held a connection) -->

- **`jq -r .client`** prints the `client` of each of the JSON answers curl wrote one after the other; **`cut -d: -f2`** keeps the port.
- **`/plain/`**: five requests, one connection, no TCP handshake after the first.
- **`/recycled/`**: [`keepalive_requests`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_requests) (1.15.3) "Sets the maximum number of requests that can be served through one keepalive connection. After the maximum number of requests is made, the connection is closed." The docs give the reason: "Closing connections periodically is necessary to free per-connection memory allocations." The default was 100 before 1.19.10 and is 1000 now; lower it for a back end that grows per connection, or to let a balancer in front of the back ends spread long-lived connections again.

## Sharing between locations

```console runnable
$ for p in plain shared; do printf '%-7s %s\n' "$p" "$(curl -sS -m 10 "http://example.test/$p/" "http://example.test/${p}2/" "http://example.test/$p/" "http://example.test/${p}2/" | jq -r .client | cut -d: -f2 | paste -sd' ' -)"; done
plain   43120 43128 43120 43128
shared  43130 43130 43130 43130
```
<!-- capture: plain alternates between two ports (one per location), shared uses one port for all four -->

- **`plain`**, the default `local`: `/plain/` and `/plain2/` use the same group and the same server, and still each has its own connection. `/plain/` found the connection from the first demonstration in its pool.
- **`shared`**, `keepalive 32;`: the four requests from two locations went on one connection.

Sharing saves connections when many locations use one group. Keep `local` when locations differ in how they connect: one location's client certificate or TLS name must not travel on another's requests ([[mutual-tls-and-upstream-tls]]).

## Ending connections: keepalive_time and keepalive_timeout

[`keepalive_timeout`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_timeout) (1.15.3) "Sets a timeout during which an idle keepalive connection to an upstream server will stay open", 60 seconds by default. [`keepalive_time`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#keepalive_time) (1.19.10) "Limits the maximum time during which requests can be processed through one keepalive connection. After this time is reached, the connection is closed following the subsequent request processing": a limit on the connection's age, however busy it is. To watch them, the requests must come apart in time and still on one client connection, which curl's [`--rate`](https://curl.se/docs/manpage.html#--rate) does: `--rate 20/m` starts at most twenty transfers a minute, one every three seconds.

```console runnable
$ for p in plain idle; do printf '%-6s %s\n' "$p" "$(curl -sS -m 10 --rate 20/m "http://example.test/$p/[1-3]" | jq -r .client | cut -d: -f2 | paste -sd' ' -)"; done
plain  43120 43120 43120
idle   43134 43136 43138
```
<!-- capture: plain one port; idle three ports, the requests three seconds apart -->

- **`idle`**, `keepalive_timeout 2s`: between requests three seconds apart, each connection sat idle past two seconds and nginx closed it, so every request opened a new one.
- **`plain`**: the same pauses, well under 60 seconds.

```console runnable
$ curl -sS -m 10 --rate 40/m 'http://example.test/aged/[1-5]' | jq -r .client | cut -d: -f2 | paste -sd' ' -
43140 43140 43140 43142 43142
```
<!-- capture: the first port three times, then a new port twice; requests 1.5 s apart -->

**`aged`**, `keepalive_time 2s`, requests one and a half seconds apart: the connection served the requests at 0, 1.5 and 3 seconds; when the third finished, the connection was older than two seconds and nginx closed it rather than keep it. The fourth opened a new one. Use `keepalive_time` where a balancer, a NAT table or a firewall between nginx and the back ends drops long-lived connections, or to let back ends added behind such a balancer receive connections.

**Set nginx's idle timeout below the back end's.** A back end closes idle connections too, often sooner than 60 seconds: Node.js's HTTP server does after 5 seconds by default. If the back end closes a connection just as nginx sends a request on it, the request fails. nginx tries a failed request again elsewhere where it can, but not a POST it may already have delivered ([[health-failover-and-affinity]]), and the client gets a 502. A `keepalive_timeout` a little shorter than the back end's idle timeout means nginx always closes first.

## How many to keep

Every idle connection nginx keeps is an open connection the back end holds for nothing. What that costs depends on the back end: an event-driven server holds a few kilobytes; a server with a thread or process per connection holds a whole thread, or a whole worker. labapp starts a thread per connection. Load app2 with 40 requests at a time through `small`, which keeps 4, and count:

```console runnable
$ ab -q -n 400 -c 40 http://example.test/small/ > /dev/null; printf 'idle connections to app2: %s\nnginx workers: %s\napp2 threads: %s\n' "$(ss -Htn state established '( dport = :8082 )' | wc -l)" "$(ps --ppid "$(cat /run/nginx.pid)" -o pid= | wc -l)" "$(ls /proc/$(cat /var/lib/nlab/run/app2.pid)/task | wc -l)"
idle connections to app2: 8
nginx workers: 2
app2 threads: 9
```
<!-- capture: idle connections at most 4 times the number of workers; app2's threads one more than the idle connections -->

- **`ab -q -n 400 -c 40`**, ApacheBench: 400 requests, 40 at a time. During the run nginx had up to 40 connections open to app2.
- **`ss -Htn state established '( dport = :8082 )'`** lists the TCP connections to port 8082 that are still open, without a header line: what the pools kept, at most four per worker.
- **`ps --ppid ... -o pid=`** lists the master's children, the workers, and `wc -l` counts them.
- **`/proc/PID/task`** has an entry per thread of a process; labapp's PID is in nlab's pid file. One thread is labapp's own, and each idle connection holds another.

The docs' advice: "The `connections` parameter should be set to a number small enough to let upstream servers process new incoming connections as well." Work it out from the back end's limit: a back end that runs 64 workers, behind nginx with 8 workers, can have every one of them pinned by idle connections with the default of 32 per worker (256 > 64). Then `keepalive 4` (32 in all) leaves room, and `max_conns` from the second lesson caps the busy ones.

**Other protocols.** The same pool serves `fastcgi_pass`, `memcached_pass` and `grpc_pass` to a group. FastCGI needs [`fastcgi_keep_conn on;`](https://nginx.org/en/docs/http/ngx_http_fastcgi_module.html#fastcgi_keep_conn) as well, so that PHP-FPM keeps the connection open ([[fastcgi-uwsgi-and-scgi]]); "SCGI and uwsgi protocols do not have a notion of keepalive connections."

**Before 1.29.7**, the pool was off unless `keepalive` was written, and three lines were needed: `keepalive N;` in the group, and `proxy_http_version 1.1;` and `proxy_set_header Connection "";` in the location. And "Before 1.29.7, when using load balancing methods other than the default round-robin method, it was necessary to activate them before the keepalive directive." Old configurations still carry all of it; on 1.31.8 it is harmless, and the order no longer matters.

**The same names on the client side.** `keepalive_timeout`, `keepalive_requests` and `keepalive_time` are also directives of the core module, for the connections clients make to nginx ([[connections-and-limits]]): in `http`, `server` or `location` they mean the client side, with a default `keepalive_timeout` of 75 seconds (the stock `nginx.conf` sets 65), and only inside `upstream` do they mean the back end side.

```console runnable
$ sudo rm /etc/nginx/conf.d/lb.conf; sudo nginx -s reload
```

```mistakes
- **`keepalive 16;` to make the pool smaller, and losing `local`.** It replaces the default; write `keepalive 16 local;` to keep connections per location.
- **Reading `keepalive 32` as a connection limit.** It caps idle connections per worker; use `max_conns` for a limit.
- **The default pool in front of a back end with few workers.** 32 idle connections per nginx worker can pin every one of them.
- **nginx's `keepalive_timeout` longer than the back end's idle timeout.** The back end closes first, and a request sent at that moment fails.
- **`keepalive_timeout` in the `server` block, meant for the back ends.** That is the client side; the back end side lives in `upstream`.
- **FastCGI without `fastcgi_keep_conn on`.** PHP-FPM closes after every request whatever the pool.
```

## Practice

```quiz
id: kp-default
question: "An upstream group on nginx 1.31.8 has only `server` lines. What does it keep?"
options:
  - "No idle connections: keepalive must be written"
  - text: "Up to 32 idle connections per worker, not shared between locations"
    correct: true
  - "Up to 32 connections in total, idle or busy"
  - "Up to 32 idle connections shared by all workers"
explain: "Since 1.29.7 the default is keepalive 32 local, per worker process."
```

```quiz
id: kp-local
question: "A group has `keepalive 8;`. Two locations proxy to it. Can a request in one location use an idle connection the other left?"
options:
  - text: "Yes: without local, a matching cached connection is reused regardless of location"
    correct: true
  - "No: connections are always per location since 1.29.7"
  - "Only with a zone"
  - "Only for GET requests"
explain: "Writing keepalive 8 replaces the default keepalive 32 local; add local to keep them apart."
```

```quiz
id: kp-requests
question: "With `keepalive_requests 3;`, nine requests reach one server through one worker, one after another. How many connections does nginx open to it?"
options:
  - "1"
  - text: "3"
    correct: true
  - "9"
  - "It depends on keepalive_timeout"
explain: "Each connection is closed after its third request."
```

```quiz
id: kp-time
question: "What is the difference between `keepalive_time 1h` and `keepalive_timeout 60s` in an upstream group?"
options:
  - text: "keepalive_time limits a connection's whole life; keepalive_timeout how long it may sit idle"
    correct: true
  - "They are the same, in different units"
  - "keepalive_time is for clients, keepalive_timeout for back ends"
  - "keepalive_timeout limits each request's duration"
explain: "A busy connection is closed after an hour by keepalive_time; an idle one after a minute by keepalive_timeout."
```

```quiz
id: kp-backend
question: "A Node.js back end closes idle connections after 5 seconds. What should the group set?"
options:
  - "`keepalive 0`, always"
  - text: "`keepalive_timeout` a little under 5 seconds, such as 4s"
    correct: true
  - "`keepalive_time 5s`"
  - "`keepalive_requests 5`"
explain: "nginx should close an idle connection before the back end does, so it never sends on a connection the back end is closing."
```

```task
id: kp-recycle
title: Recycle the connections
goal: |
  `app1` runs on 127.0.0.1:8081, and the setup writes `/etc/nginx/conf.d/api.conf`: a group `api` with app1, for `api.example.test`. app1 grows a little with every request a connection carries, and its owners want nginx to close each connection after two requests, while still reusing connections otherwise. Change the group. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      server 127.0.0.1:8081;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://api;
      }
  }
  EOF
  sudo rm -f /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "`keepalive_requests 2;` in the group."
checks:
  - name: of 8 requests on one client connection, no back end connection carries more than two, and some carry two
    run: |
      curl -sS -m 10 'http://api.example.test/r/[1-8]' 2>&1 | jq -r .client 2>&1 | sort | uniq -c | awk '{ print $1 }' | sort -n | tail -n 1
    expect: "2"
    within: 30
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      server 127.0.0.1:8081;
      keepalive_requests 2;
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

```task
id: kp-shared
title: One pool for two paths
goal: |
  `app1` runs on 127.0.0.1:8081, and the setup writes `/etc/nginx/conf.d/www.conf`: a group `www` with app1, and a server for `www.example.test` whose locations `/a/` and `/b/` both pass to it. Change the group so that it keeps up to 16 idle connections per worker, and so that `/a/` and `/b/` reuse each other's. Reload.
setup: |
  nlab backends 1 > /dev/null
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  upstream www {
      server 127.0.0.1:8081;
  }

  server {
      listen 80;
      server_name www.example.test;

      location /a/ {
          proxy_pass http://www/;
      }
      location /b/ {
          proxy_pass http://www/;
      }
  }
  EOF
  sudo rm -f /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "`keepalive 16;` with no `local`."
checks:
  - name: /a/ and /b/ share one back end connection
    run: |
      curl -sS -m 10 http://www.example.test/a/ http://www.example.test/b/ http://www.example.test/a/ http://www.example.test/b/ 2>&1 | jq -r .client 2>/dev/null | grep -E '^127\.0\.0\.1:[0-9]+$' | sort -u | wc -l | tr -d ' '
    expect: "1"
    within: 30
  - name: the group keeps 16
    run: |
      sudo nginx -T 2>/dev/null | awk '/^[[:space:]]*upstream[[:space:]]+www[[:space:]]*[{]/ { u = 1 } u && /^[[:space:]]*keepalive[[:space:]]/ { sub(/^[[:space:]]+/, ""); print } u && /^[[:space:]]*[}]/ { u = 0 }'
    expect: keepalive 16;
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  upstream www {
      server 127.0.0.1:8081;
      keepalive 16;
  }

  server {
      listen 80;
      server_name www.example.test;

      location /a/ {
          proxy_pass http://www/;
      }
      location /b/ {
          proxy_pass http://www/;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
