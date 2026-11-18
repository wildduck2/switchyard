---
id: the-debug-log
title: "The debug log"
summary: "The debug level writes every step nginx takes for a connection, but only a binary built with --with-debug has the code that writes it, and nginx.org's packages ship one, nginx-debug. See what the stock binary does with debug, follow one request through a debug log by its connection number, debug only chosen clients with debug_connection, keep the log in a memory buffer, and run the system nginx as nginx-debug and back. Then compare how Apache httpd, HAProxy, Caddy, Traefik and Envoy log."
minutes: 40
objectives:
  - "Tell the stock binary from `nginx-debug` with `-V`, and say what the `debug` level, `debug_connection` and `memory:` do on each"
  - "Run a private `nginx-debug` and follow one request through the debug log by its connection number"
  - "Debug only chosen clients with `debug_connection`, and know why redefining `error_log` without `debug` turns debugging off"
  - "Log to a cyclic memory buffer with `error_log memory:size debug`, and say how it is read"
  - "Switch the system nginx to `nginx-debug` and back"
  - "Compare logging in Apache httpd, HAProxy, Caddy, Traefik and Envoy with nginx's"
sources:
  - title: "nginx: A debugging log"
    url: https://nginx.org/en/docs/debugging_log.html
  - title: "nginx: debug_connection"
    url: https://nginx.org/en/docs/ngx_core_module.html#debug_connection
  - title: "nginx: error_log"
    url: https://nginx.org/en/docs/ngx_core_module.html#error_log
  - title: "nginx source: src/event/ngx_event.c (debug_connection)"
    url: https://github.com/nginx/nginx/blob/master/src/event/ngx_event.c
  - title: "Apache HTTP Server: Log Files"
    url: https://httpd.apache.org/docs/2.4/logs.html
  - title: "Apache HTTP Server: mod_log_config"
    url: https://httpd.apache.org/docs/2.4/mod/mod_log_config.html
  - title: "Apache HTTP Server: ErrorLog"
    url: https://httpd.apache.org/docs/2.4/mod/core.html#errorlog
  - title: "HAProxy 3.2 Management Guide (logging)"
    url: https://docs.haproxy.org/3.2/management.html
  - title: "HAProxy: Introduction to HAProxy Logging"
    url: https://www.haproxy.com/blog/introduction-to-haproxy-logging
  - title: "HAProxy: Encoding HAProxy logs in machine-readable JSON or CBOR"
    url: https://www.haproxy.com/blog/encoding-haproxy-logs-in-machine-readable-json-or-cbor
  - title: "Caddy: the log directive"
    url: https://caddyserver.com/docs/caddyfile/directives/log
  - title: "Caddy: How logging works"
    url: https://caddyserver.com/docs/logging
  - title: "Traefik: Logs and access logs"
    url: https://doc.traefik.io/traefik/reference/install-configuration/observability/logs-and-accesslogs/
  - title: "Envoy: Access logging (configuration)"
    url: https://www.envoyproxy.io/docs/envoy/latest/configuration/observability/access_log/usage
  - title: "Envoy: Access logging (architecture overview)"
    url: https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/observability/access_logging
  - title: "Envoy: Administration interface"
    url: https://www.envoyproxy.io/docs/envoy/latest/operations/admin
---

## Two binaries

The `debug` level is the most detailed of the eight: a line for every event, every phase, every header and every buffer. The code that writes those lines is compiled in only with `--with-debug`, because checking for them costs a little on every step even when nothing is logged. [A debugging log](https://nginx.org/en/docs/debugging_log.html) says it first: "To enable a debugging log, nginx needs to be configured to support debugging during the build". nginx.org's packages build nginx twice and ship both: "Pre-built Linux packages provide out-of-the-box support for debugging log with the `nginx-debug` binary (1.9.8)".

```console runnable
$ ls -l /usr/sbin/nginx /usr/sbin/nginx-debug; nginx -V 2>&1 | grep -c -- '--with-debug'; nginx-debug -V 2>&1 | grep -o -- '--with-debug'
-rwxr-xr-x 1 root root 1612344 Oct 21 15:00 /usr/sbin/nginx
-rwxr-xr-x 1 root root 1722536 Oct 21 15:00 /usr/sbin/nginx-debug
0
--with-debug
```
<!-- capture: the two sizes, and --with-debug in nginx-debug's configure arguments only -->

The same version and the same configure arguments, plus `--with-debug`, in a binary a little larger. The lab runs `/usr/sbin/nginx`.

## What the stock binary does with debug

Three things change with the binary. First, the `debug` level is accepted, and writes nothing at debug:

```sh runnable
sudo tee /etc/nginx/conf.d/example.conf > /dev/null <<'EOF'
server {
    listen        80;
    server_name   example.test;
    default_type  text/plain;
    error_log     /var/log/nginx/example.debug.log  debug;
    return        200 "hello\n";
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://example.test/ 2>/dev/null | grep -qx hello || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; i=0; until [ -s /var/log/nginx/example.debug.log ] || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep -c '\[debug\]' /var/log/nginx/example.debug.log; tail -n 1 /var/log/nginx/example.debug.log
0
2026/11/16 11:10:00 [info] 1301#1301: *7 client 127.0.0.1 closed keepalive connection
```
<!-- capture: no debug lines, and the info line the request left -->

`nginx -t` passed and the log is at its most detailed, yet it holds only an `info` line: the level lets everything through, and the stock binary has no debug messages to send. That is the trap: a `debug` that looks set and logs nothing. Second, `debug_connection` is accepted with a warning and ignored:

```console runnable
$ sudo sed -i 's/^events {$/events {\n    debug_connection 127.0.0.2;/' /etc/nginx/nginx.conf; sudo nginx -t 2>&1 | head -n 1; sudo sed -i '/debug_connection/d' /etc/nginx/nginx.conf
nginx: [warn] "debug_connection" is ignored, you need to rebuild nginx using --with-debug option to enable it in /etc/nginx/nginx.conf:10
```
<!-- capture: the warning and its line number -->

The first `sed` adds the line inside `events` (GNU `sed` turns `\n` in a replacement into a newline), and the second takes it out again. Third, `memory:` is refused outright, which the section on it shows.

## A private nginx-debug

A debug log of the system nginx would mix in everything else the node does. A private nginx, as in [[installing-and-running]], run with `nginx-debug`, has the log to itself:

```console runnable
$ mkdir -p ~/lab/dbg/logs ~/lab/dbg/temp ~/lab/dbg/html; echo hello > ~/lab/dbg/html/index.html
```

```sh runnable
tee ~/lab/dbg/nginx.conf > /dev/null <<'EOF'
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log  debug;

events {
    worker_connections  64;
}

http {
    default_type  text/plain;
    log_format    conn  '$connection $remote_addr "$request" $status';
    access_log    logs/access.log  conn;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen  127.0.0.1:8092;
        root    html;

        location / {
        }
        location /api/ {
            return  200 "api\n";
        }
    }
}
EOF
```

```console runnable
$ nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/api/ || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; wc -l < ~/lab/dbg/logs/error.log
731
```
<!-- capture: the line count after start-up and one request (it varies) -->

Hundreds of lines already, for a start and one request: reading the configuration, allocating, opening the sockets, starting the worker, its timers and events. To see one request alone, empty the log first, then make the request and find its connection number in the access log:

```console runnable
$ : > ~/lab/dbg/logs/error.log; curl -sS -m 10 http://127.0.0.1:8092/; i=0; until grep -q '"GET / ' ~/lab/dbg/logs/access.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; c=$(grep '"GET / ' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1); i=0; until grep -q "\*$c close http connection" ~/lab/dbg/logs/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; echo "connection $c: $(grep -c " \*$c " ~/lab/dbg/logs/error.log) of $(wc -l < ~/lab/dbg/logs/error.log) lines"
hello
connection 2: 132 of 151 lines
```
<!-- capture: the connection number and the two counts (they vary) -->

`: >` empties the file; nginx appends, so the next line goes to the start of the empty file. About a hundred and thirty lines for one request for a small file, all marked with its connection, `*2`. The rest belong to no connection: the listening socket's events and the worker's timers. A few of the lines, the request's path through nginx:

```console runnable
$ grep -E " \*$c (accept:|http request line|http header:|test location|using configuration|open index|http filename|HTTP/1\.1 [0-9]|http finalize request|http log handler|client .* closed keepalive|close http connection)" ~/lab/dbg/logs/error.log | cut -d ' ' -f 5-
*2 accept: 127.0.0.1:51734 fd:3
*2 http request line: "GET / HTTP/1.1"
*2 http header: "Host: 127.0.0.1:8092"
*2 http header: "User-Agent: curl/8.18.0"
*2 http header: "Accept: */*"
*2 test location: "/"
*2 test location: "api/"
*2 using configuration "/"
*2 open index "/home/learner/lab/dbg/html/index.html"
*2 test location: "/"
*2 test location: "api/"
*2 using configuration "/"
*2 http filename: "/home/learner/lab/dbg/html/index.html"
*2 HTTP/1.1 200 OK
*2 http finalize request: 0, "/index.html?" a:1, c:1
*2 http log handler
*2 client 127.0.0.1 closed keepalive connection
*2 close http connection: 3
```
<!-- capture: the selected lines; the order of the test location lines depends on nginx's location tree -->

`cut -d ' ' -f 5-` drops the date, time, level and PIDs. Read top to bottom, it is the request's whole life:

- **`accept: 127.0.0.1:51734 fd:3`**: the worker accepted the connection from that client port, as file descriptor 3.
- **`http request line`** and **`http header`**: what the client sent, line by line. Every request header is here, cookies and `Authorization` included.
- **`test location`** and **`using configuration "/"`**: the location search of [[servers-and-locations]], step by step, and its result. When a request lands in the wrong location, these lines say why.
- **`open index`**: the index module found `index.html` for the directory, and did an internal redirect; so the search runs again for `/index.html`.
- **`http filename`**: the file the static module opened, root and URI joined. A wrong `root` or `alias` shows here.
- **`HTTP/1.1 200 OK`**: the start of the response header, which the debug log prints whole on the lines after it.
- **`http finalize request: 0, "/index.html?" a:1, c:1`**: the request ended with code 0 (done), for the URI and arguments after the redirect.
- **`http log handler`**: the log phase, where the access log line was written.
- **`closed keepalive connection`** and **`close http connection: 3`**: `curl` closed the connection, and the worker closed descriptor 3.

[[troubleshooting]] reads the same log for a request that goes to a back end and fails.

## One client at a time: debug_connection

On a server in service, a log of every connection at this detail is gigabytes an hour, and a slower server while it is written. [`debug_connection`](https://nginx.org/en/docs/ngx_core_module.html#debug_connection) "enables debugging log for selected client connections. Other connections will use logging level set by the error_log directive":

| Syntax | Default | Context |
| --- | --- | --- |
| `debug_connection address \| CIDR \| unix:;` | none | `events` |

It takes an IPv4 or IPv6 address or network, a host name, which is resolved when the configuration is read, or `unix:` for connections over UNIX-domain sockets. Several may be given. Every connection on this node comes from 127.0.0.1, but the whole of 127.0.0.0/8 is the loopback, and `curl --interface 127.0.0.2` makes a connection from 127.0.0.2, which is enough to tell two clients apart. The private configuration with the main log at `notice`, one client debugged, and an answer that shows when the new configuration is live:

```console runnable
$ sed -i -e 's|^error_log  logs/error.log  debug;|error_log  logs/error.log  notice;|' -e 's|^    worker_connections  64;|&\n    debug_connection    127.0.0.2;|' -e 's|return  200 "api\\n";|return  200 "api v2\\n";|' ~/lab/dbg/nginx.conf; sed -n '1,8p' ~/lab/dbg/nginx.conf
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log  notice;

events {
    worker_connections  64;
    debug_connection    127.0.0.2;
}

$ nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log -s reload; i=0; until curl -sS -m 2 http://127.0.0.1:8092/api/ 2>/dev/null | grep -qx 'api v2' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; : > ~/lab/dbg/logs/error.log; curl -sS -m 10 http://127.0.0.1:8092/api/one; curl -sS -m 10 --interface 127.0.0.2 http://127.0.0.1:8092/api/two; i=0; until grep -q 'closed keepalive' ~/lab/dbg/logs/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; tail -n 2 ~/lab/dbg/logs/access.log; grep -c '\[debug\]' ~/lab/dbg/logs/error.log; grep -c 'api/one' ~/lab/dbg/logs/error.log; grep 'http request line' ~/lab/dbg/logs/error.log | cut -d ' ' -f 5-
api v2
api v2
5 127.0.0.1 "GET /api/one HTTP/1.1" 200
6 127.0.0.2 "GET /api/two HTTP/1.1" 200
94
0
*6 http request line: "GET /api/two HTTP/1.1"
```
<!-- capture: the two clients in the access log; debug lines for the connection from 127.0.0.2 only (their count varies) -->

- The access log shows the two clients, **127.0.0.1** and **127.0.0.2**.
- The error log, at `notice`, has dozens of `[debug]` lines, all for connection 6, the one from 127.0.0.2, and **nothing for `/api/one`**: the other client was logged at `notice`, which a normal request does not reach.
- The `sed` edits are in place (`-i`) and the private file is the learner's, so no `sudo`; `\\n` in the patterns is a backslash and an `n`, as they are written in the file.

A redefinition can still turn debugging off where the level is set globally: "Note that redefining the log without also specifying the `debug` level will disable the debugging log." With `error_log /path/to/log debug;` in the main context and `error_log /path/to/log;` in a server, that server's requests are logged at `error`, the default level. `debug_connection` connections keep their debug level wherever their request goes.

## In memory

"Logging to the memory buffer on the `debug` level does not have significant impact on performance even under high load": `error_log memory:32m debug;` keeps the last 32 MB of debug lines in a ring buffer in each worker's memory, overwriting the oldest, and writes nothing to disk. It needs `--with-debug` too. The same configuration with the log in memory, tested by each binary:

```console runnable
$ sed 's|^error_log  logs/error.log  notice;|error_log  memory:32m  debug;|' ~/lab/dbg/nginx.conf > ~/lab/dbg/memory.conf; nginx -p ~/lab/dbg -c memory.conf -e logs/test.log -t; nginx-debug -p ~/lab/dbg -c memory.conf -e logs/test.log -t
nginx: [emerg] nginx was built without debug support in /home/learner/lab/dbg/memory.conf:3
nginx: configuration file /home/learner/lab/dbg/memory.conf test failed
nginx: the configuration file /home/learner/lab/dbg/memory.conf syntax is ok
nginx: configuration file /home/learner/lab/dbg/memory.conf test is successful
```
<!-- capture: the stock binary's refusal and nginx-debug's success -->

The buffer lives inside a running worker, so reading it means reading that process's memory with a debugger. The page gives a `gdb` script that walks the worker's list of logs to the memory writer and dumps the buffer to a file:

```text
set $log = ngx_cycle->log

while $log->writer != ngx_log_memory_writer
    set $log = $log->next
end

set $buf = (ngx_log_memory_buf_t *) $log->wdata
dump binary memory debug_log.txt $buf->start $buf->end
```

Attached to a worker (`gdb -p PID`) with the binary's debugging symbols, it writes `debug_log.txt`; the page has an `lldb` version too. This is the way to catch a rare problem in production: the buffer always holds the last minutes, and is read only after the problem happened. The lab node has no `gdb`, so the lesson goes no further.

## The system nginx as nginx-debug

The package's way to switch is its two service units: "`service nginx stop`" and "`service nginx-debug start`". Without systemd, it is the same by hand: stop the stock binary's master, start `nginx-debug` with the same configuration. A `debug_connection` in `events` keeps the log small:

```console runnable
$ sudo sed -i 's/^events {$/events {\n    debug_connection 127.0.0.2;/' /etc/nginx/nginx.conf; sudo nginx-debug -t; sudo nginx -s quit; i=0; while [ -e /run/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx-debug; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cat /proc/"$(cat /run/nginx.pid)"/comm
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful
nginx-debug
```
<!-- capture: the test, and the master's command name nginx-debug -->

- **`sudo nginx-debug -t`** tests with the binary that will run, which knows `debug_connection`.
- **`sudo nginx -s quit`** stops the stock master gracefully; the loop waits until it has removed its pid file. For that moment the server answered nobody. On a server in service, swap the binary with a binary upgrade instead, `USR2` and `WINCH` to a new master from `nginx-debug`, which loses no connection ([[reloads-and-upgrades]]).
- **`sudo nginx-debug`** starts the new master with the compiled-in `/etc/nginx/nginx.conf`. `/proc/PID/comm` names the program the master runs.

Now one request from each address:

```console runnable
$ curl -sS -m 10 -o /dev/null http://127.0.0.1/from-one; curl -sS -m 10 -o /dev/null --interface 127.0.0.2 http://127.0.0.1/from-two; i=0; until grep -q 'request line: "GET /from-two' /var/log/nginx/error.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done; grep -c 'from-one' /var/log/nginx/error.log; grep 'request line: "GET /from-two' /var/log/nginx/error.log | cut -d ' ' -f 3-
0
[debug] 2702#2702: *3 http request line: "GET /from-two HTTP/1.1"
```
<!-- capture: nothing for from-one; the debug line for from-two (the PIDs and the connection number vary) -->

Back to the stock binary, the same way round:

```console runnable
$ sudo sed -i '/debug_connection/d' /etc/nginx/nginx.conf; sudo nginx-debug -s quit; i=0; while [ -e /run/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done; sudo nginx; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cat /proc/"$(cat /run/nginx.pid)"/comm; nginx-debug -p ~/lab/dbg -c nginx.conf -e logs/error.log -s quit
nginx
```

The last command stops the private `nginx-debug` too.

```mistakes
- **Setting `debug` on the stock binary and trusting the silence.** It accepts the level and writes no debug lines; check `nginx -V` for `--with-debug`.
- **Debugging every connection of a busy server.** Use `debug_connection` for the client you are chasing, or `memory:`.
- **Redefining `error_log` in a server without `debug`.** That server's requests drop back to `error`.
- **Leaving a debug log on.** It is large, slower, and holds every header, cookies and credentials included; switch back when done.
- **Switching binaries with `quit` and a start on a server in service.** It drops service for a moment; use a binary upgrade.
- **Testing with `nginx -t` while `nginx-debug` runs.** The stock binary warns about `debug_connection`; test with the binary that runs.
```

## Practice

```quiz
id: dl-stock-debug
question: "`error_log /var/log/nginx/e.log debug;` on nginx.org's `/usr/sbin/nginx`. What does the log get?"
options:
  - text: "Everything from `info` up, and no debug lines: the binary was built without `--with-debug`"
    correct: true
  - text: "The full debug log"
    why: "Only `nginx-debug` has the debug code."
  - text: "Nothing: `nginx -t` refuses the level"
    why: "The level is accepted; `memory:` is what the stock binary refuses."
  - text: "Only `[debug]` lines"
explain: "`nginx -V` shows whether `--with-debug` is there."
```

```quiz
id: dl-debug-connection
question: "`events { debug_connection 192.0.2.10; }` with `error_log ... notice` on nginx-debug. What does the log hold?"
options:
  - text: "Debug lines for connections from 192.0.2.10, and `notice` and above for everyone else"
    correct: true
  - text: "Debug lines for everyone"
  - text: "Only the connections from 192.0.2.10"
    why: "Others are still logged at the main level."
  - text: "Nothing new: `debug_connection` needs the `debug` level too"
    why: "It raises the level for those connections by itself."
explain: "It is the way to debug one client on a busy server."
```

```quiz
id: dl-redefine
question: "`error_log /var/log/nginx/error.log debug;` in the main context, and a server has `error_log /var/log/nginx/shop.error.log;`. At what level are that server's requests logged?"
options:
  - text: "At `error`, the default, so no debug lines for it"
    correct: true
  - text: "At `debug`, inherited"
    why: "A redefinition without a level resets it to `error`."
  - text: "Not at all"
  - text: "At `notice`, the package's level"
explain: "\"Redefining the log without also specifying the debug level will disable the debugging log.\""
```

```quiz
id: dl-memory
question: "What is `error_log memory:32m debug;` for?"
options:
  - text: "Keeping the last 32 MB of debug lines in a ring buffer in the worker's memory, cheap enough for production, read with a debugger afterwards"
    correct: true
  - text: "Limiting the error log file to 32 MB"
  - text: "Caching log lines before writing them to disk"
    why: "Nothing is written to disk; the buffer is read from the process."
  - text: "Running the debug log on the stock binary"
    why: "It needs `--with-debug` too."
explain: "The docs give a `gdb` script that dumps the buffer to a file."
```

```task
id: dl-one-connection
title: The debug lines of one request
goal: |
  The setup writes a private nginx in `~/lab/dbg` and starts it with `nginx-debug` on `127.0.0.1:8092`, logging everything at `debug` to `~/lab/dbg/logs/error.log`; its access log, `~/lab/dbg/logs/access.log`, starts each line with `$connection`. Request `http://127.0.0.1:8092/trace-me`, then save the error log lines of that request's connection, and only those, to `~/lab/dbg/one.txt`.
setup: |
  d=/home/learner/lab/dbg
  p=$(cat $d/logs/nginx.pid 2>/dev/null)
  if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
    kill -QUIT "$p"
    i=0; while kill -0 "$p" 2>/dev/null && [ $i -lt 40 ]; do i=$((i + 1)); sleep 0.25; done
  fi
  mkdir -p $d/logs $d/temp $d/html
  echo hello > $d/html/index.html
  rm -f $d/one.txt $d/logs/error.log $d/logs/access.log
  cat > $d/nginx.conf <<'EOF'
  worker_processes  1;
  pid        logs/nginx.pid;
  error_log  logs/error.log  debug;

  events {
      worker_connections  64;
  }

  http {
      default_type  text/plain;
      log_format    conn  '$connection $remote_addr "$request" $status';
      access_log    logs/access.log  conn;

      client_body_temp_path  temp/client_body;
      proxy_temp_path        temp/proxy;
      fastcgi_temp_path      temp/fastcgi;
      uwsgi_temp_path        temp/uwsgi;
      scgi_temp_path         temp/scgi;

      server {
          listen  127.0.0.1:8092;
          root    html;
          location / {
              return  200 "traced\n";
          }
      }
  }
  EOF
  /usr/sbin/nginx-debug -p $d -c nginx.conf -e logs/error.log
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
folder: /home/learner/lab/dbg
hints:
  - "The access log line of `/trace-me` starts with its connection number, N."
  - "Its debug lines all have ` *N ` after the PIDs: `grep \" \\*$N \" ~/lab/dbg/logs/error.log > ~/lab/dbg/one.txt`."
checks:
  - name: one.txt has the request line of /trace-me
    run: |
      grep -c 'http request line: "GET /trace-me HTTP/1.1"' /home/learner/lab/dbg/one.txt 2>&1
    expect: "1"
  - name: Every line in it is from one connection
    run: |
      f=/home/learner/lab/dbg/one.txt
      echo "lines $(grep -c . $f) with a connection $(grep -c ' \*[0-9][0-9]* ' $f) connections $(grep -o ' \*[0-9][0-9]* ' $f | sort -u | wc -l)"
    match: 'lines ([1-9][0-9]+) with a connection \1 connections 1'
  - name: It is the connection that carried /trace-me
    run: |
      n=$(grep -o ' \*[0-9][0-9]* ' /home/learner/lab/dbg/one.txt | sort -u | tr -d ' *')
      if grep -q "^$n .*\"GET /trace-me " /home/learner/lab/dbg/logs/access.log; then echo "connection $n carried it"; else echo "connection $n did not carry /trace-me"; fi
    match: 'connection [0-9]+ carried it'
solution: |
  curl -sS -m 5 http://127.0.0.1:8092/trace-me
  i=0; until grep -q '"GET /trace-me ' ~/lab/dbg/logs/access.log || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
  c=$(grep '"GET /trace-me ' ~/lab/dbg/logs/access.log | tail -n 1 | cut -d ' ' -f 1)
  grep " \*$c " ~/lab/dbg/logs/error.log > ~/lab/dbg/one.txt
```

```task
id: dl-system-debug
title: Debug one client of the system nginx
goal: |
  Make the system nginx run as `nginx-debug`, with the configuration in `/etc/nginx`, so that connections from `127.0.0.2` (`curl --interface 127.0.0.2 ...`) write debug lines to `/var/log/nginx/error.log` and connections from `127.0.0.1` do not. Leave it running.
setup: |
  sudo sed -i '/debug_connection/d' /etc/nginx/nginx.conf
  sudo rm -f /etc/nginx/conf.d/example.conf
  p=$(cat /run/nginx.pid 2>/dev/null)
  if [ -n "$p" ] && [ "$(cat /proc/$p/comm 2>/dev/null)" = nginx-debug ]; then
    sudo kill -QUIT "$p"
    i=0; while [ -e /run/nginx.pid ] && [ $i -lt 40 ]; do i=$((i + 1)); sleep 0.25; done
    sudo /usr/sbin/nginx
  else
    sudo nginx -s reload
  fi
  i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1/ || [ $i -ge 40 ]; do i=$((i + 1)); sleep 0.25; done
hints:
  - "`debug_connection 127.0.0.2;` goes in the `events` block of `/etc/nginx/nginx.conf`."
  - "Stop the stock master with `sudo nginx -s quit`, wait until `/run/nginx.pid` is gone, then `sudo nginx-debug`."
checks:
  - name: The master runs nginx-debug
    run: cat /proc/"$(cat /run/nginx.pid 2>/dev/null)"/comm 2>&1
    expect: nginx-debug
    within: 15
  - name: A request from 127.0.0.2 writes debug lines
    run: |
      p=/two-$$
      curl -sS -m 5 -o /dev/null --interface 127.0.0.2 "http://127.0.0.1$p" 2>&1
      i=0; until grep -q "http request line: \"GET $p " /var/log/nginx/error.log || [ $i -ge 20 ]; do i=$((i + 1)); sleep 0.25; done
      grep -c "\[debug\] .*http request line: \"GET $p " /var/log/nginx/error.log
    expect: "1"
    within: 15
  - name: A request from 127.0.0.1 writes none
    run: |
      p=/one-$$
      curl -sS -m 5 -o /dev/null "http://127.0.0.1$p" 2>&1
      curl -sS -m 5 -o /dev/null --interface 127.0.0.2 "http://127.0.0.1/mark-$$" 2>&1
      i=0; until grep -q "GET /mark-$$ " /var/log/nginx/error.log || [ $i -ge 20 ]; do i=$((i + 1)); sleep 0.25; done
      grep -c "$p" /var/log/nginx/error.log
    expect: "0"
solution: |
  sudo sed -i 's/^events {$/events {\n    debug_connection 127.0.0.2;/' /etc/nginx/nginx.conf
  sudo nginx-debug -t
  sudo nginx -s quit
  i=0; while [ -e /run/nginx.pid ] && [ $i -lt 40 ]; do i=$((i+1)); sleep 0.25; done
  sudo nginx-debug
```

## How others do it

Every server in the comparison writes an access log and a log of its own; they differ in where the lines can go, how they are formatted, and how the files are cut.

| | Access log | Format | Where it can go | Rotation | More detail when debugging |
| --- | --- | --- | --- | --- | --- |
| **nginx** | `access_log` per `http`, `server`, `location`; `if=` | `log_format`, variables, `escape=json` | files, syslog (UDP or UNIX socket), `stderr` for the error log | `USR1` and logrotate | the `debug` level in `nginx-debug`, `debug_connection` |
| **Apache httpd** | `CustomLog` (mod_log_config), `env=` and `expr=` conditions | `LogFormat` with `%h %l %u %t "%r" %>s %b` | files, piped programs, syslog for `ErrorLog` | graceful restart and logrotate, or `rotatelogs` through a pipe | `LogLevel` per module, up to `trace8` |
| **HAProxy** | per proxy: `option httplog`, `option tcplog`, `log-format` | `%ci`, `%ST`, timers and termination state; JSON or CBOR since 3.0 | syslog over UDP or a UNIX socket, `stdout`/`stderr` since 1.9; no files | the syslog daemon's job | the log line's timers and termination flags |
| **Caddy** | `log` in a site | structured: JSON, or `console` on a terminal | `stderr` by default, `stdout`, files, network, `discard` | built in: `roll_size` 100 MiB, `roll_keep` 10, `roll_keep_for` 2160h | the global `log` option's level |
| **Traefik** | `accessLog`, off until enabled; filters by status, retries, duration | `common`, `genericCLF`, `json`; fields kept, dropped or redacted | `stdout` by default, a file, OTLP (experimental) | `USR1` reopens the access log file | `log.level`, `ERROR` by default |
| **Envoy** | `access_log` on the HTTP connection manager, the TCP proxy, listeners; filters | command operators such as `%START_TIME%` and `%RESPONSE_CODE%`, or `json_format` | files (asynchronous), `stdout`, `stderr`, gRPC, Fluentd, OpenTelemetry | `SIGUSR1` or the admin `/reopen_logs` | levels per logger, changed live with the admin `/logging` |

**Apache httpd** ([Log Files](https://httpd.apache.org/docs/2.4/logs.html), [mod_log_config](https://httpd.apache.org/docs/2.4/mod/mod_log_config.html)) is where nginx's formats come from: `combined` is Apache's Combined Log Format, `LogFormat "%h %l %u %t \"%r\" %>s %b \"%{Referer}i\" \"%{User-agent}i\"" combined`, and `CustomLog` writes it. Conditions are environment variables set by `SetEnvIf`, `CustomLog "logs/access_log" common env=!dontlog`, or an `expr=` expression. Its escaping is close to nginx's default: `\xhh` for special bytes, but "`"` and `\`, which are escaped by prepending a backslash". `ErrorLog` takes a file, a pipe or `syslog:facility`, `LogLevel` sets the detail per module (`LogLevel info rewrite:trace5`) without a second binary, and `%L` in both logs joins an error to its request. Its **piped logs** have no nginx equivalent: `CustomLog "|/usr/local/apache/bin/rotatelogs /var/log/httpd/access_log 86400" combined` hands every line to a program that rotates by itself, a program that "inherit[s] its userid", typically root. `BufferedLogs` buffers, server-wide only. [[apache-httpd-compared]] runs it.

**HAProxy** never writes a file: "For logging, HAProxy always relies on a syslog server since it does not perform any file-system access. The standard way of using it is to send logs over UDP to the log server (by default on port 514)" ([management guide](https://docs.haproxy.org/3.2/management.html)). A `log` line in `global` names the server (`log 127.0.0.1:514 local0`, `log /dev/log local0`, or `log stdout format raw local0` in a container, since 1.9), `log global` in the proxies uses it, and `option httplog` gives a line with timers for every stage of the request, the server chosen, the queue and connection counts, and a termination state saying who ended the session and how ([Introduction to HAProxy Logging](https://www.haproxy.com/blog/introduction-to-haproxy-logging)). Those fields make its log a debugging tool in itself. `log-format` writes your own, with `%ci` for the client address and the like, and since 3.0 `%{+json}o` or `%{+cbor}o` encodes it ([JSON or CBOR](https://www.haproxy.com/blog/encoding-haproxy-logs-in-machine-readable-json-or-cbor)). Rotation is the syslog daemon's job. [[haproxy-compared]] runs it.

**Caddy** ([log directive](https://caddyserver.com/docs/caddyfile/directives/log), [logging](https://caddyserver.com/docs/logging)) logs requests once a site has a `log` directive, and its logs are structured: `json` unless standard error is a terminal, when it is `console`, with fields such as `request.remote_ip`, `request.uri`, `status`, `size` and `duration`. It writes to `stderr` by default, or to `stdout`, a file, the network or nowhere, and its file output rotates by itself: 100 MiB per file, 10 files, 90 days, compressed. No logrotate, no signal. [[caddy-compared]] runs it.

**Traefik** ([logs and access logs](https://doc.traefik.io/traefik/reference/install-configuration/observability/logs-and-accesslogs/)) writes access logs once `accessLog` is enabled, "to the standard output" by default or to a `filePath`, as `common`, `genericCLF` or `json`. Its filters are nginx's `if=` as options: keep only `statusCodes` in a range, requests with `retryAttempts`, or those over `minDuration`. Fields can be kept, dropped or redacted one by one, and request headers are dropped unless asked for. "When Traefik receives a USR1 signal, it closes and opens again the access log file." Its general log is separate, at `ERROR` by default, and an experimental OTLP export sends both to an OpenTelemetry collector. [[traefik-compared]] runs it.

**Envoy** ([access logging](https://www.envoyproxy.io/docs/envoy/latest/configuration/observability/access_log/usage), [architecture](https://www.envoyproxy.io/docs/envoy/latest/intro/arch_overview/observability/access_logging)) configures access logs on the HTTP connection manager, the TCP proxy and listeners, with format strings of command operators; its default starts `[%START_TIME%] "%REQUEST_HEADER(:METHOD)% %REQUEST_HEADER(X-ENVOY-ORIGINAL-PATH?:PATH)% %PROTOCOL%" %RESPONSE_CODE% %RESPONSE_FLAGS%`, where the response flags say why a request failed. `json_format` writes "a structured access log output format". Its sinks are pluggable: files, which use "an asynchronous I/O flushing mechanism so it never blocks the main network threads", `stdout`, `stderr`, gRPC, Fluentd and OpenTelemetry. Its admin interface reopens the logs (`/reopen_logs`, "similar to SIGUSR1 handling") and changes log levels while it runs (`/logging`), where nginx needs a reload or another binary ([admin](https://www.envoyproxy.io/docs/envoy/latest/operations/admin)). [[envoy-compared]] runs it.

Managed load balancers and CDNs write their access logs into the provider's storage or stream them to a collector you name, in formats you cannot change much; [[cdns-and-cloud-load-balancers]] compares them.

When you would pick it, for logging:

- **nginx** when you want any format, JSON among them, to files or syslog, filtered per request with `if=`, at almost no cost, and a debug log for one client when something is wrong.
- **Apache httpd** when per-module log levels or handing every line to a program of your own (piped logs) is what you need.
- **HAProxy** when a syslog pipeline is already there and you want the most detailed timing and termination state per request.
- **Caddy** when you want structured logs and their rotation with nothing else to set up.
- **Traefik** when logs go to `stdout` on a container platform, with status and duration filters built in.
- **Envoy** when logs go to a gRPC or OpenTelemetry collector, and levels must change without a restart.

```quiz
id: dl-haproxy
question: "Where does HAProxy write its log files?"
options:
  - text: "Nowhere: it sends its logs to a syslog server, or to `stdout`/`stderr`, and does no file-system access"
    correct: true
  - text: "In `/var/log/haproxy/` by default"
    why: "That file is what an rsyslog rule makes of HAProxy's messages."
  - text: "In a ring of files it rotates itself"
    why: "That is Caddy."
  - text: "In the same file as nginx"
explain: "Rotation is then the syslog daemon's job."
```
