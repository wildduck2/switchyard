---
id: bursts-and-delays
title: "Bursts, nodelay and delay"
summary: "Real clients send in bunches, and a limit with no burst refuses the second image of a page. Give the bucket room with burst and watch nginx queue the excess, serve it at once with nodelay and see the rate stay the same, split a burst into an immediate part and a delayed part with delay, read the delaying and limiting lines at their two log levels, and measure a sustained rate with wrk and ab."
minutes: 40
objectives:
  - "Predict how many requests of a burst are served, delayed and refused, and how long each waits"
  - "Serve a burst at once with `nodelay`, and explain why it does not raise the rate"
  - "Split a burst into two stages with `delay` (1.15.7)"
  - "Set `limit_req_log_level` knowing that delays are logged one level lower than refusals"
  - "Measure a sustained rate with `wrk`, read `ab`'s failed requests correctly, and pace a client with `hey -q`"
sources:
  - title: "nginx: ngx_http_limit_req_module"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html
  - title: "nginx source: src/http/modules/ngx_http_limit_req_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_req_module.c
  - title: "nginx: CHANGES"
    url: https://nginx.org/en/CHANGES
  - title: "hey, an HTTP load generator"
    url: https://github.com/rakyll/hey
  - title: "wrk, a modern HTTP benchmarking tool"
    url: https://github.com/wg/wrk
  - title: "Apache HTTP Server: ab"
    url: https://httpd.apache.org/docs/2.4/programs/ab.html
  - title: "NGINX Community Blog: Rate Limiting with NGINX"
    url: https://blog.nginx.org/blog/rate-limiting-nginx
---

## Why a burst

The last lesson's limit had no burst, so `rate=10r/s` allowed one request per 100 ms and refused anything faster. Real clients do not space their requests: a browser asks for a page and then its stylesheet, scripts and images at once; an app opening fires five API calls together. A limit that refuses those is a broken site.

The `burst` parameter of `limit_req` gives the bucket room. In the docs' words: "If the requests rate exceeds the rate configured for a zone, their processing is delayed such that requests are processed at a defined rate. Excessive requests are delayed until their number exceeds the maximum burst size in which case the request is terminated with an error. By default, the maximum burst size is equal to zero."

In the formula from the last lesson, the burst is the line between passing and refusing: a request is refused when its excess would be above `burst`, so with `burst=4` a client can be up to four requests ahead of the rate. What nginx does with the requests that are ahead is the subject of this lesson: hold them (the default), serve them at once (`nodelay`), or hold only some of them (`delay`).

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_req zone=name [burst=number] [nodelay \| delay=number];` | none | `http`, `server`, `location` | `delay` 1.15.7 |

## Three ways to treat a burst

Three pages with the same rate, two a second, and three treatments, each with its own zone so that one test does not spend another's budget:

```console runnable
$ mkdir -p ~/lab/site; for d in queue nodelay stages flood; do mkdir -p ~/lab/site/$d; echo $d > ~/lab/site/$d/index.html; done; echo home > ~/lab/site/index.html; ls ~/lab/site
flood  index.html  nodelay  queue  stages
```

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_req_zone $binary_remote_addr zone=queue:10m   rate=2r/s;
limit_req_zone $binary_remote_addr zone=nodelay:10m rate=2r/s;
limit_req_zone $binary_remote_addr zone=stages:10m  rate=2r/s;
limit_req_zone $binary_remote_addr zone=flood:10m   rate=10r/s;

log_format limits '$status $request_time $uri';

server {
    listen 80;
    server_name example.test;
    root /home/learner/lab/site;
    access_log /var/log/nginx/limits.log limits;

    location /queue/ {
        limit_req zone=queue burst=4;
    }
    location /nodelay/ {
        limit_req zone=nodelay burst=4 nodelay;
    }
    location /stages/ {
        limit_req zone=stages burst=6 delay=3;
    }
    location /flood/ {
        limit_req zone=flood burst=5 nodelay;
        limit_req_log_level info;
    }
}
EOF
```

- **Four zones**, one per page. The `flood` page is for the load tools at the end, with a rate of ten a second.
- **`log_format limits`** writes the status, `$request_time` (from the first byte of the request to the log line, so it includes any time nginx held the request) and the URI, to `limits.log`.
- **`burst=4`**, **`burst=4 nodelay`** and **`burst=6 delay=3`**: the three treatments, taken one at a time below.
- **`limit_req_log_level info`** on `/flood/`: the section on log levels explains it.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -qx home || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://example.test/
home
```

## burst: a queue

Eight requests at the same moment to `/queue/`:

```console runnable
$ hey -n 8 -c 8 http://example.test/queue/ | grep -E 'Slowest|Fastest|^  \['
  Slowest:	2.0032 secs
  Fastest:	0.0011 secs
  [200]	5 responses
  [503]	3 responses

$ tail -n 8 /var/log/nginx/limits.log | sort -n -k 2
200 0.000 /queue/index.html
503 0.000 /queue/
503 0.000 /queue/
503 0.000 /queue/
200 0.500 /queue/index.html
200 1.001 /queue/index.html
200 1.500 /queue/index.html
200 2.000 /queue/index.html
```
<!-- capture: five 200s and three 503s; the 200s took about 0, 0.5, 1, 1.5 and 2 seconds; Slowest about 2 s -->

- **`Slowest` and `Fastest`** are two lines of hey's summary: the longest and the shortest time a request took.
- **Five 200s**: one plus the burst of four. **Three 503s**, at once.
- **The times**: the first request is served at once, then one every half second, which is the rate. `$uri` shows `/queue/index.html` for the served ones because the index module turned `/queue/` into the file; the refused ones never got that far.

The bucket explains every number. Each request arrives a millisecond or so after the last, so almost nothing leaks between them:

| Request | Excess | Result |
| --- | --- | --- |
| 1 | 0 (a new key) | served at once |
| 2 | 1 | held 1 / 2 = 0.5 s |
| 3 | 2 | held 1 s |
| 4 | 3 | held 1.5 s |
| 5 | 4 | held 2 s: the burst is full |
| 6, 7, 8 | 5 | refused: above `burst=4` |

nginx holds a request for excess divided by the rate, which serves the queue at exactly the rate. With `burst=B`, a client sending a bunch gets 1 + B requests served and the rest refused, and the last served one waits B divided by the rate. Held requests do not tie up a worker: nginx sets a timer and goes on with other connections. They do hold the client's connection open, and a client that gives up while it waits is logged with 499 ([[connections-and-limits]]).

Holding is right when the back end needs smooth traffic, one request at a time at a known rate. For people and their browsers it adds seconds to a page, which is what `nodelay` is for.

## nodelay: the burst at once

"If delaying of excessive requests while requests are being limited is not desired, the parameter `nodelay` should be used." Two runs of the same eight requests, one right after the other:

```console runnable
$ for run in 1 2; do echo "run $run"; hey -n 8 -c 8 http://example.test/nodelay/ | grep -E 'Slowest|^  \['; done
run 1
  Slowest:	0.0046 secs
  [200]	5 responses
  [503]	3 responses
run 2
  Slowest:	0.0018 secs
  [503]	8 responses
```
<!-- capture: run 1 five 200s and three 503s in a few milliseconds; run 2 all or nearly all 503 -->

- **Run 1**: the same five requests are served, with no wait. The bucket fills exactly as before: `nodelay` changes when the requests are served, not whether they are counted.
- **Run 2**: the bucket is still full, four requests ahead of the rate, and leaks two a second, so a run a moment later gets nothing (or one 200 if half a second passed).

So `nodelay` does not raise the rate. Over a minute, a client still gets about the rate, two a second here, plus one burst of four; it just gets the burst immediately instead of spread out, and pays for it with refusals until the bucket drains. The NGINX blog recommends `burst` with `nodelay` for most sites, and it is the usual choice for pages and APIs that people wait on.

## delay: two stages

`delay` (1.15.7) "specifies a limit at which excessive requests become delayed. Default value is zero, i.e. all excessive requests are delayed." It splits the burst in two: requests up to `delay` ahead of the rate are served at once, those beyond it are held, and those beyond `burst` are refused. Ten requests to `/stages/` (`burst=6 delay=3`):

```console runnable
$ hey -n 10 -c 10 http://example.test/stages/ | grep -E '^  \['; tail -n 10 /var/log/nginx/limits.log | sort -n -k 2
  [200]	7 responses
  [503]	3 responses
200 0.000 /stages/index.html
200 0.000 /stages/index.html
200 0.000 /stages/index.html
200 0.000 /stages/index.html
503 0.000 /stages/
503 0.000 /stages/
503 0.000 /stages/
200 0.500 /stages/index.html
200 1.000 /stages/index.html
200 1.501 /stages/index.html
```
<!-- capture: seven 200s and three 503s; four 200s at once, then three about half a second apart -->

| Request | Excess | Result |
| --- | --- | --- |
| 1 to 4 | 0 to 3 | served at once: not above `delay=3` |
| 5 | 4 | held (4 - 3) / 2 = 0.5 s |
| 6 | 5 | held 1 s |
| 7 | 6 | held 1.5 s: the burst is full |
| 8, 9, 10 | 7 | refused: above `burst=6` |

With `burst=B delay=D`, a bunch gets 1 + D requests at once, B - D held, the rest refused. The NGINX blog's two-stage example, `rate=5r/s burst=12 delay=8`, is the same idea at a larger size: a page's usual dozen resources load at once, and a client that keeps going is slowed down before it is refused. The blog's own editor's note warns that its counting of these stages is not exact; the source's rule is the one above.

Three equivalences tie the parameters together: `delay` equal to `burst` is `nodelay`; leaving `delay` out is `delay=0`, everything held; and neither `burst=0` nor `delay=0` may be written, `nginx -t` answers `invalid burst value "burst=0"` or `invalid delay value "delay=0"`: leave the parameter out instead.

## Log levels

The error log has a line for each request held and each refused:

```console runnable
$ grep 'zone "queue"' /var/log/nginx/error.log | cut -d ' ' -f 3,6-12
[warn] delaying request, excess: 0.999, by zone "queue",
[warn] delaying request, excess: 1.998, by zone "queue",
[warn] delaying request, excess: 2.997, by zone "queue",
[warn] delaying request, excess: 3.996, by zone "queue",
[error] limiting requests, excess: 4.995 by zone "queue",
[error] limiting requests, excess: 4.995 by zone "queue",
[error] limiting requests, excess: 4.994 by zone "queue",
```
<!-- capture: four warn delaying lines and three error limiting lines; the excess values sit just under whole numbers and vary -->

- **`cut -d ' ' -f 3,6-12`** keeps the level and the message, and drops the date, time, process and connection number.
- **`delaying request, excess: 0.999, by zone "queue"`** at `[warn]`, written when the request starts to wait.
- **`limiting requests, excess: 4.995 by zone "queue"`** at `[error]`: the refusals, as in the last lesson.

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_req_log_level info \| notice \| warn \| error;` | `limit_req_log_level error;` | `http`, `server`, `location` | 0.8.18 |

`limit_req_log_level` sets the level of the refusal lines, and "Logging level for delays is one point less than for refusals; for example, if 'limit_req_log_level notice' is specified, delays are logged with the info level." So:

| `limit_req_log_level` | Refusals | Delays | Seen with the lab's `error_log ... notice` |
| --- | --- | --- | --- |
| `error` (default) | error | warn | both |
| `warn` | warn | notice | both |
| `notice` | notice | info | refusals only |
| `info` | info | info | neither |

A flood of refusals at `error` buries the errors that need a person, such as a back end refusing connections. Busy sites lower the limit lines to `warn` or `notice`, and alert on the access log's 429 count instead (the fifth lesson). `/flood/` set `info`, so the load test next writes nothing to the error log.

## A sustained rate with wrk

hey sent one bunch. [wrk](https://github.com/wg/wrk) sends as fast as it can for a fixed time, which shows the rate itself: whatever the client does, the number served is the burst plus the rate times the duration.

```console runnable
$ wrk -t1 -c4 -d5s http://example.test/flood/ | grep -E 'Running|threads and|requests in|Non-2xx'
Running 5s test @ http://example.test/flood/
  1 threads and 4 connections
  61802 requests in 5.00s, 17.45MB read
  Non-2xx or 3xx responses: 61746

$ grep -c 'zone "flood"' /var/log/nginx/error.log
0
```
<!-- capture: requests minus non-2xx is about 56; the request count itself varies with the machine; no error log lines -->

- **`-t1 -c4 -d5s`**: one thread, four connections kept open, five seconds.
- **`61802 requests in 5.00s`**: everything sent; the number depends on the machine.
- **`Non-2xx or 3xx responses: 61746`**: the refusals. Served: 61802 - 61746 = 56, which is 1 + 5 for the burst plus 10 a second for five seconds. Run it on a faster machine and the first number grows, the 56 does not.
- **`0`** lines in the error log: `limit_req_log_level info` kept sixty thousand lines out of it.

## ab and its failed requests

ApacheBench, [ab](https://httpd.apache.org/docs/2.4/programs/ab.html), counts in its own way. Twenty requests, one at a time:

```console runnable
$ ab -n 20 -c 1 http://example.test/flood/ | sed -n '/^Complete requests/,/^Non-2xx/p'
Complete requests:      20
Failed requests:        14
   (Connect: 0, Receive: 0, Length: 14, Exceptions: 0)
Non-2xx responses:      14
```
<!-- capture: 20 complete, 14 failed all of the Length kind, 14 non-2xx -->

- **`Complete requests: 20`**: every request got an answer.
- **`Non-2xx responses: 14`**: the refusals; six served, one plus the burst of five.
- **`Failed requests: 14`, `Length: 14`**: not errors. ab takes the first response's length as the expected one and counts every response of another length as failed: the 6-byte page came first, so each 197-byte 503 page is a "failure". Had a 503 come first, the served pages would have been the failures. Read `Non-2xx responses` for a limit, never `Failed requests`.

## A well-behaved client

A client that keeps to the rate is never limited. hey's `-q` paces each worker to that many queries per second:

```console runnable
$ hey -z 4s -c 1 -q 2 http://example.test/queue/ | grep -E '^  \['
  [200]	8 responses
```
<!-- capture: only 200s, about eight of them -->

- **`-z 4s`** runs for four seconds instead of a request count.
- **`-c 1 -q 2`**: one worker, two requests a second, the zone's rate. Every request is served; the burst is never touched.

That is the test to run before turning a limit on: a client at the rate you mean to allow gets everything.

```mistakes
- **No burst on a page that browsers load.** The page's own images and scripts arrive together; with no burst all but the first are refused.
- **Expecting `nodelay` to allow more requests.** It serves the burst sooner; the bucket fills the same, and the client is refused until it drains.
- **`burst=0` or `delay=0`.** Both stop `nginx -t`; leave the parameter out.
- **A held request treated as free.** It keeps the client's connection open for up to burst divided by the rate; a burst of 50 at `1r/s` holds the last request for 50 seconds, longer than most clients wait.
- **Reading `ab`'s `Failed requests` as refusals.** They count responses whose length differs from the first; read `Non-2xx responses`.
- **Limit lines at `error` on a busy site.** A flood fills the error log; lower `limit_req_log_level` and count refusals in the access log.
```

## Practice

```quiz
id: bd-burst-count
question: "A location has `limit_req zone=z burst=5;` and the zone's rate is `1r/s`. A new client sends ten requests at the same moment. What happens?"
options:
  - text: "Six are served, the last about five seconds later; four are refused"
    correct: true
  - "Five are served at once and five are refused"
  - "Ten are served over ten seconds"
  - "One is served and nine are refused"
explain: "The first starts an empty bucket, the next five fill the burst and are held 1 to 5 seconds, and the last four would be above the burst."
```

```quiz
id: bd-nodelay
question: "What does adding `nodelay` to `limit_req zone=z burst=5;` change?"
options:
  - text: "The requests within the burst are served at once instead of held; the rate and the number served stay the same"
    correct: true
  - "The burst no longer fills, so the client can keep sending at any rate"
  - "Refused requests are held instead of refused"
  - "The rate doubles while the burst lasts"
explain: "The excess is stored as before. The client gets the burst sooner and then meets refusals until the bucket has leaked."
```

```quiz
id: bd-delay
question: "With `rate=2r/s` and `limit_req zone=z burst=6 delay=3;`, a new client sends ten requests at once. How many are served at once, how many held, and how many refused?"
options:
  - text: "Four at once, three held, three refused"
    correct: true
  - "Three at once, three held, four refused"
  - "Six at once, none held, four refused"
  - "Seven at once, none held, three refused"
explain: "Excess 0 to 3 is not above `delay=3`, so four go at once; excess 4 to 6 is held; excess 7 is above the burst."
```

```quiz
id: bd-log-level
question: "A site sets `limit_req_log_level notice;` and its `error_log` level is `notice`. Which lines reach the error log?"
options:
  - text: "The refusals, at notice; the delays are logged at info, below the log's level"
    correct: true
  - "Both, at notice"
  - "Only the delays"
  - "Neither: notice is below the default"
explain: "Delays are logged one level less important than refusals, and `info` is below `notice`."
```

```quiz
id: bd-wrk
question: "wrk runs for 10 seconds against a location with `rate=10r/s burst=20 nodelay`, from one client, starting from an empty bucket. About how many 200s does it get?"
options:
  - text: "About 121: one plus the burst of 20, plus 10 a second for 10 seconds"
    correct: true
  - "About 100"
  - "About 20"
  - "As many as wrk can send: `nodelay` turns the limit off"
explain: "The number served depends on the burst and the rate, never on how fast the client sends."
```

```quiz
id: bd-ab
question: "ab reports `Failed requests: 40 (Connect: 0, Receive: 0, Length: 40, Exceptions: 0)` against a limited page. What does it mean?"
options:
  - text: "Forty responses had a different length from the first one, most likely limit refusals; count them with `Non-2xx responses`"
    correct: true
  - "Forty connections were refused by the kernel"
  - "Forty requests timed out"
  - "nginx closed forty connections with 444"
explain: "ab expects every response to be as long as the first and calls the rest failed. The limit's refusals show up in `Non-2xx responses`."
```

```task
id: bd-login-task
title: A login limit that does not keep users waiting
goal: |
  The setup wrote `/etc/nginx/conf.d/login.conf`, a server for `shop.example.test` that serves `/home/learner/lab/task-login/site`. Limit `/login/` to three requests a minute per client address, in a zone named `login`. A client may send three requests at once and get all three at once, with no wait; requests beyond that are refused with 429 until the bucket drains. Log the refusals at the `warn` level instead of `error`. Reload when done.
hints:
  - "The rate is `3r/m`. One request plus a burst of two makes three at once."
  - "`nodelay` serves the burst without a wait."
  - "`limit_req_log_level warn;` and `limit_req_status 429;` in the location."
setup: |
  mkdir -p /home/learner/lab/task-login/site/login
  printf 'shop\n' > /home/learner/lab/task-login/site/index.html
  printf 'login form\n' > /home/learner/lab/task-login/site/login/index.html
  sudo tee /etc/nginx/conf.d/login.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-login/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Six quick requests from a new client get three 200s and three 429s
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4 5 6; do curl -sS -m 5 -o /dev/null -w '%{http_code}\n' --interface $ip http://shop.example.test/login/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x3 429x3"
    within: 60
  - name: The login page is served
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 5 --interface $ip http://shop.example.test/login/ 2>&1
    expect: "login form"
  - name: A refusal is logged at warn by the zone named login
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4; do curl -sS -m 5 -o /dev/null --interface $ip http://shop.example.test/login/; done
      grep "client: $ip," /var/log/nginx/error.log | grep -c '\[warn\] .* limiting requests, excess: .* by zone "login"'
    expect: "1"
  - name: The home page has no limit
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4 5 6; do curl -sS -m 5 -o /dev/null -w '%{http_code}\n' --interface $ip http://shop.example.test/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x6"
solution: |
  sudo tee /etc/nginx/conf.d/login.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=login:10m rate=3r/m;

  server {
      listen 80;
      server_name shop.example.test;
      root /home/learner/lab/task-login/site;

      location /login/ {
          limit_req zone=login burst=2 nodelay;
          limit_req_status 429;
          limit_req_log_level warn;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: bd-stages-task
title: Four at once, three held, the rest refused
goal: |
  The setup wrote `/etc/nginx/conf.d/reports.conf`, a server for `api.example.test` that serves `/home/learner/lab/task-stages/site`. Limit `/reports/` to two requests a minute per client address. A client's first four requests in a bunch are served at once; the next three are held until the rate allows them; anything beyond that is refused with 429. Reload when done.
hints:
  - "Four at once is one request plus three ahead of the rate: `delay=3`."
  - "Three more held makes six ahead of the rate in all: `burst=6`."
  - "The check sends eight requests one after another as a new client, giving each three seconds: the held ones run out of time."
setup: |
  mkdir -p /home/learner/lab/task-stages/site/reports
  printf 'api\n' > /home/learner/lab/task-stages/site/index.html
  printf 'report\n' > /home/learner/lab/task-stages/site/reports/index.html
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/task-stages/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: "Eight requests: four served, three held past three seconds, then 429"
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4 5 6 7 8; do curl -sS -m 3 -o /dev/null -w '%{http_code} ' --interface $ip http://api.example.test/reports/ 2>/dev/null; done
    expect: "200 200 200 200 000 000 000 429"
    within: 60
  - name: The report is served
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 5 --interface $ip http://api.example.test/reports/ 2>&1
    expect: "report"
solution: |
  sudo tee /etc/nginx/conf.d/reports.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=reports:10m rate=2r/m;

  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/task-stages/site;

      location /reports/ {
          limit_req zone=reports burst=6 delay=3;
          limit_req_status 429;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
