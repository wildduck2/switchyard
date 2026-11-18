---
id: stub-status
title: "stub_status: the counters nginx keeps"
summary: "Open-source nginx keeps seven numbers about its connections and requests, and stub_status prints them on a page. Publish it on a loopback port, read every field, move each counter on purpose, see that they survive a reload, log the same numbers per request, keep the page private with allow and deny, and know what NGINX Plus's API and dashboard add on top."
minutes: 35
objectives:
  - "Publish `stub_status` in a server that listens on 127.0.0.1 only, and check that the module is built in"
  - "Read Active connections, accepts, handled, requests, Reading, Writing and Waiting, and say which are counters and which are gauges"
  - "Move Waiting, Reading and Writing on purpose, and read keepalive in requests against accepts"
  - "Say why the counters survive a reload and start from zero after a restart"
  - "Log `$connections_active`, `$connections_reading`, `$connections_writing` and `$connections_waiting`"
  - "Protect the page with `allow` and `deny`, and say why the same lines fail next to `return`"
  - "Name what NGINX Plus's `api` module, `status_zone`, its dashboard and the old `status` module add, and the open-source way to the same"
sources:
  - title: "nginx: Module ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
  - title: "nginx: Module ngx_http_api_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_api_module.html
  - title: "nginx: Module ngx_http_status_module (NGINX Plus, until 1.13.10)"
    url: https://nginx.org/en/docs/http/ngx_http_status_module.html
resources:
  - title: "nginx source: ngx_http_stub_status_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_stub_status_module.c
    kind: reference
    note: "The whole module is one short file: the handler that prints the page and the four variables."
---

## What nginx tells you about itself

A server you cannot see into is one you find out about from its users. nginx has two ways to say how it is doing. The **logs** describe every request after it ends ([[logging]] taught them, and this module turns them into numbers). The **status page** describes the server right now: how many connections are open, what they are doing, how many have come and gone since it started.

Open-source nginx's status page is `stub_status`, from [ngx_http_stub_status_module](https://nginx.org/en/docs/http/ngx_http_stub_status_module.html). "Stub" is fair: seven numbers, for the whole server, as plain text. NGINX Plus, the commercial build, replaces it with a JSON API that has numbers per server, per location and per back end, which the end of this lesson describes. Everything else in this module is how open-source nginx gets the rest: metrics from the logs, an exporter for Prometheus, and traces from the OpenTelemetry module.

The module is not built by default ("This module is not built by default, it should be enabled with the `--with-http_stub_status_module` configuration parameter"), but nginx.org's packages build it in:

```console runnable
$ nginx -V 2>&1 | tr ' ' '\n' | grep stub_status
--with-http_stub_status_module
```

`nginx -V` prints the configure arguments on standard error, so `2>&1` sends them into the pipe, and `tr` puts one argument per line for `grep`.

## Publishing the page

`stub_status` takes no arguments and goes in a `server` or `location`: "The basic status information will be accessible from the surrounding location." Before 1.7.5 it needed an argument, which is why older configurations write `stub_status on;`. A server of its own on the loopback address, port 8080:

```sh runnable
sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen      127.0.0.1:8080;
    access_log  off;

    location = /stub_status {
        stub_status;
        allow  127.0.0.1;
        deny   all;
    }
    location / {
        return  404;
    }
}
EOF
```

- **`listen 127.0.0.1:8080`**: only programs on this machine can connect. The page is no secret in itself, but it tells anyone how busy you are, so it never goes on a public address. Port 8080 at `/stub_status` is where the Prometheus exporter of the next lesson looks by default.
- **`access_log off`**: a monitor reads this page every few seconds, and those requests would fill the access log with lines nobody reads.
- **`allow 127.0.0.1; deny all;`**: a second lock, for the day someone changes the `listen` line. The section on privacy below shows why this pairing works here and not everywhere.
- **`location = /stub_status`**: an exact match, so `/stub_status/x` is not the page.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:8080/stub_status 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8080/stub_status
Active connections: 1
server accepts handled requests
 7 7 7
Reading: 0 Writing: 1 Waiting: 0
```
<!-- capture: the four lines; accepts, handled and requests depend on what ran since nginx started -->

The loop waits, ten seconds at most, until the new server answers, because a reload returns before the new workers take over. Each line ends with a space, which matters only to a program that splits on it.

## Every field

The [docs](https://nginx.org/en/docs/http/ngx_http_stub_status_module.html#data) define each one:

| Field | Meaning | Kind |
| --- | --- | --- |
| **Active connections** | "The current number of active client connections including Waiting connections." | gauge: goes up and down |
| **accepts** | "The total number of accepted client connections." | counter: only rises |
| **handled** | "The total number of handled connections. Generally, the parameter value is the same as accepts unless some resource limits have been reached (for example, the `worker_connections` limit)." | counter |
| **requests** | "The total number of client requests." | counter |
| **Reading** | "The current number of connections where nginx is reading the request header." | gauge |
| **Writing** | "The current number of connections where nginx is writing the response back to the client." | gauge |
| **Waiting** | "The current number of idle client connections waiting for a request." | gauge |

The three counters run from the moment nginx started, for all workers together: they live in a small shared memory area that every worker adds to, so the page says the same whichever worker answers it. A counter on its own says little ("7 requests since some time"); what matters is how fast it rises, which the next lesson leaves to Prometheus.

The page counts itself. The `curl` that reads it is a connection (Active 1), it is accepted and makes a request (both counted), and while nginx writes the page that connection is in Writing. A quiet server therefore shows `Writing: 1`, never 0.

## Moving each counter

A back end for a slow request, and a server that proxies to it:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/watch.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  api.example.test;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://api.example.test/ 2>/dev/null | grep -q '"app1"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo ready
ready
```

**Waiting.** bash can open a TCP connection by itself: `exec 3<>/dev/tcp/127.0.0.1/80` connects to port 80 and keeps the connection open on file descriptor 3, sending nothing. A connection that has sent nothing yet is idle, so it counts as Waiting:

```console runnable
$ exec 3<>/dev/tcp/127.0.0.1/80; curl -sS -m 10 http://127.0.0.1:8080/stub_status
Active connections: 2
server accepts handled requests
 12 12 11
Reading: 0 Writing: 1 Waiting: 1
```
<!-- capture: Active 2, Writing 1, Waiting 1, Reading 0; the counters vary -->

Two connections are open: the idle one (Waiting) and the `curl` (Writing). Both were accepted, but only the `curl` has made a request.

**Reading.** Send the first line of a request and stop:

```console runnable
$ printf 'GET / HTTP/1.1\r\n' >&3; curl -sS -m 10 http://127.0.0.1:8080/stub_status
Active connections: 2
server accepts handled requests
 13 13 13
Reading: 1 Writing: 1 Waiting: 0
```
<!-- capture: Reading 1, Waiting 0; requests rose by 2 (this request and the page's own) -->

The connection moved from Waiting to Reading, and `requests` already counts it: nginx counts a request when its first bytes arrive, not when it is complete. A Reading count that stays high means clients that are slow to send their headers, or that start and never finish, which is what a slow-header attack looks like ([[connections-and-limits]] sets the timeouts that end them). Finish the request and close the connection:

```console runnable
$ printf 'Host: api.example.test\r\nConnection: close\r\n\r\n' >&3; timeout 5 cat <&3 | head -n 1; exec 3<&-
HTTP/1.1 200 OK
```

`exec 3<&-` closes the descriptor. If you wait more than a minute between the two commands, nginx closes the idle connection first: `client_header_timeout`, 60 seconds by default, bounds how long a request may take to send its header.

**Writing.** A request that takes three seconds at the back end, started in the background, and the page polled until it shows it:

```console runnable
$ ( curl -sS -m 10 -o /dev/null 'http://api.example.test/slow?s=3' & ); i=0; until curl -sS -m 2 http://127.0.0.1:8080/stub_status | grep -q 'Writing: 2' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.1; done; curl -sS -m 10 http://127.0.0.1:8080/stub_status
Active connections: 2
server accepts handled requests
 20 20 20
Reading: 0 Writing: 2 Waiting: 0
```
<!-- capture: Writing 2 while /slow runs -->

Writing does not mean bytes are moving. It starts as soon as the request header has been read, and lasts until the response is finished, so a request waiting three seconds for its back end is "writing" the whole time. A Writing count that climbs while traffic stays the same usually means slow back ends, or slow clients reading large responses; the timing variables of this module's third lesson tell the two apart.

**Keepalive.** `curl` given two URLs on the same server sends both over one connection. `-w '%{num_connects}\n'` prints how many new connections each transfer opened:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8080/stub_status | sed -n 3p; curl -sS -m 10 -o /dev/null -o /dev/null -w '%{num_connects}\n' http://127.0.0.1/ http://127.0.0.1/; curl -sS -m 10 http://127.0.0.1:8080/stub_status | sed -n 3p
 23 23 23
1
0
 25 25 26
```
<!-- capture: the second reading is accepts +2 and requests +3 against the first -->

Between the two readings, `accepts` rose by two (the double `curl` and the second reading) and `requests` by three (two pages, and the reading). The ratio of requests to accepts over time is how much keepalive saves: a browser that loads thirty files over one connection makes it large, a client that opens a connection per request keeps it near one.

**handled.** `accepts` minus `handled` is the number of connections nginx accepted and closed at once because it had no room: a worker at its `worker_connections` limit, or out of file descriptors. On a healthy server the two are equal forever. [[performance-tuning]] sets those limits; a monitor alerts as soon as the difference grows.

Active is close to Reading + Writing + Waiting, but not always equal: a connection in the middle of a TLS handshake, for one, counts as active and in none of the three.

## A reload keeps the counters

The shared memory that holds the counters is made once, by the master process, when nginx starts. A reload replaces the workers but not the master, so the counters go on:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8080/stub_status | sed -n 3p; sudo nginx -s reload; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:8080/stub_status || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8080/stub_status | sed -n 3p
 27 27 27
 29 29 29
```
<!-- capture: the second line is higher than the first, not back near zero -->

A full stop and start (`nginx -s quit`, then `nginx`) makes a new master and starts from zero, and so does the binary upgrade in [[reloads-and-upgrades]]. A Prometheus server notices the drop and treats it as a reset, as the next lesson shows.

## The same numbers in a log

The module also gives four variables, the gauges of the page at the moment something reads them (since 1.3.14): `$connections_active`, `$connections_reading`, `$connections_writing` and `$connections_waiting`. In an access log they record how busy nginx was when each request ended, which helps when a slow request has to be explained later:

```sh runnable
sudo tee /etc/nginx/conf.d/watch.conf > /dev/null <<'EOF'
log_format  load  '$request_uri active=$connections_active reading=$connections_reading '
                  'writing=$connections_writing waiting=$connections_waiting';

server {
    listen       80;
    server_name  api.example.test;
    access_log   /var/log/nginx/load.log  load;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://api.example.test/; [ -s /var/log/nginx/load.log ]; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; ( curl -sS -m 10 -o /dev/null 'http://api.example.test/slow?s=2' & ); i=0; until curl -sS -m 2 http://127.0.0.1:8080/stub_status | grep -q 'Writing: 2' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.1; done; curl -sS -m 10 -o /dev/null http://api.example.test/quick; tail -n 1 /var/log/nginx/load.log
/quick active=2 reading=0 writing=1 waiting=0
```
<!-- capture: the /quick line; writing=1 is the slow request still running -->

`/quick` ended while `/slow` was still waiting for its back end, and the line says so: `writing=1` is the slow request. nginx logs a request after it has stopped counting it as Writing, so the request being logged is not in its own line's numbers, but its connection still is in `active`. The variables work anywhere a variable does, in a header or a `map`, though a log is where they are useful.

## Keeping the page private

`allow` and `deny` ([[access-control-and-auth]]) run in nginx's access phase, before the location's content is made, and `stub_status` is content: it is the handler that writes the page. So the lines in `status.conf` are checked first, and a client from any other address gets 403. Every address in 127.0.0.0/8 is this machine, and `curl --interface 127.0.0.2` connects from another of them, which `allow 127.0.0.1` does not cover:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 http://127.0.0.1:8080/stub_status; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -X POST http://127.0.0.1:8080/stub_status
403
405
```
<!-- capture: 403 then 405 -->

The 405 is the module's own rule: it answers only `GET` and `HEAD`.

The same two lines do nothing next to `return`. A health location that answers `ok` to local monitors only, written the obvious way:

```sh runnable
sudo tee -a /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen      127.0.0.1:8080;
    server_name admin.example.test;
    access_log  off;

    location = /health {
        allow   127.0.0.1;
        deny    all;
        return  200 "ok\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 -H 'Host: admin.example.test' http://127.0.0.1:8080/health 2>/dev/null | grep -qx ok || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -H 'Host: admin.example.test' --interface 127.0.0.2 http://127.0.0.1:8080/health
ok
```
<!-- capture: ok, from the address that deny all should refuse -->

`return` runs in the rewrite phase, which comes before the access phase, and it ends the request there: `deny all` is never consulted. The fix keeps the answer out of the location that holds the access lines. `try_files` runs after the access phase, finds no file named `/nothing-here`, and passes the request to a named location that answers:

```sh runnable
sudo tee /etc/nginx/conf.d/status.conf > /dev/null <<'EOF'
server {
    listen      127.0.0.1:8080;
    access_log  off;

    location = /stub_status {
        stub_status;
        allow  127.0.0.1;
        deny   all;
    }
    location = /health {
        allow      127.0.0.1;
        deny       all;
        try_files  /nothing-here @health;
    }
    location @health {
        default_type  text/plain;
        return        200 "ok\n";
    }
    location / {
        return  404;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -sS -m 2 http://127.0.0.1:8080/health 2>/dev/null)" = ok ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8080/health; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 http://127.0.0.1:8080/health
ok
403
```
<!-- capture: ok, then 403 -->

The local monitor gets `ok`; the other address gets 403, because the access phase ran before `try_files` handed the request on.

## What NGINX Plus adds

NGINX Plus's answer to this page is [ngx_http_api_module](https://nginx.org/en/docs/http/ngx_http_api_module.html), Plus only, since 1.13.3: a REST API in JSON, under a version in the path (`/api/10/` for the current version 10). `location /api { api write=on; allow 127.0.0.1; deny all; }` turns it on; `write=on` also lets it change upstream servers without a reload, and the default is read-only. It reports the same connection numbers as `stub_status` and much more: per server and per location, once they carry a `status_zone`; per upstream server, with its state, health checks and response times; per cache zone, per `limit_req` and `limit_conn` zone, SSL handshakes, and the workers. Plus also ships a live dashboard, an HTML page (`/dashboard.html`) that reads the API.

- `status_zone` names a zone that collects the numbers of the server or location it sits in, in both `http` and `stream` (since 1.13.12; in a location since 1.17.0). Plus only.
- `status`, `status_format` and an older `status_zone` belonged to [ngx_http_status_module](https://nginx.org/en/docs/http/ngx_http_status_module.html), Plus's first status module: `status;` in a location published JSON, `status_format json;` or `status_format jsonp callback;` chose the format. It "was available as part of our commercial subscription until 1.13.10" and was replaced by the `api` module. You will meet it only in old Plus configurations.

The open-source way to the same numbers is what the rest of this module builds: per-request numbers from the access log (lesson four), the stub_status counters in Prometheus (lesson two), per-back-end timings from the `$upstream_` variables (lesson three), and traces (lessons five and six). Changing upstream servers without a reload has no open-source equivalent; a reload is cheap, as [[reloads-and-upgrades]] shows. The Angie fork offers a JSON status API with Prometheus output in its open-source build ([[forks-and-relatives]]), and Apache httpd's mod_status is the page `stub_status` imitates, with a scoreboard per worker (this module's last lesson compares them).

```console runnable
$ nlab stop
stopped: app1
```
<!-- capture: nlab stop's line -->

```mistakes
- **Publishing the page on a public address.** It tells anyone how busy you are. Listen on 127.0.0.1, and add `allow` and `deny` as a second lock.
- **Pairing `allow`/`deny` with `return`.** `return` runs first and answers everyone. Answer from a named location that `try_files` reaches.
- **Reading a counter as a rate.** `requests` is a total since nginx started; only its rise over time is a rate.
- **Expecting Writing 0 on an idle server.** The request reading the page is itself in Writing.
- **Treating a drop in the counters as lost traffic.** A restart or a binary upgrade starts them at zero; a reload does not.
- **Logging the page's requests.** A monitor reading it every few seconds fills the access log; `access_log off` in the status server.
```

## Practice

```quiz
id: ss-kind
question: "Which fields of the stub_status page are counters that only rise until nginx restarts?"
options:
  - text: "accepts"
    correct: true
  - text: "handled"
    correct: true
  - text: "requests"
    correct: true
  - text: "Active connections"
    why: "A gauge: the connections open right now."
  - text: "Waiting"
    why: "A gauge: idle connections right now."
explain: "Active, Reading, Writing and Waiting describe this moment; the three counters run since start."
```

```quiz
id: ss-handled
question: "On a server, `accepts` is 1,204,511 and `handled` is 1,203,900. What happened?"
options:
  - text: "611 connections were accepted and closed at once because of a resource limit, such as `worker_connections`"
    correct: true
  - text: "611 requests got an error status"
    why: "Errors are responses; the page does not count them."
  - text: "611 connections are still open"
    why: "Open connections are Active."
  - text: "611 clients used keepalive"
explain: "The two are equal on a healthy server; a growing difference means nginx is out of room."
```

```quiz
id: ss-waiting
question: "A client opens a TCP connection to nginx and sends nothing. Where does stub_status count it?"
options:
  - text: "In Active and in Waiting"
    correct: true
  - text: "In Active and in Reading"
    why: "Reading starts with the first bytes of the request."
  - text: "In requests"
    why: "No request has started."
  - text: "Nowhere until it sends a request"
explain: "An idle connection, new or kept alive between requests, is Waiting."
```

```quiz
id: ss-return
question: "`location = /health { allow 127.0.0.1; deny all; return 200 ok; }`. Who gets `ok`?"
options:
  - text: "Every client: `return` ends the request in the rewrite phase, before `allow` and `deny` are checked"
    correct: true
  - text: "Only 127.0.0.1"
  - text: "Nobody: `deny all` wins"
  - text: "nginx refuses the configuration"
    why: "It is valid; it just does not do what it says."
explain: "`stub_status` is content, made after the access phase, so `allow` and `deny` work with it; `return` is not."
```

```quiz
id: ss-reload
question: "requests reads 50,000. You run `sudo nginx -s reload`. What does it read a moment later?"
options:
  - text: "A little more than 50,000: the counters live in shared memory the master keeps across reloads"
    correct: true
  - text: "Close to zero, since the workers are new"
  - text: "Exactly 50,000 until the old workers exit"
explain: "A stop and start, or a binary upgrade, starts them from zero."
```

```quiz
id: ss-plus
question: "Which of these are NGINX Plus only?"
options:
  - text: "The `api` directive and its JSON API"
    correct: true
  - text: "`status_zone`"
    correct: true
  - text: "`stub_status`"
    why: "Open source, in nginx.org's packages."
  - text: "`$connections_active`"
    why: "It comes with stub_status."
explain: "The old `status` and `status_format` were Plus only too, until 1.13.10."
```

```task
id: ss-publish
title: A private status server
goal: |
  Write `/etc/nginx/conf.d/metrics.conf`: a server that listens on `127.0.0.1:8080` only, writes no access log, and has

  - `/nginx_status`, the stub_status page;
  - `/health`, which answers `ok` and a newline.

  Both answer only clients from 127.0.0.1, and every other address gets 403. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/status.conf /etc/nginx/conf.d/watch.conf /etc/nginx/conf.d/metrics.conf
  sudo nginx -s reload
hints:
  - "`location = /nginx_status { stub_status; allow 127.0.0.1; deny all; }`"
  - "For `/health`, `return` would answer everyone: use `try_files /nothing-here @health;` and answer in `location @health`."
checks:
  - name: The page answers on 127.0.0.1
    run: curl -sS -m 5 http://127.0.0.1:8080/nginx_status 2>&1 | sed -n 2p
    expect: server accepts handled requests
    within: 30
  - name: Another address gets 403 for the page
    run: curl -sS -m 5 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 http://127.0.0.1:8080/nginx_status 2>&1
    expect: "403"
  - name: /health answers ok on 127.0.0.1 and 403 from another address
    run: |
      curl -sS -m 5 http://127.0.0.1:8080/health 2>&1
      curl -sS -m 5 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.2 http://127.0.0.1:8080/health 2>&1
    expect: |
      ok
      403
  - name: Port 8080 listens on 127.0.0.1 only
    run: ss -Hltn '( sport = :8080 )' | awk '{print $4}' | sort -u
    expect: 127.0.0.1:8080
solution: |
  sudo tee /etc/nginx/conf.d/metrics.conf > /dev/null <<'EOF'
  server {
      listen      127.0.0.1:8080;
      access_log  off;

      location = /nginx_status {
          stub_status;
          allow  127.0.0.1;
          deny   all;
      }
      location = /health {
          allow      127.0.0.1;
          deny       all;
          try_files  /nothing-here @health;
      }
      location @health {
          default_type  text/plain;
          return        200 "ok\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: ss-load-log
title: Log the load with each request
goal: |
  Write `/etc/nginx/conf.d/www.conf`: a server on port 80 for `www.example.test` that answers `www` and a newline, and logs each request to `/var/log/nginx/www-load.log` in a format named `wwwload`, one line per request, exactly:

  `URI active=N reading=N writing=N waiting=N`

  where URI is `$request_uri` and the numbers are the four `$connections_` variables. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/www.conf
  sudo nginx -s reload
hints:
  - "`log_format wwwload '$request_uri active=$connections_active reading=$connections_reading ...';`"
  - "`access_log /var/log/nginx/www-load.log wwwload;` in the server."
checks:
  - name: A request logs a line of that shape
    run: |
      curl -sS -m 5 http://www.example.test/load-check 2>&1
      tail -n 1 /var/log/nginx/www-load.log 2>&1 | sed -E 's/=[0-9]+/=N/g'
    expect: |
      www
      /load-check active=N reading=N writing=N waiting=N
    within: 30
  - name: active counts at least the connection being logged
    run: |
      tail -n 1 /var/log/nginx/www-load.log | sed -E 's/.* active=([0-9]+) .*/\1/' | awk '{ print (($1 >= 1) ? "at least one" : "active is " $1) }'
    expect: at least one
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  log_format  wwwload  '$request_uri active=$connections_active reading=$connections_reading '
                       'writing=$connections_writing waiting=$connections_waiting';

  server {
      listen        80;
      server_name   www.example.test;
      access_log    /var/log/nginx/www-load.log  wwwload;
      default_type  text/plain;
      return        200 "www\n";
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
