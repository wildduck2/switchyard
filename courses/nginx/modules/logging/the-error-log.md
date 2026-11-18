---
id: the-error-log
title: "The error log"
summary: "Everything nginx has to say that is not a line per request goes to the error log: start-up, signals, workers, and whatever went wrong while handling a request. Read a line field by field, choose among the eight levels and know what nginx writes at each, give a server or a location its own error log or several, find the access log line of an error by its connection number, avoid the file that error_log off creates, silence missing files with log_not_found, and see what NGINX Plus's JSON error log and error_log_tag add."
minutes: 35
objectives:
  - "Read an error log line: time, level, process and thread, connection number, message and context"
  - "Read the syntax, default and contexts of `error_log`, and its destinations: a file, `stderr`, `syslog:` and `memory:`"
  - "Name the eight levels in order, what each one holds, and what a level lets through"
  - "Give a server or location its own error log, or several at different levels, and say which log a message goes to"
  - "Match an error line to its access log line with `*N` and `$connection`"
  - "Explain why `error_log off` makes a file called off, and silence missing files with `log_not_found`"
  - "Say what NGINX Plus's `error_log ... json` and `error_log_tag` (1.29.8) do, and how to get close with open-source nginx"
sources:
  - title: "nginx: error_log"
    url: https://nginx.org/en/docs/ngx_core_module.html#error_log
  - title: "nginx: log_not_found"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#log_not_found
  - title: "nginx: error_log_tag (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#error_log_tag
  - title: "nginx: $connection"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#var_connection
  - title: "nginx source: src/core/ngx_log.c"
    url: https://github.com/nginx/nginx/blob/master/src/core/ngx_log.c
  - title: "nginx CHANGES"
    url: https://nginx.org/en/CHANGES
---

## What is in it

The access log has a line per request. The **error log** has everything else nginx wants to tell you: that it started and with what, which signals it got, which workers it started and which exited, and, for requests, what went wrong: a file that was not there, a rule that refused it, a back end that did not answer. Every lesson so far has read it after a reload; this one reads it properly. The lab resets it before each lesson, so it holds only this start of nginx:

```console runnable
$ head -n 7 /var/log/nginx/error.log
2026/11/16 09:00:00 [notice] 1180#1180: using the "epoll" event method
2026/11/16 09:00:00 [notice] 1180#1180: nginx/1.31.8
2026/11/16 09:00:00 [notice] 1180#1180: built by gcc 15.2.0 (Ubuntu 15.2.0-6ubuntu1)
2026/11/16 09:00:00 [notice] 1180#1180: OS: Linux 6.12.54-linuxkit
2026/11/16 09:00:00 [notice] 1180#1180: getrlimit(RLIMIT_NOFILE): 1048576:1048576
2026/11/16 09:00:00 [notice] 1181#1181: start worker processes
2026/11/16 09:00:00 [notice] 1181#1181: start worker process 1182
```
<!-- capture: the start-up lines; the compiler, the kernel, the limit and the PIDs vary -->

Each line is:

- **`2026/11/16 09:00:00`**: the time, to the second, in the server's time zone.
- **`[notice]`**: the level of the message.
- **`1180#1180`**: the process ID and the thread ID. nginx's workers run one thread, so the two are equal; they differ only in messages from a thread pool ([[performance-tuning]]). The first lines come from the process that was started, which then turned itself into a daemon, so the master that starts the workers has the next PID ([[installing-and-running]]).
- **The message.** At start-up: the event method nginx chose, its version, the compiler and the kernel, and the file descriptor limit it got, soft and hard. Then the master starts one worker per CPU it sees.

Messages about a connection add **`*N`**, the connection's serial number, after the PIDs, and end with the **context**: `client:`, `server:`, `request:`, and, when they apply, `upstream:`, `host:` and `referrer:`. The rest of the lesson makes some.

## The directive

[`error_log`](https://nginx.org/en/docs/ngx_core_module.html#error_log) is a core directive, allowed almost everywhere:

| Syntax | Default | Context |
| --- | --- | --- |
| `error_log file [level] [json];` | `error_log logs/error.log error;` | `main`, `http`, `mail`, `stream`, `server`, `location` |

- **`file`** is where it goes: a path; `stderr`, the standard error of the process; `syslog:` and the server's parameters, for a syslog server (the next lesson); or `memory:` and a size, a ring buffer in memory for the debug log (the last lesson; it needs nginx-debug, since 1.7.11).
- **`level`** is the least severe level written; `error` if it is left out. The package's `nginx.conf` sets `/var/log/nginx/error.log notice`, which is why the start-up lines above are there: at `error`, they would not be.
- **`json`** (1.29.8) is NGINX Plus only, at the end of this lesson.
- "Several logs can be specified on the same configuration level (1.5.2)", each with its own level. "If on the `main` configuration level writing a log to a file is not explicitly defined, the default file will be used": an `nginx.conf` with no `error_log` still writes to the compiled-in path, `/var/log/nginx/error.log` in nginx.org's packages. Messages from before the configuration is read go there too, or to the file `-e` names.
- `error_log` in `stream` came in 1.7.11 and in `mail` in 1.9.0.

## The levels

"Log levels above are listed in the order of increasing severity. Setting a certain log level will cause all messages of the specified and more severe log levels to be logged." From least to most severe, with messages nginx writes at each:

| Level | What it means | What nginx writes at it |
| --- | --- | --- |
| `debug` | Every step of every request | Only nginx-debug writes it; the module's last lesson. |
| `info` | Something a client did | `client 127.0.0.1 closed keepalive connection`, `client sent invalid method`, `client sent duplicate host header` |
| `notice` | Normal, but worth knowing | Start-up, `signal 1 (SIGHUP) received`, `start worker process`, `gracefully shutting down`, `reopening logs` |
| `warn` | Something odd nginx got past | `conflicting server name ... ignored`, `a client request body is buffered to a temporary file` |
| `error` | A request could not be served as configured | `open() ... failed (2: No such file or directory)`, `access forbidden by rule`, `connect() failed (111: Connection refused) while connecting to upstream`, `upstream timed out` |
| `crit` | A condition that needs attention | `connect() to unix:/run/php/php-fpm.sock failed (2: No such file or directory)`, a log file the worker cannot open (the last lesson) |
| `alert` | Act now | `worker process 1201 exited on signal 9`, `kill(2561, 3) failed (3: No such process)` |
| `emerg` | nginx cannot start or go on | `bind() to 0.0.0.0:80 failed (98: Address already in use)`, `unknown directive` |

Client mistakes are `info` on purpose: a server on the internet gets bad requests all day, and they say nothing about the server. So the default, `error`, leaves them out, and `info` is for when you are looking for one. The levels are revised as nginx learns which messages are noise: 1.31.0 lowered "the logging level of the "invalid alert" and "record layer failure" SSL errors, and of the "SSL alert number N" for any alert numbers" from `crit` to `info`, and 1.29.5 did the same for `ech_required` ([nginx CHANGES](https://nginx.org/en/CHANGES)).

## A server's own error logs

A server with two error logs, one at `info` and one at `error`, a location that refuses everyone ([[access-control-and-auth]] teaches `deny`), and an access log that writes the connection number first:

```sh runnable
sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
log_format  conn  '$connection "$request" $status';

server {
    listen        80;
    server_name   example.test;
    root          /usr/share/nginx/html;
    access_log    /var/log/nginx/example.log         conn;
    error_log     /var/log/nginx/example.info.log    info;
    error_log     /var/log/nginx/example.error.log   error;

    location /private/ {
        deny  all;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' http://example.test/private/)" = 403 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; sudo truncate -s 0 /var/log/nginx/example.info.log /var/log/nginx/example.error.log
```

The loop waits until `/private/` answers 403, which only the new server does; `truncate -s 0` then empties the two new logs of what the loop caused, so they start clean (nginx appends, so emptying a file it writes is safe). Three requests: a file that does not exist, the refused location, and a request with two `Host` headers, which only a hand-written request can send (`nc -q 1` sends it, waits a second for the answer and closes; `head -n 1` keeps the status line):

```console runnable
$ curl -sS -m 10 -o /dev/null http://example.test/missing.html; curl -sS -m 10 -o /dev/null http://example.test/private/x; printf 'GET / HTTP/1.1\r\nHost: example.test\r\nHost: other.test\r\n\r\n' | nc -q 1 -w 5 127.0.0.1 80 | head -n 1
HTTP/1.1 400 Bad Request

$ i=0; until [ "$(grep -c 'keepalive' /var/log/nginx/example.info.log)" -ge 2 ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; cat /var/log/nginx/example.info.log
2026/11/16 10:40:00 [error] 1301#1301: *14 open() "/usr/share/nginx/html/missing.html" failed (2: No such file or directory), client: 127.0.0.1, server: example.test, request: "GET /missing.html HTTP/1.1", host: "example.test"
2026/11/16 10:40:00 [info] 1301#1301: *14 client 127.0.0.1 closed keepalive connection
2026/11/16 10:40:00 [error] 1301#1301: *15 access forbidden by rule, client: 127.0.0.1, server: example.test, request: "GET /private/x HTTP/1.1", host: "example.test"
2026/11/16 10:40:00 [info] 1301#1301: *15 client 127.0.0.1 closed keepalive connection
2026/11/16 10:40:00 [info] 1301#1301: *16 client sent duplicate host header: "Host: other.test", previous value: "Host: example.test" while reading client request headers, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", host: "example.test"

$ cat /var/log/nginx/example.error.log
2026/11/16 10:40:00 [error] 1301#1301: *14 open() "/usr/share/nginx/html/missing.html" failed (2: No such file or directory), client: 127.0.0.1, server: example.test, request: "GET /missing.html HTTP/1.1", host: "example.test"
2026/11/16 10:40:00 [error] 1301#1301: *15 access forbidden by rule, client: 127.0.0.1, server: example.test, request: "GET /private/x HTTP/1.1", host: "example.test"
```
<!-- capture: the five lines at info and the two at error; the connection numbers and PIDs vary; whether the keepalive lines land in this server's log -->

- **`open() "/usr/share/nginx/html/missing.html" failed (2: No such file or directory)`**: the static module tried the file the URI maps to, and the system call failed with `ENOENT`, error 2, whose text follows. Most file errors look like this: the call, its argument, the errno and its text.
- **`access forbidden by rule`**: `deny all` refused the request, which the client saw as 403.
- **`client 127.0.0.1 closed keepalive connection`**, at `info`: after each response the connection stayed open for the next request, and `curl` closed it instead. Every keep-alive connection ends this way. At `info`, a busy server writes one of these per connection.
- **`client sent duplicate host header`**, at `info`: a client mistake, answered with 400. `while reading client request headers` says what nginx was doing, and the context names the request and the host as far as nginx had read them.
- **`example.error.log`**, at `error`, has the same two errors and none of the `info` lines: each log filters by its own level.

The context fields are what you search on: `server:` is the `server_name` that handled it, `request:` the request line, `host:` the `Host` header. For a proxied request, `upstream:` adds the address nginx was talking to.

## From an error to its request

The `*N` in an error line is the same serial number as `$connection` in the access log, so the two logs join on it:

```console runnable
$ tail -n 3 /var/log/nginx/example.log; c=$(grep '"GET /private/x ' /var/log/nginx/example.log | tail -n 1 | cut -d ' ' -f 1); grep " \*$c " /var/log/nginx/example.info.log
14 "GET /missing.html HTTP/1.1" 404
15 "GET /private/x HTTP/1.1" 403
16 "GET / HTTP/1.1" 400
2026/11/16 10:40:00 [error] 1301#1301: *15 access forbidden by rule, client: 127.0.0.1, server: example.test, request: "GET /private/x HTTP/1.1", host: "example.test"
2026/11/16 10:40:00 [info] 1301#1301: *15 client 127.0.0.1 closed keepalive connection
```
<!-- capture: the access lines' connection numbers match the error lines' -->

Connection numbers start again from 1 when nginx starts, so join on the number together with the time. A connection can carry several requests, so an error line points at a connection and its time, and the request line in the context says which request. For a join that always holds, log `$request_id` in the access log and send it to the back end, whose own logs can then carry it (the previous lesson).

## Which log a message goes to

A message about a request goes to the error log of the location that handles it, inherited from the server, `http` and the main level like any directive. A level that sets its own `error_log` replaces what it would inherit, as `access_log` does. So none of the three requests reached the main log:

```console runnable
$ grep -c -e 'missing.html' -e 'private/x' -e 'duplicate host' /var/log/nginx/error.log
0
```

Messages that belong to no request, start-up, signals, workers and a reload's configuration warnings, go to the main level's log. Messages from before nginx knows the server, a request line it cannot parse for instance, go to the error log of the default server of the address and port.

## error_log off is a file

There is no `off` for `error_log`: the first parameter is always a destination, and `off` is a relative path, which nginx resolves against its prefix, `/etc/nginx`:

```console runnable
$ printf 'server { listen 80; server_name off.test; error_log off; }\n' | sudo tee /etc/nginx/conf.d/off.conf > /dev/null; sudo nginx -t -q; ls -l /etc/nginx/off; sudo rm /etc/nginx/conf.d/off.conf /etc/nginx/off
-rw-r--r-- 1 root root 0 Nov 16 10:45 /etc/nginx/off
```
<!-- capture: the file /etc/nginx/off that nginx -t created -->

`nginx -t` opens every log file, as it would on a start, so the test alone created `/etc/nginx/off`, owned by root. Reloaded, that server's errors would be written into it. gixy, which [[hardening-nginx]] runs, warns about `error_log off`. To keep a log nearly silent, raise its level (`error_log /var/log/nginx/error.log crit;`); to throw it away, `error_log /dev/null crit;`. Errors you do not log you cannot find later, so prefer the level.

## log_not_found

Browsers ask for `/favicon.ico` whether a site has one or not, and robots for `/robots.txt`. Each miss is a 404 in the access log and an `open() ... failed` line at `error` in the error log. [`log_not_found`](https://nginx.org/en/docs/http/ngx_http_core_module.html#log_not_found) turns the second off:

| Syntax | Default | Context |
| --- | --- | --- |
| `log_not_found on \| off;` | `log_not_found on;` | `http`, `server`, `location` |

"Enables or disables logging of errors about not found files into `error_log`." Set it for the two names only, so other missing files still show:

```console runnable
$ mkdir -p ~/lab/static; echo 'static site' > ~/lab/static/index.html
```

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  static.example.test;
    root         /home/learner/lab/static;

    location = /favicon.ico {
        log_not_found  off;
    }
    location = /robots.txt {
        log_not_found  off;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://static.example.test/ 2>/dev/null | grep -q 'static site' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; for p in /favicon.ico /robots.txt /logo.png; do curl -sS -m 10 -o /dev/null -w "$p %{http_code}\n" http://static.example.test$p; done; grep -o 'open() "[^"]*" failed' /var/log/nginx/error.log | grep lab/static
/favicon.ico 404
/robots.txt 404
/logo.png 404
open() "/home/learner/lab/static/logo.png" failed
```
<!-- capture: three 404s and one open() line, for logo.png -->

All three are 404s for the client and in the access log; only `logo.png`, which a page might really need, is in the error log. `log_not_found` changes logging, never the response.

## stderr

`error_log stderr;` writes to the standard error of the nginx process. Under the lab's start-up, which makes nginx a daemon, standard error leads nowhere useful; it is for nginx in the foreground under a supervisor or in a container, where whatever reads the process's output collects the log. The official Docker image goes another way and links `/var/log/nginx/error.log` to `/dev/stderr` ([[nginx-in-containers]]).

## JSON error logs and context tags (NGINX Plus)

Two features added in 1.29.8 are part of NGINX Plus, F5's commercial build, and open-source nginx refuses both:

- **`error_log file level json`** "enables writing a log in the JSON format". The docs show a message as an object with `level`, `timestamp`, `pid`, `tid`, `cnum`, `msg`, `client`, `server`, `request`, `upstream`, `errno` and `errtext`. "A log entry cannot exceed 2 KB", and "debug logging is not supported for JSON".
- **[`error_log_tag`](https://nginx.org/en/docs/http/ngx_http_core_module.html#error_log_tag) `name value`** (`http`, `server`, `location`) "defines an additional context tag for HTTP error log messages in text or JSON format": `error_log_tag request_id $request_id;` puts the request ID in every error line of the request. Several may be set; they are inherited only by levels that set none.

```console runnable
$ printf 'server { listen 80; server_name j.test; error_log /var/log/nginx/j.log error json; }\n' | sudo tee /etc/nginx/conf.d/j.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; printf 'server { listen 80; server_name j.test; error_log_tag request_id $request_id; }\n' | sudo tee /etc/nginx/conf.d/j.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; sudo rm /etc/nginx/conf.d/j.conf
nginx: [emerg] invalid log level "json" in /etc/nginx/conf.d/j.conf:1
nginx: [emerg] unknown directive "error_log_tag" in /etc/nginx/conf.d/j.conf:1
```
<!-- capture: the two refusals -->

Open-source nginx reads `json` as a level it does not know, and has no `error_log_tag` at all. The open-source ways to the same result:

- **Parse the text format.** Its shape is fixed: time, `[level]`, `pid#tid:`, `*N`, the message, then `, client: ..., server: ..., request: "...", upstream: "...", host: "..."`. A log shipper (Vector, Fluent Bit, Logstash) turns that into JSON with one pattern.
- **Join on `*N` and the time**, as above, to put the access log's fields, `$request_id` among them, next to each error.
- **Send the access log as JSON** with `$request_id` and the `$upstream_` fields: for most "which request failed and why" questions, the access log of the failed request answers more than the error line.

```mistakes
- **Writing `error_log off`.** It logs to a file named `off` in `/etc/nginx`; raise the level instead.
- **Running at `info` or `notice` on a busy server for good.** `info` writes a line per keep-alive connection; use it while looking for something.
- **Expecting a server's own `error_log` to also feed the main log.** It replaces what the server would inherit; list both if you want both.
- **Joining error and access lines on the connection number alone.** It repeats across workers and restarts; add the time.
- **Searching the error log for client errors at the default level.** Bad requests are `info`, below `error`.
- **Using `log_not_found off` for a whole site.** Real missing files disappear from the error log too; set it for the noisy names only.
```

## Practice

```quiz
id: el-order
question: "An error log is set to `warn`. Which of these does it write?"
options:
  - text: "`[error] ... access forbidden by rule`"
    correct: true
  - text: "`[crit] ... connect() to unix:... failed`"
    correct: true
  - text: "`[notice] ... signal 1 (SIGHUP) received`"
    why: "`notice` is below `warn`."
  - text: "`[info] ... client closed keepalive connection`"
    why: "`info` is below `warn`."
explain: "A level writes its own messages and all the more severe ones: warn, error, crit, alert, emerg."
```

```quiz
id: el-client
question: "Why are messages such as `client sent invalid method` written at `info`?"
options:
  - text: "They are the client's mistakes, which a public server sees all day and which say nothing about the server"
    correct: true
  - text: "Because they cannot be logged at `error`"
  - text: "Because they come from the debug code"
  - text: "They are written at `error`"
    why: "They are `info`, so the default level leaves them out."
explain: "Raise the level to `info` while you look for a client's problem."
```

```quiz
id: el-star
question: "An error line says `*271 upstream timed out`. Where is the request's access log line?"
options:
  - text: "The line whose `$connection` is 271, at about the same time, in the log of the server named in `server:`"
    correct: true
  - text: "Line 271 of the access log"
  - text: "The request with `$request_id` 271"
  - text: "There is none for errors"
    why: "Every request that reaches the log phase is in the access log."
explain: "`*N` is the connection's serial number, the same as `$connection`."
```

```quiz
id: el-off
question: "What does `error_log off;` in a server do?"
options:
  - text: "Logs that server's errors to a file named `off` under the prefix, `/etc/nginx/off` here"
    correct: true
  - text: "Turns the server's error log off"
    why: "`error_log` has no `off`; that is `access_log`."
  - text: "Fails `nginx -t`"
  - text: "Sends errors to the main log"
explain: "To make a log nearly silent, raise its level, such as `crit`."
```

```quiz
id: el-plus
question: "Which of these needs NGINX Plus?"
options:
  - text: "`error_log /var/log/nginx/e.log error json;`"
    correct: true
  - text: "`error_log_tag request_id $request_id;`"
    correct: true
  - text: "`error_log /var/log/nginx/e.log info;` in a location"
    why: "Open source allows `error_log` in a location."
  - text: "Two `error_log` lines in one server"
    why: "Open source allows several since 1.5.2."
explain: "Both came in 1.29.8 as part of the commercial subscription."
```

```task
id: el-api-errors
title: An error log for the API
goal: |
  Write `/etc/nginx/conf.d/api.conf`: a server on port 80 for `api.example.test` that serves `/usr/share/nginx/html`, refuses every request under `/admin/` with `deny all`, and writes its error messages, from `info` up, to `/var/log/nginx/api.error.log` and not to the main `/var/log/nginx/error.log`. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/off.conf /etc/nginx/conf.d/j.conf /etc/nginx/conf.d/api.conf
  sudo rm -f /etc/nginx/off
  sudo nginx -s reload
hints:
  - "`error_log /var/log/nginx/api.error.log info;` in the server replaces the main log for its requests."
  - "`location /admin/ { deny all; }`"
checks:
  - name: A request under /admin/ is refused and logged in api.error.log
    run: |
      p=/admin/x-$$
      curl -sS -m 5 -o /dev/null -w '%{http_code}\n' "http://api.example.test$p" 2>&1
      grep -c "access forbidden by rule, .*request: \"GET $p HTTP/1.1\"" /var/log/nginx/api.error.log 2>&1
    expect: |
      403
      1
    within: 30
  - name: It is not in the main error log
    run: |
      p=/admin/y-$$
      curl -sS -m 5 -o /dev/null "http://api.example.test$p" 2>&1
      grep -c "GET $p " /var/log/nginx/error.log
    expect: "0"
  - name: The log is at info
    run: |
      curl -sS -m 5 -o /dev/null http://api.example.test/ 2>&1
      if grep -q '\[info\]' /var/log/nginx/api.error.log; then echo "info lines logged"; else echo "no info lines yet"; fi
    expect: info lines logged
    within: 15
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  api.example.test;
      root         /usr/share/nginx/html;
      error_log    /var/log/nginx/api.error.log  info;

      location /admin/ {
          deny  all;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: el-quiet-icons
title: Quiet the icon misses
goal: |
  The setup writes `/etc/nginx/conf.d/shop.conf`, a server for `shop.example.test` that serves `/home/learner/lab/shop`, where there is no `favicon.ico` and no `apple-touch-icon.png`. Every browser asks for them, and each miss writes an `open() ... failed` line to the error log. Stop those two names from being logged in the error log, while other missing files still are, and keep every request in the access log. Reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/off.conf /etc/nginx/conf.d/j.conf
  mkdir -p /home/learner/lab/shop
  echo 'the shop' > /home/learner/lab/shop/index.html
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  shop.example.test;
      root         /home/learner/lab/shop;
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "`log_not_found off;` in a `location =` for each name."
  - "An exact location with no other directives still serves the file from the server's `root`."
checks:
  - name: The two icons are 404s that leave no error line
    run: |
      n() { grep -c "lab/shop/$1\" failed" /var/log/nginx/error.log; }
      a=$(n favicon.ico); b=$(n apple-touch-icon.png)
      for f in favicon.ico apple-touch-icon.png; do curl -sS -m 5 -o /dev/null -w "$f %{http_code}\n" "http://shop.example.test/$f" 2>&1; done
      echo "new error lines $(( $(n favicon.ico) - a + $(n apple-touch-icon.png) - b ))"
    expect: |
      favicon.ico 404
      apple-touch-icon.png 404
      new error lines 0
    within: 30
  - name: Another missing file is still logged
    run: |
      p=missing-$$.png
      curl -sS -m 5 -o /dev/null "http://shop.example.test/$p" 2>&1
      grep -c "lab/shop/$p\" failed" /var/log/nginx/error.log
    expect: "1"
  - name: The icon requests are still in the access log
    run: |
      b=$(grep -c '"GET /favicon.ico HTTP/1.1" 404' /var/log/nginx/access.log)
      curl -sS -m 5 -o /dev/null http://shop.example.test/favicon.ico 2>&1
      echo "new access lines $(( $(grep -c '"GET /favicon.ico HTTP/1.1" 404' /var/log/nginx/access.log) - b ))"
    expect: new access lines 1
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  shop.example.test;
      root         /home/learner/lab/shop;

      location = /favicon.ico {
          log_not_found  off;
      }
      location = /apple-touch-icon.png {
          log_not_found  off;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
