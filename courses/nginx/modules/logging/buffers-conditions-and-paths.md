---
id: buffers-conditions-and-paths
title: "Buffers, conditions and log paths"
summary: "The parameters after a format change how and whether a line is written. Buffer lines in memory with buffer and flush, compress them with gzip, and read the errors nginx -t gives for each; log only some requests with if= and a map, or a sample of them with split_clients; write a log per host with variables in the path, and keep those files open with open_log_file_cache; log TCP sessions with the stream log module; and see what NGINX Plus's session log adds."
minutes: 40
objectives:
  - "Buffer the access log with `buffer=` and `flush=`, and say when buffered lines reach the disk"
  - "Write a compressed log with `gzip` and read it while nginx writes it"
  - "Read the errors `nginx -t` gives for `flush` without a buffer, buffered logs with variables in the name and one file with two buffers"
  - "Log on a condition with `if=` and a `map`, and a sample of the requests with `split_clients`"
  - "Write a log per host with variables in the path, and say what the worker user, the root directory and `open_log_file_cache` have to do with it"
  - "Log TCP sessions with the stream module's `access_log` and `log_format`"
  - "Say what NGINX Plus's session log does, and how to get the same from an open-source log"
sources:
  - title: "nginx: access_log"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html#access_log
  - title: "nginx: open_log_file_cache"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html#open_log_file_cache
  - title: "nginx: Module ngx_stream_log_module"
    url: https://nginx.org/en/docs/stream/ngx_stream_log_module.html
  - title: "nginx: Module ngx_http_session_log_module (NGINX Plus)"
    url: https://nginx.org/en/docs/http/ngx_http_session_log_module.html
  - title: "nginx: ngx_stream_core_module, embedded variables"
    url: https://nginx.org/en/docs/stream/ngx_stream_core_module.html#variables
  - title: "nginx source: ngx_http_log_module.c (buffers, conditions and script paths)"
    url: https://github.com/nginx/nginx/blob/master/src/http/modules/ngx_http_log_module.c
  - title: "nginx CHANGES (1.31.7: CVE-2026-93479)"
    url: https://nginx.org/en/CHANGES
---

## Buffered writes

Without parameters, every line is one `write()` to the file as the request ends. On a busy server that is many small system calls a second, and `access_log` can collect lines in memory first:

| Parameter | What it does |
| --- | --- |
| `buffer=size` | Keep lines in a buffer of this size, one per log file in each worker, and write them together. |
| `flush=time` (1.3.10) | Write the buffer when its oldest line is this old, even if it is not full. |
| `gzip[=level]` (1.3.10) | Buffer, and compress each buffer with gzip at level 1 (fastest) to 9 (smallest) before writing it; 1 if no level is given, and a 64K buffer if there is no `buffer=`. |
| `if=condition` (1.7.0) | Skip the request if the condition is `0` or empty. |

"When buffering is enabled, the data will be written to the file: if the next log line does not fit into the buffer; if the buffered data is older than specified by the `flush` parameter; when a worker process is re-opening log files or is shutting down." And a note: "The buffer size must not exceed the size of an atomic write to a disk file." Several workers append to the same file, each with its own buffer; a write that the kernel does in one piece cannot be cut in two by another worker's, so the lines stay whole. Keep buffers in the tens of kilobytes.

One server, three logs of the same requests: buffered with a flush time, buffered without one, and compressed:

```sh runnable
sudo tee /etc/nginx/conf.d/static.conf > /dev/null <<'EOF'
server {
    listen        80;
    server_name   static.example.test;
    root          /usr/share/nginx/html;
    access_log    /var/log/nginx/buffered.log   main  buffer=32k  flush=3s;
    access_log    /var/log/nginx/held.log       main  buffer=32k;
    access_log    /var/log/nginx/static.log.gz  main  gzip=4  flush=3s;

    location = /probe {
        default_type  text/plain;
        return        200 "static\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://static.example.test/probe 2>/dev/null | grep -qx static || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null http://static.example.test/; wc -l /var/log/nginx/buffered.log /var/log/nginx/held.log; i=0; until [ "$(wc -l < /var/log/nginx/buffered.log)" -ge 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; echo "about $((i / 4)) s later:"; wc -l /var/log/nginx/buffered.log /var/log/nginx/held.log
0 /var/log/nginx/buffered.log
0 /var/log/nginx/held.log
0 total
about 2 s later:
2 /var/log/nginx/buffered.log
0 /var/log/nginx/held.log
2 total
```
<!-- capture: both files empty right after the request; buffered.log with the probe and the request a few seconds later (the wait varies, under 3 s); held.log still empty -->

- The wait loop's last request, `/probe`, and the request for `/` are in memory: **both files are empty** right after the response came back.
- **`flush=3s`** starts its clock with the first line in the buffer, the probe's. Three seconds after it, the worker wrote both lines to `buffered.log` in one write.
- **`held.log`**, buffered without `flush`, is still empty, and on a quiet server it would stay that way until 32 kilobytes of lines had piled up. Lines that sit in memory are lost if the worker dies, and are late for anyone watching the file with `tail -f`.

A reopen is one of the three moments that write a buffer:

```console runnable
$ sudo nginx -s reopen; i=0; until [ "$(wc -l < /var/log/nginx/held.log)" -ge 2 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; cat /var/log/nginx/held.log
127.0.0.1 - - [16/Nov/2026:10:20:00 +0000] "GET /probe HTTP/1.1" 200 7 "-" "curl/8.18.0" "-"
127.0.0.1 - - [16/Nov/2026:10:20:00 +0000] "GET / HTTP/1.1" 200 615 "-" "curl/8.18.0" "-"
```

Before a worker reopens its files, it flushes what it holds, so a rotation never loses buffered lines; the lesson on rotation shows where they land. A reload flushes too, since the old workers shut down. With several workers, each flushes its own buffer at its own time, so **the lines of a buffered log are not in time order**: sort by the time field when it matters.

The compressed log:

```console runnable
$ file /var/log/nginx/static.log.gz; zcat /var/log/nginx/static.log.gz | tail -n 1
/var/log/nginx/static.log.gz: gzip compressed data, from Unix, original size modulo 2^32 182
127.0.0.1 - - [16/Nov/2026:10:20:00 +0000] "GET / HTTP/1.1" 200 615 "-" "curl/8.18.0" "-"
```
<!-- capture: file's description of the gzip data (its details vary with the level and the size) -->

Each buffer is written as a gzip member of its own, so "the log file can be decompressed or read by `zcat` at any time", even while nginx goes on adding members. The name is up to you; `.gz` only tells tools what is inside. Compression costs CPU in the workers, at the moment of the write; most servers write plain logs and let logrotate compress the old ones. "For gzip compression to work, nginx must be built with the zlib library", which nginx.org's packages are.

## What nginx -t refuses

Three mistakes, each tested in a small server of its own:

```console runnable
$ for t in 'access_log /var/log/nginx/x.log main flush=5s;' 'access_log /var/log/nginx/$host.log main buffer=32k;' 'access_log /var/log/nginx/x.log main buffer=8k; access_log /var/log/nginx/x.log main buffer=16k;'; do printf 'server { listen 80; server_name t.test; %s }\n' "$t" | sudo tee /etc/nginx/conf.d/t.conf > /dev/null; sudo nginx -t 2>&1 | head -n 1; done; sudo rm /etc/nginx/conf.d/t.conf
nginx: [emerg] no buffer is defined for access_log "/var/log/nginx/x.log" in /etc/nginx/conf.d/t.conf:1
nginx: [emerg] buffered logs cannot have variables in name in /etc/nginx/conf.d/t.conf:1
nginx: [emerg] access_log "/var/log/nginx/x.log" already defined with conflicting parameters in /etc/nginx/conf.d/t.conf:1
```
<!-- capture: the three messages -->

- **`flush=` alone**: there is nothing to flush without `buffer=` or `gzip`.
- **A buffered log with a variable in its path**: such a file is opened for each line, so there is no one file to keep a buffer for. The docs put it as "buffered writes do not work".
- **One file, two buffers**: nginx opens each file once, and a buffer belongs to the file, so every buffered `access_log` naming the same file must give it the same `buffer`, `flush` and `gzip`.

## Logging on a condition

"The `if` parameter (1.7.0) enables conditional logging. A request will not be logged if the `condition` evaluates to `0` or an empty string." The condition is usually a variable from a `map` ([[variables-and-maps]]), and since a map is computed when it is first read, which for a log is the moment the line is written, it can look at `$status`, `$request_time` and anything else that is only known at the end. Three logs for one server:

```console runnable
$ mkdir -p ~/lab/files; head -c 2000 /dev/zero | tr '\0' x > ~/lab/files/2k.txt
```

```sh runnable
sudo tee /etc/nginx/conf.d/cond.conf > /dev/null <<'EOF'
map $status $loggable {
    ~^[23]   0;
    default  1;
}

split_clients $request_id $sampled {
    10%  1;
    *    0;
}

map $request_time $slow {
    ~^0\.[0-4]  0;
    default     1;
}

server {
    listen        80;
    server_name   shop.example.test;
    root          /usr/share/nginx/html;
    access_log    /var/log/nginx/shop-errors.log  main  if=$loggable;
    access_log    /var/log/nginx/shop-sample.log  main  if=$sampled;
    access_log    /var/log/nginx/shop-slow.log    main  if=$slow;

    location /files/ {
        alias       /home/learner/lab/files/;
        limit_rate  1k;
    }
    location = /probe {
        default_type  text/plain;
        return        200 "shop\n";
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -sS -m 2 http://shop.example.test/probe 2>/dev/null | grep -qx shop || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done

$ ab -q -n 200 -c 4 http://shop.example.test/ > /dev/null; curl -sS -m 10 -o /dev/null http://shop.example.test/nope; curl -sS -m 10 -o /dev/null http://shop.example.test/files/2k.txt; wc -l /var/log/nginx/shop-*.log; cut -d '"' -f 2,3 /var/log/nginx/shop-errors.log /var/log/nginx/shop-slow.log
  1 /var/log/nginx/shop-errors.log
 21 /var/log/nginx/shop-sample.log
  1 /var/log/nginx/shop-slow.log
 23 total
GET /nope HTTP/1.1" 404 153 
GET /files/2k.txt HTTP/1.1" 200 2000 
```
<!-- capture: one line in errors and one in slow, exactly; the sample's count varies around 20 -->

- **`shop-errors.log`**, `if=$loggable`, is the docs' own example: the map gives `0` for every status that starts with 2 or 3, and `1` otherwise, so only the 404 is there. An error log of the access kind, small enough to read.
- **`shop-sample.log`**, `if=$sampled`: `split_clients` hashes `$request_id`, which is random for every request, and puts 10% of the hashes in `1`, so about one request in ten is logged. The count differs each run. Sampling keeps the shape of the traffic, which statuses and how often, at a tenth of the disk; it cannot find one request.
- **`shop-slow.log`**, `if=$slow`: `$request_time` is a string such as `0.003`, and the map's regular expression keeps the ones below half a second out. The download took about two seconds at 1k a second.
- `ab -q -n 200 -c 4`, ApacheBench, sent 200 requests for `/`, four at a time, quietly; then one request for a page that does not exist and one for the slow file. `cut -d '"' -f 2,3` keeps the request line and what follows it.

`if=` is a parameter of `access_log`, not the `if` directive of the rewrite module; it never changes how the request is handled. `access_log off` is the unconditional form.

## Variables in the path

"The file path can contain variables (0.7.6+)", for a log per host, per day or per anything else. A server for two names, with `$host` in the path:

```sh runnable
sudo tee /etc/nginx/conf.d/hosts.conf > /dev/null <<'EOF'
server {
    listen        80;
    server_name   example.test www.example.test;
    root          /usr/share/nginx/html;
    access_log    /var/log/nginx/$host.log  main;
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until grep -q 'example.test.log' /var/log/nginx/error.log || [ $i -ge 40 ]; do curl -sS -m 2 -o /dev/null http://example.test/; i=$((i+1)); sleep 0.25; done; grep 'example.test.log' /var/log/nginx/error.log | tail -n 1; ls /var/log/nginx
2026/11/16 10:25:00 [crit] 1301#1301: *40 open() "/var/log/nginx/example.test.log" failed (13: Permission denied) while logging request, client: 127.0.0.1, server: example.test, request: "GET / HTTP/1.1", host: "example.test"
access.log  buffered.log  error.log  held.log  shop-errors.log  shop-sample.log  shop-slow.log  static.log.gz
```
<!-- capture: the crit line, "while logging request" -->

The docs list the constraints, and this is the first: "the user whose credentials are used by worker processes should have permissions to create files in a directory with such logs". A file with a fixed name is opened by the master, as root; a file whose name depends on the request can only be opened when the request ends, by the worker, which runs as `nginx` and cannot create files in `/var/log/nginx`, root's. The line is lost, and the error log says so at `crit`. A directory of the worker's own:

```console runnable
$ sudo install -d -o nginx -g adm -m 750 /var/log/nginx/hosts; sudo sed -i 's|/var/log/nginx/$host.log|/var/log/nginx/hosts/$host.log|' /etc/nginx/conf.d/hosts.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until [ -s /var/log/nginx/hosts/www.example.test.log ] || [ $i -ge 40 ]; do curl -sS -m 2 -o /dev/null http://www.example.test/; i=$((i+1)); sleep 0.25; done; curl -sS -m 10 -o /dev/null http://example.test/; ls -l /var/log/nginx/hosts
total 8
-rw-r--r-- 1 nginx nginx 93 Nov 16 10:26 example.test.log
-rw-r--r-- 1 nginx nginx 93 Nov 16 10:26 www.example.test.log
```
<!-- capture: the two files, created by the worker: owner and group nginx, mode 644 -->

`install -d -o nginx -g adm -m 750` makes the directory, owned by `nginx` so its workers can create files, with the group `adm`, so the learner can read them. The files belong to `nginx`, because the worker made them.

The other constraints:

- **"The file is opened and closed for each log write"**, which costs two system calls a request more than a fixed file, unless `open_log_file_cache` keeps it open (below).
- **"During each log write the existence of the request's root directory is checked, and if it does not exist the log is not created. It is thus a good idea to specify both root and `access_log` on the same configuration level."** A server without `root` has the compiled-in one, `/etc/nginx/html` in nginx.org's packages, which does not exist; its requests would log `testing "/etc/nginx/html" existence failed` and no line. This server sets `root` beside `access_log`.
- **`$host` comes from the client.** nginx checks it (no slashes, no `..`), but every distinct name in a `Host` header makes a file. Put a variable path only in a server whose `server_name` limits the names, or map the host to a short list (`map $host $site { default other; example.test example; }`). The default server, which answers any name, should log to a fixed file.

Values from the client end up in log lines and log paths, which is why the code that builds them matters: 1.31.7 and 1.30.6 fixed "a buffer overflow ... while evaluating string expressions with variables, which affected the document root calculation and request logging in the http and stream modules" (CVE-2026-93479), present since 1.31.2 and 1.30.0. The lab's 1.31.8 has the fix; [[hardening-nginx]] covers keeping up with such releases.

## open_log_file_cache

[`open_log_file_cache`](https://nginx.org/en/docs/http/ngx_http_log_module.html#open_log_file_cache) "defines a cache that stores the file descriptors of frequently used logs whose names contain variables":

| Syntax | Default | Context |
| --- | --- | --- |
| `open_log_file_cache max=N [inactive=time] [min_uses=N] [valid=time];` `open_log_file_cache off;` | `open_log_file_cache off;` | `http`, `server`, `location` |

- **`max`**: how many descriptors to keep; when the cache is full, the least recently used is closed.
- **`inactive`**: close a descriptor not used for this long; 10 seconds by default.
- **`min_uses`**: how many writes within `inactive` it takes for a descriptor to stay open; 1 by default.
- **`valid`**: how often to check "that the file still exists with the same name"; 60 seconds by default. Until then, a worker goes on writing to a file that has been renamed or deleted, so a rotation of these logs takes up to `valid` to take effect.

Each worker has its own cache. Without one, no worker holds the per-host files open between requests; with one, they do:

```console runnable
$ open_logs() { for w in $(pgrep -P "$(cat /run/nginx.pid)"); do sudo ls -l /proc/$w/fd; done | grep -o '/var/log/nginx/hosts/.*' | sort -u | grep .; }; open_logs || echo "none open"
none open

$ grep -q open_log_file_cache /etc/nginx/conf.d/hosts.conf || sudo sed -i 's|^    access_log    /var/log/nginx/hosts/$host.log  main;|&\n    open_log_file_cache  max=100 inactive=1m;|' /etc/nginx/conf.d/hosts.conf; sudo nginx -t -q && sudo nginx -s reload; i=0; until open_logs | grep -q www || [ $i -ge 40 ]; do curl -sS -m 2 -o /dev/null http://www.example.test/; i=$((i+1)); sleep 0.25; done; open_logs
/var/log/nginx/hosts/www.example.test.log
```
<!-- capture: none open, then the file held open by a worker after the reload -->

`open_logs` is a shell function: for each worker, the children of the master in `pgrep -P`, it lists the open descriptors with `sudo ls -l /proc/PID/fd` (the workers are `nginx`'s, so reading them needs root) and keeps the paths under `hosts/`. The loop sends requests until a worker holds the file, which is also how it waits for the new workers.

## TCP and UDP sessions

The stream module has its own log module, [`ngx_stream_log_module`](https://nginx.org/en/docs/stream/ngx_stream_log_module.html) (1.11.4), which "writes session logs in the specified format": one line per TCP connection or UDP session, when it ends. Its directives are the http ones with three differences:

| Directive | Syntax | Default | Context |
| --- | --- | --- | --- |
| [`access_log`](https://nginx.org/en/docs/stream/ngx_stream_log_module.html#access_log) | `access_log path format [buffer=size] [gzip[=level]] [flush=time] [if=condition];` `access_log off;` | `access_log off;` | `stream`, `server` |
| [`log_format`](https://nginx.org/en/docs/stream/ngx_stream_log_module.html#log_format) | `log_format name [escape=default\|json\|none] string ...;` | none | `stream` |
| [`open_log_file_cache`](https://nginx.org/en/docs/stream/ngx_stream_log_module.html#open_log_file_cache) | the same as in http | `open_log_file_cache off;` | `stream`, `server` |

- **There is no log by default**: `access_log off`.
- **There is no `combined`**: a format has to be named in every `access_log`, and defined first.
- The variables are the stream module's: `$protocol` (`TCP` or `UDP`), `$status`, `$bytes_sent` and `$bytes_received` (to and from the client), `$session_time`, and the `$upstream_` ones.

`stream` is a block of the main context, beside `http`, so it cannot go in `conf.d/`, which is included inside `http`. This adds one to the end of `nginx.conf` (the reset between lessons puts the file back), unless `grep` finds one there already, so a second run does not add a second. [[stream-tcp-and-udp]] teaches stream proxying; here one server forwards to the lab's TCP echo server, and one to a port where nothing listens:

```console runnable
$ nlab tcp 1
tcp1 on tcp://127.0.0.1:9101
```

```sh runnable
grep -q '^stream {' /etc/nginx/nginx.conf || sudo tee -a /etc/nginx/nginx.conf > /dev/null <<'EOF'

stream {
    log_format  session  '$remote_addr [$time_local] $protocol $status '
                         '$bytes_sent $bytes_received $session_time "$upstream_addr"';
    access_log  /var/log/nginx/stream.log  session;

    server {
        listen      127.0.0.1:9100;
        proxy_pass  127.0.0.1:9101;
    }
    server {
        listen      127.0.0.1:9109;
        proxy_pass  127.0.0.1:9108;
    }
}
EOF
```

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until ss -Hltn 'sport = :9100' | grep -q . || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 9100; printf 'hello\n' | nc -q 1 -w 5 127.0.0.1 9109; tail -n 2 /var/log/nginx/stream.log
tcp1: hello
127.0.0.1 [16/Nov/2026:10:30:01 +0000] TCP 200 12 6 1.002 "127.0.0.1:9101"
127.0.0.1 [16/Nov/2026:10:30:01 +0000] TCP 502 0 0 0.000 "127.0.0.1:9108"
```
<!-- capture: the echo, the 200 session (12 bytes back, 6 in, about 1 s) and the 502 one -->

- `nc -q 1` sends `hello`, waits a second after the end of its input for the answer, and closes. The echo server answered `tcp1: hello`.
- **`TCP 200 12 6 1.002`**: the session ended normally (200), 12 bytes went to the client (`tcp1: hello` and a newline) and 6 came from it, over about a second, the time `nc` waited.
- **`TCP 502 0 0`**: nginx could not connect to `127.0.0.1:9108`, and closed the client's connection. The stream `$status` borrows HTTP's numbers: 200 for a session that completed, 400 for client data that could not be parsed, 403 for access denied, 500 for an internal error, 502 when no upstream could be reached, 503 when a limit refused it.

## Sessions instead of requests (NGINX Plus)

[`ngx_http_session_log_module`](https://nginx.org/en/docs/http/ngx_http_session_log_module.html) "enables logging sessions (that is, aggregates of multiple HTTP requests) instead of individual HTTP requests". It is part of NGINX Plus, not of open-source nginx, and is named here so you know what it is:

```nginx
session_log_zone /path/to/log format=combined
                 zone=one:1m timeout=30s
                 md5=$binary_remote_addr$http_user_agent;

location /media/ {
    session_log one;
}
```

- **`session_log_zone path zone=name:size [format=format] [timeout=time] [id=id] [md5=md5]`** (`http`) keeps the active sessions in a shared memory zone. A request belongs to the session whose ID `id=` gives (an MD5 in hex, from a cookie for example), or else to the MD5 of `md5=`'s value, here the client's address and user agent. A session ends when no request has come for `timeout` (30 s), and is then written as one line.
- **`session_log name | off`** (`http`, `server`, `location`) turns a session log on where requests should be counted into it.
- **`session_log_format name string ...`** (`http`): `$body_bytes_sent` is summed over the session's requests, and every other variable is the first request's.

Open-source nginx gets the same answer after the fact: log every request with the key the session would be made of, in JSON, and add the requests up when you read the log. With the JSON log of the previous lesson, a sketch:

```sh
jq -s 'group_by(.client + " " + .agent)
       | map({client: .[0].client, agent: .[0].agent, requests: length, bytes: (map(.bytes) | add)})' \
  /var/log/nginx/api.json
```

It cannot cut sessions at a 30-second gap the way the zone does without more work in the query, and it costs a line per request on disk, which is what the session log saves.

```mistakes
- **Buffering without `flush=`.** On a quiet server the lines stay in memory for a long time, and are lost if the worker is killed.
- **Reading a buffered log as if it were in order.** Each worker flushes its own buffer; sort by time.
- **Putting `$host` in a path in a directory only root can write to.** The worker writes these files; lines are lost with `Permission denied` at `crit`.
- **A variable path in a server without `root`.** nginx checks the root directory before each write, and drops the line if it does not exist.
- **A variable path in the default server.** Any name a client sends becomes a file.
- **Expecting a rotated per-host log to be let go at once with `open_log_file_cache`.** A worker keeps writing to the renamed file for up to `valid`.
- **Expecting stream sessions in a log by default.** Stream has no default log and no `combined`.
```

## Practice

```quiz
id: bc-flush
question: "`access_log /var/log/nginx/a.log main buffer=32k;` on a server that gets one request a minute. When does a line reach the file?"
options:
  - text: "When 32 KB of lines have piled up, when the worker reopens its logs, or when it shuts down"
    correct: true
  - text: "Within a second"
    why: "Only `flush=` makes time a reason to write."
  - text: "Never, until nginx is restarted"
    why: "A reopen or a reload's graceful shutdown writes it too."
  - text: "At once: the buffer is only used under load"
explain: "Add `flush=5s` or so to bound the delay."
```

```quiz
id: bc-if
question: "`access_log /var/log/nginx/e.log main if=$keep;` When is a request not logged?"
options:
  - text: "When `$keep` is `0` or empty"
    correct: true
  - text: "When `$keep` is `off`"
    why: "Any value but `0` and the empty string logs."
  - text: "When `$keep` is `false`"
  - text: "When the `if` directive in the location is false"
    why: "`if=` is a parameter of `access_log`, unrelated to the rewrite module's `if`."
explain: "A map computed at log time can use `$status` and `$request_time`."
```

```quiz
id: bc-host
question: "`access_log /var/log/nginx/$host.log;` logs nothing, and the error log has `open() ... failed (13: Permission denied)`. Why?"
options:
  - text: "A log with a variable in its name is opened by the worker, which runs as `nginx` and cannot create files in root's directory"
    correct: true
  - text: "The master cannot open it"
    why: "The master opens only the logs with fixed names."
  - text: "`$host` is empty"
  - text: "Variables are not allowed in log paths"
    why: "They are, since 0.7.6, with constraints."
explain: "Give the worker a directory of its own, and set `root` beside the `access_log`."
```

```quiz
id: bc-stream
question: "A `stream` server has no `access_log`, and neither does the `stream` block. What is logged for its sessions?"
options:
  - text: "Nothing: stream's default is `access_log off`"
    correct: true
  - text: "A line in `combined` to `logs/access.log`"
    why: "That is http's default; stream has no `combined`."
  - text: "A line in the http access log"
  - text: "One line per byte"
explain: "Define a format in `stream` and name it in `access_log`."
```

```quiz
id: bc-session
question: "What does NGINX Plus's `session_log` write?"
options:
  - text: "One line per session, a group of requests from the same key that ends after a quiet timeout, with the bytes summed"
    correct: true
  - text: "One line per TCP connection"
    why: "That is close to the stream log; a session log groups HTTP requests by a key such as a cookie."
  - text: "The TLS session keys"
  - text: "A line per request with the session cookie"
explain: "Open-source nginx logs each request with the key and adds them up afterwards."
```

```task
id: bc-errors-only
title: An error log of the access kind
goal: |
  Write `/etc/nginx/conf.d/api.conf`: a server on port 80 for `api.example.test` that answers `api` and a newline for every path, except paths under `/gone/`, which answer 404. Log every request to `/var/log/nginx/api.log` in `main`, and, only for responses with a status of 400 or more, to `/var/log/nginx/api-errors.log` in `main` too. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/cond.conf /etc/nginx/conf.d/hosts.conf /etc/nginx/conf.d/t.conf /etc/nginx/conf.d/api.conf
  sudo nginx -s reload
hints:
  - "`map $status $is_error { ~^[45] 1; default 0; }` at the top of the file, then `access_log /var/log/nginx/api-errors.log main if=$is_error;`."
  - "Two `access_log` lines in the server, so both apply."
  - "`location /gone/ { return 404; }`"
checks:
  - name: A 200 goes to api.log only
    run: |
      p=/ok-$$
      curl -sS -m 5 -o /dev/null "http://api.example.test$p" 2>&1
      echo "api.log $(grep -c "GET $p " /var/log/nginx/api.log 2>&1) errors $(grep -c "GET $p " /var/log/nginx/api-errors.log 2>&1)"
    expect: api.log 1 errors 0
    within: 30
  - name: A 404 goes to both
    run: |
      p=/gone/x-$$
      curl -sS -m 5 -o /dev/null -w '%{http_code}\n' "http://api.example.test$p" 2>&1
      echo "api.log $(grep -c "GET $p HTTP/1.1\" 404 " /var/log/nginx/api.log) errors $(grep -c "GET $p HTTP/1.1\" 404 " /var/log/nginx/api-errors.log)"
    expect: |
      404
      api.log 1 errors 1
solution: |
  sudo tee /etc/nginx/conf.d/api.conf > /dev/null <<'EOF'
  map $status $is_error {
      ~^[45]   1;
      default  0;
  }

  server {
      listen        80;
      server_name   api.example.test;
      access_log    /var/log/nginx/api.log         main;
      access_log    /var/log/nginx/api-errors.log  main  if=$is_error;
      default_type  text/plain;

      location / {
          return  200 "api\n";
      }
      location /gone/ {
          return  404;
      }
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```

```task
id: bc-per-host
title: A log per site
goal: |
  Write `/etc/nginx/conf.d/sites.conf`: one server on port 80 for `example.test` and `www.example.test` that serves `/usr/share/nginx/html` and logs each request, in `main`, to `/var/log/nginx/sites/HOST.log`, where HOST is the name the client asked for. The directory does not exist yet: make it so that nginx can write there and you can read what it writes. Test and reload.
setup: |
  sudo rm -f /etc/nginx/conf.d/static.conf /etc/nginx/conf.d/cond.conf /etc/nginx/conf.d/hosts.conf /etc/nginx/conf.d/t.conf /etc/nginx/conf.d/sites.conf
  sudo rm -rf /var/log/nginx/sites
  sudo nginx -s reload
hints:
  - "`access_log /var/log/nginx/sites/$host.log main;`"
  - "The worker, which runs as `nginx`, creates these files: `sudo install -d -o nginx -g adm -m 750 /var/log/nginx/sites`."
  - "Set `root` in the same server: nginx checks that the root directory exists before each write."
checks:
  - name: A request for www.example.test goes to www.example.test.log
    run: |
      p=/w-$$
      curl -sS -m 5 -o /dev/null "http://www.example.test$p" 2>&1
      grep -c "GET $p " /var/log/nginx/sites/www.example.test.log 2>&1
    expect: "1"
    within: 30
  - name: A request for example.test goes to example.test.log
    run: |
      p=/e-$$
      curl -sS -m 5 -o /dev/null "http://example.test$p" 2>&1
      grep -c "GET $p " /var/log/nginx/sites/example.test.log 2>&1
    expect: "1"
  - name: The page itself is still served
    run: curl -sS -m 5 http://www.example.test/ 2>&1 | grep -o '<title>.*</title>'
    expect: "<title>Welcome to nginx!</title>"
solution: |
  sudo install -d -o nginx -g adm -m 750 /var/log/nginx/sites
  sudo tee /etc/nginx/conf.d/sites.conf > /dev/null <<'EOF'
  server {
      listen       80;
      server_name  example.test www.example.test;
      root         /usr/share/nginx/html;
      access_log   /var/log/nginx/sites/$host.log  main;
  }
  EOF
  sudo nginx -t && sudo nginx -s reload
```
