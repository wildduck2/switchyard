---
id: least-conn-least-time-and-random
title: "least_conn, least_time and random"
summary: "Round robin gives every server its turn whatever it is doing. least_conn sends each request to the server with the fewest requests in progress, least_time (open source since 1.31.0) to the one that has been answering fastest, by the header or by the last byte, and random two to the less busy of two servers picked at random. Hold one server busy and watch each method route around it, put one behind a slow link and read what least_time measures in $upstream_header_time and $upstream_response_time, see random two least_time refused in open source, and choose a method."
minutes: 40
objectives:
  - "Send requests to the server with the fewest active connections with `least_conn`, weights included, ties broken by round robin"
  - "Prefer fast servers with `least_time header` or `last_byte` (open source since 1.31.0), and say what `inflight` adds"
  - "Read `$upstream_header_time` and `$upstream_response_time`, and explain how least_time averages, rounds and decays them"
  - "Spread requests with `random` and `random two`, and know that `random two least_time=...` is refused in open source"
  - "Explain why random two suits several load balancers in front of the same servers"
  - "Know the `load balancing method redefined` warning, and pick a method for a workload"
sources:
  - title: "nginx: least_conn"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#least_conn
  - title: "nginx: least_time"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#least_time
  - title: "nginx: random"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#random
  - title: "nginx: $upstream_header_time and $upstream_response_time"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_header_time
  - title: "nginx: Using nginx as HTTP load balancer (least connected and least time)"
    url: https://nginx.org/en/docs/http/load_balancing.html
  - title: "nginx source: ngx_http_upstream_least_time_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_least_time_module.c
  - title: "nginx source: ngx_http_upstream_random_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_random_module.c
  - title: "nginx source: the response time average in ngx_http_upstream_round_robin.h"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.h
  - title: "NGINX and the Power of Two Choices Load-Balancing Algorithm (Owen Garrett, 2018)"
    url: https://www.f5.com/company/blog/nginx/nginx-power-of-two-choices-load-balancing-algorithm
---

## least_conn

Round robin does not look at the servers. If one is stuck on a slow request, it still gets its turn, and on a back end with a few workers that turn waits behind the slow one. [`least_conn`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#least_conn) looks at how busy each server is:

| Syntax | Default | Context |
| --- | --- | --- |
| `least_conn;` | none | `upstream` |

It (1.3.1 and 1.2.2) "Specifies that a group should use a load balancing method where a request is passed to the server with the least number of active connections, taking into account weights of servers. If there are several such servers, they are tried in turn using a weighted round-robin balancing method." Active connections are the ones carrying a request; idle ones in the keepalive pool do not count. Since the count is run-time state, every group in this lesson has a `zone`, so all workers count together.

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream rr {
    zone rr 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

upstream busy {
    zone busy 64k;
    least_conn;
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
    location /busy/ {
        proxy_pass http://busy/;
    }
}
EOF
```

For each group, start one request that takes four seconds, and while it runs send nine quick ones:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/busy/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in rr busy; do ( curl -sS -m 20 -o /dev/null -w "/$p/ slow request: %header{x-app}\n" "http://example.test/$p/slow?s=4" & sleep 0.5; printf '/%s/ quick requests: ' "$p"; for i in $(seq 9); do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "http://example.test/$p/"; done; echo; wait ); done
/rr/ quick requests: app2 app3 app1 app2 app3 app1 app2 app3 app1
/rr/ slow request: app1
/busy/ quick requests: app2 app3 app2 app3 app2 app3 app2 app3 app2
/busy/ slow request: app1
```
<!-- capture: under /rr/ the slow request's app also answers quick ones; under /busy/ it answers none; which app gets the slow request varies -->

- **`( ... & sleep 0.5; ... wait )`** starts the slow request in the background of a subshell, gives it half a second to reach its server, sends the nine quick ones and waits for the slow one, whose line prints last.
- **`/rr/`**: app1 had the slow request and still got every third quick one. labapp starts a thread per connection, so here they did not wait; a back end with a fixed number of workers, such as PHP-FPM with its `pm.max_children`, would have queued them.
- **`/busy/`**: app1 had one active connection and the others none, so every quick request went to app2 or app3, which tied at zero and took turns.

With weights, least_conn compares connections per unit of weight: in the source, a server is better when its `conns * best->weight` is smaller than the best one's `conns * peer->weight`, so a server of weight 2 is chosen until it has twice the connections of one of weight 1. least_conn suits requests whose lengths vary a lot, and long-lived connections: WebSockets, server-sent events and long polling hold a connection for minutes ([[websockets-and-streaming]]), and round robin would pile them up unevenly.

## least_time (1.31.0)

least_conn counts requests but not how fast a server gets through them. [`least_time`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#least_time) measures:

| Syntax | Default | Context |
| --- | --- | --- |
| `least_time header \| last_byte [inflight];` | none | `upstream` |

It (1.7.10) "Specifies that a group should use a load balancing method where a request is passed to the server with the least average response time and least number of active connections, taking into account weights of servers. If there are several such servers, they are tried in turn using a weighted round-robin balancing method." And: "Prior to version 1.31.0, this directive was available only as part of our commercial subscription." For eleven years it was an NGINX Plus feature; on 1.31.8 it is in every build.

- **`header`**: the time to receive the response header, how long the server took to start answering.
- **`last_byte`**: the time to receive the full response.
- **`inflight`** (1.11.6): "incomplete requests are also taken into account", so a server whose requests have started to hang looks slow before they finish, not after.

To have a slow server, put app3 behind a slow link: a stand-in server in nginx itself on 127.0.0.2:8083, which every address in 127.0.0.0/8 makes possible on one machine, passing every request to app3's `/stream?n=3&every=0.3`. Its header comes at once and its body over 0.6 seconds:

```sh runnable
sudo tee /etc/nginx/conf.d/standin.conf > /dev/null <<'EOF'
# app3 behind a slow link: the header at once, the body over about 0.6 s
server {
    listen 127.0.0.2:8083;

    location / {
        rewrite ^ /stream?n=3&every=0.3? break;
        proxy_pass http://127.0.0.1:8083;
    }
}
EOF
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream tr {
    zone tr 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.2:8083;
}

upstream th {
    zone th 64k;
    least_time header;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.2:8083;
}

upstream tl {
    zone tl 64k;
    least_time last_byte;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.2:8083;
}

server {
    listen 80;
    server_name example.test;
    add_header X-Times "$upstream_header_time $upstream_response_time";

    location /tr/ {
        proxy_pass http://tr/;
    }
    location /th/ {
        proxy_pass http://th/;
    }
    location /tl/ {
        proxy_pass http://tl/;
    }
}
EOF
```

- **`listen 127.0.0.2:8083`** binds one address and port. labapp's app3 listens on 127.0.0.1:8083 only, so the two do not collide.
- **`rewrite ^ /stream?n=3&every=0.3? break;`** replaces every URI with app3's streaming endpoint; the final `?` drops the client's own query string ([[rewrites-and-redirects]]).
- **`tr`** is round robin over the same three, for comparison, `th` measures headers and `tl` last bytes.
- **[`$upstream_header_time`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_header_time)** (1.7.10) "keeps time spent on receiving the response header from the upstream server", and **`$upstream_response_time`** "keeps time spent on receiving the response from the upstream server", both "in seconds with millisecond resolution": the two numbers least_time averages.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/tl/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app}  header %header{x-times}\n' 'http://example.test/tr/[1-3]'
app1  header 0.001 0.001
app2  header 0.001 0.001
app3  header 0.002 0.603
```
<!-- capture: app1 and app2 about a millisecond for both; app3 a millisecond to the header and about 0.6 s to the last byte -->

The first number is the header time and the second the full response. Now thirty requests to each group:

```console runnable
$ for p in tr th tl; do printf '%-5s %s\n' "/$p/" "$(for i in $(seq 30); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' "http://example.test/$p/"; done | sort | uniq -c | awk '{ printf "%s %s  ", $2, $1 }')"; done
/tr/  app1 10  app2 10  app3 10
/th/  app1 10  app2 10  app3 10
/tl/  app1 15  app2 14  app3 1
```
<!-- capture: /tr/ and /th/ about ten each; /tl/ app3 once or twice and the rest split between app1 and app2 -->

- **`/th/`**: by header times all three are equally fast, and least_time spread the requests as round robin does. A server whose header comes fast but whose body crawls looks healthy to `header`.
- **`/tl/`**: app3 got one request, found to take 0.6 s, and almost nothing after.

How least_time decides, from [`ngx_http_upstream_least_time_module.c`](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_upstream_least_time_module.c) and the average in [`ngx_http_upstream_round_robin.h`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.h):

1. **The average** is an exponential moving average: a server's first measurement is taken as it is, and each later one moves it 5%, `0.05 * new + 0.95 * old`. One odd request does not swing it, and a lasting change takes some tens of requests to show.
2. **Rounding**: the average is rounded up to the next multiple of 20 ms and capped at 5000 ms, so servers within 20 ms of each other count as equal and share the work in weighted round robin, instead of all of it going to whichever is a millisecond faster.
3. **Load**: the rounded time is multiplied by one plus the server's active connections, and compared per unit of weight. A fast server with a queue loses to a slower idle one.
4. **Decay**: a server that has not been chosen for longer than its `fail_timeout` has its time halved for each such period. A slow server is tried again now and then, and keeps its place if it got faster.

The measurements are run-time state: without a `zone`, every worker sends a slow server its first request and learns for itself.

**`header` or `last_byte`?** `header` measures how long a server thinks before answering, whatever the answer's size, and is the safer default for APIs. `last_byte` also measures the body, so a server that happens to get the big files looks slow; use it when answers are of similar size and the time is in the body, as with the slow link here. With proxy buffering on, nginx reads the body as fast as the back end sends it, so the client's speed does not count ([[buffering-timeouts-and-errors]]).

## random and random two

| Syntax | Default | Context |
| --- | --- | --- |
| `random [two [method]];` | none | `upstream` |

[`random`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#random) (1.15.1) "Specifies that a group should use a load balancing method where a request is passed to a randomly selected server, taking into account weights of servers." And: "The optional `two` parameter instructs nginx to randomly select two servers and then choose a server using the specified `method`. The default method is `least_conn` which passes a request to a server with the least number of active connections."

```sh runnable
sudo tee /etc/nginx/conf.d/lb.conf > /dev/null <<'EOF'
upstream rnd {
    zone rnd 64k;
    random;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

upstream two {
    zone two 64k;
    random two;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;

    location /rnd/ {
        proxy_pass http://rnd/;
    }
    location /two/ {
        proxy_pass http://two/;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%header{x-app}' http://example.test/two/ 2>/dev/null | grep -q app || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%header{x-app} ' 'http://example.test/rnd/[1-12]'; echo; for i in $(seq 60); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://example.test/rnd/; done | sort | uniq -c
app3 app1 app1 app2 app3 app3 app2 app1 app3 app2 app2 app1
     22 app1
     17 app2
     21 app3
```
<!-- capture: no pattern in the twelve; about twenty each, varying from run to run -->

No rotation and no exact shares: random is even only on average. Now `random two` with a busy server, as least_conn above:

```console runnable
$ for p in rnd two; do ( curl -sS -m 20 -o /dev/null -w "/$p/ slow request: %header{x-app}\n" "http://example.test/$p/slow?s=4" & sleep 0.5; printf '/%s/ quick requests: ' "$p"; for i in $(seq 9); do curl -sS -m 10 -o /dev/null -w '%header{x-app} ' "http://example.test/$p/"; done; echo; wait ); done
/rnd/ quick requests: app1 app3 app2 app2 app1 app3 app1 app2 app3
/rnd/ slow request: app2
/two/ quick requests: app1 app3 app3 app1 app1 app3 app1 app3 app3
/two/ slow request: app2
```
<!-- capture: under /rnd/ the slow request's app also gets quick ones; under /two/ none, as long as a draw always holds a less busy server -->

**`random two`** drew two servers for each request and took the one with fewer active connections, so the busy one lost every draw it was in. This is the **power of two choices**: nearly the result of least_conn while looking at only two servers.

Why not just `least_conn`? Owen Garrett's [NGINX and the "Power of Two Choices" Load-Balancing Algorithm](https://www.f5.com/company/blog/nginx/nginx-power-of-two-choices-load-balancing-algorithm) (2018) gives the reason: methods that pick the single best server "are less effective when several load balancers are assigning requests". Each of several nginx instances in front of the same servers sees only its own connections, so they all agree on the same least-loaded server and pile onto it at once, "herd behavior". Random two spreads them, because each instance draws different pairs. On one nginx, `least_conn` with a zone is exact; with many nginx instances, prefer `random two`. Like least_conn it counts connections, so give it a zone too.

The docs page has one more line for `random`: methods `least_time=header` and `least_time=last_byte` for `two`, with "The `least_time` method is available as a part of our commercial subscription." 1.31.0 opened the `least_time` directive, not this method, and open-source nginx refuses it:

```console runnable
$ printf 'upstream rt {\n    random two least_time=header;\n    server 127.0.0.1:8081;\n    server 127.0.0.1:8082;\n}\n' | sudo tee /etc/nginx/conf.d/rt.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/rt.conf
nginx: [emerg] invalid parameter "least_time=header" in /etc/nginx/conf.d/rt.conf:2
nginx: configuration file /etc/nginx/nginx.conf test failed
```
<!-- capture: invalid parameter "least_time=header", line 2 -->

`random two least_conn` is the only method open-source nginx takes, and it is the default. NGINX Plus has the other two.

## One method per group

A group has one method. Write two and nginx warns and keeps the last:

```console runnable
$ printf 'upstream both {\n    least_conn;\n    ip_hash;\n    server 127.0.0.1:8081;\n    server 127.0.0.1:8082;\n}\n' | sudo tee /etc/nginx/conf.d/both.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/both.conf
nginx: [warn] load balancing method redefined in /etc/nginx/conf.d/both.conf:3
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the warning on line 3, and the test still passes -->

The test passes, so the warning is easy to miss in a long `nginx -t` output; read it. Write the method first in the block, as every example in the docs does.

| Method | Looks at | Needs a zone with several workers | Fits |
| --- | --- | --- | --- |
| round robin, the default | weights only | for an exact rotation | similar requests to similar servers |
| `least_conn` | active connections | yes | requests of mixed length, long-lived connections |
| `least_time header` (1.31.0) | average time to the header, and connections | yes | servers of different speeds, APIs |
| `least_time last_byte` (1.31.0) | average time to the last byte, and connections | yes | answers of similar size whose time is in the body |
| `random` | weights only | no | many balancers, nothing to share |
| `random two` | connections of two random servers | yes | many balancers in front of the same servers |
| `ip_hash`, `hash` | a key | no | the same client or key to the same server, the next lesson |

```console runnable
$ sudo rm /etc/nginx/conf.d/lb.conf /etc/nginx/conf.d/standin.conf; sudo nginx -s reload
```

```mistakes
- **`least_conn` without a zone on a multi-worker nginx.** Each worker counts only its own connections.
- **`least_time` copied from an old NGINX Plus config onto nginx before 1.31.0.** `unknown directive` there; it is open source from 1.31.0.
- **`random two least_time=header` on open-source nginx.** Refused: only `least_conn` is open source as random's method.
- **`least_time last_byte` for a site that serves files of every size.** The servers that get the big files look slow; use `header`.
- **Two method lines in one group.** nginx warns and keeps the last.
- **`least_conn` on several nginx instances in front of the same servers.** They herd onto the same server; use `random two`.
```

## Practice

```quiz
id: lr-lc
question: "A `least_conn` group with a zone: app1 has 3 active connections, app2 has 1 and app3 has 1, all weight 1. Where does the next request go?"
options:
  - "app1"
  - text: "app2 or app3, whichever weighted round robin picks between them"
    correct: true
  - "A random server"
  - "app2, always, being first"
explain: "Ties are tried in turn using weighted round robin."
```

```quiz
id: lr-lt-version
question: "Since which open-source version can you write `least_time header;`?"
options:
  - "1.7.10"
  - "1.27.3"
  - text: "1.31.0"
    correct: true
  - "It is NGINX Plus only"
explain: "The directive appeared in 1.7.10 for the commercial subscription and was opened in 1.31.0."
```

```quiz
id: lr-lt-header
question: "A server sends its header at once and then streams a large body slowly. How do `least_time header` and `least_time last_byte` see it?"
options:
  - "Both as slow"
  - text: "`header` as fast, `last_byte` as slow"
    correct: true
  - "`header` as slow, `last_byte` as fast"
  - "Both as fast"
explain: "header measures the time to the response header, last_byte the time to the full response."
```

```quiz
id: lr-lt-round
question: "app1 averages 3 ms and app2 averages 11 ms. Both are idle. What does least_time do?"
options:
  - "Sends everything to app1"
  - text: "Treats them as equal, since both round up to 20 ms, and alternates"
    correct: true
  - "Sends everything to app2"
  - "Sends app1 four times as much"
explain: "The source rounds averages up to the next multiple of 20 ms, so near-equal servers share the work."
```

```quiz
id: lr-two
question: "What does `random two;` do for each request?"
options:
  - "Sends it to two servers"
  - text: "Picks two servers at random and sends it to the one with fewer active connections"
    correct: true
  - "Picks a random server twice, and keeps the second"
  - "Sends every second request to a random server"
explain: "least_conn is the default, and in open source the only, method for the two."
```

```quiz
id: lr-herd
question: "Five nginx instances share the same ten back ends. Why prefer `random two` to `least_conn`?"
options:
  - "random two is faster to compute"
  - text: "Each instance sees only its own connections, so with least_conn they all pick the same least-loaded server at once"
    correct: true
  - "least_conn does not work with ten servers"
  - "random two shares state between the instances"
explain: "Random draws differ between instances, which avoids the herd."
```

```task
id: lr-least-conn
title: Work to the least busy
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083, and the setup writes `/etc/nginx/conf.d/api.conf`: a round-robin group `api` of the three for `api.example.test`. Some requests take seconds, and the next ones should not wait behind them. Change the group so that each request goes to the app with the fewest requests in progress, counted across all of nginx's workers. Reload. The check holds one app busy with `/slow?s=6` and sends quick requests meanwhile.
setup: |
  nlab backends 3 > /dev/null
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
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
  - "`least_conn;` as the first line of the group."
  - "Counting across workers takes `zone api 64k;`."
checks:
  - name: while one app is busy, quick requests go to the others
    run: |
      t=$(mktemp)
      c() { for p in 8081 8082 8083; do curl -sS -m 5 "http://127.0.0.1:$p/count" 2>/dev/null | jq -r .count 2>/dev/null; done | awk '{ s += $1 } END { print s + 0 }'; }
      b=$(c)
      curl -sS -m 20 -o /dev/null -w '%header{x-app}' 'http://api.example.test/slow?s=6' > "$t" 2>&1 &
      i=0; until [ "$(c)" -gt "$b" ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
      q=$(for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://api.example.test/ 2>&1; done | sort -u | paste -sd' ' -)
      wait
      s=$(cat "$t"); rm -f "$t"
      if [ -z "$s" ]; then echo "the slow request got no app"; else case " $q " in *" $s "*) echo "$s was busy and still got quick requests: $q" ;; *) echo "quick requests avoided the busy app" ;; esac; fi
    expect: quick requests avoided the busy app
    within: 60
  - name: the group keeps its state in a zone
    run: |
      sudo nginx -T 2>/dev/null | awk '/^[[:space:]]*upstream[[:space:]]+api[[:space:]]*[{]/ { u = 1 } u && /^[[:space:]]*zone[[:space:]]/ { z = 1 } u && /^[[:space:]]*[}]/ { u = 0 } END { print z ? "zone found" : "no zone in upstream api" }'
    expect: zone found
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      zone api 64k;
      least_conn;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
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
id: lr-last-byte
title: Around a slow link
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. The setup writes `/etc/nginx/conf.d/standin.conf`, which makes 127.0.0.2:8083 app3 behind a slow link (its answers start at once and take about 0.6 s to finish), and `/etc/nginx/conf.d/media.conf`: a round-robin group `media` of 127.0.0.1:8081, 127.0.0.1:8082 and 127.0.0.2:8083 for `www.example.test`. Change the group so that nginx learns how long each server takes to finish its answers and sends the slow one as little as it can, with what it learns shared by all workers. Leave `standin.conf` as it is. Reload.
setup: |
  nlab backends 3 > /dev/null
  sudo tee /etc/nginx/conf.d/standin.conf > /dev/null <<'EOF'
  server {
      listen 127.0.0.2:8083;

      location / {
          rewrite ^ /stream?n=3&every=0.3? break;
          proxy_pass http://127.0.0.1:8083;
      }
  }
  EOF
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  upstream media {
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.2:8083;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://media;
      }
  }
  EOF
  sudo rm -f /etc/nginx/conf.d/lb.conf
  sudo nginx -s reload
hints:
  - "The time to finish is `least_time last_byte;`."
  - "Shared by all workers: `zone media 64k;`."
checks:
  - name: of 30 requests, the slow link answers at most 4, and app1 and app2 both answer
    run: |
      out=$(for i in $(seq 1 30); do curl -sS -m 10 -o /dev/null -w '%header{x-app}\n' http://www.example.test/ 2>&1; done | sort | uniq -c | awk '{ printf "%s:%s ", $2, $1 }')
      n=$(printf '%s\n' $out | grep '^app3:' | cut -d: -f2)
      case "$out" in *app1:*app2:*) ;; *) echo "app1 and app2 should both answer: $out"; exit 0 ;; esac
      if [ "${n:-0}" -le 4 ]; then echo "the slow link answered at most 4 of 30"; else echo "the slow link answered $n of 30: $out"; fi
    expect: the slow link answered at most 4 of 30
    within: 60
  - name: the group keeps its state in a zone
    run: |
      sudo nginx -T 2>/dev/null | awk '/^[[:space:]]*upstream[[:space:]]+media[[:space:]]*[{]/ { u = 1 } u && /^[[:space:]]*zone[[:space:]]/ { z = 1 } u && /^[[:space:]]*[}]/ { u = 0 } END { print z ? "zone found" : "no zone in upstream media" }'
    expect: zone found
solution: |
  sudo tee /etc/nginx/conf.d/media.conf > /dev/null <<'EOF'
  upstream media {
      zone media 64k;
      least_time last_byte;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.2:8083;
  }

  server {
      listen 80;
      server_name www.example.test;

      location / {
          proxy_pass http://media;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
