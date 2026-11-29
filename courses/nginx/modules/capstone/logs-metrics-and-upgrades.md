---
id: logs-metrics-and-upgrades
title: "Logs, metrics and a zero-downtime upgrade"
summary: "Make the front door observable and change it without failing a request. A JSON access log records every request with its ID, its upstream attempts and timings, its cache decision and its limit decisions, ready for jq; stub_status on a private port feeds prometheus-nginx-exporter. Then two changes under a steady load from hey: a configuration change applied with a reload, and a new nginx program put in place with USR2, WINCH and QUIT. Both must end with hey reporting only 200s and no errors."
minutes: 45
objectives:
  - "Log every request of the front door as one JSON object, with its request ID, upstream attempts, timings, cache status and limit status, and query it with jq"
  - "Serve stub_status on a private address and turn it into Prometheus metrics with prometheus-nginx-exporter, and name the Plus-only API module and its open-source substitutes"
  - "Apply a configuration change under load with a reload, and prove no request failed from the load tool's report"
  - "Replace the running nginx program under load with USR2, WINCH and QUIT, and prove which program runs and that it inherited its sockets"
sources:
  - title: "nginx: ngx_http_log_module"
    url: https://nginx.org/en/docs/http/ngx_http_log_module.html
  - title: "nginx: ngx_http_stub_status_module"
    url: https://nginx.org/en/docs/http/ngx_http_stub_status_module.html
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
  - title: "nginx: ngx_http_v3_module (quic_bpf)"
    url: https://nginx.org/en/docs/http/ngx_http_v3_module.html
---

## Where this lesson starts

Rebuild the door as the caching lesson left it: HTTPS and HTTP/3, the site, the API with its group, cache and limits, and the PHP route:

```sh runnable
@include shared/stage1.sh
@include shared/stage2.sh
@include shared/stage3.sh
@include shared/stage4.sh
@include shared/apply.sh
```

The requirements this lesson meets:

- **R8**: a JSON access log with upstream timings and cache status; nginx's counters as Prometheus metrics.
- **R9**: configuration changes and program upgrades that fail no request.

## The JSON access log

The format goes in `50-logs.conf`, read before `60-front.conf`, whose server includes the line that uses it:

```sh runnable
sudo tee /etc/nginx/conf.d/50-logs.conf > /dev/null <<'EOF'
# One JSON object per request; upstream values in quotes, since they can be empty or lists
log_format front escape=json
    '{"msec":$msec,"request_id":"$request_id","host":"$host",'
    '"method":"$request_method","uri":"$request_uri","protocol":"$server_protocol",'
    '"status":$status,"bytes":$body_bytes_sent,"request_time":$request_time,'
    '"upstream_addr":"$upstream_addr","upstream_status":"$upstream_status",'
    '"upstream_connect_time":"$upstream_connect_time",'
    '"upstream_header_time":"$upstream_header_time",'
    '"upstream_response_time":"$upstream_response_time",'
    '"cache":"$upstream_cache_status","limit_req":"$limit_req_status",'
    '"limit_conn":"$limit_conn_status","agent":"$http_user_agent"}';
EOF
sudo tee /etc/nginx/front.d/log.conf > /dev/null <<'EOF'
# The HTTPS server logs in JSON, to its own file
access_log /var/log/nginx/front.log front;
EOF
```

- **`escape=json`** (since 1.11.8): every variable is escaped as a JSON string needs, `"` as `\"`, control characters as `\n` or `\u00XX`, so a client's `User-Agent` cannot break the line; and a variable with no value is an empty string, not `-` ([[logging]]).
- **Numbers without quotes**: `$msec` (the time of the log write, in seconds with milliseconds), `$status`, `$body_bytes_sent` and `$request_time` always have a value, so they are JSON numbers, and jq can add and compare them.
- **Upstream values in quotes**: a request that tried two servers has `"upstream_addr":"127.0.0.1:8081, 127.0.0.1:8082"` and `"upstream_status":"502, 200"`, one entry per attempt; a request no server handled has none. Unquoted, either would make the line invalid JSON.
- **`$request_id`**: 32 random hexadecimal characters, new for every request, which the next section sends back to the client.
- **`$upstream_connect_time`**, **`$upstream_header_time`** and **`$upstream_response_time`**: how long nginx took to connect (the TLS handshake included, for a TLS back end), to get the response header, and to get the whole response, per attempt. `$request_time` is the whole request as the client saw it, from its first byte to the last byte sent.
- **`$upstream_cache_status`**, **`$limit_req_status`** and **`$limit_conn_status`** (both since 1.17.6): what the cache and the two limits decided, `PASSED` or `REJECTED` for a limit.
- **`access_log /var/log/nginx/front.log front;`** in `front.d`: a server-level line, so every location of the HTTPS server logs there, except `/healthz`, which says `access_log off`. The port-80 server keeps the stock `access.log` in `main` format, where the ACME challenges show.

Apply, send a few requests of each kind, and read them back:

```console runnable
$ sudo nginx -t && sudo nginx -s reload
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ i=0; until [ -s /var/log/nginx/front.log ] || [ $i -ge 40 ]; do curl -sS -m 5 --cacert ~/lab/pebble-root.pem -o /dev/null https://www.example.test/ 2>/dev/null; i=$((i+1)); sleep 0.25; done; for u in / /api/ '/api/cache?max_age=60' '/api/cache?max_age=60' /account/ /nothing; do curl -sS -m 10 --cacert ~/lab/pebble-root.pem -o /dev/null "https://www.example.test$u"; done; tail -n 6 /var/log/nginx/front.log | jq -c '{uri, status, upstream_addr, upstream_status, cache}'
{"uri":"/","status":200,"upstream_addr":"","upstream_status":"","cache":""}
{"uri":"/api/","status":200,"upstream_addr":"127.0.0.1:8081","upstream_status":"200","cache":"MISS"}
{"uri":"/api/cache?max_age=60","status":200,"upstream_addr":"127.0.0.1:8082","upstream_status":"200","cache":"MISS"}
{"uri":"/api/cache?max_age=60","status":200,"upstream_addr":"","upstream_status":"","cache":"HIT"}
{"uri":"/account/","status":200,"upstream_addr":"unix:/run/php/php-fpm.sock","upstream_status":"200","cache":""}
{"uri":"/nothing","status":404,"upstream_addr":"","upstream_status":"","cache":""}
```
<!-- capture: which of app1 and app2 answered; the HIT has no upstream; PHP-FPM's address is its socket -->

- **`/`**: a file from disk, no upstream and no cache.
- **`/api/`**: from app1, a `MISS`, since labapp's `/` sends no caching header.
- **The second `/api/cache?max_age=60`**: a `HIT`, with no upstream at all: no back end was asked.
- **`/account/`**: PHP-FPM, whose address is its socket.

One whole line:

```console runnable
$ tail -n 5 /var/log/nginx/front.log | grep '"uri":"/api/"' | jq .
{
  "msec": 1795000210.412,
  "request_id": "6b1c0f3e8a2d47e9b5c1d0a7f3e2b8c4",
  "host": "www.example.test",
  "method": "GET",
  "uri": "/api/",
  "protocol": "HTTP/2.0",
  "status": 200,
  "bytes": 287,
  "request_time": 0.004,
  "upstream_addr": "127.0.0.1:8081",
  "upstream_status": "200",
  "upstream_connect_time": "0.000",
  "upstream_header_time": "0.003",
  "upstream_response_time": "0.003",
  "cache": "MISS",
  "limit_req": "PASSED",
  "limit_conn": "PASSED",
  "agent": "curl/8.18.0"
}
```
<!-- capture: msec, the ID, bytes and the times vary; connect time 0.000 on a kept-alive connection; PASSED for both limits -->

- **`"upstream_connect_time": "0.000"`**: the request reused a kept-alive connection, so there was no connect.
- **`"limit_req": "PASSED"`** and **`"limit_conn": "PASSED"`**: both limits looked at this request and let it through. In a location without a limit the two are empty.

A log you can query is a set of metrics you did not have to plan ([[observability]]). Each answer below comes from the file alone:

```console runnable
$ jq -r '.status' /var/log/nginx/front.log | sort | uniq -c
      8 200
      1 404

$ jq -r 'select(.upstream_addr != "") | .upstream_addr' /var/log/nginx/front.log | sort | uniq -c
      1 127.0.0.1:8081
      1 127.0.0.1:8082
      1 unix:/run/php/php-fpm.sock

$ jq -s 'map(select(.uri | startswith("/api/"))) | {requests: length, hits: map(select(.cache == "HIT")) | length, slowest: (map(.request_time) | max)}' /var/log/nginx/front.log
{
  "requests": 4,
  "hits": 1,
  "slowest": 0.004
}
```
<!-- capture: the counts depend on how many requests the wait loop sent; the slowest time varies -->

- **`select(.upstream_addr != "")`**: only the requests a back end handled; per back end, how many.
- **`jq -s`** reads the whole file as one array, so `length`, `max` and filters work across lines: the API's request count, its cache hits, and its slowest request.

## stub_status and the exporter

nginx's own counters come from `stub_status`, which nginx.org's packages build in. It goes on a private address, in a server of its own:

```sh runnable
sudo tee /etc/nginx/conf.d/70-status.conf > /dev/null <<'EOF'
# nginx's counters, for the exporter on this machine only
server {
    listen 127.0.0.1:8080;
    access_log off;

    location = /stub_status {
        stub_status;
        allow 127.0.0.1;
        deny  all;
    }
}
EOF
```

- **`listen 127.0.0.1:8080;`**: only programs on this machine can connect. The counters say how busy the server is, which nobody outside needs to know.
- **`allow 127.0.0.1; deny all;`**: a second lock, in case someone later changes the `listen` line ([[access-control-and-auth]]).
- **`access_log off;`**: the exporter asks every few seconds; those requests are not traffic.

```console runnable
$ sudo nginx -t -q && sudo nginx -s reload; i=0; until curl -fsS -m 2 -o /dev/null http://127.0.0.1:8080/stub_status 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8080/stub_status
Active connections: 1 
server accepts handled requests
 14 14 22 
Reading: 0 Writing: 1 Waiting: 0 
```
<!-- capture: the numbers vary -->

- **`Active connections`**: "The current number of active client connections including Waiting connections"; the 1 is this request.
- **`accepts`**, **`handled`**, **`requests`**: totals since the master started: connections accepted, connections handled (the same "unless some resource limits have been reached"), and requests, more than connections since a kept-alive connection carries several.
- **`Reading`**, **`Writing`**, **`Waiting`**: connections reading a request header, writing an answer, and idle between requests.

Prometheus cannot read that text; `prometheus-nginx-exporter` turns it into metrics. Start it in the background, pointed at the page:

```console runnable
$ setsid -f prometheus-nginx-exporter --nginx.scrape-uri=http://127.0.0.1:8080/stub_status --web.listen-address=127.0.0.1:9113 > ~/lab/exporter.log 2>&1; i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:9113/metrics 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:9113/metrics | grep -E '^nginx_(up|connections_accepted|connections_active|http_requests_total) '
nginx_connections_accepted 15
nginx_connections_active 1
nginx_http_requests_total 24
nginx_up 1
```
<!-- capture: the counter values vary -->

- **`setsid -f`**: runs the exporter in a new session, detached from the terminal, and returns at once.
- **`--nginx.scrape-uri`**: the page it reads on each scrape; **`--web.listen-address=127.0.0.1:9113`**: where Prometheus fetches `/metrics`, here on this machine only.
- **`nginx_up 1`**: the last read of the page worked; `0` means the exporter could not reach nginx, the first alert to write. The others are the page's numbers, as counters and gauges ([[observability]]).

The numbers stop there: no status codes, no latency, nothing per back end or per cache. That is what NGINX Plus's [`ngx_http_api_module`](https://nginx.org/en/docs/http/ngx_http_api_module.html) adds, JSON counters per server, upstream server and cache zone; it is Plus-only. Open source gets the same from the JSON log, as the jq queries above did, continuously with a log shipper such as Vector or Grafana Alloy, and traces with the OpenTelemetry module nginx.org ships, as [[observability]] showed.

The smoke test's R8 lines pass now:

```console runnable
$ sh ~/lab/smoke.sh | grep -c PASS
11
```

## A configuration change under load

R9 says a change fails no request. A reload starts new workers on the new configuration and lets the old ones finish what they hold ([[reloads-and-upgrades]]); the test is a steady load across it. The change: every answer gets the request ID, so a user who reports a problem can quote it and you find their line in `front.log`.

```sh runnable
hey -z 20s -c 4 -q 25 https://www.example.test/ > ~/lab/reload-load.txt 2>&1 &
i=0; until [ "$(ss -Htn state established '( sport = :443 )' | wc -l)" -ge 4 ] || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
sudo tee /etc/nginx/front.d/request-id.conf > /dev/null <<'EOF'
# Every answer names its request, so a user's report finds its log line
add_header X-Request-ID $request_id always;
EOF
sudo nginx -t -q && sudo nginx -s reload
wait
```

- **`hey -z 20s -c 4 -q 25`**: for 20 seconds, 4 workers, each at most 25 requests a second: a steady 100 a second, on 4 kept-alive HTTP/1.1 connections. `&` runs it in the background so the change happens while it runs.
- **`ss -Htn state established '( sport = :443 )'`**: connections to nginx's port 443; the loop waits until hey's four are up.
- **`add_header X-Request-ID $request_id always;`**: a server-level header, kept next to the security headers by being at the same level, and merged into `/api/`'s own `X-Cache` by `add_header_inherit merge`.
- **`wait`**: until hey is done and has written its report.

The report:

```console runnable
$ grep -E '^  \[[0-9]+\]|Error distribution' ~/lab/reload-load.txt
  [200]	2000 responses
```
<!-- capture: one line, [200], about 2000 responses; no "Error distribution" section -->

One status, `200`, and no `Error distribution:` section, which hey prints only when a request failed outright (a refused or reset connection, a timeout). The old workers finished the requests they held and closed their kept-alive connections; hey, like any HTTP client, opened new ones to the new workers. A client that sends a request at the very moment its idle connection closes gets an error, which Go's HTTP client retries for a `GET`; a browser does the same.

The new header, and its line in the log:

```console runnable
$ id=$(curl -sS -m 10 --cacert ~/lab/pebble-root.pem -D - -o /dev/null https://www.example.test/api/ | tr -d '\r' | sed -n 's/^x-request-id: //Ip'); echo "$id"; grep -F "$id" /var/log/nginx/front.log | jq -c '{request_id, uri, status, upstream_addr}'
0f4e2a9c7b1d48e6a3c5f8b2d9e07a14
{"request_id":"0f4e2a9c7b1d48e6a3c5f8b2d9e07a14","uri":"/api/","status":200,"upstream_addr":"127.0.0.1:8082"}
```
<!-- capture: the ID and the back end vary -->

`sed -n 's/^x-request-id: //Ip'` prints the header's value; `I` matches the name in any case. A back end can log the same ID if nginx sends it on, `proxy_set_header X-Request-ID $request_id;` in the proxy snippet, as [[logging]] did; then one ID joins the front door's line to the application's.

## A new nginx program under load

A reload re-reads the files with the same program. A new nginx version, or a build with another module compiled in, needs a new program, and nginx can start it without closing a socket: `USR2` to the master makes it rename its pid file to `nginx.pid.oldbin` and start the new program as its child, handing it the listening sockets; `WINCH` sends the old workers away; `QUIT` ends the old master ([[reloads-and-upgrades]]). The lab has one version, and the debug build stands in for the new one, as it did in that module.

Dynamic modules must match the program that loads them. The ACME module ships a build for each:

```console runnable
$ ls /usr/lib/nginx/modules/ | grep acme; grep acme /etc/nginx/nginx.conf
ngx_http_acme_module-debug.so
ngx_http_acme_module.so
load_module modules/ngx_http_acme_module.so;
```

The whole upgrade, under the same load as before:

```sh runnable
@include shared/upgrade.sh
```

Line by line:

- **`sed ... ngx_http_acme_module-debug.so`**: the configuration names the module built for the debug program. The running master is not affected: it read its configuration when it started.
- **`sudo cp /usr/sbin/nginx-debug /usr/sbin/nginx.new && sudo mv -f /usr/sbin/nginx.new /usr/sbin/nginx`**: the new program at the path the master was started from. `mv` replaces the name in one step; the running master keeps its old file open.
- **`sudo nginx -t -q`**: the new program tests the configuration, `-q` printing only errors. This is the test that matters: a new version may refuse a directive the old one took.
- **`hey ... &`** and the wait for its connections: the load, as before, its report in `~/lab/load.txt`.
- **`kill -USR2 "$old"`**: the master renames `/run/nginx.pid` to `/run/nginx.pid.oldbin` and runs `/usr/sbin/nginx` as its child, which finds the listening sockets in its environment and takes them over. The loops wait for the new pid file and the new master's first child.
- **`kill -WINCH "$old"`**: the old workers stop accepting and exit once their clients are done; the loop waits until none of them is a plain `nginx: worker process`. From here only the new workers accept.
- **`kill -QUIT "$old"`**: the old master closes its copies of the sockets, waits for its last worker and exits, removing `nginx.pid.oldbin`.
- **`wait`**: until hey finishes.

The proof:

```console runnable
$ grep -E '^  \[[0-9]+\]|Error distribution' ~/lab/load.txt; m=$(cat /run/nginx.pid); grep -F "] $m#$m: using inherited sockets" /var/log/nginx/error.log; sudo cmp /proc/"$m"/exe /usr/sbin/nginx-debug && echo "the master runs nginx-debug"; ls /run/nginx.pid*
  [200]	2000 responses
2026/11/18 10:52:31 [notice] 3410#3410: using inherited sockets from "6;7;8;9;10;11;12;"
the master runs nginx-debug
/run/nginx.pid
```
<!-- capture: [200] only, no Error distribution; the fd list in "using inherited sockets" has one entry per listening socket (port 80, 443 TCP, one UDP socket per worker with reuseport, 8080), so it varies with the worker count -->

- **`[200]` and no `Error distribution`**: no request failed during the upgrade.
- **`using inherited sockets from "..."`**, logged by the current master, `$m#$m`: it took the sockets over, it was not started fresh. The list has one file descriptor per listening socket: port 80, TCP 443, 8080, and with `reuseport` one UDP 443 socket per worker.
- **`cmp /proc/PID/exe /usr/sbin/nginx-debug`**: the running program is the debug build, byte for byte.
- **One pid file**: the old master is gone.

HTTP/3 has one gap here. A QUIC connection is not a TCP connection the kernel keeps for one worker: its packets arrive on the shared UDP port, and after a reload or upgrade they can reach a new worker that does not know the connection. The v3 module docs say so: "To preserve established QUIC connections during an upgrade or reload, quic_bpf should be enabled." `quic_bpf on;` (main context, off by default) steers packets with an eBPF program and needs a restart to change, and kernel support that a container may lack. Without it, an HTTP/3 client reconnects, usually over TCP first. hey speaks HTTP/1.1, so this run did not see it.

Two more things changed with the program, both expected:

```console runnable
$ curl -sS -m 10 http://127.0.0.1:8080/stub_status | sed -n 3p; curl -sS -m 10 http://127.0.0.1:9113/metrics | grep '^nginx_connections_accepted '
 9 9 41 
nginx_connections_accepted 9
```
<!-- capture: small numbers again, lower than before the upgrade -->

- **The counters started again**: they live in shared memory the master creates, and the new master made its own. Prometheus's `rate()` reads a drop as a counter reset, which is what it is.
- **The certificate did not change**: the new master's ACME module loaded it from its state directory under `/var/cache/nginx`, as at any start, and asked no one for a new one.

If the new program had misbehaved, the way back is `kill -HUP` to the old master before the `QUIT`, which starts its workers again, then `QUIT` to the new one; [[reloads-and-upgrades]] did that rollback.

```mistakes
- **Upstream values unquoted in a JSON log.** A retried request writes `502, 200`, and the line stops being JSON.
- **Testing a JSON log for `"-"`.** With `escape=json` a missing value is `""`.
- **stub_status on the public listener.** Anyone can read how busy you are; keep it on a private address with `allow` and `deny`.
- **Proving a zero-downtime change with "it looked fine".** A load run across it, and its count of errors, is the proof.
- **Testing the new program's configuration with the old program.** Run `nginx -t` after the new file is in place, before `USR2`.
- **A dynamic module built for the other program.** The new master refuses to start, and only the error log says so.
- **Expecting counters to survive a binary upgrade.** stub_status starts from zero with the new master.
```

## Practice

```quiz
id: lm-quotes
question: "Why are `$upstream_status` and `$upstream_addr` in quotes in the JSON format, while `$status` is not?"
options:
  - "escape=json only escapes quoted values"
  - text: "They can be empty, or a list such as `502, 200` when nginx tried two servers; unquoted, the line would not be valid JSON"
    correct: true
  - "jq cannot read numbers"
  - "$status is always a string"
explain: "$status, $msec, $request_time and $body_bytes_sent always have a numeric value; the upstream variables do not."
```

```quiz
id: lm-hit-upstream
question: "A line in the JSON log has `\"cache\":\"HIT\"` and `\"upstream_addr\":\"\"`. What happened?"
options:
  - "The request failed before reaching a back end"
  - text: "nginx answered from its cache, and no back end was asked"
    correct: true
  - "The log format is broken"
  - "The back end's address was not resolved"
explain: "A HIT has no upstream attempt, so the upstream variables are empty."
```

```quiz
id: lm-proof
question: "What shows that a reload or binary upgrade under load failed no request?"
options:
  - "The requests per second stayed the same"
  - text: "The load tool's report: only 200 in the status counts, and no error section"
    correct: true
  - "nginx -t passed"
  - "The error log has no [emerg] line"
explain: "Speed varies from run to run; the count of failures does not lie. hey prints Error distribution only when a request failed."
```

```quiz
id: lm-inherited
question: "After the upgrade, how do you prove the current master was started by USR2 rather than by a restart?"
options:
  - "Its PID is higher than before"
  - text: "The error log has `using inherited sockets` logged by that master's PID"
    correct: true
  - "/run/nginx.pid.oldbin exists"
  - "stub_status shows its counters went on rising"
explain: "A master started by USR2 finds the sockets in its environment and logs that it inherited them. A fresh start binds them itself."
```

```quiz
id: lm-quic
question: "During a binary upgrade without `quic_bpf`, what may happen to an HTTP/3 client in the middle of a download?"
options:
  - "Nothing; QUIC connections move to the new workers"
  - text: "Its packets may reach a new worker that does not know the connection, so the client reconnects"
    correct: true
  - "nginx refuses the USR2"
  - "The client falls back to HTTP/1.0"
explain: "The v3 module docs: to preserve established QUIC connections during an upgrade or reload, quic_bpf should be enabled."
```

```task
id: lm-observe-upgrade
title: Log in JSON, export metrics, and upgrade under load
goal: |
  The setup rebuilt the door of the caching lesson. Add:

  - a JSON access log for the HTTPS server, `/var/log/nginx/front.log`, one object per line with at least the fields `request_id` (`$request_id`), `uri` (`$request_uri`), `status`, `upstream_addr`, `upstream_status` and `cache` (`$upstream_cache_status`);
  - an `X-Request-ID` header on every answer, the same ID as in the log line;
  - `stub_status` at `http://127.0.0.1:8080/stub_status`, and `prometheus-nginx-exporter` reading it, serving metrics on `127.0.0.1:9113`.

  Then upgrade the running nginx to the debug build (`/usr/sbin/nginx-debug`) with USR2, WINCH and QUIT, while `hey -z 20s -c 4 -q 25 https://www.example.test/` runs with its report in `/home/learner/lab/load.txt`. The ACME module's line in `nginx.conf` must name its `-debug.so` build first. No request of the load run may fail.
hints:
  - "The lesson's blocks: `50-logs.conf`, `front.d/log.conf`, `front.d/request-id.conf`, `70-status.conf`, and the exporter's `setsid -f` line."
  - "Start hey with `&`, wait for its connections, then USR2 the master, wait for the new one, WINCH and QUIT the old one, and `wait`."
  - "The whole upgrade is the lesson's `upgrade` block."
setup: |
  @include shared/stage1.sh
  @include shared/stage2.sh
  @include shared/stage3.sh
  @include shared/stage4.sh
  @include shared/apply.sh
checks:
  - name: The JSON log has the fields for an API request
    run: |
      curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -o /dev/null 'https://www.example.test/api/?check=log' 2>&1
      i=0; until grep -qF 'check=log' /var/log/nginx/front.log 2>/dev/null || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
      grep -F 'check=log' /var/log/nginx/front.log 2>&1 | tail -n 1 | jq -r '[has("request_id"), has("uri"), has("status"), has("upstream_addr"), has("upstream_status"), has("cache")] | all' 2>&1
    expect: "true"
    within: 30
  - name: X-Request-ID matches the request's log line
    run: |
      id=$(curl -sS -m 10 --cacert /home/learner/lab/pebble-root.pem -D - -o /dev/null 'https://www.example.test/?check=rid' 2>&1 | tr -d '\r' | sed -n 's/^[Xx]-[Rr]equest-[Ii][Dd]: //p')
      i=0; until grep -qF 'check=rid' /var/log/nginx/front.log 2>/dev/null || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.25; done
      l=$(grep -F 'check=rid' /var/log/nginx/front.log 2>/dev/null | tail -n 1 | jq -r .request_id 2>/dev/null)
      if [ -n "$id" ] && [ "$id" = "$l" ]; then echo matches; else echo "header ${id:-missing}, log ${l:-missing}"; fi
    expect: matches
    within: 30
  - name: stub_status answers on 127.0.0.1:8080
    run: |
      curl -sS -m 10 http://127.0.0.1:8080/stub_status 2>&1 | head -n 1 | cut -d: -f1
    expect: Active connections
  - name: The exporter reports nginx_up 1
    run: curl -sS -m 10 http://127.0.0.1:9113/metrics 2>&1 | grep -c '^nginx_up 1$'
    expect: "1"
  - name: The load run saw only 200s and no errors
    run: |
      f=/home/learner/lab/load.txt
      if [ -s $f ]; then
        s=$(grep -oE '^  \[[0-9]+\]' $f | tr -d ' []' | sort -u | paste -sd ' ' -)
        if grep -q 'Error distribution' $f; then e=errors; else e="no errors"; fi
        echo "statuses ${s:-none}, $e"
      else echo "no report in $f"; fi
    expect: statuses 200, no errors
  - name: The master inherited its sockets and runs nginx-debug
    run: |
      m=$(cat /run/nginx.pid)
      if ! grep -qF "] $m#$m: using inherited sockets" /var/log/nginx/error.log; then echo "master $m did not inherit its sockets"
      elif sudo cmp -s /proc/"$m"/exe /usr/sbin/nginx-debug; then echo "upgraded to nginx-debug"
      else echo "master $m runs another program"; fi
    expect: upgraded to nginx-debug
  - name: The upgrade happened while the load ran
    run: |
      python3 -c '
      import os, re, time
      try:
          m = open("/run/nginx.pid").read().strip()
          f = "/home/learner/lab/load.txt"
          end = os.path.getmtime(f)
          total = float(re.search(r"Total:\s+([0-9.]+) secs", open(f).read()).group(1))
          boot = time.time() - float(open("/proc/uptime").read().split()[0])
          start = boot + int(open("/proc/%s/stat" % m).read().rsplit(")", 1)[1].split()[19]) / os.sysconf("SC_CLK_TCK")
      except Exception as e:
          print("cannot tell: %s" % e)
      else:
          print("during the load" if end - total - 1 <= start <= end else "the master started %.0f s before the report was written; the load lasted %.0f s" % (end - start, total))
      '
    expect: during the load
  - name: The old master is gone
    run: |
      if [ -e /run/nginx.pid.oldbin ]; then echo "the old master $(cat /run/nginx.pid.oldbin) is still running"; else echo gone; fi
    expect: gone
    within: 30
solution: |
  @include shared/stage5.sh
  @include shared/apply.sh
  @include shared/upgrade.sh
```
