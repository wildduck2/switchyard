---
id: access-log-and-log-format
title: "The access log and log_format"
summary: "nginx writes one line to the access log for every request, when the request ends, in a format the configuration names. Read every field of the stock main format and the predefined combined, write formats of your own with the variables that exist only at log time, give a server its own log or several, turn logging off where it is noise, and see which location a request is logged in after an internal redirect, and when its subrequests are logged."
minutes: 40
objectives:
  - "Read every field of a line in the stock `main` format, and say how it differs from the predefined `combined`"
  - "Read the syntax, default and contexts of `access_log` and `log_format`, and know that a format must be defined before it is used"
  - "Log the variables that exist at log time: `$status`, `$body_bytes_sent`, `$bytes_sent`, `$request_length`, `$request_time`, `$connection`, `$connection_requests`, `$pipe` and `$msec`"
  - "Give a server its own log, keep the shared one beside it, and turn logging off for a location"
  - "Say which location a request is logged in after an internal redirect, and log subrequests with `log_subrequest`"
sources:
  - title: "nginx: Module ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
  - title: "nginx: log_subrequest"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#log_subrequest
  - title: "nginx: ngx_http_core_module, embedded variables"
    url: https://nginx.org/en/docs/http/ngx_http_core_module.html#variables
  - title: "nginx source: src/http/modules/ngx_http_log_module.c"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_log_module.c
  - title: "Apache HTTP Server: Log Files (the Common and Combined Log Formats)"
    url: https://httpd.apache.org/docs/2.4/logs.html
resources:
  - title: "nginx: Alphabetical index of variables"
    url: https://nginx.org/en/docs/varindex.html
    kind: reference
    note: "Every variable a format can name, linked to the module that sets it."
---

## One line per request

The **access log** is written by `ngx_http_log_module`, which is part of every standard build. It runs in the last phase of a request, after the last byte of the response has gone to the client, and writes one line for the request in a **format** you choose. Everything the line can hold is a variable: the client, the request line, the status, sizes and times, any header. [[variables-and-maps]] covered variables in general; this lesson is about the ones a log line is made of.

The stock `nginx.conf` defines one format, `main`, and writes every request of every server to one file in it:

```console runnable
$ sed -n '/log_format/,/access_log/p' /etc/nginx/nginx.conf
    log_format  main  '$remote_addr - $remote_user [$time_local] "$request" '
                      '$status $body_bytes_sent "$http_referer" '
                      '"$http_user_agent" "$http_x_forwarded_for"';

    access_log  /var/log/nginx/access.log  main;
```

Two requests to the default server, the second with a user agent, a referrer and an `X-Forwarded-For` header of its own, for a page that does not exist:

```console runnable
$ curl -sS -m 10 -o /dev/null http://127.0.0.1/; curl -sS -m 10 -o /dev/null -A 'lab-browser/1.0' -e 'http://example.test/start' -H 'X-Forwarded-For: 192.0.2.7' http://127.0.0.1/missing; tail -n 2 /var/log/nginx/access.log
127.0.0.1 - - [16/Nov/2026:10:00:00 +0000] "GET / HTTP/1.1" 200 615 "-" "curl/8.18.0" "-"
127.0.0.1 - - [16/Nov/2026:10:00:00 +0000] "GET /missing HTTP/1.1" 404 153 "http://example.test/start" "lab-browser/1.0" "192.0.2.7"
```
<!-- capture: the two lines; curl's version in the user agent, and the size of the 404 page (153 with nginx/1.31.8 in it) -->

| Field | Variable | What it is |
| --- | --- | --- |
| `127.0.0.1` | `$remote_addr` | The client's address: the other end of the TCP connection. Behind a proxy or a load balancer it is that proxy, until the realip module replaces it ([[reverse-proxy-basics]]). |
| `-` | none | A literal hyphen in the format. Apache's Common Log Format has the RFC 1413 identity of the client there, which nobody uses any more; nginx keeps the column so tools that read that format still work. |
| `-` | `$remote_user` | The user name from Basic authentication ([[access-control-and-auth]]). A request without one has no value, and a variable with no value is logged as a hyphen. |
| `[16/Nov/2026:10:00:00 +0000]` | `$time_local` | Local time in the Common Log Format, taken **when the line is written**, at the end of the request. Apache's `%t` is when the request arrived; for a long download the two differ by its length. |
| `"GET / HTTP/1.1"` | `$request` | The full original request line, as the client sent it, before any rewrite. |
| `200`, `404` | `$status` | The status of the response. |
| `615`, `153` | `$body_bytes_sent` | The bytes of body sent to the client, the headers not counted: the size of `index.html`, then of nginx's own 404 page. The docs call it "compatible with the `%B` parameter of the `mod_log_config` Apache module". |
| `"-"`, `"http://example.test/start"` | `$http_referer` | The `Referer` request header. `$http_` and a header's name in lower case, dashes made underscores, is any request header. |
| `"curl/8.18.0"`, `"lab-browser/1.0"` | `$http_user_agent` | The `User-Agent` request header. |
| `"-"`, `"192.0.2.7"` | `$http_x_forwarded_for` | The `X-Forwarded-For` request header, as the client sent it. Any client can send one, so it tells you what a client claims, never who it is. |

`curl -A` sets the `User-Agent`, `-e` the `Referer` and `-H` any header. Both requests are there, the 404 as well as the 200: the access log has every request that reached the log phase, whatever its status.

## combined, main, and formats of your own

nginx always has one format it did not read from a file, `combined`. The [log module's page](https://nginx.org/en/docs/http/ngx_http_log_module.html) gives it:

```nginx
log_format combined '$remote_addr - $remote_user [$time_local] '
                    '"$request" $status $body_bytes_sent '
                    '"$http_referer" "$http_user_agent"';
```

It is Apache's Combined Log Format in nginx's variables, and `main` is the same with `"$http_x_forwarded_for"` added at the end. An `access_log` that names no format uses `combined`. Its name is taken, and it cannot be defined again:

```console runnable
$ printf 'log_format combined "$remote_addr";\n' | sudo tee /etc/nginx/conf.d/combined.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/combined.conf
nginx: [emerg] duplicate "log_format" name "combined" in /etc/nginx/conf.d/combined.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

The two directives:

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`access_log`](https://nginx.org/en/docs/http/ngx_http_log_module.html#access_log) | `access_log path [format [buffer=size] [gzip[=level]] [flush=time] [if=condition]];` `access_log off;` | `access_log logs/access.log combined;` | `http`, `server`, `location`, `if in location`, `limit_except` |
| [`log_format`](https://nginx.org/en/docs/http/ngx_http_log_module.html#log_format) | `log_format name [escape=default\|json\|none] string ...;` | `log_format combined "...";` | `http` |

- **`access_log path format`** "Sets the path, format, and configuration for a buffered log write." The default, `logs/access.log` under the prefix in `combined`, applies only where no `access_log` is set at any level; the stock file sets one in `http`. The parameters after the format (`buffer`, `gzip`, `flush`, `if`) are the subject of a later lesson in this module, and `syslog:` in front of the path sends the lines to a syslog server instead of a file.
- **`log_format name string ...`** names a format. The strings are joined into one, so a long format is written as several quoted pieces on several lines, as `main` is; the spaces between the pieces are not part of the line, the ones inside the quotes are. Text outside variables, such as `-`, `[` and `"`, is copied as it is. `escape=` is the next lesson's.
- **`log_format` is allowed in `http` only.** A file in `conf.d/` is included inside `http`, so a `log_format` at the top of one is in the right place; one inside a `server` is refused.

A format has to be defined before the first `access_log` that names it, because the parser looks the name up as it reads the line. Files in `conf.d/` are read in alphabetical order, so a format defined in one file is unknown in a file whose name sorts before it:

```console runnable
$ printf 'log_format late "$status";\n' | sudo tee /etc/nginx/conf.d/z-format.conf > /dev/null; printf 'server { listen 80; server_name early.test; access_log /var/log/nginx/early.log late; }\n' | sudo tee /etc/nginx/conf.d/a-early.conf > /dev/null; sudo nginx -t; sudo rm /etc/nginx/conf.d/z-format.conf /etc/nginx/conf.d/a-early.conf
nginx: [emerg] unknown log format "late" in /etc/nginx/conf.d/a-early.conf:1
nginx: configuration file /etc/nginx/nginx.conf test failed
```

`main` works anywhere in `conf.d/` because `nginx.conf` defines it above its `include` line. Formats shared by several files belong in `nginx.conf` itself, or in a file whose name sorts first.

## The variables that exist at log time

Some variables only have a value once the response has been sent. The log module's page lists them: `$bytes_sent`, `$connection`, `$connection_requests`, `$msec`, `$pipe`, `$request_length`, `$request_time`, `$status`, `$time_iso8601` and `$time_local`. They are common variables now and can be used anywhere, but they are made for logs. A file with two formats and two servers, used through the rest of the lesson:

```console runnable
$ mkdir -p ~/lab/files; head -c 4000 /dev/zero | tr '\0' x > ~/lab/files/4k.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
log_format  timing  '$remote_addr [$time_iso8601] "$request" $status '
                    'body=$body_bytes_sent sent=$bytes_sent in=$request_length '
                    'rt=$request_time conn=$connection/$connection_requests pipe=$pipe';
log_format  where   '"$request" uri=$uri status=$status';

server {
    listen        80;
    server_name   example.test;
    access_log    /var/log/nginx/example.log  timing;
    default_type  text/plain;

    location / {
        return  200 "hello\n";
    }
    location /files/ {
        alias       /home/learner/lab/files/;
        limit_rate  1k;
    }
}

server {
    listen        80;
    server_name   www.example.test;
    access_log    /var/log/nginx/access.log  main;
    access_log    /var/log/nginx/www.log     where;
    default_type  text/plain;

    location = /health {
        access_log  off;
        return      200 "ok\n";
    }
    location /old/ {
        access_log  off;
        rewrite     ^/old/(.*)$  /new/$1  last;
    }
    location /new/ {
        return  200 "new page $uri\n";
    }
    location /quiet/ {
        access_log  off;
        return      200 "quiet\n";
    }
    location /hidden/ {
        rewrite  ^  /quiet/  last;
    }
}
EOF
```

```console runnable
$ sudo nginx -t && sudo nginx -s reload; i=0; until curl -sS -m 2 http://example.test/ 2>/dev/null | grep -qx hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
```

`limit_rate 1k` sends at most 1,024 bytes a second on each request in `/files/`, so the 4,000-byte file takes a few seconds, like a download to a slow client ([[rate-and-connection-limits]] teaches it). The loop waits until the new server answers, ten seconds at most, since a reload returns before the new workers take over. Now three requests: two on one connection, as one `curl` with two URLs makes them, and the slow file:

```console runnable
$ curl -sS -m 10 -o /dev/null -o /dev/null http://example.test/ http://example.test/again; curl -sS -m 10 -o /dev/null http://example.test/files/4k.txt; tail -n 3 /var/log/nginx/example.log
127.0.0.1 [2026-11-16T10:05:00+00:00] "GET / HTTP/1.1" 200 body=6 sent=158 in=77 rt=0.000 conn=9/1 pipe=.
127.0.0.1 [2026-11-16T10:05:00+00:00] "GET /again HTTP/1.1" 200 body=6 sent=158 in=82 rt=0.000 conn=9/2 pipe=.
127.0.0.1 [2026-11-16T10:05:03+00:00] "GET /files/4k.txt HTTP/1.1" 200 body=4000 sent=4245 in=89 rt=2.999 conn=10/1 pipe=.
```
<!-- capture: the three lines; the connection numbers, the header sizes and the time of the slow request (about 3 s) vary -->

- **`$time_iso8601`**, `2026-11-16T10:05:00+00:00`: local time in ISO 8601, which sorts as text and which every log tool reads. `$time_local` is the same moment in the older format.
- **`$body_bytes_sent`** against **`$bytes_sent`**: `hello` and its newline are 6 bytes of body, and with the status line and headers 158 bytes went to the client. A 304 or a HEAD response has a `body` of 0 and a `sent` of its headers.
- **`$request_length`**, `in=77`: everything the client sent for this request, request line, headers and body. `GET /again` is five bytes longer than `GET /`, and so is its line.
- **`$request_time`**, `rt=2.999`: in seconds, to the millisecond, from the first byte read from the client to the log write "after the last bytes were sent to the client". It includes the time the client took to receive the response, so a slow client makes a slow request even when nginx had the answer at once. The file took about three seconds because of `limit_rate`, not because nginx was slow.
- **`$connection/$connection_requests`**, `conn=9/1` and `conn=9/2`: the serial number nginx gives each connection it accepts, counting up from 1 when it starts, across all the workers, and how many requests that connection has carried. Two requests on one keep-alive connection share the number; the third `curl` opened a new connection. The error log names connections by the same number, which the lesson on it uses.
- **`$pipe`**: `p` if the request was pipelined, `.` otherwise.
- **`$msec`**, not in this format, is the time of the log write in seconds since 1970 with milliseconds, `1794823503.104`, for tools that want a number.

A pipelined request is one the client sent before the answer to the one before it came back. Two requests in one write, with `nc`, which reads the answers until nginx closes after the second (`Connection: close`):

```console runnable
$ printf 'GET /p1 HTTP/1.1\r\nHost: example.test\r\n\r\nGET /p2 HTTP/1.1\r\nHost: example.test\r\nConnection: close\r\n\r\n' | nc -w 5 127.0.0.1 80 > /dev/null; tail -n 2 /var/log/nginx/example.log | cut -d ' ' -f 4,11,12
/p1 conn=11/1 pipe=.
/p2 conn=11/2 pipe=p
```
<!-- capture: the second request marked p, both on one connection -->

`cut -d ' ' -f 4,11,12` keeps the path and the last two fields. The second request was already waiting in nginx's buffer when the first finished, so it is marked `p`. Browsers do not pipeline; a `p` in a log usually means a script or a load tool.

## A server's own log, or two

`access_log` is a list directive, the kind [[the-configuration-language]] warned about: a server that sets one does not inherit any from `http`. `example.test` logs to `example.log` only, and nothing of it reached `access.log`:

```console runnable
$ grep -c 'GET /again' /var/log/nginx/example.log /var/log/nginx/access.log
/var/log/nginx/example.log:1
/var/log/nginx/access.log:0
```

"Several logs can be specified on the same configuration level." `www.example.test` names two, so it keeps the shared file and adds its own: each request is written to both, each in its format.

```console runnable
$ curl -sS -m 10 http://www.example.test/new/page; tail -n 1 /var/log/nginx/access.log; tail -n 1 /var/log/nginx/www.log
new page /new/page
127.0.0.1 - - [16/Nov/2026:10:06:00 +0000] "GET /new/page HTTP/1.1" 200 19 "-" "curl/8.18.0" "-"
"GET /new/page HTTP/1.1" uri=/new/page status=200

$ ls -l /var/log/nginx/example.log /var/log/nginx/www.log
-rw-r--r-- 1 root root 438 Nov 16 10:05 /var/log/nginx/example.log
-rw-r--r-- 1 root root  98 Nov 16 10:06 /var/log/nginx/www.log
```
<!-- capture: one line in each file; the two new files' owner root, group root and mode 644 (the sizes vary) -->

The new files belong to root. The master, which runs as root, opens every log file when it reads the configuration, creating the ones that are missing, and the workers inherit the open descriptors, so they can write to files they could not open themselves. The access log the package made is `nginx adm 640`, because its install and logrotate create it that way; a log nginx creates is `root root 644` (the lesson on rotation shows what a reopen does to that). The commented `#access_log /var/log/nginx/host.access.log main;` line in `default.conf` is the package's hint for the same thing: a log per server.

`access_log off` "cancels all `access_log` directives on the current level". `/health` is a location a load balancer may poll every second, and logging it is only noise:

```console runnable
$ curl -sS -m 10 http://www.example.test/health; grep -c 'GET /health' /var/log/nginx/access.log /var/log/nginx/www.log
ok
/var/log/nginx/access.log:0
/var/log/nginx/www.log:0
```

## Where a request is logged

The log module's page says: "Requests are logged in the context of a location where processing ends. It may be different from the original location, if an internal redirect happens during request processing." Whatever `access_log` the request's first location has does not matter if a `rewrite ... last`, a `try_files`, an `error_page` or an `index` sends it on to another one ([[rewrites-and-redirects]]):

```console runnable
$ curl -sS -m 10 http://www.example.test/old/page; curl -sS -m 10 http://www.example.test/hidden/page; tail -n 1 /var/log/nginx/www.log
new page /new/page
quiet
"GET /old/page HTTP/1.1" uri=/new/page status=200
```
<!-- capture: /old/page logged with uri=/new/page, and nothing for /hidden/page -->

- **`/old/page`** started in `/old/`, which says `access_log off`, and was rewritten to `/new/page`, which logs. It is logged, from `/new/`. `$request` still shows the original request line, `GET /old/page`; `$uri` shows where it ended, `/new/page`. A format that is meant to explain routing needs both.
- **`/hidden/page`** started in `/hidden/`, which inherits both logs, and ended in `/quiet/`, which turns them off. It is not logged at all.

The same holds for the `index` module: a request for `/` is served by an internal redirect to `/index.html`, and that is the `$uri` the log sees.

## Subrequests and log_subrequest

A **subrequest** is a request nginx makes to itself while answering another, and whose answer it uses: an SSI `include`, the `addition` filter, `auth_request` asking an auth service whether to let a request in ([[access-control-and-auth]]), a `mirror`. Subrequests are not logged unless [`log_subrequest`](https://nginx.org/en/docs/http/ngx_http_core_module.html#log_subrequest) says so:

| Syntax | Default | Context |
| --- | --- | --- |
| `log_subrequest on \| off;` | `log_subrequest off;` | `http`, `server`, `location` |

"Enables or disables logging of subrequests into `access_log`." A page that includes another with SSI ([[compression-and-response-filters]] teaches SSI; here it only makes a subrequest):

```console runnable
$ mkdir -p ~/lab/ssi; printf '<p>page</p>\n<!--# include virtual="/footer.html" -->\n' > ~/lab/ssi/index.html; printf '<p>footer</p>\n' > ~/lab/ssi/footer.html
```

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen       80;
    server_name  static.example.test;
    root         /home/learner/lab/ssi;
    ssi          on;
    access_log   /var/log/nginx/static.log  where;
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://static.example.test/ 2>/dev/null | grep -q footer || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://static.example.test/; tail -n 1 /var/log/nginx/static.log
<p>page</p>
<p>footer</p>

"GET / HTTP/1.1" uri=/index.html status=200
```
<!-- capture: the page with the footer included; one line per request, the main request's, with uri=/index.html -->

`nginx -t -q` prints only errors. The `where` format comes from `example.conf`, which sorts before `static.conf`. The page came back with the footer in it, and the log has one line for it: the main request, whose `$uri` is `/index.html` after the `index` module's internal redirect. The subrequest for `/footer.html` happened but left no line. With `log_subrequest on`:

```console runnable
$ grep -q log_subrequest /etc/nginx/conf.d/static.conf || sudo sed -i 's|^    ssi          on;|&\n    log_subrequest  on;|' /etc/nginx/conf.d/static.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until { curl -sS -m 2 -o /dev/null http://static.example.test/; grep -q footer /var/log/nginx/static.log; } || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; tail -n 2 /var/log/nginx/static.log
"GET / HTTP/1.1" uri=/footer.html status=200
"GET / HTTP/1.1" uri=/index.html status=200
```
<!-- capture: the subrequest's line before the main request's, both with the main request's request line -->

`sed` adds the line after the `ssi` line (`&` in the replacement is the matched text), unless `grep` finds it there already. Now each request writes two lines:

- **The subrequest comes first.** It is logged when it finishes, and it finishes before the page that includes it.
- **Both lines show `GET / HTTP/1.1`.** A subrequest has no request line of its own: nginx gives it its main request's, so `$request` cannot tell them apart. `$uri` can, which is why the `where` format has it.

Turn `log_subrequest` on where you need to see what a page or an `auth_request` costs, and leave it off elsewhere: a page with ten includes writes eleven lines.

```mistakes
- **Setting `access_log` in a server and expecting the shared log to go on.** A server's own `access_log` replaces the inherited ones; list the shared one again beside it.
- **Defining a format after the file that uses it.** `conf.d/` is read alphabetically, and `unknown log format` is the result; define shared formats in `nginx.conf`.
- **Reading `$time_local` as the time the request arrived.** It is the time the line was written, at the end; subtract `$request_time` for the start.
- **Reading a long `$request_time` as a slow server.** It includes the time the client took to receive the response.
- **Expecting `access_log off` in the first location to hide a request that is redirected.** The request is logged where it ends.
- **Trusting `$http_x_forwarded_for` or any header in the log.** The client wrote them.
- **Telling subrequests apart by `$request`.** It is the main request's line; log `$uri`.
```

## Practice

```quiz
id: al-main
question: "What does the stock `main` format log that the predefined `combined` does not?"
options:
  - text: "The `X-Forwarded-For` request header, `$http_x_forwarded_for`"
    correct: true
  - text: "The request time, `$request_time`"
    why: "Neither format has it."
  - text: "The total bytes sent with headers, `$bytes_sent`"
    why: "Both log `$body_bytes_sent`, the body alone."
  - text: "The host name, `$host`"
explain: "`main` is `combined` with one more quoted field at the end."
```

```quiz
id: al-inherit
question: "`nginx.conf` sets `access_log /var/log/nginx/access.log main;` in `http`. A server in `conf.d/` sets `access_log /var/log/nginx/shop.log;`. Where are the server's requests logged?"
options:
  - text: "In `shop.log` only, in `combined`"
    correct: true
    why: "Setting the list directive at the server level replaces what it would inherit, and an `access_log` without a format uses `combined`."
  - text: "In both files"
    why: "Only if the server lists both."
  - text: "In `access.log` only"
  - text: "In `shop.log`, in `main`"
    why: "The format is not inherited; without one, it is `combined`."
explain: "Several `access_log` lines at the same level all apply; a level with any replaces the levels above."
```

```quiz
id: al-redirect
question: "`location /old/ { access_log off; rewrite ^/old/(.*)$ /new/$1 last; }` and `location /new/ { ... }`, which inherits the server's log. Is a request for `/old/x` logged, and what does `$request` show?"
options:
  - text: "Yes, from `/new/`, and `$request` is `GET /old/x HTTP/1.1`"
    correct: true
  - text: "No: its first location turned logging off"
    why: "A request is logged in the location where processing ends."
  - text: "Yes, and `$request` is `GET /new/x HTTP/1.1`"
    why: "`$request` is the original request line; `$uri` would show `/new/x`."
  - text: "Twice, once per location"
explain: "Log `$uri` beside `$request` to see where a request ended."
```

```quiz
id: al-request-time
question: "A 50 MB file is served from the page cache to a client on a slow mobile link, and `$request_time` is 41.2. What does that say?"
options:
  - text: "The time from the first byte read from the client to the last byte sent: here mostly the client's download"
    correct: true
  - text: "That nginx took 41 seconds to read the file"
  - text: "That the upstream was slow"
    why: "There is no upstream; `$upstream_response_time` measures that."
  - text: "That the request waited 41 seconds in a queue"
explain: "`$request_time` includes sending the response, so slow clients show up in it."
```

```quiz
id: al-subrequest
question: "With `log_subrequest on`, a page that includes `/footer.html` by SSI writes two lines. What does `$request` show on the footer's line?"
options:
  - text: "The main request's line, such as `GET / HTTP/1.1`"
    correct: true
    why: "A subrequest takes its main request's request line."
  - text: "`GET /footer.html HTTP/1.1`"
    why: "That is what `$uri` would show, without the method and protocol."
  - text: "A hyphen: subrequests have no request line"
  - text: "`SUBREQUEST /footer.html`"
explain: "`$uri` tells the two lines apart."
```

```task
id: al-shop-log
title: A log for the shop
goal: |
  Write `/etc/nginx/conf.d/shop.conf`: a server on port 80 for `shop.example.test` that answers every request with `shop` and a newline (status 200), and

  - logs its requests to `/var/log/nginx/shop.log` in a format named `shop` that is exactly `$remote_addr $status "$request" $body_bytes_sent`;
  - does not log them to the shared `/var/log/nginx/access.log`;
  - does not log requests for `/health` anywhere.

  Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/shop.conf /etc/nginx/conf.d/combined.conf /etc/nginx/conf.d/a-early.conf /etc/nginx/conf.d/z-format.conf
  sudo nginx -s reload
hints:
  - "`log_format shop '$remote_addr $status \"$request\" $body_bytes_sent';` at the top of the file, outside the server."
  - "An `access_log` in the server replaces the shared one; `access_log off;` in `location = /health` hides that one."
  - "`return 200 \"shop\\n\";` answers every request."
checks:
  - name: A request is logged in the shop format
    run: |
      curl -sS -m 5 -o /dev/null http://shop.example.test/check-one 2>&1
      tail -n 1 /var/log/nginx/shop.log 2>&1
    match: '127\.0\.0\.1 200 "GET /check-one HTTP/1\.1" 5'
    within: 30
  - name: It is in shop.log and not in access.log
    run: |
      p=/two-$$
      curl -sS -m 5 -o /dev/null "http://shop.example.test$p" 2>&1
      echo "shop.log $(grep -c "GET $p " /var/log/nginx/shop.log) access.log $(grep -c "GET $p " /var/log/nginx/access.log)"
    expect: shop.log 1 access.log 0
  - name: /health is logged nowhere
    run: |
      b=$(cat /var/log/nginx/shop.log /var/log/nginx/access.log 2>/dev/null | grep -c 'GET /health')
      curl -sS -m 5 http://shop.example.test/health 2>&1
      a=$(cat /var/log/nginx/shop.log /var/log/nginx/access.log 2>/dev/null | grep -c 'GET /health')
      if [ "$a" = "$b" ]; then echo "not logged"; else echo "logged $((a - b)) time(s)"; fi
    expect: |
      shop
      not logged
solution: |
  sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
  log_format  shop  '$remote_addr $status "$request" $body_bytes_sent';

  server {
      listen        80;
      server_name   shop.example.test;
      access_log    /var/log/nginx/shop.log  shop;
      default_type  text/plain;

      location / {
          return  200 "shop\n";
      }
      location = /health {
          access_log  off;
          return      200 "shop\n";
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: al-parts
title: Log the parts of a page
goal: |
  The setup writes a page, `~/lab/parts/index.html`, that includes `/menu.html` and `/footer.html` with SSI, and `/etc/nginx/conf.d/parts.conf`, a server for `admin.example.test` that serves it and logs to `/var/log/nginx/parts.log` in the format `parts`, `"$request" $uri $status`. Only the page is logged now. Make each request for `/` also log the two subrequests, in `parts.log`, and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/example.conf /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/combined.conf /etc/nginx/conf.d/a-early.conf /etc/nginx/conf.d/z-format.conf
  mkdir -p /home/learner/lab/parts
  printf '<!--# include virtual="/menu.html" -->\n<p>body</p>\n<!--# include virtual="/footer.html" -->\n' > /home/learner/lab/parts/index.html
  printf '<p>menu</p>\n' > /home/learner/lab/parts/menu.html
  printf '<p>footer</p>\n' > /home/learner/lab/parts/footer.html
  sudo tee /etc/nginx/conf.d/parts.conf > /dev/null <<'EOF'
  log_format  parts  '"$request" $uri $status';

  server {
      listen       80;
      server_name  admin.example.test;
      root         /home/learner/lab/parts;
      ssi          on;
      access_log   /var/log/nginx/parts.log  parts;
  }
  EOF
  sudo nginx -t -q && sudo nginx -s reload
hints:
  - "Subrequests are logged only with `log_subrequest on;`, in the server or the location they run in."
checks:
  - name: The page still includes both parts
    run: curl -sS -m 5 http://admin.example.test/ 2>&1 | grep -c -e menu -e footer
    expect: "2"
  - name: One request for / logs the page and both subrequests
    run: |
      n() { c=$(grep -c "\"GET / HTTP/1.1\" $1 200" /var/log/nginx/parts.log 2>/dev/null); echo "${c:-0}"; }
      m=$(n /menu.html); f=$(n /footer.html); p=$(n /index.html)
      curl -sS -m 5 -o /dev/null http://admin.example.test/ 2>&1
      echo "menu $(( $(n /menu.html) - m )) footer $(( $(n /footer.html) - f )) page $(( $(n /index.html) - p ))"
    expect: menu 1 footer 1 page 1
    within: 30
solution: |
  sudo sed -i 's|^    ssi          on;|&\n    log_subrequest  on;|' /etc/nginx/conf.d/parts.conf
  sudo nginx -t && sudo nginx -s reload
```
