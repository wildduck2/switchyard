---
id: proxy-errors
title: "502, 504 and 499, reproduced"
summary: "Most proxy failures are one of a handful of causes, and each leaves its own pair of lines: one in the access log, one in the error log. Make a back end refuse, hang up, send a broken header and answer too slowly, make a client give up, and read each pair. Tell nginx's own 502 from a back end's, find the timeout that fired, and see why a 499 is the client's doing and only shows at info."
minutes: 40
objectives:
  - "Reproduce a refused connection, a back end that closes without answering, an invalid response header, a read timeout and a client abort, and name each from its error log line"
  - "Tell a 502 nginx made from a 502 a back end sent, from the response headers and `$upstream_status`"
  - "Read the timing fields of a 504 and say which timeout fired"
  - "Explain a 499, why the stock error log does not show it, and what can be changed about it"
  - "Walk from a 502 or 504 to its cause with the cause table"
sources:
  - title: "nginx: ngx_http_proxy_module"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html
  - title: "nginx: proxy_read_timeout"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_read_timeout
  - title: "nginx: proxy_ignore_client_abort"
    url: https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_client_abort
  - title: "nginx: ngx_http_upstream_module, embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "nginx: CHANGES (1.21.1, header names with spaces)"
    url: https://nginx.org/en/CHANGES
resources:
  - title: "nginx source: src/http/ngx_http_upstream.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/ngx_http_upstream.c
    kind: reference
    note: "Every upstream error message in this lesson, and the client-abort check that produces 499."
---

## Back ends that misbehave on demand

[[buffering-timeouts-and-errors]] built a table of every 502 and 504 cause. This lesson is the drill: make each common one happen, read its two lines, and fix it. labapp is well behaved, so two broken back ends are played by nginx itself, on ports of their own:

```console runnable
$ nlab backends 1
app1 on http://127.0.0.1:8081
```

```sh runnable
sudo tee /etc/nginx/conf.d/errors.conf > /dev/null <<'EOF'
log_format trouble '$time_iso8601 $pid c=$connection/$connection_requests '
                   '$server_name "$request" $status rt=$request_time '
                   'ua="$upstream_addr" us="$upstream_status" uct="$upstream_connect_time" '
                   'uht="$upstream_header_time" urt="$upstream_response_time"';

# a back end that sends a header name with a space in it
server {
    listen      127.0.0.1:8087;
    add_header  "X Bad"  yes;
    return      200 "ok\n";
}

# a back end that reads the request and hangs up without a word
server {
    listen      127.0.0.1:8088;
    return      444;
}

server {
    listen       80;
    server_name  example.test;
    access_log   /var/log/nginx/errors.access.log  trouble;
    error_log    /var/log/nginx/errors.error.log   info;

    location / {
        proxy_pass  http://127.0.0.1:8081;
    }
    location /early/ {
        proxy_pass  http://127.0.0.1:8088;
    }
    location /invalid/ {
        proxy_pass  http://127.0.0.1:8087;
    }
    location /quick/ {
        proxy_pass          http://127.0.0.1:8081/;
        proxy_read_timeout  2s;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://example.test/ 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://example.test/ | tr -d '\r' | grep -E '^(HTTP|X-App)'
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
HTTP/1.1 200 OK
X-App: app1
```

- **`add_header "X Bad" yes;`** adds a response header whose name holds a space. nginx does not check the name it is given, so this server sends a header no HTTP parser should accept.
- **`return 444;`** is nginx's code for "close the connection without sending anything" ([[rewrites-and-redirects]]).
- **The example.test server** logs in the `trouble` format of this module's first lesson, and at `info`, so client-side events show.
- **`/quick/`** has a two-second read timeout and strips its prefix, so `/quick/slow?s=4` asks app1 for a four-second answer.

The command after the reload polls until the new configuration answers. Each case below sends one request, then reads the last line of each log.

## Refused: a 502 in a millisecond

Stop app1, and ask for a page:

```console runnable
$ nlab kill app1; curl -sS -m 10 -o /dev/null -w '%{http_code} total=%{time_total}\n' http://example.test/; tail -n 1 /var/log/nginx/errors.access.log; tail -n 1 /var/log/nginx/errors.error.log
app1 stopped
502 total=0.001388
2026-11-17T10:20:00+00:00 1402 c=6/1 example.test "GET / HTTP/1.1" 502 rt=0.000 ua="127.0.0.1:8081" us="502" uct="-" uht="-" urt="0.000"
2026/11/17 10:20:00 [error] 1402#1402: *6 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8081/", host: "example.test"
```
<!-- capture: 502 at once; uct "-"; the connect() failed (111) line. On some kernels the error reads "connect() to 127.0.0.1:8081 failed (111: ...)" -->

- **`111: Connection refused`**: the kernel answered the connection attempt with a reset, because no program listens on 8081. It comes back at once, so the whole request takes about a millisecond.
- **`while connecting to upstream`**: the step.
- **`uct="-"`**: no connection was made. **`us="502"`** is the status nginx recorded for the attempt, not one the back end sent.

The cause is always on the address in `upstream:`: the back end is not running, crashed, listens on another port or another address (a back end bound to `127.0.0.1` refuses connections to the machine's other addresses), or the configuration names the wrong port. Look at the address with `ss -Hltn` (the system tools lesson), and at the back end's own logs. Bring it back:

```console runnable
$ nlab revive app1; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/
app1 on http://127.0.0.1:8081
200
```

## Hung up: upstream prematurely closed connection

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/early/; tail -n 1 /var/log/nginx/errors.access.log; tail -n 1 /var/log/nginx/errors.error.log
502
2026-11-17T10:20:10+00:00 1402 c=9/1 example.test "GET /early/ HTTP/1.1" 502 rt=0.001 ua="127.0.0.1:8088" us="502" uct="0.000" uht="-" urt="0.001"
2026/11/17 10:20:10 [error] 1402#1402: *9 upstream prematurely closed connection while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /early/ HTTP/1.1", upstream: "http://127.0.0.1:8088/early/", host: "example.test"
```
<!-- capture: 502; uct a number and uht "-"; the prematurely closed line -->

- **`uct="0.000"`**: this time the connection was made and the request sent.
- **`uht="-"`** and **`while reading response header from upstream`**: the back end closed the connection before the end of its response header.

In real systems this is a back end that crashed or was killed mid-request (a worker that ran out of memory, a restart during a deploy), or one that closes idle connections sooner than nginx expects. The cause is in the back end's logs, at the time in the line. A variant of the same message ends `while reading upstream`: the header arrived, and the body was cut short. The client then got a status line already, often a 200, with a truncated body, and only the error log knows.

## A broken response: upstream sent invalid header

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://example.test/invalid/; tail -n 1 /var/log/nginx/errors.error.log
502
2026/11/17 10:20:20 [error] 1402#1402: *11 upstream sent invalid header: "X\x20..." while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /invalid/ HTTP/1.1", upstream: "http://127.0.0.1:8087/invalid/", host: "example.test"
```
<!-- capture: 502 and the invalid header line, quoting the name up to the space -->

nginx quotes the header up to the byte it refused, then the byte in hexadecimal, **`\x20`**, a space. Since 1.21.1, "nginx always returns an error if spaces or control characters are used in a header name" ([CHANGES](https://nginx.org/en/CHANGES)). The entry is written about requests, but the proxy module reads a back end's header with the same parser, so a back end gets the same verdict. To see what the back end really sends, skip nginx and ask it directly. `nc` shows the bytes as they are, where a client might tidy them:

```console runnable
$ printf 'GET / HTTP/1.0\r\nHost: probe\r\n\r\n' | nc -q 1 -w 5 127.0.0.1 8087 | tr -d '\r'
HTTP/1.1 200 OK
Server: nginx/1.31.8
Date: Tue, 17 Nov 2026 10:20:21 GMT
Content-Type: application/octet-stream
Content-Length: 3
Connection: close
X Bad: yes

ok
```
<!-- capture: the raw response with the "X Bad: yes" line -->

- **`printf '...\r\n...'`** writes a minimal HTTP/1.0 request, lines ended by CR LF, and an empty line.
- **`nc -q 1 -w 5`**: send it, wait one second after the input ends and five at most, print what comes back.

The same check, a request straight to the back end, settles many proxy arguments: if the back end's own answer is broken, nginx is right to refuse it. Two related messages: `upstream sent too big header while reading response header from upstream` means the header is valid but larger than `proxy_buffer_size`; `upstream sent no valid HTTP/1.0 header` means what came back was not HTTP at all, such as a TLS server spoken to in plain text, or HTTP sent to a FastCGI port.

## Too slow: 504

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} total=%{time_total}\n' 'http://example.test/quick/slow?s=4'; tail -n 1 /var/log/nginx/errors.access.log; tail -n 1 /var/log/nginx/errors.error.log
504 total=2.004211
2026-11-17T10:20:32+00:00 1402 c=13/1 example.test "GET /quick/slow?s=4 HTTP/1.1" 504 rt=2.002 ua="127.0.0.1:8081" us="504" uct="0.000" uht="-" urt="2.002"
2026/11/17 10:20:32 [error] 1402#1402: *13 upstream timed out (110: Connection timed out) while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /quick/slow?s=4 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=4", host: "example.test"
```
<!-- capture: 504 after about 2 s; rt and urt about 2.0; uht "-"; the timed out line -->

- **`total=2.004211`** and **`rt=2.002`**: the request ended after two seconds, the `proxy_read_timeout` of this location, not after the four the back end needed.
- **`uct="0.000"`, `uht="-"`**: connected, request sent, no header in time.
- **`(110: Connection timed out)`** is the text of `ETIMEDOUT`, which nginx attaches to every timeout it decides on; no packet said so. **`while reading response header from upstream`**: the timer that fired was `proxy_read_timeout`.

The step names the timeout. `while connecting to upstream` is `proxy_connect_timeout`, usually a firewall that drops packets instead of refusing; `while sending request to upstream` is `proxy_send_timeout`, a back end that stopped reading a large body; `while reading response header` or `while reading upstream` is `proxy_read_timeout`. All three are times **between two operations**, not limits on the whole request: a back end that sends one byte every 50 seconds never trips a 60-second `proxy_read_timeout` ([[buffering-timeouts-and-errors]]).

A 504 has two fixes, and the timing decides which: if the back end is slow on purpose (a report, an export), raise the timeout for that one location; if it is slow because something is wrong, a longer timeout only makes clients wait longer for the same failure.

## The client gives up: 499

Now the client is the impatient one: curl waits one second for a page that takes three.

```console runnable
$ curl -sS -m 1 -o /dev/null 'http://example.test/slow?s=3'; i=0; until tail -n 1 /var/log/nginx/errors.access.log | grep -q '"GET /slow?s=3 ' || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 1 /var/log/nginx/errors.access.log; tail -n 1 /var/log/nginx/errors.error.log; grep -c 'slow?s=3' /var/log/nginx/error.log
curl: (28) Operation timed out after 1002 milliseconds with 0 bytes received
2026-11-17T10:20:40+00:00 1402 c=15/1 example.test "GET /slow?s=3 HTTP/1.1" 499 rt=1.002 ua="127.0.0.1:8081" us="-" uct="0.000" uht="-" urt="1.002"
2026/11/17 10:20:40 [info] 1402#1402: *15 epoll_wait() reported that client prematurely closed connection, so upstream connection is closed too while reading response header from upstream, client: 127.0.0.1, server: example.test, request: "GET /slow?s=3 HTTP/1.1", upstream: "http://127.0.0.1:8081/slow?s=3", host: "example.test"
0
```
<!-- capture: curl's (28) message; the 499 line with rt about 1.0 and us "-"; the info line's wording; 0 in the main error log -->

- **`curl: (28) Operation timed out`**: curl's `-m 1` fired, and curl closed its connection.
- **`499`**: nginx's own code for "the client closed the connection before the response". It is only ever logged: there is nobody left to send it to.
- **`rt=1.002`**: the client's patience, not the back end's speed.
- **`us="-"`**: the back end never answered; nginx closed the connection to it too, so app1's work was thrown away.
- **`[info] ... epoll_wait() reported that client prematurely closed connection, so upstream connection is closed too`**: Linux told nginx, through `epoll`, that the client hung up, while nginx was still waiting for the back end's header.
- **`0`** in the main error log: the stock `notice` level hides it. A site at the stock level sees 499s in its access log and nothing in its error log.

A 499 is the client's decision, so the question is why it gave up:

- **A client timeout shorter than the page**: a mobile app's 10-second limit, a load balancer's idle timeout, a health check's 2 seconds. The fix is on whichever side is wrong: a faster back end, a longer client timeout, or a `proxy_read_timeout` shorter than the client's, so that nginx answers a clear 504 before the client hangs up.
- **People leaving**: a closed tab, a click on another link. Some 499s are normal on any site; a jump in them is a sign that a page became slow.
- **Work that must finish anyway**: [`proxy_ignore_client_abort on;`](https://nginx.org/en/docs/http/ngx_http_proxy_module.html#proxy_ignore_client_abort) keeps the connection to the back end when the client leaves, for requests whose effect matters more than their answer, such as a payment callback. Off by default.

## A 502 the back end sent

Not every 502 in the access log is nginx's. A back end can answer 502 itself, and nginx passes it on:

```console runnable
$ curl -sS -m 10 -D - -o /dev/null http://example.test/status/502 | tr -d '\r' | grep -E '^(HTTP|X-App)'; tail -n 1 /var/log/nginx/errors.access.log; tail -n 1 /var/log/nginx/errors.error.log | grep -c 'status/502'
HTTP/1.1 502 Bad Gateway
X-App: app1
2026-11-17T10:20:50+00:00 1402 c=17/1 example.test "GET /status/502 HTTP/1.1" 502 rt=0.002 ua="127.0.0.1:8081" us="502" uct="0.000" uht="0.002" urt="0.002"
0
```
<!-- capture: the 502 with X-App app1; uht a number; no error log line -->

Three signs say the back end made this one: the response carries **`X-App`**, the access log has a header time, **`uht="0.002"`**, and the error log has **no line** for it, because nothing went wrong in nginx. A back end that is itself a proxy (an application server behind a framework's own gateway) sends 502s and 504s of its own, and nginx's error log will never explain them. Always check `uht` first: `-` means nginx decided, a number means the back end did.

## The cause table

The error log message, the step and the access log fields together name the cause. The common ones, all reproduced in this lesson or in [[buffering-timeouts-and-errors]]:

| Status | Error log message | Timing fields | Cause | Look at |
| --- | --- | --- | --- | --- |
| 502 | `connect() failed (111: Connection refused) while connecting to upstream` | `uct="-"`, `rt` near 0 | nothing listens at that address | the back end process, the port in the configuration |
| 502 | `connect() to unix:... failed (2: No such file or directory)` or `(13: Permission denied)` | `uct="-"` | the socket file is missing, or the workers' user cannot use it | the back end, the socket's mode |
| 502 | `upstream prematurely closed connection while reading response header from upstream` | `uct` set, `uht="-"` | the back end closed before answering | the back end's logs: crash, kill, restart |
| 502 | `upstream sent invalid header` | `uct` set, `uht="-"` | a broken response header | the back end, asked directly |
| 502 | `upstream sent too big header` | `uct` set, `uht="-"` | a valid header larger than `proxy_buffer_size` | `proxy_buffer_size` |
| 502 | `no live upstreams while connecting to upstream` | `ua` is the group's name | every server of an `upstream {}` group is marked failed | the first failure before it; [[health-failover-and-affinity]] |
| 502 | `no resolver defined to resolve` | `ua="-"` | `proxy_pass` with a variable and no `resolver` | the `resolver` directive; this module's last lesson |
| 502 | none | `uht` set, `X-App` present | the back end answered 502 | the back end |
| 504 | `upstream timed out (110: ...) while connecting to upstream` | `uct="-"`, `rt` = `proxy_connect_timeout` | packets dropped on the way | a firewall, a wrong address |
| 504 | `upstream timed out (110: ...) while reading response header from upstream` | `uht="-"`, `rt` = `proxy_read_timeout` | the back end did not answer in time | the back end; the timeout for that location |
| 499 | `[info] ... client prematurely closed connection` | `us="-"`, `rt` = the client's timeout | the client gave up first | the client's timeout against the page's speed |

```mistakes
- **Raising every timeout to fix a 504.** It turns a fast failure into a slow one when the back end is broken; raise it only for a location that is slow by design.
- **Blaming nginx for a back end's 502.** `X-App`, `uht` and an empty error log say the back end sent it.
- **Looking for 499s in the main error log.** They are `info`, below the stock `notice`; the access log has them.
- **Reading `110: Connection timed out` as a network fault.** nginx attaches it to every timeout it decides on; the step says which timer fired.
- **Trusting what a client shows of a broken response.** Ask the back end directly with `curl` or `nc`, without nginx in the way.
```

## Practice

```quiz
id: pe-who-sent
question: "The access log shows `502 ... ua=\"127.0.0.1:8081\" us=\"502\" uct=\"0.000\" uht=\"0.004\"`, and the error log has no line for the request. Who decided on the 502?"
options:
  - text: "The back end: it answered with a header, and nginx passed its status on"
    correct: true
  - text: "nginx, because the connection was refused"
    why: "A refusal has `uct=\"-\"` and an error log line."
  - text: "nginx, because the back end timed out"
    why: "A timeout gives 504 and `uht=\"-\"`."
  - text: "The client"
explain: "A header time and no error line mean the back end sent the 502."
```

```quiz
id: pe-504-step
question: "A 504 has `upstream timed out (110: Connection timed out) while connecting to upstream` and `rt=60.001`. Which directive's timer fired, and what is a likely cause?"
options:
  - text: "`proxy_connect_timeout`; packets to the back end are dropped, for example by a firewall"
    correct: true
  - text: "`proxy_read_timeout`; the back end is slow"
    why: "That timer fires `while reading response header from upstream`."
  - text: "`proxy_send_timeout`; the request body is large"
    why: "That one fires `while sending request to upstream`."
  - text: "`keepalive_timeout`; the client was idle"
explain: "The step after `while` names the timer. A refusal would be instant; only dropped packets make a connect wait."
```

```quiz
id: pe-499
question: "Why does a site at the stock configuration show 499s in its access log and nothing about them in its error log?"
options:
  - text: "The client-abort message is written at `info`, and the stock `error_log` level is `notice`"
    correct: true
  - text: "499s are not errors, so nginx never logs them"
    why: "It logs them at `info`."
  - text: "The access log and the error log are written by different processes"
  - text: "The client closed the connection before nginx could write the line"
explain: "Raise one server's `error_log` to `info` to see them."
```

```quiz
id: pe-premature
question: "`upstream prematurely closed connection while reading upstream` (not `response header`). What did the client get?"
options:
  - text: "Very likely a status line already, such as a 200, followed by a body cut short"
    correct: true
  - text: "A 502 page"
    why: "That is the `while reading response header` case: the header never came."
  - text: "A 504 page"
  - text: "Nothing at all"
explain: "Once the header is sent to the client, nginx can no longer change the status; it closes the connection, and only the error log records why."
```

```quiz
id: pe-x20
question: "nginx logs `upstream sent invalid header: \"X\\x20...\"`. What is the fastest way to confirm what the back end sends?"
options:
  - text: "Ask the back end directly, with `curl -i` or `nc`, without nginx in between"
    correct: true
  - text: "Turn on `ignore_invalid_headers off;`"
    why: "That directive is about client request headers."
  - text: "Raise `proxy_buffer_size`"
    why: "That is for headers that are too big, not invalid."
  - text: "Restart nginx"
explain: "`\\x20` is a space in a header name, which nginx always refuses since 1.21.1."
```

```task
id: pe-slow-report
title: Let the report finish, and log who gives up
goal: |
  The setup writes `/etc/nginx/conf.d/report.conf`: `example.test` proxies `/report/` to app1 with a two-second `proxy_read_timeout`. The report, `http://example.test/report/slow?s=3`, takes three seconds and gets a 504.

  Make two changes, and reload:

  - The report answers 200: raise that location's `proxy_read_timeout` to 10 seconds.
  - Clients that give up are logged: give the server its own error log, `/var/log/nginx/report.error.log`, at a level that records a client closing the connection.

  The check sends a request with a one-second client timeout, and expects a 499 in the access log and one line about it in `report.error.log`.
setup: |
  nlab backends 1 >/dev/null
  sudo tee /etc/nginx/conf.d/report.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  example.test;

      location /report/ {
          proxy_pass          http://127.0.0.1:8081/;
          proxy_read_timeout  2s;
      }
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
  sudo rm -f /var/log/nginx/report.error.log
  i=0; until curl -s -m 5 -o /dev/null -w '%{http_code}' http://example.test/report/ | grep -qx 200 || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
hints:
  - "Reproduce first: `curl -sS -m 10 -o /dev/null -w '%{http_code} %{time_total}\\n' 'http://example.test/report/slow?s=3'`."
  - "`proxy_read_timeout 10s;` in the location; `error_log /var/log/nginx/report.error.log info;` in the server."
  - "Test it like the check: `curl -sS -m 1 'http://example.test/report/slow?s=3'`, then read the last lines of both logs."
checks:
  - name: The report answers 200
    run: curl -sS -m 10 -o /dev/null -w '%{http_code}\n' 'http://example.test/report/slow?s=3' 2>&1
    expect: "200"
    within: 30
  - name: A client that gives up is a 499 in the access log and a line in report.error.log
    run: |
      c=$$
      curl -sS -m 1 -o /dev/null "http://example.test/report/slow?s=3&chk=$c" 2>/dev/null
      i=0; until grep -q "chk=$c " /var/log/nginx/access.log || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
      a=$(grep "chk=$c " /var/log/nginx/access.log | tail -n 1 | awk '{print $9}')
      e=$(grep -c "client prematurely closed connection.*chk=$c " /var/log/nginx/report.error.log 2>/dev/null)
      echo "access log: ${a:-none} error log: ${e:-0}"
    expect: "access log: 499 error log: 1"
solution: |
  sudo sed -i 's/proxy_read_timeout  2s;/proxy_read_timeout  10s;/' /etc/nginx/conf.d/report.conf
  sudo sed -i 's|^    server_name  example.test;|&\n    error_log    /var/log/nginx/report.error.log  info;|' /etc/nginx/conf.d/report.conf
  sudo nginx -t && sudo nginx -s reload
```
