---
id: retries-and-their-limits
title: "Retries and what counts as a failure"
summary: "proxy_next_upstream decides two things at once: when a request is passed to the next server, and which of those cases count against max_fails. Retry on a status code, limit retries by number with proxy_next_upstream_tries and by time with proxy_next_upstream_timeout, see a POST kept from a second server once it was sent unless non_idempotent allows it, and watch one slow request take every server out of rotation, then stop it with a group of its own."
minutes: 40
objectives:
  - "Read the syntax and default of `proxy_next_upstream`, and say what each of its conditions means"
  - "State which cases count as failures for `max_fails`: always `error`, `timeout` and `invalid_header`; `http_500`, `502`, `503`, `504` and `429` only when listed; `http_403` and `404` never"
  - "Limit retries with `proxy_next_upstream_tries` and `proxy_next_upstream_timeout`, and say when each is checked"
  - "Explain why POST, LOCK and PATCH are not retried once sent, what `non_idempotent` changes, and why a request cannot be retried once the client got part of the answer"
  - "See one slow request take every server out of rotation, and stop it with a group of its own for slow URLs"
sources:
  - title: "nginx: proxy_next_upstream"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream
  - title: "nginx: proxy_next_upstream_tries"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_tries
  - title: "nginx: proxy_next_upstream_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_timeout
  - title: "nginx: proxy_read_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_read_timeout
  - title: "nginx: max_fails, and what counts as an unsuccessful attempt"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#max_fails
  - title: "nginx: CHANGES (1.9.13, non-idempotent requests; 1.11.13, http_429)"
    url: https://nginx.org/en/CHANGES
  - title: "RFC 7231, section 4.2.2: idempotent methods"
    url: https://datatracker.ietf.org/doc/html/rfc7231#section-4.2.2
  - title: "nginx source: ngx_http_upstream.c, where the next server is chosen"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
---

## One directive, two jobs

The last lesson's stopped server cost the client nothing: nginx passed the request to the next server. That is [`proxy_next_upstream`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream) at its default:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_next_upstream error \| timeout \| denied \| invalid_header \| http_500 \| http_502 \| http_503 \| http_504 \| http_403 \| http_404 \| http_429 \| non_idempotent \| off ...;` | `proxy_next_upstream error timeout;` | `http`, `server`, `location` |

It "Specifies in which cases a request should be passed to the next server":

- **`error`**: "an error occurred while establishing a connection with the server, passing a request to it, or reading the response header". A refused or reset connection.
- **`timeout`**: "a timeout has occurred while establishing a connection with the server, passing a request to it, or reading the response header": `proxy_connect_timeout`, `proxy_send_timeout` or `proxy_read_timeout`, each 60 seconds by default ([[buffering-timeouts-and-errors]]).
- **`invalid_header`**: "a server returned an empty or invalid response".
- **`http_500`, `http_502`, `http_503`, `http_504`, `http_403`, `http_404`**: the server answered with that status. **`http_429`** (1.11.13) too.
- **`non_idempotent`**: allows retrying POST, LOCK and PATCH, below.
- **`off`**: "disables passing a request to the next server."
- **`denied`** (1.29.3) is for NGINX Plus's `proxy_allow_upstream` ([[reverse-proxy-basics]]): "This parameter is available as part of our commercial subscription."

Its second job is in the same entry: "The directive also defines what is considered an unsuccessful attempt of communication with a server", the failures [`max_fails`](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#max_fails) counts:

| Case | Retried on the next server | Counts against `max_fails` |
| --- | --- | --- |
| `error`, `timeout`, `invalid_header` (and `denied`) | only if listed | **always**, "even if they are not specified in the directive" |
| `http_500`, `http_502`, `http_503`, `http_504`, `http_429` | only if listed | only if listed |
| `http_403`, `http_404` | only if listed | **never** |

So `proxy_next_upstream off` stops retries but not the counting: a server that times out is still marked failed. A 404 can be retried, for files spread over servers where the next one may have it, without ever marking the server that did not. And one rule limits all of them: "passing a request to the next server is only possible if nothing has been sent to a client yet. That is, if an error or timeout occurs in the middle of the transferring of a response, fixing this is impossible."

The FastCGI, uwsgi, SCGI, memcached, gRPC and tunnel modules have the same directive under their own prefix, such as `fastcgi_next_upstream`, `grpc_next_upstream` and `tunnel_next_upstream`, with the same three companions ([[fastcgi-uwsgi-and-scgi]], [[grpc-and-http2-backends]], [[websockets-and-streaming]]); the stream module's `proxy_next_upstream` is `on` or `off` ([[stream-tcp-and-udp]]).

## Retrying on a status

Two groups for this lesson. **`app`** has `max_fails=0` on each server, which turns the counting off, so the first sections see retries alone. **`counted`** is the same three servers with the defaults, for the last section. The log shows the method, the URI, every server tried, each status, and each try's time:

```console runnable
$ nlab backends 3
app1..app3 on http://127.0.0.1:8081-8083
```

```sh runnable
sudo tee /etc/nginx/conf.d/app.conf > /dev/null <<'EOF'
log_format tries '$status $request_method $request_uri $upstream_addr $upstream_status $upstream_response_time';

# retries only: max_fails=0 turns failure accounting off
upstream app {
    zone app 64k;
    server 127.0.0.1:8081 max_fails=0;
    server 127.0.0.1:8082 max_fails=0;
    server 127.0.0.1:8083 max_fails=0;
}

# the defaults: max_fails=1 fail_timeout=10s
upstream counted {
    zone counted 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
    server 127.0.0.1:8083;
}

server {
    listen 80;
    server_name example.test;
    access_log /var/log/nginx/tries.log tries;

    location / {
        proxy_pass http://app;
    }
    location /status/ {
        proxy_next_upstream error timeout http_502 http_503;
        proxy_pass http://app;
    }
    location /slow {
        proxy_read_timeout 1s;
        proxy_pass http://app;
    }
    location /two/ {
        proxy_read_timeout 1s;
        proxy_next_upstream_tries 2;
        proxy_pass http://app/;
    }
    location /budget/ {
        proxy_read_timeout 1s;
        proxy_next_upstream_timeout 1500ms;
        proxy_pass http://app/;
    }
    location /anyway/ {
        proxy_read_timeout 1s;
        proxy_next_upstream error timeout non_idempotent;
        proxy_pass http://app/;
    }
}

server {
    listen 80;
    server_name www.example.test;
    access_log /var/log/nginx/tries.log tries;

    location / {
        proxy_pass http://counted;
    }
    location /slow {
        proxy_read_timeout 1s;
        proxy_pass http://counted;
    }
    location /health {
        proxy_next_upstream error timeout http_503;
        proxy_pass http://counted;
    }
}
EOF
```

- **`$request_uri`** is the URI the client sent, query included, so `/two/slow?s=3` shows as it was asked even though app receives `/slow?s=3`: `proxy_pass http://app/;` replaces the location's prefix with `/` ([[reverse-proxy-basics]]).
- **`$upstream_response_time`** "keeps time spent on receiving the response from the upstream server; the time is kept in seconds with millisecond resolution", one value per try, separated like the addresses.
- **`proxy_read_timeout 1s`** gives up on a server that has not started answering within a second. labapp's `/slow?s=3` waits three.
- `#` starts a comment to the end of the line.

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until curl -sS -m 10 http://example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for s in 502 500; do curl -sS -m 10 -o /dev/null -w "%{http_code}\n" "http://example.test/status/$s"; done; tail -n 2 /var/log/nginx/tries.log
502
500
502 GET /status/502 127.0.0.1:8082, 127.0.0.1:8083, 127.0.0.1:8081 502, 502, 502 0.001, 0.001, 0.001
500 GET /status/500 127.0.0.1:8082 500 0.001
```
<!-- capture: 502 tried on all three, 500 on one; the order of the servers varies -->

labapp's `/status/N` answers status N, on every app. **`/status/502`** is in the list, so nginx tried each server in turn; when none was left, the client got the last server's own answer, 502 and its body. **`/status/500`** is not in the list: the first server's 500 went to the client.

## Limiting retries: tries and timeout

A timeout is retried by default, and a retry waits for its own timeout. Three servers and a one-second read timeout make a slow request cost three seconds before the client hears anything:

| Syntax | Default | Context |
| --- | --- | --- |
| `proxy_next_upstream_tries number;` | `proxy_next_upstream_tries 0;` | `http`, `server`, `location` |
| `proxy_next_upstream_timeout time;` | `proxy_next_upstream_timeout 0;` | `http`, `server`, `location` |

Both appeared in 1.7.5. [`proxy_next_upstream_tries`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_tries) "Limits the number of possible tries for passing a request to the next server"; the number counts the first try, so `2` means one retry and `1` means none. [`proxy_next_upstream_timeout`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_next_upstream_timeout) "Limits the time during which a request can be passed to the next server." For both, "The 0 value turns off this limitation": by default a request may try every server in the group, backups included.

```console runnable
$ for p in /slow /two/slow /budget/slow; do curl -sS -m 10 -o /dev/null -w "$p %{http_code} %{time_total}s\n" "http://example.test$p?s=3"; done; tail -n 3 /var/log/nginx/tries.log
/slow 504 3.006s
/two/slow 504 2.004s
/budget/slow 504 2.005s
504 GET /slow?s=3 127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083 504, 504, 504 1.001, 1.002, 1.001
504 GET /two/slow?s=3 127.0.0.1:8081, 127.0.0.1:8082 504, 504 1.001, 1.001
504 GET /budget/slow?s=3 127.0.0.1:8083, 127.0.0.1:8081 504, 504 1.002, 1.001
```
<!-- capture: three tries in about 3 s, two in about 2 s, two in about 2 s; 504 each time; the servers' order varies -->

- **`%{time_total}`** is how long curl waited for the whole answer.
- **`/slow`**: each try timed out after a second (`1.001`), was recorded as `504`, and was retried. After the third, the client got **504 Gateway Time-out**, which nginx sends when a back end did not answer in time.
- **`/two/slow`**: two tries, two seconds.
- **`/budget/slow`**: `1500ms` is checked only when a try fails. After the first, one second had passed, under the budget, so nginx retried; after the second, two seconds, over it, so it stopped. The budget limits when retries may start, not how long the last one runs: the total can be the budget plus one more read timeout.

labapp went on sleeping its three seconds for each of those tries after nginx gave up. A retry does not stop the work the first server is doing; for an expensive request, every retry is the same work again.

## POST is not sent twice

Some requests change something every time they arrive. [RFC 7231](https://datatracker.ietf.org/doc/html/rfc7231#section-4.2.2) calls a method **idempotent** when sending it twice has the same effect as once: GET, HEAD, PUT, DELETE, OPTIONS and TRACE are; POST and PATCH are not. A POST that timed out may have been carried out: the order placed, the card charged. Sending it to a second server could do it twice. So since 1.9.13, `non_idempotent` says, "normally, requests with a non-idempotent method (`POST`, `LOCK`, `PATCH`) are not passed to the next server if a request has been sent to an upstream server; enabling this option explicitly allows retrying such requests":

```console runnable
$ for p in /slow /anyway/slow; do curl -sS -m 10 -o /dev/null -w "POST $p %{http_code} %{time_total}s\n" -X POST -d 'order=1' "http://example.test$p?s=3"; done; tail -n 2 /var/log/nginx/tries.log
POST /slow 504 1.004s
POST /anyway/slow 504 3.006s
504 POST /slow?s=3 127.0.0.1:8082 504 1.001
504 POST /anyway/slow?s=3 127.0.0.1:8083, 127.0.0.1:8081, 127.0.0.1:8082 504, 504, 504 1.001, 1.001, 1.002
```
<!-- capture: the POST to /slow tried once, the one to /anyway/slow three times -->

- **`-X POST -d 'order=1'`** sends a POST with a seven-byte form body.
- **`/slow`**: `timeout` is in the default list, but the POST had been sent when it timed out, so nginx gave the client the 504 after one try.
- **`/anyway/`** lists `non_idempotent`: the same POST reached all three servers. Three orders.

The rule is about requests **sent**. A POST whose connection could not even be made reached nobody, and is retried like anything else:

```console runnable
$ nlab kill app2; for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' -X POST -d 'order=1' http://example.test/upload; done; echo; tail -n 3 /var/log/nginx/tries.log; nlab revive app2
app2 stopped
200 200 200
200 POST /upload 127.0.0.1:8083 200 0.001
200 POST /upload 127.0.0.1:8081 200 0.001
200 POST /upload 127.0.0.1:8082, 127.0.0.1:8083 502, 200 0.000, 0.001
app2 on http://127.0.0.1:8082
```
<!-- capture: three 200s, the try at 8082 recorded 502 and passed on; the order varies -->

labapp's `POST /upload` reads the body and answers `{"bytes": 7}`. The refused connection to app2 sent nothing, so the POST went to the next server. `max_fails=0` kept app2 in rotation, so every request whose turn was app2's paid for the refused connection.

Use `non_idempotent` only where a repeated request is harmless: the application takes an idempotency key and ignores a duplicate, or the POST is really a query. Two more rules from the source stop a retry: a request whose body nginx was streaming to the server without buffering it (`proxy_request_buffering off`, [[buffering-timeouts-and-errors]]) is not retried once sent, because the body is gone; and an answer already partly sent to the client cannot be taken back.

## When a timeout empties the pool

Now the `counted` group, `www.example.test`, with the default `max_fails=1` and `fail_timeout=10s`. One slow request, then three ordinary ones:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} %{time_total}s\n' 'http://www.example.test/slow?s=3'; for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://www.example.test/; done; echo; tail -n 4 /var/log/nginx/tries.log
504 3.006s
502 502 502
504 GET /slow?s=3 127.0.0.1:8081, 127.0.0.1:8082, 127.0.0.1:8083 504, 504, 504 1.001, 1.001, 1.002
502 GET / counted 502 0.000
502 GET / counted 502 0.000
502 GET / counted 502 0.000
```
<!-- capture: one 504 after three tries, then 502 from "counted" for requests that need no slow server; the order varies -->

```console runnable
$ grep -E 'timed out|disabled|no live' /var/log/nginx/error.log | tail -n 9 | sed 's/, client.*//' | cut -d' ' -f3,6-
[warn] upstream server temporarily disabled while reading response header from upstream
[error] upstream timed out (110: Connection timed out) while reading response header from upstream
[warn] upstream server temporarily disabled while reading response header from upstream
[error] upstream timed out (110: Connection timed out) while reading response header from upstream
[warn] upstream server temporarily disabled while reading response header from upstream
[error] upstream timed out (110: Connection timed out) while reading response header from upstream
[error] no live upstreams while connecting to upstream
[error] no live upstreams while connecting to upstream
[error] no live upstreams while connecting to upstream
```
<!-- capture: three disabled and timed out pairs (the order within a pair may be the other way round), then three no live upstreams -->

`sed 's/, client.*//'` cuts each line at its context, and `cut -d' ' -f3,6-` keeps the level and the message. Each try of the slow request timed out, each timeout counted as a failure, whether listed or not, and each server was taken out for ten seconds. Then `/`, which every server could have answered at once, got **502 from nobody** until the marks ran out. One slow URL, a report or an export, can take a site down this way, again every time somebody asks for it.

The fixes, from least to most change:

- **A read timeout that fits the URL**: if `/slow` is meant to take three seconds, give its location `proxy_read_timeout 10s;`.
- **No retries for it**: `proxy_next_upstream off;` or `proxy_next_upstream_tries 1;` in its location. It then takes out one server per slow request, not three, but still takes one out.
- **A group of its own**: the failure state belongs to the group, not to the server's address, so the same three servers in a second `upstream` block with `max_fails=0` are never taken out by the slow URL, and the main group keeps its passive checks. The task below does this.
- **More tolerance**: `max_fails=3` needs three failures within `fail_timeout` before a server goes.

The state belongs to the group, and the group is shared by every location that uses it. A status that counts as a failure in one location takes the server out for all of them. Make app3 sick and ask for `/health` through `www.example.test`, where `http_503` is listed:

```console runnable
$ sudo nginx -s reload; nlab sick app3; i=0; until curl -sS -m 10 http://www.example.test/ 2>/dev/null | grep -q '"app"' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for i in 1 2 3; do curl -sS -m 10 -o /dev/null -w '%{http_code} ' http://www.example.test/health; done; echo; for i in 1 2 3 4 5 6; do curl -sS -m 10 http://www.example.test/ | jq -r .app; done | paste -sd ' ' -; grep 'GET /health' /var/log/nginx/tries.log | tail -n 3
app3: /health answers 503
200 200 200
app1 app2 app1 app2 app1 app2
200 GET /health 127.0.0.1:8082 200 0.001
200 GET /health 127.0.0.1:8083, 127.0.0.1:8081 503, 200 0.001, 0.001
200 GET /health 127.0.0.1:8082 200 0.001
```
<!-- capture: the reload clears the marks; one /health request tries 8083 first and is passed on; then / skips app3 -->

The reload cleared the marks the slow request left. app3's 503 for `/health` was retried on app1 and counted, and for the next ten seconds `/` left app3 out, although app3 answers `/` perfectly well. Listing a status in `proxy_next_upstream` turns it into a health signal for the whole group. That is one way to get a crude health check from traffic: if clients, or a monitor through nginx, ask an endpoint that fails when the server is sick, the server comes out. It is a side effect of traffic, though, not a check: no request to `/health`, no signal.

```console runnable
$ nlab well app3; sudo rm /etc/nginx/conf.d/app.conf; sudo nginx -s reload
app3: /health answers 200
```

## Retries multiply

A retry is more load on servers that may be failing because of load. Every proxy layer that retries multiplies the others: an nginx that tries three servers in front of an application whose client library tries three times sends nine requests for one click, all to a system that is already slow. That is a **retry storm**. Some rules of thumb:

- Retry connection errors, which cost almost nothing and reached nobody; be careful with timeouts, which already cost the server the work.
- Bound every retry, in tries and in time, and keep timeouts short for URLs that should be fast.
- Retry in one layer only, usually the one nearest the client.
- Never retry what is not idempotent unless the application makes a repeat safe.

```mistakes
- **Thinking `proxy_next_upstream off` stops servers being marked failed.** Errors and timeouts always count.
- **Listing `http_500` everywhere.** A bug that answers 500 on one URL then takes every server out of the group.
- **Expecting `http_404` to take a server out.** It can be retried, but 403 and 404 never count as failures.
- **A long `proxy_read_timeout` and unlimited retries.** One slow request costs the timeout times the number of servers.
- **Adding `non_idempotent` to fix 504s on POST.** It may place the order three times.
- **Expecting `proxy_next_upstream_timeout` to cap the total time.** It is checked when a try fails; the last try can run a full read timeout past it.
```

## Practice

```quiz
id: rt-default
question: "With no `proxy_next_upstream` in the configuration, which of these send a GET to the next server? Choose all that apply."
options:
  - text: "The connection is refused"
    correct: true
  - text: "The server does not answer within proxy_read_timeout"
    correct: true
  - "The server answers 502"
  - "The server answers 404"
explain: "The default is `error timeout`. Status codes are retried only when listed."
```

```quiz
id: rt-counts
question: "`proxy_next_upstream off;` is set and a server times out. Does it count against max_fails?"
options:
  - text: "Yes: error, timeout and invalid_header always count, even when not listed"
    correct: true
  - "No: off turns the counting off too"
  - "Only if http_504 is listed"
  - "Only for POST requests"
explain: "Turning retries off is not turning passive checks off; max_fails=0 does that."
```

```quiz
id: rt-404
question: "`proxy_next_upstream error timeout http_404;` and a server answers 404. Which is true?"
options:
  - "The request goes to the next server and the first is marked failed"
  - text: "The request goes to the next server, and the first is not marked failed"
    correct: true
  - "The client gets the 404 at once"
  - "The server is marked down"
explain: "http_403 and http_404 are never considered unsuccessful attempts."
```

```quiz
id: rt-tries
question: "What does `proxy_next_upstream_tries 1;` do?"
options:
  - "One retry after the first try"
  - text: "No retries: the first try is the only one"
    correct: true
  - "Unlimited tries"
  - "One retry per server"
explain: "The number counts every try, the first included; 0 means no limit."
```

```quiz
id: rt-budget
question: "`proxy_read_timeout 1s; proxy_next_upstream_timeout 1500ms;` and every server is slow. About how long until the client gets its 504?"
options:
  - "1.5 seconds"
  - text: "About 2 seconds: the budget is checked when a try fails, and a second try had started"
    correct: true
  - "1 second"
  - "3 seconds with three servers"
explain: "After one second, under the budget: retry. After two, over it: stop."
```

```quiz
id: rt-post
question: "A POST to a location with the default `proxy_next_upstream` times out after it was sent. What happens?"
options:
  - "It is sent to the next server"
  - text: "The client gets 504; non-idempotent requests are not passed on once sent"
    correct: true
  - "nginx waits for the first server"
  - "It is retried on the same server"
explain: "Since 1.9.13. `non_idempotent` allows the retry; a POST whose connection failed is retried anyway."
```

```quiz
id: rt-group
question: "A location for slow reports uses the same group as the rest of the site, and its timeouts keep taking servers out. Which change keeps the site's passive checks and stops the reports from taking servers out?"
options:
  - "`max_fails=0` on the group's servers"
  - "`proxy_next_upstream off` in the reports location"
  - text: "A second upstream block with the same servers and `max_fails=0`, used only by the reports location"
    correct: true
  - "A longer `fail_timeout`"
explain: "Failure state belongs to the group. off still counts timeouts, and max_fails=0 on the main group turns its checks off."
```

```task
id: rt-slow
title: Keep the slow URL from emptying the pool
goal: |
  `app1`, `app2` and `app3` run on 127.0.0.1:8081 to 8083, and the setup wrote `/etc/nginx/conf.d/api.conf`: `api.example.test` proxies `/` and `/slow` to the group `api`, `/slow` with `proxy_read_timeout 1s`. labapp's `/slow?s=2` takes two seconds, so each request to it times out on all three servers, takes them all out of rotation, and `/` then answers 502.

  Change it so that:

  - `/slow` keeps its one-second timeout and tries one server only;
  - no number of `/slow` timeouts stops `/` from answering, or stops `/slow` from reaching a server;
  - the `api` group stays as it is, with its passive checks.

  Reload.
setup: |
  nlab backends 3 > /dev/null
  nlab well app1 > /dev/null; nlab well app2 > /dev/null; nlab well app3 > /dev/null
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      zone api 64k;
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
      location /slow {
          proxy_read_timeout 1s;
          proxy_pass http://api;
      }
  }
  EOF
  sudo nginx -s reload
hints:
  - "Failure state belongs to the group: a second `upstream` block, say `api_slow`, with the same three servers, is counted on its own."
  - "`max_fails=0` on its servers keeps its timeouts from taking them out."
  - "`proxy_next_upstream off;` (or `proxy_next_upstream_tries 1;`) in `/slow`."
checks:
  - name: api.example.test answers
    run: curl -sS -m 10 http://api.example.test/ 2>&1 | jq -r .app 2>&1
    match: 'app[123]'
    within: 30
  - name: one request to /slow reaches one server
    run: |
      c() { for p in 8081 8082 8083; do curl -sS -m 5 http://127.0.0.1:$p/count | jq .count; done | awk '{ s += $1 } END { print s }'; }
      b=$(c); code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' 'http://api.example.test/slow?s=2'); a=$(c)
      echo "$code, $((a - b)) server(s) reached"
    expect: "504, 1 server(s) reached"
  - name: after three more /slow timeouts, / still answers 200
    run: |
      for i in 1 2 3; do curl -sS -m 10 -o /dev/null 'http://api.example.test/slow?s=2' 2>/dev/null; done
      for i in 1 2 3 4 5 6; do curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://api.example.test/ 2>&1; done | sort | uniq -c | awk '{ print $2 ": " $1 }'
    expect: "200: 6"
  - name: and /slow still reaches a server
    run: |
      c() { for p in 8081 8082 8083; do curl -sS -m 5 http://127.0.0.1:$p/count | jq .count; done | awk '{ s += $1 } END { print s }'; }
      b=$(c); curl -sS -m 10 -o /dev/null 'http://api.example.test/slow?s=2' 2>/dev/null; a=$(c)
      echo "$((a - b)) server(s) reached"
    expect: "1 server(s) reached"
  - name: the api group does not turn failure accounting off
    run: |
      sudo nginx -T 2>/dev/null | awk '/upstream api[[:space:]]*[{]/,/[}]/' | grep -c 'max_fails=0'
    expect: "0"
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  upstream api {
      zone api 64k;
      server 127.0.0.1:8081;
      server 127.0.0.1:8082;
      server 127.0.0.1:8083;
  }

  upstream api_slow {
      zone api_slow 64k;
      server 127.0.0.1:8081 max_fails=0;
      server 127.0.0.1:8082 max_fails=0;
      server 127.0.0.1:8083 max_fails=0;
  }

  server {
      listen 80;
      server_name api.example.test;

      location / {
          proxy_pass http://api;
      }
      location /slow {
          proxy_read_timeout 1s;
          proxy_next_upstream off;
          proxy_pass http://api_slow;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
