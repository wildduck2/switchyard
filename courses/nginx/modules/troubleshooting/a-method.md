---
id: a-method
title: "A method for any failure"
summary: "Most nginx problems are found the same way, in the same order: make the failure happen on demand with curl, read its access log line, read the error log at a level that shows the cause, read the configuration nginx actually loaded, and only then look at the system. Build a diagnostic log format from the timing and upstream variables, take a broken site through all five steps, and meet the trap of reading the files on disk instead of the configuration that runs."
minutes: 40
objectives:
  - "Reproduce a failure with `curl -v`, `-D -` and `-w`, and say what curl's verbose lines prove about name resolution, the connection and who answered"
  - "Log one diagnostic line per request with `$status`, `$request_time`, `$upstream_addr`, `$upstream_status`, `$upstream_connect_time`, `$upstream_header_time` and `$upstream_response_time`, and read each field"
  - "Find the error log a server really writes to, and say why the stock `notice` level hides some causes"
  - "Find the file and line of any directive with `nginx -T`, and tell the files on disk from the configuration that runs"
  - "Take a failure through the five steps and say which question each step answers"
sources:
  - title: "nginx: ngx_http_upstream_module, embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables
  - title: "nginx: ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
  - title: "nginx: error_log"
    url: https://nginx.org/en/docs/ngx_core_module.html#error_log
  - title: "nginx: Command-line parameters"
    url: https://nginx.org/en/docs/switches.html
  - title: "curl: the man page (-v, -D, -w)"
    url: https://curl.se/docs/manpage.html
---

## Five steps

A failure report says what a user saw: "the cart is broken", "uploads fail", "it is slow". nginx has the answer in four places, and the order you read them in matters, because each step narrows what the next one has to explain.

| Step | Tool | The question it answers |
| --- | --- | --- |
| 1. Reproduce | `curl -v` | Does it fail every time, for which URL, name and method? Did the client reach nginx, and who answered? |
| 2. The access log line | a diagnostic `log_format` | Which status, which server, which back end, how long each part took |
| 3. The error log | `error_log` at the right level | Why: the cause, in nginx's words, and the step it happened in |
| 4. The configuration loaded | `nginx -T` | Which directive, in which file and line, made it so, and whether that is what runs |
| 5. The system | `ss`, `/proc`, `strace`, the journal | Ports, processes, permissions and limits outside nginx |

Most problems end at step 3 or 4. Step 5 is for the ones nginx cannot see: a port another program holds, a file the worker's user cannot read, a limit set by whoever started it. This lesson takes one broken site through all five; the rest of the module goes deeper into each.

## A site that fails

Two back ends, app1 and app2:

```console runnable
$ nlab backends 2
app1..app2 on http://127.0.0.1:8081-8082
```

Someone else's site for `shop.example.test`, with the cart in a snippet of its own. Write it, and then read it as if you had not:

```sh runnable
sudo mkdir -p /etc/nginx/snippets
sudo tee /etc/nginx/snippets/cart.conf > /dev/null <<'EOF'
location /cart/ {
    proxy_pass http://127.0.0.1:8083;
}
EOF
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
log_format trouble '$time_iso8601 $pid c=$connection/$connection_requests '
                   '$server_name "$request" $status rt=$request_time '
                   'ua="$upstream_addr" us="$upstream_status" uct="$upstream_connect_time" '
                   'uht="$upstream_header_time" urt="$upstream_response_time"';

server {
    listen       80;
    server_name  shop.example.test;
    access_log   /var/log/nginx/shop.access.log  trouble;
    error_log    /var/log/nginx/shop.error.log   info;

    location / {
        proxy_pass http://127.0.0.1:8081;
    }
    include /etc/nginx/snippets/cart.conf;
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

The format, `trouble`, is the one this module uses. A `log_format` at the top of a `conf.d` file is at `http` level, because `nginx.conf` includes those files inside `http`. Its fields, from the [log module](https://nginx.org/en/docs/http/ngx_http_log_module.html) and the [upstream variables](https://nginx.org/en/docs/http/ngx_http_upstream_module.html#variables):

- **`$time_iso8601`**: the local time in ISO 8601, to the second.
- **`$pid`**: the worker that served the request. When many unrelated requests are slow at the same moment and all name one PID, that worker was blocked, and the problem is in the worker, not in the requests ([[performance-tuning]]).
- **`c=$connection/$connection_requests`**: the connection's serial number, the same one the error log prints as `*N`, and how many requests this connection has carried so far, 1 for the first.
- **`$server_name`**: the `server_name` of the server that took the request. When a request lands in the wrong server, this says so.
- **`"$request"`**, **`$status`**: the request line, and the status sent to the client.
- **`rt=$request_time`**: seconds, to the millisecond, from the first byte read from the client to the log write.
- **`ua=$upstream_addr`**: the address of every back end tried, `-` when none was.
- **`us=$upstream_status`**: the status each back end gave, or the one nginx recorded for it.
- **`uct`**, **`uht`**, **`urt`**: the time to connect to the back end, to receive its whole response header, and to receive its whole response, all counted from the start of the attempt; `-` when that point was never reached.

The upstream values are quoted because they can be lists, one value per attempt, separated by commas and colons. [[observability]] taught these clocks; here they are a diagnosis.

## Step 1: reproduce

The report says the cart fails. Make it fail on demand, with every detail curl has:

```console runnable
$ i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/ 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -v -o /dev/null http://shop.example.test/cart/
* Host shop.example.test:80 was resolved.
* IPv6: (none)
* IPv4: 127.0.0.1
*   Trying 127.0.0.1:80...
* Connected to shop.example.test (127.0.0.1) port 80
* using HTTP/1.x
> GET /cart/ HTTP/1.1
> Host: shop.example.test
> User-Agent: curl/8.18.0
> Accept: */*
>
* Request completely sent off
< HTTP/1.1 502 Bad Gateway
< Server: nginx/1.31.8
< Date: Tue, 17 Nov 2026 10:00:01 GMT
< Content-Type: text/html
< Content-Length: 157
< Connection: keep-alive
<
{ [157 bytes data]
* Connection #0 to host shop.example.test left intact
```
<!-- capture: curl's verbose wording (it changes between curl versions); the 502 with Content-Length 157 and no X-App header -->

The loop first waits until the site answers at all, as after every reload. Then `-v` prints three kinds of lines to standard error, and `-o /dev/null` throws the body away:

- **`*` lines** are curl's own steps. **`Host shop.example.test:80 was resolved`** and **`IPv4: 127.0.0.1`**: the name resolved, through the system resolver and `/etc/hosts`. **`Trying`** and **`Connected to ... port 80`**: a TCP connection to nginx was made. So DNS and the network up to nginx are fine, and the client is talking to the machine you think.
- **`>` lines** are the request as sent: the method and path, and the `Host` header nginx will use to choose a server.
- **`<` lines** are the response header. **`502 Bad Gateway`**: nginx could not get a usable answer from a back end. There is **no `X-App` header**, which every labapp response carries, so no back end answered; the 157-byte body is nginx's own error page. `Server: nginx/1.31.8` proves less than it seems: by default nginx replaces a back end's `Server` header with its own.
- **`{ [157 bytes data]`** is the body, sent to `-o`. **`left intact`**: the connection stayed open for another request.

Three more curl options do most of the reproducing in this module:

```console runnable
$ curl -sS -m 10 -o /dev/null -w '%{http_code} connect=%{time_connect} ttfb=%{time_starttransfer} total=%{time_total}\n' http://shop.example.test/cart/; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' -H 'Host: shop.example.test' http://127.0.0.1/cart/; curl -sS -m 10 -D - -o /dev/null http://shop.example.test/ | tr -d '\r' | grep -E '^(HTTP|X-App)'
502 connect=0.000183 ttfb=0.001207 total=0.001241
502
HTTP/1.1 200 OK
X-App: app1
```
<!-- capture: the 502 is near-instant; the 200 from app1 with X-App -->

- **`-w '...'`** prints variables after the transfer: **`%{http_code}`**, the status; **`%{time_connect}`**, seconds until the TCP connection to nginx was made; **`%{time_starttransfer}`**, until the first byte of the response; **`%{time_total}`**, until the end. A 502 in about a millisecond is a refusal; a 502 or 504 after many seconds is a timeout. That one number already splits the causes in two.
- **`-H 'Host: shop.example.test'`** with an address in the URL sends the request to that address with that name: the way to test one server on one machine without DNS, and to find out whether DNS was the problem. `--resolve shop.example.test:80:127.0.0.1` does the same and keeps the URL as the user typed it.
- **`-D -`** writes the response header to standard output; `tr -d '\r'` drops the carriage returns so `grep` matches line ends. The site's `/` works and comes from app1: the failure is the cart alone.

The report is now a fact: `GET /cart/` on `shop.example.test` fails every time, at once, with nginx's own 502.

## Step 2: the access log line

```console runnable
$ tail -n 2 /var/log/nginx/shop.access.log
2026-11-17T10:00:02+00:00 1202 c=9/1 shop.example.test "GET /cart/ HTTP/1.1" 502 rt=0.000 ua="127.0.0.1:8083" us="502" uct="-" uht="-" urt="0.000"
2026-11-17T10:00:02+00:00 1202 c=11/1 shop.example.test "GET / HTTP/1.1" 200 rt=0.003 ua="127.0.0.1:8081" us="200" uct="0.000" uht="0.003" urt="0.003"
```
<!-- capture: the 502 line with ua 127.0.0.1:8083, uct "-" and uht "-"; the 200 line from 8081 (PIDs, connection numbers and times vary) -->

The 502 line, field by field:

- **`shop.example.test`**: the right server took it.
- **`ua="127.0.0.1:8083"`**: nginx did try a back end, at port **8083**. app1 and app2 are on 8081 and 8082.
- **`us="502"`**: nginx recorded a 502 for that attempt; no status came from the back end.
- **`uct="-"`**: the connection was never made, so the attempt failed at the connect step.
- **`rt=0.000`**: all of it in under a millisecond.

The 200 line shows what success looks like: a connect time, a header time, a response time, and the back end's own status. Two steps in, the question has changed from "why is the cart broken" to "why does nginx send the cart to port 8083".

## Step 3: the error log, at a level that shows the cause

The stock configuration logs at `notice`, to `/var/log/nginx/error.log`. Look there first, and the cart is not in it:

```console runnable
$ grep -c 'GET /cart/' /var/log/nginx/error.log; grep 'GET /cart/' /var/log/nginx/shop.error.log | tail -n 1
0
2026/11/17 10:00:02 [error] 1202#1202: *9 connect() failed (111: Connection refused) while connecting to upstream, client: 127.0.0.1, server: shop.example.test, request: "GET /cart/ HTTP/1.1", upstream: "http://127.0.0.1:8083/cart/", host: "shop.example.test"
```
<!-- capture: 0 in the main error log; the connect() failed (111) line in shop.error.log -->

The server has an `error_log` of its own, and an `error_log` at a level replaces the one it inherits: this server's messages go to `shop.error.log` only ([[logging]]). When the main log has nothing for a request the access log shows failing, the first suspect is a lower-level `error_log`, and step 4 finds it.

The line says what the access log could not: **`connect() failed (111: Connection refused)`**, the kernel's answer to a connection to a port where nothing listens; **`while connecting to upstream`**, the step; **`upstream: "http://127.0.0.1:8083/cart/"`**, the full address and URI nginx used. The same connection number, `*9`, is in the access log as `c=9`. [[buffering-timeouts-and-errors]] reads every cause of a 502 and 504 this way.

This server logs at **`info`**, one level below the stock `notice`, and that matters for a different kind of failure:

```console runnable
$ grep '\[info\]' /var/log/nginx/shop.error.log | tail -n 1
2026/11/17 10:00:02 [info] 1202#1202: *11 client 127.0.0.1 closed keepalive connection
```
<!-- capture: an info line about a client closing its connection -->

`info` is where nginx writes what **clients** did: closed a connection, gave up waiting (the 499 of this module's third lesson), sent a request nginx could not parse (400), took too long to send it (408). Those are normal on a busy site, which is why the stock level hides them. When the failure is "some users get errors" and the main log is silent, raise the level for the one server, as this one does, rather than for the whole machine. The next lesson lists which message comes at which level.

## Step 4: the configuration nginx loaded

The site is spread over two files. `nginx -T` tests the configuration and then prints every file it read, in the order it read them, each after a `# configuration file PATH:` line. [[the-configuration-language]] built an `awk` line on it that prints the file and line of any directive:

```console runnable
$ sudo nginx -qT | awk '/^# configuration file /{f=$4; sub(/:$/, "", f); n=0; next} {n++} /^[[:space:]]*(proxy_pass|error_log|access_log)[[:space:]]/{print f ":" n ":" $0}'
/etc/nginx/nginx.conf:5:error_log  /var/log/nginx/error.log notice;
/etc/nginx/nginx.conf:22:    access_log  /var/log/nginx/access.log  main;
/etc/nginx/conf.d/shop.conf:9:    access_log   /var/log/nginx/shop.access.log  trouble;
/etc/nginx/conf.d/shop.conf:10:    error_log    /var/log/nginx/shop.error.log   info;
/etc/nginx/conf.d/shop.conf:13:        proxy_pass http://127.0.0.1:8081;
/etc/nginx/snippets/cart.conf:2:    proxy_pass http://127.0.0.1:8083;
```
<!-- capture: the six lines and their line numbers in the stock nginx.conf -->

- **`-q`** keeps the test's two messages off the output; **`-T`** dumps the files. Only when the test passes: a configuration that fails `-t` dumps nothing.
- **`f=$4`**: on each header line, the path, its colon stripped; **`n`** counts the lines after it, so `n` is the line number in that file.
- The pattern matches the three directive names at the start of a line, after spaces. A commented line starts with `#` and does not match.

`/etc/nginx/snippets/cart.conf`, line 2, sends the cart to 8083: a typo for 8082, app2's port. Two things made it hard to see. The snippet is not in `conf.d`, so reading `shop.conf` alone would not show the port; and `grep -r 8083 /etc/nginx` would also find files nothing includes, a backup or an old copy, which `nginx -T` never prints. `nginx -T` is the configuration as nginx reads it: only the files that are included, in order.

## The files on disk are not the running configuration

`nginx -T` reads the files **now**. The workers run the configuration of the last **successful** reload. Fix the snippet and do not reload yet:

```console runnable
$ sudo sed -i 's/8083/8082/' /etc/nginx/snippets/cart.conf; sudo nginx -qT | grep -c 8083; curl -sS -m 10 -o /dev/null -w '%{http_code}\n' http://shop.example.test/cart/; grep -E 'reconfiguring|start worker processes' /var/log/nginx/error.log | tail -n 1; ls -l --time-style=+%T /etc/nginx/snippets/cart.conf
0
502
2026/11/17 10:00:00 [notice] 1200#1200: start worker processes
-rw-r--r-- 1 root root 58 10:01:15 /etc/nginx/snippets/cart.conf
```
<!-- capture: no 8083 in nginx -T, still 502; the last start worker processes line is older than the file -->

`nginx -T` no longer shows 8083, and the cart still fails, because nothing told the master to read the files again. The error log dates the last reload: the master writes `reconfiguring` and `start worker processes` at `notice` each time. A file newer than that line (**`ls -l --time-style=+%T`** prints the time of the last change) is not running yet.

The same gap opens when a reload **fails**. `sudo nginx -s reload` checks that the files parse before it sends the signal, and refuses to send it when they do not. But some errors are found only by the master, after the signal. The common one is a `listen` port another program holds, which even `nginx -t` passes. The master then writes `[emerg]` lines to the main error log and goes on with the old configuration, while `nginx -s reload` has already returned success. This module's system tools lesson produces one. The habit that catches both cases: after every reload, read the end of the main error log, and poll for the behaviour you expect.

## Step 5: the system

The configuration said 8083; was anything ever there? `ss` lists the listening TCP sockets:

```console runnable
$ ss -Hltn '( sport = :8081 or sport = :8082 or sport = :8083 )'
LISTEN 0      5          127.0.0.1:8081      0.0.0.0:*
LISTEN 0      5          127.0.0.1:8082      0.0.0.0:*
```
<!-- capture: 8081 and 8082 listening, nothing on 8083; the backlog column depends on labapp -->

- **`-l`** listening sockets, **`-t`** TCP, **`-n`** numbers instead of service names, **`-H`** no header line.
- **`'( sport = :8081 or ... )'`**: a filter on the source port, the socket's own.
- The columns: the state, the accept queue's current length and its maximum, the local address and port, and the peer, `*` for a listener.

Nothing listens on 8083, which the error's `111: Connection refused` already said. Here step 5 only confirms; in the system tools lesson it is the step that finds the cause.

## The fix, and the proof

The file is fixed; reload, poll for the new behaviour, and read the line that proves it:

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 10 -o /dev/null -w '%{http_code}' http://shop.example.test/cart/ 2>/dev/null | grep -qx 200 || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -D - -o /dev/null http://shop.example.test/cart/ | tr -d '\r' | grep -E '^(HTTP|X-App)'; tail -n 1 /var/log/nginx/shop.access.log; grep -E 'reconfiguring|\[emerg\]' /var/log/nginx/error.log | tail -n 2
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
HTTP/1.1 200 OK
X-App: app2
2026-11-17T10:01:30+00:00 1305 c=14/1 shop.example.test "GET /cart/ HTTP/1.1" 200 rt=0.002 ua="127.0.0.1:8082" us="200" uct="0.000" uht="0.002" urt="0.002"
2026/11/17 10:01:29 [notice] 1200#1200: signal 1 (SIGHUP) received from 1304, reconfiguring
2026/11/17 10:01:29 [notice] 1200#1200: reconfiguring
```
<!-- capture: 200 from app2, the access line with ua 8082; the reload's two reconfiguring lines and no [emerg] after them -->

The loop polls because a reload returns at once and the new workers take over a moment later. `X-App: app2` and `ua="127.0.0.1:8082"` say the right back end answered. The last two lines matching `reconfiguring` or `[emerg]` are the reload's own, with no `[emerg]` after them: the master accepted the new configuration. A fix is proven by the same evidence that showed the failure.

## Reading the timings

Step 2 decided this case alone. The same fields sort most failures before the error log is opened:

| The access log line shows | It means | Look next at |
| --- | --- | --- |
| `ua="-"` | nginx answered without a back end: `return`, a file, an `error_page`, a cache hit | the location that matched, `$server_name` |
| 502, `uct="-"`, `rt` near 0 | refused: nothing listens there | the address in `ua`, the back end's process |
| 504, `uht="-"`, `rt` equal to a timeout | the back end did not answer in time | `proxy_read_timeout`, the back end |
| 499, `uht="-"` | the client gave up before the back end answered | the client's timeout against the back end's speed |
| `uct` large | the connection itself was slow | the back end's accept queue, the network |
| `uht` large, `urt` close to it | the back end thought for a long time | the application |
| `uht` small, `urt` large | a stream or a large body | usually nothing; it is the content |
| `rt` much larger than `urt` | the client was slow to send or to receive | the client's network; buffering |
| two values in `ua` | a retry: the first attempt failed | the error log line of the first |

```mistakes
- **Starting with the configuration.** Reading files first means guessing which part matters; the access and error logs say which request and which step.
- **Reproducing without `-v` or `-D -`.** A status alone does not say whether nginx or a back end answered; `X-App`, the body and the timing do.
- **Reading only `/var/log/nginx/error.log`.** A server or location with its own `error_log` writes elsewhere; `nginx -T` finds every `error_log` line.
- **Grepping `/etc/nginx` instead of `nginx -T`.** `grep -r` also finds files nothing includes.
- **Trusting `nginx -T` as the running configuration.** It is the files now; a change not reloaded, or a reload the master refused, is not running.
- **Declaring a fix without the proof.** Poll after the reload, and read the access log line that shows the right back end and status.
```

## Practice

```quiz
id: am-curl-v
question: "`curl -v` prints `Connected to shop.example.test (127.0.0.1) port 80`, then `< HTTP/1.1 502 Bad Gateway`, with no `X-App` header and a 157-byte body. What does that rule out?"
options:
  - text: "A DNS or network problem between the client and nginx: the request reached nginx, and nginx answered with its own error page"
    correct: true
  - text: "Nothing: the 502 may come from the back end"
    why: "Every labapp answer carries `X-App`, and the body is nginx's page; a back end's 502 would show both."
  - text: "A problem with the back end"
    why: "A 502 from nginx is exactly a problem reaching or reading the back end."
  - text: "A problem in the configuration"
explain: "The `*` lines show resolution and the connection; the `<` lines show who wrote the response."
```

```quiz
id: am-ua-dash
question: "An access log line in the `trouble` format reads `404 rt=0.000 ua=\"-\" us=\"-\"`. What does it say?"
options:
  - text: "nginx answered by itself, from a file, a `return` or an error page, without contacting a back end"
    correct: true
  - text: "The back end answered 404"
    why: "Then `ua` would hold its address and `us` its 404."
  - text: "The back end refused the connection"
    why: "A refusal still fills `ua` with the address tried, and gives 502."
  - text: "The request was retried"
explain: "`$upstream_addr` is `-` when no back end was tried at all."
```

```quiz
id: am-main-log
question: "The access log shows a 502 for `/cart/`, and `/var/log/nginx/error.log` has no line for it. What is the most likely reason?"
options:
  - text: "The server or location has an `error_log` of its own, which replaces the inherited one; `nginx -T` finds it"
    correct: true
  - text: "A 502 is never logged"
    why: "Every 502 nginx makes itself has an `error` line."
  - text: "The main log is at `notice`, which hides `error` lines"
    why: "`notice` is below `error`, so it shows them."
  - text: "The back end logged it instead"
explain: "An `error_log` at a lower level sends that level's messages to its own file only."
```

```quiz
id: am-disk
question: "`nginx -T` shows `proxy_pass http://127.0.0.1:8082;`, but the access log's `ua` still says 8083. Which two explanations fit?"
options:
  - text: "The file was changed after the last reload"
    correct: true
  - text: "The last reload failed in the master, which kept the old configuration"
    correct: true
  - text: "`nginx -T` shows defaults, not the files"
    why: "It prints the files as they are on disk now."
  - text: "The access log is buffered and shows old requests"
explain: "`nginx -T` reads the disk; the workers run the last configuration the master accepted. The error log dates the last reload and shows any `[emerg]` from a refused one."
```

```quiz
id: am-timings
question: "A request logs `200 rt=12.480 urt=0.150`. Where did the time go?"
options:
  - text: "To the client: the back end was done after 0.15 s, and nginx spent the rest sending to a slow client or reading a slow upload"
    correct: true
  - text: "To the back end"
    why: "`urt` is when nginx had the back end's whole response."
  - text: "To a retry"
    why: "A retry shows two values in `ua`."
  - text: "To DNS"
explain: "`$request_time` covers the client's side too; the upstream times cover only the back end."
```

```task
id: am-find-the-culprit
title: Find the line, fix the site
goal: |
  The setup writes a site for `shop.example.test` in `/etc/nginx/conf.d/shop.conf` whose `/orders/` path fails. Orders are served by app2, on `127.0.0.1:8082`. Find the directive that breaks it and write its file and line, as `PATH:LINE` (for example `/etc/nginx/nginx.conf:5`), to `/home/learner/lab/culprit.txt`. Then fix it, so `http://shop.example.test/orders/` is answered by app2.
setup: |
  nlab backends 2 >/dev/null
  sudo mkdir -p /etc/nginx/snippets
  sudo tee /etc/nginx/snippets/orders.conf > /dev/null <<'EOF'
  # the orders service
  location /orders/ {
      proxy_set_header Host $host;
      proxy_pass http://127.0.0.1:8084;
  }
  EOF
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  shop.example.test;
      error_log    /var/log/nginx/shop.error.log  info;

      location / {
          proxy_pass http://127.0.0.1:8081;
      }
      include /etc/nginx/snippets/orders.conf;
  }
  EOF
  rm -f /home/learner/lab/culprit.txt
  sudo nginx -t -q && sudo nginx -s reload
  i=0; until curl -s -m 2 -o /dev/null -w '%{http_code}' http://shop.example.test/orders/ | grep -qx 502 || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
hints:
  - "Reproduce with `curl -sS -m 10 -v -o /dev/null http://shop.example.test/orders/`, then read `/var/log/nginx/shop.error.log`: its `upstream:` field names the address nginx tried."
  - "`sudo nginx -qT | awk '/^# configuration file /{f=$4; sub(/:$/, \"\", f); n=0; next} {n++} /8084/{print f \":\" n}'` prints the file and line."
  - "Change the port in that file, then `sudo nginx -t && sudo nginx -s reload`."
checks:
  - name: culprit.txt names the file and line
    run: cat /home/learner/lab/culprit.txt 2>&1
    expect: /etc/nginx/snippets/orders.conf:4
  - name: /orders/ is answered by app2
    run: curl -sS -m 5 -D - -o /dev/null http://shop.example.test/orders/ 2>&1 | tr -d '\r' | grep -i '^x-app:' || echo "no X-App header"
    expect: "X-App: app2"
    within: 15
  - name: The running configuration no longer names 8084
    run: sudo nginx -qT 2>&1 | grep -c 8084
    expect: "0"
solution: |
  sudo nginx -qT | awk '/^# configuration file /{f=$4; sub(/:$/, "", f); n=0; next} {n++} /8084/{print f ":" n}' > ~/lab/culprit.txt
  cat ~/lab/culprit.txt
  sudo sed -i 's/8084/8082/' /etc/nginx/snippets/orders.conf
  sudo nginx -t && sudo nginx -s reload
```
