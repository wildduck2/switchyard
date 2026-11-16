---
id: passive-health-checks
title: "Passive health checks"
summary: "Open-source nginx learns that a back end is down from the requests it sends it, not from probes of its own. Stop a server and follow it: its first failure retried so the client never sees it, fail_timeout spent skipped, a live request that tries it again, and the success that brings it back. Set max_fails and fail_timeout, read the two error log lines and $upstream_addr and $upstream_status, see why a server whose /health says sick still gets traffic, share the state between workers with zone, and know what a group of one and a group with nobody left do."
minutes: 40
objectives:
  - "Explain passive (in-band) health checks: nginx marks a server failed from real requests only"
  - "Set `max_fails` and `fail_timeout`, and follow a stopped server from its first failure through being skipped to the live request that brings it back"
  - "Read the `connect() failed` and `upstream server temporarily disabled` lines, and `$upstream_addr` and `$upstream_status` for a retried request"
  - "Tell a server that is down from one that is sick, and say why passive checks see only the first"
  - "Share the failure state between workers with `zone`, and know that a group of one server is never marked unavailable"
  - "Say what happens when every server has failed: backup servers first, then `no live upstreams`"
sources:
  - title: "nginx: Using nginx as HTTP load balancer (health checks)"
    url: https://nginx.org/en/docs/http/load_balancing.html
  - title: "nginx: the server directive in upstream (max_fails, fail_timeout, backup, down)"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server
  - title: "nginx: zone in upstream"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#zone
  - title: "nginx: $upstream_addr and the other upstream variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_addr
  - title: "nginx: CHANGES (1.11.5, no reset when every server has failed)"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: the round-robin balancer, where failures are counted"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.c
---

## Two ways to know a server is down

A load balancer can learn that a back end has stopped working in two ways. It can **ask**: send its own request to each server every few seconds, a `GET /health` or a bare TCP connection, and take out the ones that fail. That is an **active** health check. Or it can **watch**: notice when a real client request to a server fails, and avoid that server for a while. That is a **passive** health check, also called in-band, because it rides on the traffic itself.

Open-source nginx does only the second. Its load-balancing guide, [Using nginx as HTTP load balancer](https://nginx.org/en/docs/http/load_balancing.html), says so: "Reverse proxy implementation in nginx includes in-band (or passive) server health checks. If the response from a particular server fails with an error, nginx will mark this server as failed, and will try to avoid selecting this server for subsequent inbound requests for a while." Active checks, the `health_check` directive, are NGINX Plus only; the last lesson explains them and the open-source ways round them.

[[upstreams-and-load-balancing]] built `upstream` groups and chose how requests are spread over them. This module is about what happens when a member of the group goes wrong.

## max_fails and fail_timeout

Two parameters of the [`server`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#server) line in an `upstream` block set the passive check, one server at a time:

| Syntax | Default | Context |
| --- | --- | --- |
| `server address [parameters];` | none | `upstream` |
| parameter `max_fails=number` | `max_fails=1` | |
| parameter `fail_timeout=time` | `fail_timeout=10s` | |

- **`max_fails`** "sets the number of unsuccessful attempts to communicate with the server that should happen in the duration set by the `fail_timeout` parameter to consider the server unavailable for a duration also set by the `fail_timeout` parameter. By default, the number of unsuccessful attempts is set to 1. The zero value disables the accounting of attempts."
- **`fail_timeout`** has two jobs: "the time during which the specified number of unsuccessful attempts to communicate with the server should happen to consider the server unavailable; and the period of time the server will be considered unavailable. By default, the parameter is set to 10 seconds."

So with the defaults, **one** failed request takes a server out for **ten seconds**. What counts as "unsuccessful" is set by `proxy_next_upstream` (and its FastCGI, uwsgi, SCGI, memcached and gRPC twins); the next lesson is about it. For now, a refused connection is one.

The bookkeeping, from the balancer's source ([`ngx_http_upstream_round_robin.c`](https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream_round_robin.c)), is two values per server, a count of failures and the time of the last one:

- Each failure adds one to the count. When the count reaches `max_fails`, nginx logs `upstream server temporarily disabled` and stops choosing the server.
- Failures add up as long as each comes within `fail_timeout` of the one before.
- Once `fail_timeout` has passed since the last failure, the next request the balancer would give that server goes to it. The guide calls this "to gracefully probe the server with the live client's requests": a real client's request is the probe. If it fails, the server is out for another `fail_timeout`. If it succeeds, the count goes back to zero and the server is in rotation again.

## A stopped server, step by step

Three copies of labapp and a group of all three. The access log gets a format of its own, so each line shows what nginx tried:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
log_format upstreams '$status $upstream_addr $upstream_status';

upstream app {
    zone app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/upstreams.log upstreams;

    location / {
        proxy_pass http://app;
    }
}
EOF
```

- **`log_format upstreams '...'`** names a format for `access_log` ([[logging]]). `$status` is the status nginx sent the client.
- **[`$upstream_addr`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#var_upstream_addr)** "keeps the IP address and port, or the path to the UNIX-domain socket of the upstream server. If several servers were contacted during request processing, their addresses are separated by commas". **`$upstream_status`** keeps the status of each of those answers, separated the same way.
- **`zone app 64k;`** puts the group's state in shared memory, so every worker sees the same failures; the section on `zone` below says why that matters here.
- **`access_log ... upstreams;`** in the server writes this server's requests to their own file, in that format, instead of the `main` log.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4 5 6; do curl -sS -m 10 http://example.test/ | jq -r .app; done | paste -sd ' ' -
app2 app3 app1 app2 app3 app1
```
<!-- capture: the three apps in turn; which one comes first varies -->

The first loop waits for the reload: until the new workers answer, `example.test` reaches the stock default server, whose page has no `"app"` in it. Its one successful request went to app1, so the six that follow go round from app2. Now stop app2 and send six more:

```console runnable
$ nlab kill app2
app2 stopped

$ for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://example.test/; done; echo; tail -n 6 /var/log/nginx/upstreams.log
200 200 200 200 200 200
200 127.0.0.1:8082, 127.0.0.1:8083 502, 200
200 127.0.0.1:8081 200
200 127.0.0.1:8083 200
200 127.0.0.1:8081 200
200 127.0.0.1:8083 200
200 127.0.0.1:8081 200
```
<!-- capture: all six 200; one line with 8082 first and 502 for it, then only 8081 and 8083 -->

- **`-w '%{http_code} '`** makes curl print the status it got and a space; `-o /dev/null` throws the body away.
- **The client saw six 200s.** The request that went to app2 found its port closed, and nginx passed it to the next server: that is the default `proxy_next_upstream error timeout`, the next lesson's subject.
- **`127.0.0.1:8082, 127.0.0.1:8083`** and **`502, 200`**: two servers were contacted for that one request. A connection that could not be made is recorded as `502` for that try; app3's `200` is what the client got.
- **The next five** never tried app2: with `max_fails=1`, the one failure took it out.

The error log says the same in two lines, at two levels:

```console runnable
$ grep -E 'connect\(\) failed|temporarily disabled' /var/log/nginx/error.log
2026/11/16 10:00:05 [error] 1290#1290: *14 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8082/", host: "example.test"
2026/11/16 10:00:05 [warn] 1290#1290: *14 upstream server temporarily disabled while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8082/", host: "example.test"
```
<!-- capture: one connect() failed at [error] and one temporarily disabled at [warn], same connection number; time and PIDs vary -->

- **`[error] ... connect() failed (111: Connection refused) while connecting to upstream`**: the try itself. 111 is the Linux error number `ECONNREFUSED`: nothing listens on 8082. `upstream:` names the server and the URI nginx was sending.
- **`[warn] ... upstream server temporarily disabled`**: the failure count reached `max_fails`. It is a warning, so it shows at the stock `error_log ... notice` level; a log set to `error` would hide it.
- **`*14`** is the connection number, the same in both: one client request, one failure, one server taken out.

Now keep a request going every second and watch what happens once ten seconds have passed:

```console runnable
$ i=0; until [ "$(grep -c 'temporarily disabled' /var/log/nginx/error.log)" -ge 2 ] || [ $i -ge 30 ]; do i=$((i+1)); curl -sS -m 10 -o /dev/null http://example.test/; sleep 1; done; grep 'temporarily disabled' /var/log/nginx/error.log | cut -d' ' -f2; tail -n 1 /var/log/nginx/upstreams.log
10:00:05
10:00:16
200 127.0.0.1:8082, 127.0.0.1:8081 502, 200
```
<!-- capture: two times a little over ten seconds apart; the last line tries 8082 first again -->

- **The loop** sends one request a second until the error log has a second `temporarily disabled` line, for 30 seconds at most. `grep -c` counts matching lines; `cut -d' ' -f2` keeps the time field.
- **A little over ten seconds after the first failure**, a live request went to app2 again: the probe. app2 was still stopped, so the request was passed on (`502, 200`) and app2 was taken out for another ten seconds. While a server stays down, one real request every `fail_timeout` pays for a failed connection; with a refused connection that costs almost nothing, with a server that does not answer at all it costs up to `proxy_connect_timeout`, the next lesson's problem.

Start app2 again. Nothing changes at once: it is still marked failed, until the next probe succeeds:

```console runnable
$ nlab revive app2
app2 on http://127.0.0.1:8082

$ i=0; until tail -n 1 /var/log/nginx/upstreams.log | grep -q '^200 127.0.0.1:8082 200' || [ $i -ge 30 ]; do i=$((i+1)); curl -sS -m 10 -o /dev/null http://example.test/; sleep 1; done; echo "back after $i requests"; for i in 1 2 3 4 5 6; do curl -sS -m 10 http://example.test/ | jq -r .app; done | paste -sd ' ' -
back after 9 requests
app3 app1 app2 app3 app1 app2
```
<!-- capture: back after up to about ten requests; then all three in turn -->

The probe found app2 answering, its failure count went to zero, and the rotation has all three again. Nobody told nginx that app2 was back; a client's request found out.

## Down is not sick

`nlab kill` stops a process: connections are refused, and nginx notices at the first request. A process can also be **sick**: it runs and answers, but something it needs, a database or a disk, is gone, and its health endpoint says so. `nlab sick app3` makes labapp's `/health` answer 503 while everything else it serves still answers 200:

```console runnable
$ nlab sick app3
app3: /health answers 503

$ curl -sS -m 10 http://127.0.0.1:8083/health; b=$(curl -sS -m 10 http://127.0.0.1:8083/count | jq .count); for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://example.test/; done; echo; echo "app3 answered $(( $(curl -sS -m 10 http://127.0.0.1:8083/count | jq .count) - b )) of the six"
{"app": "app3", "health": "sick"}
200 200 200 200 200 200
app3 answered 2 of the six
```
<!-- capture: the sick JSON, six 200s, and app3 still answering about a third -->

- **`/health`**, asked directly on 127.0.0.1:8083, says `sick`.
- **`/count`** is how many requests this app has served since it started, not counting `/count` and `/health` themselves; the difference before and after is how many of the six it served.
- **nginx kept sending app3 its share.** It never asks `/health`. A passive check sees only the requests clients make, and those succeeded.

A client that asks for `/health` through nginx gets whatever server its turn brings:

```console runnable
$ for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://example.test/health; done; echo; tail -n 3 /var/log/nginx/upstreams.log
200 503 200
200 127.0.0.1:8081 200
503 127.0.0.1:8083 503
200 127.0.0.1:8082 200
```
<!-- capture: one 503 from 8083 passed to the client, the others 200; the order varies -->

The 503 went straight to the client, and app3 was not marked failed: by default a 503 is an answer, not a failure. The next lesson makes nginx count it. What no setting of open-source nginx does is ask `/health` by itself; that needs an active check, and the last lesson builds one.

```console runnable
$ nlab well app3
app3: /health answers 200
```

## Sharing the state: zone

The failure count and the time of the last failure are per server, but where do they live? [`zone`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#zone) (1.9.0) answers:

| Syntax | Default | Context |
| --- | --- | --- |
| `zone name [size];` | none | `upstream` |

It "Defines the name and size of the shared memory zone that keeps the group's configuration and run-time state that are shared between worker processes." Without a `zone`, each worker keeps its own copy of the group. With four workers, a dead server is then found dead four times, once by each worker, and probed by each worker every `fail_timeout`; each worker's round robin also turns on its own, and `max_conns` counts per worker. With the `zone`, one failure takes the server out for all of them, as above. 64k is plenty for a group of a few servers; [[upstreams-and-load-balancing]] sizes zones.

A zone holds run-time state, and a reload builds it again from the configuration: the new workers start with every failure count at zero. That is useful when you know a server is back, and a cost when a script reloads nginx every few seconds, as the last lesson's does.

## A group of one, and a group with nobody left

The docs end the `server` parameters with an exception: "If there is only a single server in a group, max_fails, fail_timeout and slow_start parameters are ignored, and such a server will never be considered unavailable." There is nowhere else to send the request, so nginx tries the one server every time. The same goes for `proxy_pass http://127.0.0.1:8082;` with no `upstream` block, which is a group of one. Stop app2 again and give it a group of its own:

```sh runnable
sudo tee /etc/nginx/conf.d/one.conf > /dev/null <<'EOF'
upstream one {
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name www.example.test;

    location / {
        proxy_pass http://one;
    }
}
EOF
```

```console runnable
$ nlab kill app2
app2 stopped

$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://www.example.test/ 2>/dev/null)" = 502 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://www.example.test/; done; echo; grep 'server: www.example.test' /var/log/nginx/error.log | grep -c 'connect() failed'; grep 'server: www.example.test' /var/log/nginx/error.log | grep -c 'temporarily disabled'
502 502 502
4
0
```
<!-- capture: three 502s; one connect() failed per request (four with the wait's own), and no temporarily disabled -->

Every request tried app2, failed to connect, and got **502 Bad Gateway**, the status nginx sends when it could not get an answer from the back end ([[buffering-timeouts-and-errors]] goes through its causes). Four `connect() failed` lines, one per request including the wait loop's, and no `temporarily disabled`: a group of one is never taken out.

Now the opposite: a group of three where all three are gone. app2 is already stopped:

```console runnable
$ nlab kill app1; nlab kill app3
app1 stopped
app3 stopped

$ for i in 1 2; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/; done; tail -n 2 /var/log/nginx/upstreams.log; grep -c 'no live upstreams' /var/log/nginx/error.log
502
502
502 127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083 502, 502, 502
502 app 502
1
```
<!-- capture: the first request tries all three, the second none, with upstream_addr "app" and one no live upstreams line; the order of the three varies -->

- **The first request** tried each server in turn, each refused, and with no server left the client got 502. All three are now marked failed. (The reload for `one.conf` gave the group fresh state, so app2 was tried too.)
- **The second request** tried nobody. `$upstream_addr` is `app`: "If a server cannot be selected, the variable keeps the name of the server group", and `$upstream_status` then "keeps the 502 (Bad Gateway) status code". The error log says why:

```console runnable
$ grep 'no live upstreams' /var/log/nginx/error.log
2026/11/16 10:02:31 [error] 1301#1301: *40 no live upstreams while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", upstream: "http://app/", host: "example.test"
```
<!-- capture: one no live upstreams line with upstream "http://app/" -->

**`no live upstreams`** means every server in the group is marked failed or `down`. Old nginx then forgot all the failures and tried everyone again; 1.11.5 changed that: "now if there are no available servers in an upstream, nginx will not reset number of failures of all servers as it previously did, but will wait for fail_timeout to expire." So for up to ten seconds after the last failure, every request gets an instant 502, even if the servers came back a moment after they failed.

Two things soften this. **Backup servers**: a `server ... backup;` line in the group "will be passed requests when the primary servers are unavailable", whether they were marked failed by passive checks or are `down`; only when the backups have failed too does nginx give up ([[upstreams-and-load-balancing]] introduced `backup`, and it cannot be used with `hash`, `ip_hash` or `random`). And **a reload**, which, as above, starts every count from zero:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083

$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/; sudo nginx -s reload; i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/
502
200
```
<!-- capture: 502 while the marks last, 200 after the reload; if ten seconds passed before the first curl it shows 200 too -->

`nlab backends 3` started the three again, but the first request, sent within ten seconds of the failures, still got 502: the marks had not run out. After the reload, the new workers' group had no marks, and the request got 200.

```console runnable
$ sudo rm /etc/nginx/conf.d/app.conf /etc/nginx/conf.d/one.conf; sudo nginx -s reload
```

```mistakes
- **Expecting nginx to notice a sick server.** Open-source nginx never asks `/health`. Only failing client requests mark a server failed.
- **Leaving out `zone`.** Each worker then finds a dead server for itself, counts its failures alone and probes it alone.
- **Putting `max_fails` on a group of one.** It is ignored; a single server is never marked unavailable, and every request tries it.
- **Reading `no live upstreams` as "the servers are down now".** It means they were all marked failed less than `fail_timeout` ago; they may be back already.
- **Setting `max_fails=0` to "stop flapping".** It turns passive checks off: every request to a dead server pays for a failed try.
- **Looking only at `[error]` lines.** `upstream server temporarily disabled` is a `[warn]`; an `error_log` at `error` hides it.
```

## Practice

```quiz
id: ph-passive
question: "What makes open-source nginx mark a server in an upstream group as failed?"
options:
  - "A failed request to its `/health` URL, every five seconds"
  - text: "Real client requests to it failing, as many as `max_fails` within `fail_timeout`"
    correct: true
  - "A TCP probe nginx sends on its own"
  - "Its weight dropping to zero"
explain: "Passive, in-band checks: nginx learns only from the traffic it proxies. Probes of its own are NGINX Plus's health_check."
```

```quiz
id: ph-defaults
question: "A group has `server 127.0.0.1:8081;` with no parameters, among others. One request to it gets a refused connection. What happens?"
options:
  - "Nothing until two more fail"
  - text: "It is taken out for 10 seconds: the defaults are `max_fails=1` and `fail_timeout=10s`"
    correct: true
  - "It is taken out until a reload"
  - "It is taken out for 60 seconds"
explain: "One failure is enough by default, and fail_timeout is both the window and the time out."
```

```quiz
id: ph-probe
question: "A server has been marked failed for longer than `fail_timeout`. How does nginx find out whether it is back?"
options:
  - "It connects to it once a second"
  - text: "It gives it the next client request it would get; success puts it back, failure takes it out again"
    correct: true
  - "It waits for a reload"
  - "It asks its /health"
explain: "The load-balancing guide: nginx will 'gracefully probe the server with the live client's requests'."
```

```quiz
id: ph-log
question: "A log line reads `200 127.0.0.1:8082, 127.0.0.1:8083 502, 200` for the format `$status $upstream_addr $upstream_status`. What happened?"
options:
  - "Two clients were served"
  - text: "One request: 8082 could not be reached and was recorded as 502, then 8083 answered 200, which the client got"
    correct: true
  - "8082 answered 502 to the client"
  - "8083 was tried first"
explain: "Several servers contacted for one request are listed in order, separated by commas, with one status each."
```

```quiz
id: ph-sick
question: "app3's `/health` answers 503 but everything else it serves answers 200. What does open-source nginx do with requests to `/`?"
options:
  - "It stops sending them to app3 after one failed health check"
  - text: "It keeps sending app3 its share: those requests succeed, and nginx never asks /health"
    correct: true
  - "It sends them to app3 only when the others fail"
  - "It returns 503 for app3's share"
explain: "Passive checks see only real requests. Taking a sick server out needs an active check: NGINX Plus, or a script."
```

```quiz
id: ph-one
question: "`upstream api { server 127.0.0.1:8081 max_fails=3 fail_timeout=30s; }` and app1 is stopped. Which are true? Choose all that apply."
options:
  - text: "Every request tries 127.0.0.1:8081 and gets 502"
    correct: true
  - text: "`max_fails` and `fail_timeout` are ignored for a group of one"
    correct: true
  - "After three failures, requests get no live upstreams for 30 seconds"
  - "nginx retries the request three times"
explain: "A single server is never considered unavailable, and there is no other server to retry on."
```

```quiz
id: ph-nolive
question: "Every server in a group failed a moment ago and has just come back. What do requests get, and for how long?"
options:
  - "200 at once: nginx resets all failures when none is left"
  - text: "502 with `no live upstreams`, until `fail_timeout` has passed since each failure, or a reload"
    correct: true
  - "504 until the next health check"
  - "They wait in a queue"
explain: "Since 1.11.5 nginx waits for fail_timeout instead of resetting everyone; a reload builds the state afresh."
```

```task
id: ph-tries
title: Log every server a request tried
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. Write `/etc/nginx/conf.d/shop.conf`:

  - an upstream group named `shop` with the three, its state in a shared memory zone;
  - a server for `shop.example.test` on port 80 that proxies everything to it;
  - a log format named `tries` whose lines are exactly `$status $upstream_addr $upstream_status`, written for this server to `/var/log/nginx/shop-tries.log`.

  Reload. The check stops app2, sends requests until one of them tries app2, and starts app2 again: the log must then show that request's two tries.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/shop.conf /var/log/nginx/shop-tries.log
  sudo nginx -s reload
hints:
  - "`log_format tries '$status $upstream_addr $upstream_status';` goes outside the `server` block, at the top of the file."
  - "`zone shop 64k;` inside `upstream shop { ... }`."
  - "`access_log /var/log/nginx/shop-tries.log tries;` inside the server."
checks:
  - name: shop.example.test answers from one of the three
    run: curl -sS -m 10 http://shop.example.test/ 2>&1 | jq -r .app 2>&1
    match: 'app[123]'
    within: 30
  - name: the group keeps its state in a zone
    run: |
      sudo nginx -T 2>/dev/null | awk '/upstream shop[[:space:]]*[{]/,/[}]/' | grep -cE '^[[:space:]]*zone[[:space:]]'
    expect: "1"
  - name: with app2 stopped, a request that tried app2 then another server is logged
    run: |
      nlab kill app2 > /dev/null
      re='^200 127\.0\.0\.1:8082, 127\.0\.0\.1:808[13] 502, 200$'
      i=0; until grep -Eq "$re" /var/log/nginx/shop-tries.log 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); curl -sS -m 10 -o /dev/null http://shop.example.test/ 2>/dev/null; sleep 0.25; done
      nlab revive app2 > /dev/null
      if grep -Eq "$re" /var/log/nginx/shop-tries.log 2>/dev/null; then echo "a retry from app2 was logged"; else echo "no such line; the last lines were:"; tail -n 3 /var/log/nginx/shop-tries.log 2>&1; fi
    expect: a retry from app2 was logged
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  log_format tries '$status $upstream_addr $upstream_status';

  upstream shop {
      zone shop 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
  }

  server {
      listen 80;
      server_name shop.example.test;
      access_log /var/log/nginx/shop-tries.log tries;

      location / {
          proxy_pass http://shop;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ph-backup
title: A spare for when both primaries are gone
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083. Write `/etc/nginx/conf.d/spare.conf`, a server for `api.example.test` on port 80 that proxies to a group of app1 and app2, with app3 as a backup that gets requests only while both are unavailable. Give the group a zone. Reload.

  The checks stop app1 and app2, expect app3 to answer, start them again, and expect a primary to answer again within twenty requests, about the time their failure marks last.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  sudo rm -f /etc/nginx/conf.d/spare.conf
  sudo nginx -s reload
hints:
  - "`server 127.0.0.1:8083 backup;`"
  - "A backup is not allowed with `hash`, `ip_hash` or `random`; the default round robin is fine."
checks:
  - name: api.example.test answers from app1 or app2
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1
    match: 'app[12]'
    within: 30
  - name: with both primaries up, app3 gets nothing
    run: |
      b=$(curl -sS -m 5 http://127.0.0.1:8083/count | jq .count)
      for i in 1 2 3 4 5 6 7 8 9; do curl -sS -m 10 -o /dev/null http://api.example.test/ 2>/dev/null; done
      a=$(curl -sS -m 5 http://127.0.0.1:8083/count | jq .count)
      echo "app3 served $((a - b))"
    expect: app3 served 0
  - name: with app1 and app2 stopped, app3 answers
    run: |
      nlab kill app1 > /dev/null; nlab kill app2 > /dev/null
      r=$(for i in 1 2 3; do curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1; done | sort -u | paste -sd ' ' -)
      nlab revive app1 > /dev/null; nlab revive app2 > /dev/null
      echo "$r"
    expect: app3
  - name: once they run again, a primary answers within twenty requests
    run: |
      i=0; got=''; while [ $i -lt 20 ]; do i=$((i+1)); got=$(curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1); case "$got" in app1|app2) break ;; esac; sleep 1; done
      case "$got" in app1|app2) echo "a primary answers again" ;; *) echo "after $i requests still: $got" ;; esac
    expect: a primary answers again
solution: |
  sudo tee /etc/nginx/conf.d/spare.conf > /dev/null <<'EOF'
  upstream spare {
      zone spare 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083 backup;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://spare;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
