---
id: dry-runs-and-logs
title: "Dry runs, status variables and logs"
summary: "A limit set too tight refuses real users, and you find out from them. Run new limits in dry run first, log $limit_req_status and $limit_conn_status beside every request, count PASSED, DELAYED and REJECTED with awk, read the dry-run lines in the error log, find who would have been refused, then go live with 429, a Retry-After header on refusals only and a JSON body, and count the 429s to alert on."
minutes: 35
objectives:
  - "Run a new limit in dry run with `limit_req_dry_run` (1.17.1) and `limit_conn_dry_run` (1.17.6)"
  - "Log `$limit_req_status` and `$limit_conn_status`, and know when they are empty"
  - "Count the results with awk, and read the dry-run lines in the error log"
  - "Find the clients a limit would refuse before switching it on"
  - "Go live with a `Retry-After` header on refused requests only and a JSON body through `error_page`"
sources:
  - title: "nginx: ngx_http_limit_req_module, limit_req_dry_run and $limit_req_status"
    url: https://nginx.org/en/docs/http/ngx_http_limit_req_module.html#limit_req_dry_run
  - title: "nginx: ngx_http_limit_conn_module, limit_conn_dry_run and $limit_conn_status"
    url: https://nginx.org/en/docs/http/ngx_http_limit_conn_module.html#limit_conn_dry_run
  - title: "nginx: ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
  - title: "nginx: ngx_http_headers_module, add_header"
    url: https://nginx.org/en/docs/http/ngx_http_headers_module.html#add_header
  - title: "nginx: ngx_http_core_module, error_page"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_page
  - title: "nginx source: src/http/modules/ngx_http_limit_req_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_limit_req_module.c
  - title: "RFC 9110: HTTP Semantics, Retry-After"
    url: https://www.rfc-editor.org/rfc/rfc9110#section-10.2.3
  - title: "RFC 6585: Additional HTTP Status Codes, 429"
    url: https://www.rfc-editor.org/rfc/rfc6585#section-4
---

## Measure before you refuse

Every limit in this module so far went live the moment it was loaded. On a real site that is a gamble: the office behind one NAT address, the mobile app that fires twelve calls on start, the partner's nightly sync. A limit too tight for any of them refuses real users, and the first you hear of it is from them.

Both modules have a **dry run** for this. The limit is worked out exactly as usual, the zone is updated as usual, the log lines are written, and then nothing is done to the request:

| Syntax | Default | Context | Since |
| --- | --- | --- | --- |
| `limit_req_dry_run on \| off;` | `limit_req_dry_run off;` | `http`, `server`, `location` | 1.17.1 |
| `limit_conn_dry_run on \| off;` | `limit_conn_dry_run off;` | `http`, `server`, `location` | 1.17.6 |

The docs for `limit_req_dry_run`: "In this mode, requests processing rate is not limited, however, in the shared memory zone, the number of excessive requests is accounted as usual." And for `limit_conn_dry_run` the same, for connections. The source shows what "as usual" means: a request that would be delayed is counted in the zone, and one that would be refused is not counted, exactly as without dry run. So the tally a dry run gives is the tally the live limit would give, with one difference: a live delay makes a client wait, so its next request comes later. A dry run slightly overstates the refusals of a queueing limit.

What a dry run cannot do is tell you anything unless you look. That is what the status variables are for.

## The status variables

Two variables (1.17.6) say what each module decided for the request:

| Variable | Values |
| --- | --- |
| `$limit_req_status` | `PASSED`, `DELAYED`, `REJECTED`, `DELAYED_DRY_RUN`, `REJECTED_DRY_RUN` |
| `$limit_conn_status` | `PASSED`, `REJECTED`, `REJECTED_DRY_RUN` |

When a module did nothing for the request, its variable is not found and the access log writes `-`. That happens in three cases: the location has no limit of that kind, every key was empty (the third lesson's exemption), or the request was answered before the preaccess phase, by `return` for example. A request is decided once: an internal redirect, such as an `error_page`, keeps the first answer.

A server with both limits in dry run, and a log format that records both results:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_req_zone  $binary_remote_addr zone=trial:10m rate=6r/m;
limit_conn_zone $binary_remote_addr zone=trialconn:10m;

log_format limits '$remote_addr $status $request_uri req=$limit_req_status conn=$limit_conn_status';

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/limits.log limits;

    location = /version {
        default_type text/plain;
        return 200 "v1\n";
    }

    location / {
        limit_req zone=trial burst=2;
        limit_req_dry_run on;
        limit_conn trialconn 1;
        limit_conn_dry_run on;
        proxy_pass http://127.0.0.1:8081;
    }
}
EOF
```

- **`rate=6r/m`** with **`burst=2`**: one request every ten seconds per client, two more queued. Live, the second request of a quick run would wait ten seconds and the third twenty; the fourth would be refused.
- **`limit_conn trialconn 1`**: one request in progress per client.
- **`limit_req_dry_run on;`** and **`limit_conn_dry_run on;`**: work it all out, change nothing.
- **`log_format limits`**: the client, the status, the URI, then `req=` and `conn=` with each module's result. The labels make the fields easy to read and to match.
- **`access_log /var/log/nginx/limits.log limits;`** in the server: this server's requests go to their own file. The format's name is `limits`; the http block's `main` is untouched.
- **`location = /version`** answers with `return`, so neither limit runs there. It is the wait loop's target.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v1 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/limits.log
127.0.0.1 200 /version req=- conn=-
```

**`req=- conn=-`**: `return` answered in the rewrite phase, before either module ran.

## Ten requests in dry run

Ten quick requests from one address, 127.0.0.2:

```console runnable
$ for i in $(seq 10); do curl -sS -m 10 -o /dev/null -w '%{http_code} ' --interface 127.0.0.2 http://example.test/; done; echo
200 200 200 200 200 200 200 200 200 200

$ grep '^127.0.0.2 ' /var/log/nginx/limits.log | head -n 4
127.0.0.2 200 / req=PASSED conn=PASSED
127.0.0.2 200 / req=DELAYED_DRY_RUN conn=PASSED
127.0.0.2 200 / req=DELAYED_DRY_RUN conn=PASSED
127.0.0.2 200 / req=REJECTED_DRY_RUN conn=PASSED
```
<!-- capture: ten 200s, all at once; the first four log lines PASSED, two DELAYED_DRY_RUN, REJECTED_DRY_RUN -->

Ten 200s with no wait, and the log says what the live limit would have done to each. Counting them is a job for awk:

```console runnable
$ awk '$1 == "127.0.0.2" {n[$4]++} END {for (k in n) print k, n[k]}' /var/log/nginx/limits.log | sort
req=DELAYED_DRY_RUN 2
req=PASSED 1
req=REJECTED_DRY_RUN 7
```

- **`$1 == "127.0.0.2"`**: only this client's lines; awk splits a line on spaces, so `$1` is the address and `$4` the `req=` field.
- **`n[$4]++`**: count each value. **`END {for (k in n) print k, n[k]}`**: print the counts once the file is read, in no fixed order, so **`sort`** puts them in one.
- **1 passed, 2 delayed, 7 refused**: the second lesson's arithmetic, `1 + burst` let through and the rest refused, now seen without refusing anyone.

`limit_conn` saw only one request at a time. Three slow ones at once from 127.0.0.3:

```console runnable
$ (for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface 127.0.0.3 'http://example.test/slow?s=2' & done; wait) | tr '\n' ' '; echo
200 200 200

$ awk '$1 == "127.0.0.3" {n[$5]++} END {for (k in n) print k, n[k]}' /var/log/nginx/limits.log | sort
conn=PASSED 1
conn=REJECTED_DRY_RUN 2
```

All three were served together; live, two would have been refused. A refused request is not counted in the zone, in a dry run as live, so the first stays the only one in progress.

## The dry-run lines

The error log has the lines it would have anyway, with `dry run` in them:

```console runnable
$ grep 'client: 127.0.0.2,' /var/log/nginx/error.log | grep -o '[a-z]* [a-z]*, dry run.*by zone "[a-z]*"' | head -n 4
delaying request, dry run, excess: 0.999, by zone "trial"
delaying request, dry run, excess: 1.998, by zone "trial"
limiting requests, dry run, excess: 2.997 by zone "trial"
limiting requests, dry run, excess: 2.996 by zone "trial"

$ awk '/dry run/ && /client: 127\.0\.0\.[23],/ {n[$3" "$6" "$7]++} END {for (k in n) print k, n[k]}' /var/log/nginx/error.log | sort
[error] limiting connections, 2
[error] limiting requests, 7
[warn] delaying request, 4
```
<!-- capture: the four dry-run lines for 127.0.0.2, excess values close to these; then 2, 7 and 4 by level -->

- **`delaying request, dry run, excess: 0.999, by zone "trial"`**: the line a live delay writes, marked as a dry run. Its level is one below `limit_req_log_level`, so `warn` with the default `error`, as the second lesson showed.
- **`limiting requests, dry run, excess: 2.997 by zone "trial"`**: a refusal that did not happen. Its excess does not grow, because a refused request is not added to the zone.
- **`limiting connections, dry run, by zone "trialconn"`** is the `limit_conn` form.
- **The awk counts** split each line on spaces, so `$3` is the level and `$6 $7` the first two words of the message: four delays for the two clients (two each), seven refusals of requests, two of connections.

The levels are the same as live, so `limit_req_log_level` and `limit_conn_log_level` decide whether a dry run fills the error log too.

## Who would have been refused

On a real site the dry run runs for a day or a week, over real traffic, and the question is who it would have hurt. The `req=` field answers it, per client:

```console runnable
$ awk '$4 == "req=REJECTED_DRY_RUN" {n[$1]++} END {for (k in n) print n[k], k}' /var/log/nginx/limits.log | sort -rn | head
7 127.0.0.2
```

- **`$4 == "req=REJECTED_DRY_RUN"`**: only the would-be refusals. **`n[$1]++`**: counted per address. **`sort -rn | head`**: the worst first.

Read the top of that list. Scrapers and a login form being guessed at are what the limit is for. An office NAT, a monitoring service or a partner's batch job mean the rate or the burst is too small for them, or that they need the third lesson's exemption or a key of their own. Change the limit, keep the dry run, look again; switch it off when the list holds only clients you meant to stop. The same counts with `$request_uri` in place of `$1` show which pages a limit would bite on.

To keep only the interesting lines, a separate log with `if=` ([[logging]]) writes a line only when the condition is neither empty nor `0`:

```nginx
map $limit_req_status $limit_hit {
    ~REJECTED  1;
    ~DELAYED   1;
    default    0;
}

access_log /var/log/nginx/limited.log limits if=$limit_hit;
```

The regular expressions match the live and the dry-run values alike. A second `access_log` in the same context adds a log; it does not replace the first.

NGINX Plus also counts passed, delayed and rejected requests per zone in its API (since 1.17.7). In open source, the counts come from the access log, as here.

## Going live: 429, Retry-After and a body for machines

Three things make a refusal useful to the client that gets it: the status that says what happened (429, from the first lesson), how long to wait, and a body its code can read. RFC 6585 says a 429 "MAY include a Retry-After header indicating how long to wait before making a new request", and [RFC 9110](https://www.rfc-editor.org/rfc/rfc9110#section-10.2.3) defines the header: "how long the user agent ought to wait before making a follow-up request", as an HTTP date or "a number of seconds". A well-behaved client reads it and waits that long instead of retrying at once.

The header belongs on refusals only. `add_header Retry-After 10 always;` on its own would put it on every response, telling healthy clients to back off. The status variable picks the refusals:

```sh runnable
sudo tee /etc/nginx/conf.d/limits.conf > /dev/null <<'EOF'
limit_req_zone  $binary_remote_addr zone=trial:10m rate=6r/m;
limit_conn_zone $binary_remote_addr zone=trialconn:10m;

log_format limits '$remote_addr $status $request_uri req=$limit_req_status conn=$limit_conn_status';

map $limit_req_status $retry_after {
    REJECTED  10;
    default   "";
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/limits.log limits;

    limit_req_status  429;
    limit_conn_status 429;
    error_page 429 @toomany;
    add_header Retry-After $retry_after always;

    location = /version {
        default_type text/plain;
        return 200 "v2\n";
    }

    location / {
        limit_req zone=trial burst=2 nodelay;
        limit_conn trialconn 1;
        proxy_pass http://127.0.0.1:8081;
    }

    location @toomany {
        default_type application/json;
        return 429 '{"error":"too many requests"}\n';
    }
}
EOF
```

- **The dry-run lines are gone**, and **`nodelay`** serves the burst at once, as an API should.
- **`map $limit_req_status $retry_after`**: `10` for a request `limit_req` refused, an empty string for everything else. **`add_header Retry-After $retry_after always;`** then adds the header only when the value is not empty: the headers filter skips an empty value. **`always`** is needed because 429 is not on `add_header`'s list of codes (200, 201, 204, 206, 301, 302, 303, 304, 307 and 308).
- **Why 10**: at six a minute, a client at the top of its burst earns one more request every ten seconds.
- **`error_page 429 @toomany;`**: a refusal is sent to the named location instead of the HTML page. **`location @toomany`** answers 429 with JSON; `default_type` sets its `Content-Type`. It has no limits of its own, and the request keeps its `$limit_req_status`, so the header still sees `REJECTED`.
- **`add_header` and `error_page` in the server**: both are inherited by every location here, `@toomany` included, since none sets its own.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/version 2>/dev/null | grep -qx v2 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' --interface 127.0.0.4 http://example.test/; done; echo
200 200 200 429

$ curl -sS -m 10 -i --interface 127.0.0.4 http://example.test/
HTTP/1.1 429 Too Many Requests
Server: nginx/1.31.8
Date: Mon, 16 Nov 2026 10:00:00 GMT
Content-Type: application/json
Content-Length: 30
Connection: keep-alive
Retry-After: 10

{"error":"too many requests"}

$ curl -sS -m 10 -D - -o /dev/null --interface 127.0.0.5 http://example.test/ | grep -c -i '^retry-after'
0
```
<!-- capture: 200 200 200 429; the JSON 429 with Retry-After: 10 and Content-Length 30; 0 for the passing request -->

- **`200 200 200 429`**: one plus a burst of two at once, then a refusal, now for real.
- **`Content-Type: application/json`**, **`Content-Length: 30`** (29 characters and the new line), **`Retry-After: 10`**: the named location's answer, with the header that only refusals get.
- **`0`**: a passing request from a new address has no `Retry-After`.

The `limit_conn` refusals get the JSON body too but no `Retry-After`: the map reads only `$limit_req_status`, and there is no honest number for "when one of your other downloads finishes". A map on `"$limit_req_status:$limit_conn_status"` can cover both if you have one.

## Counting refusals

Live, the refusal lines go on at the levels you chose, but the access log is the better place to count from: one line per request, the status in a fixed field, and the reason beside it.

```console runnable
$ awk '$2 == 429 {n++} END {print n+0}' /var/log/nginx/limits.log
2

$ awk '$2 == 429 {n[$4" "$5]++} END {for (k in n) print k, n[k]}' /var/log/nginx/limits.log | sort
req=REJECTED conn=- 2
```

- **`n+0`** prints 0, not an empty line, when there are none.
- **`req=REJECTED conn=-`**: both 429s came from `limit_req`, and `limit_conn` never ran for them. In the preaccess phase `limit_req` runs before `limit_conn`, and a refused request goes no further.

A monitoring system does the same sum per minute and alerts when the share of 429s jumps; a log pipeline from [[logging]] can ship the `req=` and `conn=` fields as labels.

```mistakes
- **Switching a new limit on without a dry run.** Run it with `limit_req_dry_run on;` and read who it would refuse first.
- **Forgetting to look.** A dry run with no `$limit_req_status` in a log tells you nothing but the error log's lines.
- **Reading `-` as passed.** `-` means the module did not run: no limit there, an empty key, or an answer from `return`.
- **`add_header Retry-After 60 always;` on its own.** Every response gets it; key it on `$limit_req_status` through a map with an empty default.
- **`add_header` without `always`.** 429 is not in its list of codes, so the header never appears.
- **An `add_header` in the named location.** It replaces every inherited `add_header` there, so the `Retry-After` from the server level is lost.
- **Alerting on the error log's lines.** Their level is a setting and dry runs write them too; count 429s in the access log.
```

## Practice

```quiz
id: dr-what-happens
question: "With `limit_req_dry_run on;`, what happens to a request the limit would refuse?"
options:
  - text: "It is served normally, `$limit_req_status` is `REJECTED_DRY_RUN` and the error log gets a `limiting requests, dry run` line"
    correct: true
  - "It is refused with 429, but the zone is not updated"
  - "It is served, and nothing is logged"
  - "It is delayed instead of refused"
explain: "A dry run works the limit out as usual and logs it, then lets the request through."
```

```quiz
id: dr-dash
question: "The access log shows `req=-` for a request to a location that has `limit_req zone=one;`. Which of these can explain it? Choose all that apply."
options:
  - text: "The location answers with `return`"
    correct: true
  - text: "The zone's key was empty for this client"
    correct: true
  - "The request was refused"
  - "The request was served from the burst"
explain: "`-` means the module did not decide anything: `return` runs before the preaccess phase, and an empty key is not counted. A refusal is `REJECTED`, a burst `PASSED` or `DELAYED`."
```

```quiz
id: dr-tally
question: "`rate=6r/m burst=2` in dry run. One client sends ten requests in a second. What does the log show for `$limit_req_status`?"
options:
  - text: "1 PASSED, 2 DELAYED_DRY_RUN, 7 REJECTED_DRY_RUN"
    correct: true
  - "10 PASSED"
  - "3 PASSED, 7 REJECTED_DRY_RUN"
  - "1 PASSED, 9 REJECTED_DRY_RUN"
explain: "Without `nodelay`, the burst would be queued, so those two are `DELAYED_DRY_RUN`. With `nodelay` they would be `PASSED`."
```

```quiz
id: dr-retry-empty
question: "Why does `add_header Retry-After $retry_after always;` add nothing to a 200, when the map gives `default \"\"`?"
options:
  - text: "nginx does not add a header whose value is empty"
    correct: true
  - "`always` limits it to error responses"
  - "Retry-After is only allowed on 429 and 503"
  - "The map is not evaluated for 200 responses"
explain: "The headers filter skips an empty value, which is what makes a map with an empty default a switch."
```

```quiz
id: dr-always
question: "A config has `add_header Retry-After $retry_after;` (no `always`) and refuses with 429. What do refused clients see?"
options:
  - text: "No Retry-After header: 429 is not in `add_header`'s list of codes"
    correct: true
  - "Retry-After on every refusal"
  - "Retry-After on 503 refusals only"
  - "A configuration error"
explain: "Without `always`, `add_header` works only for 200, 201, 204, 206, 301, 302, 303, 304, 307 and 308."
```

```quiz
id: dr-conn-values
question: "Which value can `$limit_conn_status` never take?"
options:
  - text: "DELAYED"
    correct: true
  - "PASSED"
  - "REJECTED"
  - "REJECTED_DRY_RUN"
explain: "`limit_conn` never delays; it passes or refuses."
```

```task
id: dr-trial-task
title: Try a limit before it bites
goal: |
  The setup wrote `/etc/nginx/conf.d/www.conf`, a server for `www.example.test` serving `/home/learner/lab/task-trial/site`. Add a limit of 1 request a minute per client address to the whole site, in a zone named `www_trial`, but in dry run: every request must still be served. Log this server's requests to `/var/log/nginx/trial.log` with a format whose lines are exactly the client address, the status and the limit_req result, separated by single spaces, for example `192.0.2.7 200 PASSED`. Reload when done.
hints:
  - "`limit_req_zone $binary_remote_addr zone=www_trial:10m rate=1r/m;` at the top of the file, `limit_req zone=www_trial;` and `limit_req_dry_run on;` in the server."
  - "`log_format NAME '$remote_addr $status $limit_req_status';` with a name no other file uses (the lesson's file uses `limits`), and `access_log /var/log/nginx/trial.log NAME;` in the server."
  - "Check with four quick requests and `tail -n 4 /var/log/nginx/trial.log`."
setup: |
  mkdir -p /home/learner/lab/task-trial/site
  printf 'trial home\n' > /home/learner/lab/task-trial/site/index.html
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-trial/site;
  }
  EOF
  sudo nginx -s reload
checks:
  - name: Four quick requests from one client are all served
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $ip http://www.example.test/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x4"
    within: 60
  - name: The log records one PASSED and three REJECTED_DRY_RUN for that client
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3 4; do curl -sS -m 10 -o /dev/null --interface $ip http://www.example.test/ 2>&1; done
      i=0; while [ "$(grep -c "^$ip " /var/log/nginx/trial.log 2>/dev/null)" != 4 ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
      grep "^$ip " /var/log/nginx/trial.log 2>&1 | awk '{print $2, $3}' | sort | uniq -c | awk '{print $2"/"$3"x"$1}' | tr '\n' ' '
    expect: "200/PASSEDx1 200/REJECTED_DRY_RUNx3"
    within: 60
  - name: The error log has the dry-run refusals by zone www_trial
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null --interface $ip http://www.example.test/ 2>&1; done
      grep -c "limiting requests, dry run, excess: [0-9.]* by zone \"www_trial\", client: $ip," /var/log/nginx/error.log
    expect: "2"
  - name: The site still answers
    run: curl -sS -m 10 http://www.example.test/ 2>&1
    expect: "trial home"
solution: |
  sudo tee /etc/nginx/conf.d/www.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=www_trial:10m rate=1r/m;

  log_format trial '$remote_addr $status $limit_req_status';

  server {
      listen 80;
      server_name www.example.test;
      root /home/learner/lab/task-trial/site;
      access_log /var/log/nginx/trial.log trial;

      limit_req zone=www_trial;
      limit_req_dry_run on;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: dr-retry-task
title: Refusals a client can act on
goal: |
  The setup wrote `/etc/nginx/conf.d/api.conf`: `api.example.test` serves `/home/learner/lab/task-retry/site` with a limit of 2 requests a minute per client in the zone `apikeys`, refused with the default 503 page. Change only how refusals look: they must be 429, carry `Retry-After: 30`, and have the body `{"error":"rate limited"}` with `Content-Type: application/json`. Requests that are served must not carry `Retry-After`. Reload when done.
hints:
  - "`limit_req_status 429;` and `error_page 429 @limited;`, with `location @limited { default_type application/json; return 429 '{\"error\":\"rate limited\"}\\n'; }`."
  - "A map from `$limit_req_status` with `REJECTED 30;` and `default \"\";`, and `add_header Retry-After $VAR always;` in the server. Use a variable name that `limits.conf` does not already define."
  - "Do not put an `add_header` inside `location @limited`: it would replace the inherited one there."
setup: |
  mkdir -p /home/learner/lab/task-retry/site
  printf 'api ok\n' > /home/learner/lab/task-retry/site/index.html
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=apikeys:10m rate=2r/m;

  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/task-retry/site;

      location / {
          limit_req zone=apikeys;
      }
  }
  EOF
  sudo nginx -s reload
checks:
  - name: A fresh client gets one 200 and then 429s
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' --interface $ip http://api.example.test/ 2>&1; done | sort | uniq -c | awk '{print $2"x"$1}' | tr '\n' ' '
    expect: "200x1 429x2"
    within: 60
  - name: Retry-After is on the refusal and not on the 200
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      a=$(curl -sS -m 10 -D - -o /dev/null --interface $ip http://api.example.test/ 2>&1 | grep -c -i '^retry-after')
      b=$(curl -sS -m 10 -D - -o /dev/null --interface $ip http://api.example.test/ 2>&1 | grep -i '^retry-after' | tr -d '\r' | tr 'A-Z' 'a-z')
      echo "$a $b"
    expect: "0 retry-after: 30"
  - name: The refusal is JSON
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 10 -o /dev/null --interface $ip http://api.example.test/ 2>&1
      curl -sS -m 10 -w ' %{http_code} %{content_type}' --interface $ip http://api.example.test/ 2>&1 | tr -d '\n'
    match: '\{"error": ?"rate limited"\} 429 application/json(; ?charset=[a-z0-9-]+)?'
  - name: The served page is unchanged
    run: |
      ip=127.$(od -An -N3 -tu1 /dev/urandom | awk '{printf "%d.%d.%d", $1%254+1, $2%254+1, $3%254+1}')
      curl -sS -m 10 --interface $ip http://api.example.test/ 2>&1
    expect: "api ok"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  limit_req_zone $binary_remote_addr zone=apikeys:10m rate=2r/m;

  map $limit_req_status $api_retry_after {
      REJECTED  30;
      default   "";
  }

  server {
      listen 80;
      server_name api.example.test;
      root /home/learner/lab/task-retry/site;

      limit_req_status 429;
      error_page 429 @limited;
      add_header Retry-After $api_retry_after always;

      location / {
          limit_req zone=apikeys;
      }

      location @limited {
          default_type application/json;
          return 429 '{"error":"rate limited"}\n';
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
