---
id: request-rate-limits
title: "Request rates with limit_req"
summary: "The limit_req module keeps one small state per client in shared memory and refuses the requests that come faster than the rate you set. Put a limit on a search page and watch the first request pass and the rest get refused, work out every answer from the leaky bucket nginx keeps in thousandths of a request, change the refusal to 429, read the error log's limiting requests line, see a return walk past the limit and fix it, and prove the limit with hey."
minutes: 40
objectives:
  - "Define a zone with `limit_req_zone` and apply it to a location with `limit_req`"
  - "Work out which requests pass from the leaky bucket nginx keeps per key, in thousandths of a request and milliseconds"
  - "Write rates in r/s and r/m, and know why `rate=1r/m` lets a request through every 62.5 seconds"
  - "Answer refusals with 429 through `limit_req_status`, and read the `limiting requests` line in the error log"
  - "Place the limit in the preaccess phase, and keep a `return` from answering before it runs"
  - "Prove a limit with a curl loop and with `hey`, and read what `nginx -t` refuses"
sources:
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx development guide: HTTP phases"
    url: https://nginx.org/en/docs/dev/development_guide.html#http_phases
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "nginx source: src/http/modules/ngx_http_limit_req_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_req_module.c
  - title: "RFC 6585, section 4: 429 Too Many Requests"
    url: https://www.rfc-editor.org/rfc/rfc6585#section-4
  - title: "hey, an HTTP load generator"
    url: https://github.com/rakyll/hey
resources:
  - title: "NGINX Community Blog: Rate Limiting with NGINX"
    url: https://blog.nginx.org/blog/rate-limiting-nginx
    kind: article
    note: "The best-known introduction, with the allowlist pattern the third lesson uses. Its own editor's note says its description of bursts and two-stage limiting is inaccurate; the docs and the source are the reference, and the next lesson works the numbers out from them."
---

## Why limit requests

Some URLs are cheap to ask for and dear to answer: a search that scans a database, a login form that checks a password hash, a password reset that sends an email. One client asking a hundred times a second can tire the back end out, guess passwords, or fill someone's inbox. nginx can refuse the excess before any of it reaches the back end.

The [ngx_http_limit_req_module](https://nginx.org/en/docs/http/ngx_http_limit_req_module.html) (0.7.21) "is used to limit the request processing rate per a defined key, in particular, the processing rate of requests coming from a single IP address. The limitation is done using the 'leaky bucket' method." It is compiled into nginx.org's packages; there is nothing to load. Two directives do the work:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_req_zone key zone=name:size rate=rate [sync];` | none | `http` | 0.7.21; `sync` is NGINX Plus only |
| `limit_req zone=name [burst=number] [nodelay \| delay=number];` | none | `http`, `server`, `location` | `delay` 1.15.7 |

- **`limit_req_zone`** defines a limit: what to count by, where to keep the counts, and how fast.
  - **key**: the value requests are counted by. "The key can contain text, variables, and their combination" (several variables since 1.7.6). `$binary_remote_addr`, the client's address as 4 bytes (IPv4) or 16 (IPv6), gives each client address its own count.
  - **`zone=name:size`**: a shared memory zone with a name and a size. Every worker process reads and writes the same zone, so the limit holds for the whole server however many workers it runs.
  - **`rate=rate`**: the average rate allowed per key, in requests per second (`r/s`) or per minute (`r/m`).
  - **`sync`**: NGINX Plus only, it shares the zone between machines; the third lesson comes back to it.
- **`limit_req`** puts a zone to work in a context: requests handled there are counted in that zone, by its key, at its rate. `burst`, `nodelay` and `delay` are the next lesson's.

`limit_req_zone` belongs to the `http` level only. The files in `conf.d` are included inside the `http` block, so a zone line at the top of one of them is at `http` level and every server can use the zone.

## A first limit

A small site with a search page:

```console runnable
$ mkdir -p ~/lab/site/search; echo home > ~/lab/site/index.html; echo results > ~/lab/site/search/index.html; ls ~/lab/site
index.html  search
```

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_req_zone $binary_remote_addr zone=one:10m rate=1r/s;

server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;

    location /search/ {
        limit_req zone=one;
    }
}
EOF
```

- **`limit_req_zone $binary_remote_addr zone=one:10m rate=1r/s;`** is the docs' own example: one state per client address, kept in a zone named `one` of 10 megabytes, one request per second.
- **`location /search/ { limit_req zone=one; }`**: requests for the search page are counted in `one`. The home page has no limit.
- **The search page is a file** that the location serves in the content phase. That matters, as the section on phases shows.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -qx home || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/
home
```

The loop polls the home page, which has no limit, until the new workers answer: a reload returns before they take over, and polling the search page would spend its budget.

Five requests for the search page, one after another:

```console runnable
$ for i in 1 2 3 4 5; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://example.test/search/; done; echo
200 503 503 503 503
```
<!-- capture: one 200 first, then 503s; a second 200 only if the loop took over a second -->

- **`-o /dev/null -w '%{http_code} '`** throws the body away and prints the status code and a space.
- **`200`**: the first request passes.
- **`503`**: the next four came within the same second, faster than one a second, and nginx refused them.

Wait a second and ask again:

```console runnable
$ sleep 1; curl -sS -m 10 http://example.test/search/
results
```

## The leaky bucket, in thousandths

The docs name the method, the leaky bucket: every request pours one unit into a bucket that leaks at the rate, and a request that would make it overflow is refused. The [module's source](https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_req_module.c) does it with two numbers per key: **excess**, how far ahead of the rate the client is, and **last**, when the last request it accepted came. For each request:

```text
excess = stored excess - rate * (time since last) + 1
```

- A result below zero becomes 0: a client that has been quiet starts from an empty bucket.
- A result above the burst, 0 for now, means the request is refused, and **nothing is stored**.
- Otherwise the request passes; the new excess and the time are stored.

nginx keeps excess in thousandths of a request and time in milliseconds, so `1r/s` is stored as 1000 thousandths per second. The five requests above, about 20 ms apart:

| Request | At | Excess | Result |
| --- | --- | --- | --- |
| 1 | 0 ms | a new key starts at 0 | passed; 0 stored, last = 0 ms |
| 2 | 20 ms | 0 - 0.020 + 1 = 0.980 | refused: above 0 |
| 3 | 40 ms | 0 - 0.040 + 1 = 0.960 | refused |
| 4, 5 | 60, 80 ms | 0.940, 0.920 | refused |
| the `sleep 1` request | 1100 ms | 0 - 1.100 + 1, below zero, so 0 | passed |

Two things follow, and both surprise people:

- **A rate is a spacing, not a count per clock second.** With no burst, `rate=10r/s` accepts one request per 100 ms. Ten requests sent at the same moment get one 200 and nine refusals, not ten 200s. Real clients, a browser loading a page with its images, send in bunches; the next lesson's `burst` is for them.
- **Refused requests are not counted.** A client hammering a `1r/s` location still gets one request through each second, because its refusals never touch its state. The limit shapes traffic to the rate; it does not punish. Banning an abuser for a while is a different tool.

The rate is written in requests per second or per minute, nothing else: "If a rate of less than one request per second is desired, it is specified in request per minute (r/m). For example, half-request per second is 30r/m." nginx turns `r/m` into thousandths per second with whole numbers, `rate * 1000 / 60`: `30r/m` is exactly 500, but `1r/m` becomes 16 instead of 16.67, which lets one request through every 62.5 seconds rather than every 60. Close enough for a limit, and a reason not to test a `1r/m` limit with a stopwatch.

## Refusals: 503 or 429

A refused request, in full:

```console runnable
$ curl -sS -m 10 -o /dev/null http://example.test/search/; curl -sS -m 10 -i http://example.test/search/
HTTP/1.1 503 Service Temporarily Unavailable
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:00:00 GMT
Content-Type: text/html
Content-Length: 197
Connection: keep-alive

<html>
<head><title>503 Service Temporarily Unavailable</title></head>
<body>
<center><h1>503 Service Temporarily Unavailable</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>

$ tail -n 1 /var/log/nginx/error.log
2026/11/16 10:00:00 [error] 2412#2412: *48 limiting requests, excess: 0.996 by zone "one", client: 127.0.0.1, server: example.test, request: "GET /search/ HTTP/1.1", host: "example.test"
```
<!-- capture: the 503 headers and page with Content-Length 197, and the limiting requests line; the excess just under 1 varies -->

- **The first curl** spends the second's request, so the second one is refused.
- **`503 Service Temporarily Unavailable`**, the default `limit_req_status`, with nginx's built-in page.
- **`limiting requests, excess: 0.996 by zone "one"`**, at level `error`: the excess this request would have made, in requests with three decimals (0.996: four milliseconds had leaked away since the last accepted request), and the zone that refused it. Then the usual context: the client address the key was built from, the server, the request line and the `Host`.

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_req_status code;` | `limit_req_status 503;` | `http`, `server`, `location` | 1.3.15 |

`limit_req_status` "sets the status code to return in response to rejected requests", any code from 400 to 599. 503 tells the client the server is unavailable, which is not quite true: the server is fine, and this one client is going too fast. [RFC 6585](https://www.rfc-editor.org/rfc/rfc6585#section-4) defined a code for exactly that: "The 429 status code indicates that the user has sent too many requests in a given amount of time ("rate limiting")." Monitoring that counts 5xx answers as outages, and crawlers that slow down on 503, then see the limit for what it is. Two other choices people make:

- **444**, nginx's own code for "close the connection without sending anything". An abusive script gets no answer to parse; a proxy in front of nginx sees an error, though.
- **A `Retry-After` header** on the refusals, which the RFC suggests: the fifth lesson adds it to refused requests only.

Switch the server to 429:

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_req_zone $binary_remote_addr zone=one:10m rate=1r/s;

server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;
    limit_req_status 429;

    location /search/ {
        limit_req zone=one;
    }
}
EOF
```

`limit_req_status` at the server level reaches every location in it that does not set its own.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/search/ | grep -qx 429 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -i http://example.test/search/
HTTP/1.1 429 Too Many Requests
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:00:01 GMT
Content-Type: text/html
Content-Length: 169
Connection: keep-alive

<html>
<head><title>429 Too Many Requests</title></head>
<body>
<center><h1>429 Too Many Requests</h1></center>
<hr><center>nginx/1.31.8</center>
</body>
</html>
```
<!-- capture: 429 Too Many Requests with Content-Length 169 -->

The wait loop could poll the limited page here: it asks until the answer is a 429, which only the new configuration gives, and the request that finally gets one leaves the next one refused too.

## Where the limit runs

[[access-control-and-auth]] walked through the request phases in the [development guide](https://nginx.org/en/docs/dev/development_guide.html#http_phases). `limit_req` and `limit_conn` run in the **preaccess** phase: after the location is found and its rewrite directives have run, before the access phase (`allow`, `deny`, `auth_basic`, `auth_request`), and long before the content phase serves a file or proxies. Three consequences:

- **The limit runs before authentication.** Every guess at a password counts against the limit before the password is checked, which is what makes `limit_req` a brute-force brake for a login (module 25 pointed here for that).
- **A `return` answers before the limit runs.** `return`, like `rewrite ... last`, belongs to the rewrite phase. A location that pairs `limit_req` with `return` is never limited.
- **A request is counted once.** nginx records the result on the request, and an internal redirect, to a named location or an `error_page`, is not counted again.

See the second one happen, and the fix:

```sh runnable
sudo tee /etc/nginx/conf.d/trap.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name static.example.test;
    default_type text/plain;
    limit_req_status 429;

    location /trap/ {
        limit_req zone=one;
        return 200 "never limited\n";
    }

    location /fixed/ {
        limit_req zone=one;
        try_files /nothing-here @fixed;
    }
    location @fixed {
        return 200 "limited\n";
    }
}
EOF
```

- **`zone=one`** is the zone `limits.conf` declared: a zone is declared once at `http` level and used by any server.
- **`/trap/`**: a limit and a `return`.
- **`/fixed/`**: the same limit, and the answer moved to a named location. `try_files` runs in the precontent phase, after preaccess; it looks for `/nothing-here`, finds nothing (this server sets no `root`, so it looks under nginx's default one) and hands the request to `@fixed`, whose `return` answers.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://static.example.test/trap/ 2>/dev/null | grep -q never || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in trap fixed; do printf '%s:' $p; for i in 1 2 3 4 5; do printf ' %s' "$(curl -sS -m 10 -o /dev/null -w '%{http_code}' http://static.example.test/$p/)"; done; echo; done
trap: 200 200 200 200 200
fixed: 200 429 429 429 429
```
<!-- capture: trap all 200, fixed one 200 then 429s -->

`nginx -t` has nothing to say about `/trap/`: the configuration is valid, it just never limits. The gixy check that [[access-control-and-auth]] met for `allow` and `deny` beside a `return` is the same mistake. A location that serves files or passes to a back end has no such trap, since both answer in the content phase.

```console runnable
$ sudo rm /etc/nginx/conf.d/trap.conf; sudo nginx -s reload
```

## Levels and inheritance

`limit_req` works in `http`, `server` and `location`. Like `allow` and `deny`, the directives "are inherited from the previous configuration level if and only if there are no `limit_req` directives defined on the current level." A server-wide `limit_req` therefore covers every location that has none of its own, and a location with its own `limit_req` drops the server's: to keep both, repeat the server's line in the location. Several `limit_req` lines at one level all apply (since 1.1.14), which the third lesson uses.

One zone is one budget per key, wherever it is used. `/search/` and `/fixed/` above both used `one`, so a client that searched had used its second for `/fixed/` too. Give two pages separate budgets by giving them separate zones.

## What nginx -t refuses

Most mistakes in these lines stop `nginx -t`. Try three in a scratch file:

```console runnable
$ printf 'limit_req_zone $binary_remote_addr zone=hourly:1m rate=100r/h;\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t
nginx: [emerg] invalid rate "rate=100r/h" in /etc/nginx/conf.d/bad.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed

$ printf 'limit_req_zone $binary_remote_addr zone=tiny:16k rate=1r/s;\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t
nginx: [emerg] zone "zone=tiny:16k" is too small in /etc/nginx/conf.d/bad.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed

$ printf 'server { listen 80; server_name shop.example.test; limit_req zone=nope; }\n' | sudo tee /etc/nginx/conf.d/bad.conf > /dev/null; sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: [emerg] zero size shared memory zone "nope"
nginx: configuration file /etc/nginx/nginx.conf test failed

$ sudo rm /etc/nginx/conf.d/bad.conf; sudo nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the three emerg lines; the third comes after syntax is ok and has no file and line -->

- **`invalid rate "rate=100r/h"`**: only `r/s` and `r/m`. A fraction such as `0.5r/s` gives the same error; write `30r/m`.
- **`zone "zone=tiny:16k" is too small`**: a zone needs at least eight memory pages, 32 KB on the node's 4 KB pages.
- **`zero size shared memory zone "nope"`**: `limit_req` named a zone no `limit_req_zone` declared. The files parsed, so the test first says `syntax is ok`; the error comes when nginx creates the shared memory zones and finds one with no size. It has no file and line: search the configuration for the name.

`limit_req_status 200;` would stop the test too, with `value must be between 400 and 599`.

## A first load test

A loop of curls sends one request at a time. A load tool sends many at once, which is how bursts of real traffic look. [hey](https://github.com/rakyll/hey) is a small one:

```console runnable
$ hey -n 20 -c 20 http://example.test/search/ | grep -E '^  \[[0-9]+\]'
  [200]	1 responses
  [429]	19 responses
```
<!-- capture: one 200 and nineteen 429s -->

- **`-n 20`**: twenty requests in all.
- **`-c 20`**: twenty workers at once, so each sends one. hey's workers keep their connections alive by default.
- **The output** ends with a `Status code distribution:` section, one line per status code; the `grep` keeps those lines and drops the summary, the latency histogram and the timings above them, which differ on every run.
- **One 200 and nineteen 429s**: twenty requests within a few milliseconds, one second's worth of budget.

The error log has one `limiting requests` line per refusal, nineteen new ones. On a busy server that is a lot of lines at `error`; the next lesson's `limit_req_log_level` lowers them.

```mistakes
- **`limit_req` beside a `return`.** `return` answers in the rewrite phase, before the limit runs. Serve a file, proxy, or answer from a named location reached by `try_files`.
- **Reading `rate=10r/s` as "ten requests in any second".** With no burst it means one request per 100 ms; ten at once get one 200.
- **Polling the limited URL to wait for a reload.** The polling spends the budget it is waiting to test. Poll a page with no limit, or poll for the refusal itself.
- **A location's `limit_req` meant to add to the server's.** It replaces the server's; repeat the server's line in the location.
- **One zone for two pages that need separate budgets.** A zone is one budget per key, wherever it is used.
- **`rate=100r/h` or `rate=0.5r/s`.** Only whole numbers of `r/s` and `r/m`; `0.5r/s` is `30r/m`.
```

## Practice

```quiz
id: rr-spacing
question: "A zone has `rate=10r/s` and `limit_req` sets no burst. A client sends ten requests at the same moment. How many are served?"
options:
  - text: "One: the rate allows a request every 100 ms, and the other nine arrive inside that time"
    correct: true
  - "Ten: it is ten a second"
  - "None: ten at once is more than the rate"
  - "Five: nginx halves the rate for concurrent requests"
explain: "nginx stores how far ahead of the rate each key is. With no burst, any request that comes before the previous one has leaked away is refused."
```

```quiz
id: rr-rates
question: "Which `rate=` value does `limit_req_zone` accept?"
options:
  - text: "`rate=30r/m`"
    correct: true
  - "`rate=0.5r/s`"
  - "`rate=100r/h`"
  - "`rate=1r/min`"
explain: "Rates are whole numbers of requests per second (`r/s`) or per minute (`r/m`). Half a request per second is `30r/m`."
```

```quiz
id: rr-not-counted
question: "A client sends 100 requests a second for a whole minute to a location limited at `1r/s` with no burst. About how many are served?"
options:
  - text: "About 60: one a second, because refused requests are not stored"
    correct: true
  - "One: after the first refusal the client is refused until it stops"
  - "6,000: the limit only counts clients that open new connections"
  - "None after the first second: the excess grows with every refusal"
explain: "A refused request leaves the key's state as it was, so the bucket keeps leaking and lets one request through each second."
```

```quiz
id: rr-return
question: "Why does `location /api/ { limit_req zone=one; return 200 \"ok\"; }` answer `ok` to every request, however fast?"
options:
  - "`return` needs `limit_req_status` to be set first"
  - text: "`return` answers in the rewrite phase, before the preaccess phase where `limit_req` runs"
    correct: true
  - "A zone cannot be used in a location that has no `root`"
  - "`limit_req` only counts requests that reach a back end"
explain: "Answer from the content phase instead: a file, `proxy_pass`, or a `return` in a named location reached by `try_files`."
```

```quiz
id: rr-status
question: "Which line does `nginx -t` refuse?"
options:
  - text: "`limit_req_status 200;`"
    correct: true
  - "`limit_req_status 429;`"
  - "`limit_req_status 444;`"
  - "`limit_req_status 599;`"
explain: "The code must be between 400 and 599. 444 is nginx's code for closing the connection without an answer, and it is allowed."
```

```quiz
id: rr-context
question: "Where can `limit_req_zone` be written?"
options:
  - text: "Only at the `http` level, which includes the top level of a file in `conf.d`"
    correct: true
  - "In any `server` block, which then owns the zone"
  - "In a `location`, next to its `limit_req`"
  - "Only in `nginx.conf` itself, never in an included file"
explain: "The zone is shared memory for the whole configuration. `conf.d/*.conf` is included inside `http`, so a zone line at the top of such a file is at `http` level, and any server can name the zone."
```

```task
id: rr-reset-task
title: Slow down password resets
goal: |
  The setup wrote `/etc/nginx/conf.d/reset.conf`, a server for `www.example.test` that serves `/home/learner/lab/task-reset/site`. Its `/reset/` page sends an email on every request. Limit `/reset/` to two requests a minute per client address, with no burst, counted in a zone named `reset`, and answer refused requests with 429. The rest of the site stays unlimited. Reload when done.
hints:
  - "A `limit_req_zone` line at the top of the file, keyed by `$binary_remote_addr`, with `zone=reset:10m` and a rate in requests per minute."
  - "A `location /reset/` with `limit_req zone=reset;` and `limit_req_status 429;`."
  - "Test as a fresh client each time: `curl -sS -m 10 -o /dev/null -w '%{http_code}\\n' --interface 127.0.0.9 http://www.example.test/reset/`."
setup: |
  mkdir -p /home/learner/lab/task-reset/site/reset
  printf 'home\n' > /home/learner/lab/task-reset/site/index.html
  printf 'reset form\n' > /home/learner/lab/task-reset/site/reset/index.html
  sudo tee /etc/nginx/conf.d/reset.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-reset/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A new client gets one 200, then 429s
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $ip http://www.example.test/reset/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x1 429x3"
    within: 30
  - name: The reset page is still served
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 10 --interface $ip http://www.example.test/reset/ 2>&1
    expect: "reset form"
  - name: The home page has no limit
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $ip http://www.example.test/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x4"
  - name: The refusals are counted in the zone named reset
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2; do curl -sS -m 10 -o /dev/null --interface $ip http://www.example.test/reset/; done
      grep -c "by zone \"reset\", client: $ip," /var/log/nginx/error.log
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/reset.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=reset:10m rate=2r/m;

  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-reset/site;

      location /reset/ {
          limit_req zone=reset;
          limit_req_status 429;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: rr-token-task
title: A limit that never ran
goal: |
  The setup wrote `/etc/nginx/conf.d/token.conf`: a server for `api.example.test` whose `/token` location is meant to answer `token` once a minute per client and 429 to the rest, but answers every request. Keep the zone, the rate and the answer, and make the limit work. Reload when done.
hints:
  - "Send three requests as one client: `for i in 1 2 3; do curl -sS -m 10 --interface 127.0.0.8 http://api.example.test/token; done`."
  - "`return` answers before the preaccess phase. Move it to a named location that `try_files` passes to."
setup: |
  sudo tee /etc/nginx/conf.d/token.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=tok:1m rate=1r/m;

  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;
      limit_req_status 429;

      location /token {
          limit_req zone=tok;
          return 200 "token\n";
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A new client gets the token once, then 429s
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $ip http://api.example.test/token 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x1 429x2"
    within: 30
  - name: The answer is still token
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 10 --interface $ip http://api.example.test/token 2>&1
    expect: "token"
  - name: The zone still allows one request a minute
    run: grep -c 'rate=1r/m' /etc/nginx/conf.d/token.conf
    expect: "1"
solution: |
  sudo tee /etc/nginx/conf.d/token.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=tok:1m rate=1r/m;

  server {
      listen 80;
      server_name api.example.test;
      default_type text/plain;
      limit_req_status 429;

      location /token {
          limit_req zone=tok;
          try_files /nothing-here @token;
      }
      location @token {
          return 200 "token\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
